# Review resources.json and confirm all four queries have stopped.
$RunDirectory = 'REPLACE_WITH_RUN_DIRECTORY'
$r = Get-Content -Raw (Join-Path $RunDirectory 'resources.json') | ConvertFrom-Json
$env:AWS_PROFILE = $r.Profile
$env:AWS_REGION = $r.Region
foreach ($table in @('sales_small','catalog_sales')) {
    aws glue delete-table --database-name $r.Database --name $table
    if ($LASTEXITCODE) { throw 'Table deletion failed' }
}
aws glue delete-database --name $r.Database
if ($LASTEXITCODE) { throw 'Database deletion failed' }
foreach ($group in $r.Workgroups) {
    aws athena delete-work-group --work-group $group --recursive-delete-option
    if ($LASTEXITCODE) { throw 'Workgroup deletion failed' }
}
aws s3api delete-object --bucket $r.Bucket --key small/sales.parquet
if ($LASTEXITCODE) { throw 'Object deletion failed' }
aws s3api delete-bucket --bucket $r.Bucket
if ($LASTEXITCODE) { throw 'Bucket deletion failed' }
# Optional: remove the dedicated IAM role after its tests are complete.
aws iam delete-role-policy --role-name scales-two-runner --policy-name TwoTests --profile default
aws iam delete-role --role-name scales-two-runner --profile default

