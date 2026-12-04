# Review resources.json and confirm all four queries have stopped.
$RunDirectory = 'REPLACE_WITH_RUN_DIRECTORY'
$r = Get-Content -Raw (Join-Path $RunDirectory 'resources.json') | ConvertFrom-Json
$env:AWS_PROFILE = $r.Profile
$env:AWS_REGION = $r.Region
if ($r.CapacityReservation) {
    $raw = aws athena get-capacity-reservation --name $r.CapacityReservation --profile $r.CapacityProfile --region $r.Region --output json
    if ($LASTEXITCODE) { throw 'Cannot verify reservation; review it before cleanup.' }
    $cap = ($raw | ConvertFrom-Json).CapacityReservation
    if ($cap.Status -ne 'CANCELLED' -or $cap.AllocatedDpus -ne 0) { throw 'Cancel the reservation and confirm zero allocated DPUs before cleanup (README section 6).' }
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

