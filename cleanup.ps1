# Review resources.json and confirm all four queries have stopped.
$ErrorActionPreference = 'Stop'
$RunDirectory = 'REPLACE_WITH_RUN_DIRECTORY'
$r = Get-Content -Raw (Join-Path $RunDirectory 'resources.json') | ConvertFrom-Json
$env:AWS_PROFILE = $r.Profile
$env:AWS_REGION = $r.Region
# Only cancel reservations recorded for this experiment, never unrelated account capacity.
if ($r.CapacityReservation) {
    $capacityProfile = if ($r.CapacityProfile) { $r.CapacityProfile } else { $r.Profile }
    $deadline = [DateTime]::UtcNow.AddMinutes(5)
    $cancelRequested = $false
    do {
        $raw = aws athena get-capacity-reservation --name $r.CapacityReservation --profile $capacityProfile --region $r.Region --output json
        if ($LASTEXITCODE) { throw 'Cannot read reservation status; cleanup stopped.' }
        $cap = ($raw -join [Environment]::NewLine | ConvertFrom-Json).CapacityReservation
        if ($cap.Status -eq 'CANCELLED' -and $cap.AllocatedDpus -eq 0) { break }
        if (!$cancelRequested -and $cap.Status -notin @('CANCELLING','CANCELLED')) {
            aws athena cancel-capacity-reservation --name $r.CapacityReservation --profile $capacityProfile --region $r.Region
            if ($LASTEXITCODE) { throw 'Reservation cancellation failed; cleanup stopped.' }
            $cancelRequested = $true
        }
        if ([DateTime]::UtcNow -ge $deadline) { throw 'Reservation release is still pending. Check active queries and rerun cleanup after they stop.' }
        Write-Host "Waiting for reservation $($r.CapacityReservation) to release its DPUs..."
        Start-Sleep -Seconds 10
    } while ($true)
    Write-Host "Reservation $($r.CapacityReservation) is CANCELLED with zero allocated DPUs."
}
foreach ($table in @('sales_small','catalog_sales')) {
    aws glue delete-table --database-name $r.Database --name $table --profile $r.Profile --region $r.Region
    if ($LASTEXITCODE) { throw 'Table deletion failed' }
}
aws glue delete-database --name $r.Database --profile $r.Profile --region $r.Region
if ($LASTEXITCODE) { throw 'Database deletion failed' }
foreach ($group in $r.Workgroups) {
    aws athena delete-work-group --work-group $group --recursive-delete-option --profile $r.Profile --region $r.Region
    if ($LASTEXITCODE) { throw 'Workgroup deletion failed' }
}
aws s3api delete-object --bucket $r.Bucket --key small/sales.parquet --profile $r.Profile --region $r.Region
if ($LASTEXITCODE) { throw 'Object deletion failed' }
aws s3api delete-bucket --bucket $r.Bucket --profile $r.Profile --region $r.Region
if ($LASTEXITCODE) { throw 'Bucket deletion failed' }
# Optional: remove the dedicated IAM role after its tests are complete.
aws iam delete-role-policy --role-name scales-two-runner --policy-name TwoTests --profile default
aws iam delete-role --role-name scales-two-runner --profile default
