# Offline workflow regression checks. No AWS requests are sent.
$ErrorActionPreference='Stop'
$sourceRoot=Split-Path $PSScriptRoot -Parent
$testRoot=Join-Path ([IO.Path]::GetTempPath()) ('scales-workflow-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $testRoot | Out-Null
foreach($f in @('run-two-tests.ps1','sales-small.parquet','small-manifest.json','table-template.json','small.sql','large.sql')) {Copy-Item (Join-Path $sourceRoot $f) $testRoot}
function Start-Sleep {param($Seconds)}
function aws {
 $a=@($args); $global:LASTEXITCODE=0
 $service=$a[0]; $op=$a[1]
 function Arg($key){$at=[Array]::IndexOf($a,$key);if($at -ge 0){$a[$at+1]}}
 $result=switch($op){
 'get-caller-identity' {@{Account='123456789012';Arn='arn:aws:iam::123456789012:user/test'}}
 'list-engine-versions' {@{EngineVersions=@(@{SelectedEngineVersion='DuckDB'})}}
 'create-work-group' {
  if($a -contains '--generate-cli-skeleton'){@{Configuration=@{EngineConfiguration=@{}}}}
  else {$global:scalesTestconfigs[(Arg '--name')]=Get-Content -Raw ((Arg '--configuration') -replace '^file://','') | ConvertFrom-Json;@{}}
 }
 'get-work-group' {@{WorkGroup=@{Configuration=$global:scalesTestconfigs[(Arg '--work-group')]}}}
 'list-objects-v2' {@{Contents=@(@{Key='blog/BLOG_TPCDS-TEST-3T-partitioned/catalog_sales/cs_sold_date_sk=1/x.parquet';Size=1})}}
 'get-partitions' {@{Partitions=@(@{Values=@('1')})}}
 'start-query-execution' {
  $id='query-'+($global:scalesTestsubmits.Count+1)
  $global:scalesTestsubmits+=@{Id=$id;Group=(Arg '--work-group');Sql=(Arg '--query-string');Reuse=($a -contains '--result-reuse-configuration')}
  @{QueryExecutionId=$id}
 }
 'get-query-execution' {
  $item=$global:scalesTestsubmits | Where-Object Id -eq (Arg '--query-execution-id')
  $stats=@{TotalExecutionTimeInMillis=100;ResultReuseInformation=@{ReusedPreviousResult=$false}}
  if($item.Group -like '*-reserved16'){$stats.DpuCount=$global:scalesTestreportedDpus}
  @{QueryExecution=@{Status=@{State='SUCCEEDED'};Statistics=$stats}}
 }
 'get-query-results' {@{ResultSet=@{Rows=@()}}}
 'get-capacity-reservation' {@{CapacityReservation=@{Status=$(if($global:scalesTestcancelled){'CANCELLED'}else{'ACTIVE'});AllocatedDpus=$(if($global:scalesTestcancelled){0}else{16})}}}
 'put-capacity-assignment-configuration' {
  $json=Get-Content -Raw ((Arg '--capacity-assignments') -replace '^file://','')
  if(!$json.TrimStart().StartsWith('[')){throw 'Assignment must serialize as a JSON array'}
  $global:scalesTestassigned=($json | ConvertFrom-Json).WorkGroupNames[0];@{}
 }
 'cancel-capacity-reservation' {$global:scalesTestcancelled=$true;@{}}
 default {@{}}
 }
 ConvertTo-Json -InputObject $result -Depth 30 -Compress
}
foreach($expectedDpu in @(16,8,$null)){
 $global:scalesTestreportedDpus=$expectedDpu;$global:scalesTestconfigs=@{};$global:scalesTestsubmits=@();$global:scalesTestcancelled=$false;$global:scalesTestassigned=$null
 $failed=$false
 try {& (Join-Path $testRoot 'run-two-tests.ps1') -Profile test -CapacityProfile capacity -Execute | Out-Null}
 catch {if($_ -notmatch 'did not report 16 DPUs'){throw};$failed=$true}
 if($global:scalesTestsubmits.Count -ne 4){throw 'Expected four submissions'}
 $large=@($global:scalesTestsubmits | Where-Object Sql -match '\.catalog_sales')
 if($large.Count -ne 2 -or $large[0].Group -notlike '*-duckdb' -or $large[1].Group -notlike '*-reserved16'){throw 'Large query routed to wrong engine/workgroup'}
 if(!$large[1].Reuse){throw 'Athena result reuse not explicitly disabled'}
 if($global:scalesTestsubmits[0].Group -notlike '*-v3' -or $global:scalesTestsubmits[1].Group -notlike '*-duckdb'){throw 'Small test changed'}
 if(!$global:scalesTestcancelled){throw 'Reservation not cancelled'}
 if($global:scalesTestassigned -ne $large[1].Group){throw 'Wrong reservation assignment'}
 $props=$global:scalesTestconfigs[$large[1].Group].EngineConfiguration.Classifications[0].Properties
 if($props.'min-dpu-count' -ne '16' -or $props.'max-dpu-count' -ne '16'){throw 'Wrong capacity limits'}
 if(($expectedDpu -eq 16 -and $failed) -or ($expectedDpu -ne 16 -and !$failed)){throw 'DPU verification failed'}
 Write-Output "PASS: reported DPUs=$expectedDpu; routing, reuse, capacity limits and release verified"
}
Write-Output "Offline test evidence: $testRoot"


