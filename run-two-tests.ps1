param(
    [string]$Profile = 'scales-demo',
    [string]$CaBundle = '',
    [switch]$Execute
)
$ErrorActionPreference = 'Stop'
$env:AWS_REGION = 'us-east-1'
$env:AWS_PROFILE = $Profile
$env:AWS_PAGER = ''
if ($CaBundle) { $env:AWS_CA_BUNDLE = (Resolve-Path $CaBundle).Path }
function AwsJson([string[]]$Arguments) {
    $reply = & aws @Arguments --profile $Profile --region us-east-1 --output json
    if ($LASTEXITCODE -ne 0) { throw "AWS command failed: $($Arguments[0..1] -join ' ')" }
    if ($reply) { ($reply -join [Environment]::NewLine) | ConvertFrom-Json }
}
function SaveJson($Object, $Path) {
    $Object | ConvertTo-Json -Depth 40 | Set-Content -Encoding ascii $Path
}
# 1. Check access and the local CLI model.
$identity = AwsJson @('sts','get-caller-identity')
$engines = AwsJson @('athena','list-engine-versions')
$model = AwsJson @('athena','create-work-group','--generate-cli-skeleton','input')
if ('DuckDB' -notin $engines.EngineVersions.SelectedEngineVersion) { throw 'DuckDB is unavailable here.' }
if ('EngineConfiguration' -notin $model.Configuration.PSObject.Properties.Name) { throw 'Update AWS CLI v2.' }
$smallFile = Join-Path $PSScriptRoot 'sales-small.parquet'
$manifest = Get-Content -Raw (Join-Path $PSScriptRoot 'small-manifest.json') | ConvertFrom-Json
if ((Get-FileHash $smallFile -Algorithm SHA256).Hash.ToLowerInvariant() -ne $manifest.sha256) { throw 'Small file checksum differs.' }
$identity
if (!$Execute) { Write-Host 'Preflight passed. Use -Execute to create resources and run four queries.'; return }

# 2. Save names before creating resources.
$suffix = [guid]::NewGuid().ToString('N').Substring(0,10)
$tag = "scales-two-$suffix"
$db = "scales_two_$suffix"
$bucket = "scales-two-$($identity.Account)-$suffix"
$groups = @("$tag-v3","$tag-duckdb")
$passDir = (New-Item -ItemType Directory -Path (Join-Path $PSScriptRoot $tag)).FullName
SaveJson @{Account=$identity.Account;Region='us-east-1';Profile=$Profile;Database=$db;Bucket=$bucket;Workgroups=$groups} (Join-Path $passDir 'resources.json')

# 3. Create two workgroups with managed query results.
foreach ($name in $groups) {
    $cfg = @{
        EnforceWorkGroupConfiguration = $true
        PublishCloudWatchMetricsEnabled = $false
    }
    if ($name -eq $groups[0]) {
        $cfg.EngineVersion = @{SelectedEngineVersion='Athena engine version 3'}
        $cfg.ManagedQueryResultsConfiguration = @{Enabled=$true}
    } else {
        $cfg.EngineVersion = @{SelectedEngineVersion='DuckDB'}
        $cfg.EngineConfiguration = @{
            Classifications = @(@{
                Name = 'athena-execution-properties'
                Properties = @{'min-dpu-count'='0.25';'max-dpu-count'='16'}
            })
        }
    }
    $path = Join-Path $passDir "$name-config.json"
    SaveJson $cfg $path
    AwsJson @('athena','create-work-group','--name',$name,'--configuration',"file://$path")
    SaveJson (AwsJson @('athena','get-work-group','--work-group',$name)) (Join-Path $passDir "$name-workgroup.json")
}

# 4. Upload the small data file to a private bucket.
AwsJson @('s3api','create-bucket','--bucket',$bucket,'--region','us-east-1')
$block = 'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true'
AwsJson @('s3api','put-public-access-block','--bucket',$bucket,'--public-access-block-configuration',$block)
AwsJson @('s3api','put-object','--bucket',$bucket,'--key','small/sales.parquet','--body',$smallFile)

