param([Parameter(Mandatory=$true)][string]$RunDirectory,[string]$CaBundle='')
$ErrorActionPreference='Stop'
$r=Get-Content -Raw (Join-Path $RunDirectory 'resources.json') | ConvertFrom-Json
$env:AWS_REGION=$r.Region
$env:AWS_PROFILE=$r.Profile
$env:AWS_PAGER=''
if($CaBundle){$env:AWS_CA_BUNDLE=(Resolve-Path $CaBundle).Path}
$summary=foreach($kind in @('small','large')){
    $baseline=$null
    foreach($engine in @('v3','duckdb')){
        $label="$kind-$engine"
        $id=Get-Content (Join-Path $RunDirectory "$label-id.txt")
        $raw=& aws athena get-query-execution --query-execution-id $id --profile $r.Profile --region $r.Region --output json
        if($LASTEXITCODE){throw "Cannot collect $id"}
        $q=($raw -join [Environment]::NewLine | ConvertFrom-Json).QueryExecution
        $q | ConvertTo-Json -Depth 30 | Set-Content (Join-Path $RunDirectory "$label-execution.json")
        if($q.Status.State -ne 'SUCCEEDED'){throw "Query state is $($q.Status.State)"}
        if($q.Statistics.ResultReuseInformation.ReusedPreviousResult){throw 'Result reuse invalidates this timing'}
        $rows=(Get-Content -Raw (Join-Path $RunDirectory "$label-results.json") | ConvertFrom-Json).ResultSet.Rows
        $data=@($rows | Select-Object -Skip 1)
        $normalized=@($data | ForEach-Object {
            $cells=$_.Data
            $warehouse=$cells[0].VarCharValue
            if($null -eq $warehouse){$warehouse='<null>'}
            $count=[long]$cells[1].VarCharValue
            $units=$cells[2].VarCharValue
            $profit=$cells[3].VarCharValue
            if($null -ne $units){$units=[decimal]::Parse($units,[cultureinfo]::InvariantCulture)}
            if($null -ne $profit){$profit=[decimal]::Parse($profit,[cultureinfo]::InvariantCulture)}
            [pscustomobject]@{Warehouse=$warehouse;Rows=$count;Units=$units;Profit=$profit}
        })
        $canonical=ConvertTo-Json -InputObject $normalized -Compress
        if($null -eq $baseline){$baseline=$canonical}
        elseif($canonical -cne $baseline){throw "Results differ for $kind"}
        $count=($normalized | Measure-Object -Property Rows -Sum).Sum
        if($kind -eq 'small' -and $count -ne 250000){throw 'Unexpected small dataset row count'}
        if ($kind -eq 'large' -and $engine -eq 'v3' -and $r.LargeAthenaMode -eq 'Provisioned16' -and $q.Statistics.DpuCount -ne 16) {
            throw 'Large Athena measurement is not verified at 16 DPUs; no comparison exported.'
        }
        $peak=$q.Statistics.DpuCount
        $distributed=if($engine -eq 'v3'){'N/A'}elseif($null -eq $peak){'Pending metrics'}elseif($peak -gt 4){'Confirmed'}else{'Unconfirmed'}
        [pscustomobject]@{
            Dataset=$kind;Engine=$q.EngineVersion.EffectiveEngineVersion
            QueryId=$id;Rows=$count
            TotalMs=$q.Statistics.TotalExecutionTimeInMillis
            EngineMs=$q.Statistics.EngineExecutionTimeInMillis
            QueueMs=$q.Statistics.QueryQueueTimeInMillis
            ScannedBytes=$q.Statistics.DataScannedInBytes
            PeakDPUs=$peak;DpuMillis=$q.Statistics.DpuConsumedInMillis
            Distributed=$distributed
        }
    }
}
$summary | Export-Csv -NoTypeInformation (Join-Path $RunDirectory 'measurements.csv')
$summary | Format-Table Dataset,Engine,Rows,TotalMs,PeakDPUs,Distributed