# 5. Register both datasets in Glue.
$databaseInput = Join-Path $passDir 'database.json'
SaveJson @{Name=$db;Description='Two Athena engine comparisons'} $databaseInput
AwsJson @('glue','create-database','--database-input',"file://$databaseInput")
$sourceBucket = 'blogpost-sparkoneks-us-east-1'
$prefix = 'blog/BLOG_TPCDS-TEST-3T-partitioned/catalog_sales/'
$templatePath = Join-Path $PSScriptRoot 'table-template.json'
foreach ($kind in @('small','large')) {
    $table = Get-Content -Raw $templatePath | ConvertFrom-Json
    if ($kind -eq 'small') {
        $table.Name = 'sales_small'
        $table.PartitionKeys = @()
        $table.StorageDescriptor.Location = "s3://$bucket/small/"
    } else {
        $table.StorageDescriptor.Location = "s3://$sourceBucket/$prefix"
    }
    $path = Join-Path $passDir "$kind-table.json"
    SaveJson $table $path
    AwsJson @('glue','create-table','--database-name',$db,'--table-input',"file://$path")
}
$listing = AwsJson @('s3api','list-objects-v2','--bucket',$sourceBucket,'--prefix',$prefix)
$files = @($listing.Contents | Where-Object { $_.Key -like '*.parquet' })
if (!$files.Count) { throw 'No large dataset files found.' }
SaveJson $files (Join-Path $passDir 'large-manifest.json')
$values = @($files | ForEach-Object {
    if ($_.Key -match '/cs_sold_date_sk=([^/]+)/') { $Matches[1] }
} | Sort-Object -Unique)
$large = Get-Content -Raw (Join-Path $passDir 'large-table.json') | ConvertFrom-Json
for ($offset=0; $offset -lt $values.Count; $offset+=100) {
    $last = [Math]::Min($offset+99,$values.Count-1)
    $entries = @($values[$offset..$last] | ForEach-Object {
        $sd = $large.StorageDescriptor | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $sd.Location = "s3://$sourceBucket/${prefix}cs_sold_date_sk=$_/"
        @{Values=@($_);StorageDescriptor=$sd}
    })
    $path = Join-Path $passDir "partitions-$offset.json"
    ConvertTo-Json -InputObject $entries -Depth 30 | Set-Content -Encoding ascii $path
    $reply = AwsJson @('glue','batch-create-partition','--database-name',$db,'--table-name','catalog_sales','--partition-input-list',"file://$path")
    if ($reply.Errors) { throw ($reply.Errors | ConvertTo-Json -Depth 15) }
}
$registered = (AwsJson @('glue','get-partitions','--database-name',$db,'--table-name','catalog_sales')).Partitions
$actual = @($registered | ForEach-Object { $_.Values[0] } | Sort-Object -Unique)
if (Compare-Object $values $actual) { throw 'Partition registration differs from S3.' }

# 6. Submit and collect the four timed queries.
function RunQuery($label,$name,$sql) {
    $sql | Set-Content -Encoding ascii (Join-Path $passDir "$label.sql")
    $id = (AwsJson @('athena','start-query-execution','--work-group',$name,'--query-string',$sql)).QueryExecutionId
    $id | Set-Content (Join-Path $passDir "$label-id.txt")
    $deadline = [DateTime]::UtcNow.AddMinutes(5)
    $stopping = $false
    do {
        $q = (AwsJson @('athena','get-query-execution','--query-execution-id',$id)).QueryExecution
        SaveJson $q (Join-Path $passDir "$label-execution.json")
        if ($q.Status.State -in 'SUCCEEDED','FAILED','CANCELLED') { break }
        if (!$stopping -and [DateTime]::UtcNow -ge $deadline) {
            AwsJson @('athena','stop-query-execution','--query-execution-id',$id)
            $stopping = $true
        }
        Start-Sleep -Seconds 2
    } while ($true)
    if ($q.Status.State -ne 'SUCCEEDED') { throw ($q.Status | ConvertTo-Json -Depth 10) }
    $rows = AwsJson @('athena','get-query-results','--query-execution-id',$id)
    SaveJson $rows (Join-Path $passDir "$label-results.json")
}
foreach ($kind in @('small','large')) {
    $sql = (Get-Content -Raw (Join-Path $PSScriptRoot "$kind.sql")).Replace('scales_demo.',$db+'.')
    $order = if ($kind -eq 'small') {0,1} else {1,0}
    foreach ($index in $order) {
        $engine = if ($index -eq 0) {'v3'} else {'duckdb'}
        RunQuery "$kind-$engine" $groups[$index] $sql
    }
}
Write-Host "Queries finished. Evidence directory: $passDir"
Write-Host 'Run collect-results.ps1 after a few minutes for delayed DPU usage.'

