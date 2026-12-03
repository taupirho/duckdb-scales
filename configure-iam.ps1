# Run from the two-tests directory using an administrator profile.
$AdminProfile = 'default'
$TrustedPrincipalArn = 'REPLACE_WITH_YOUR_IAM_USER_OR_ROLE_ARN'
$account = aws sts get-caller-identity --profile $AdminProfile --query Account --output text
if ($LASTEXITCODE) { throw 'Administrator identity check failed' }
if ($TrustedPrincipalArn -like 'REPLACE*') { throw 'Set the trusted IAM principal ARN first' }
$trust = @{
    Version='2012-10-17'
    Statement=@(@{
        Effect='Allow';Action='sts:AssumeRole'
        Principal=@{AWS=$TrustedPrincipalArn}
    })
}
$trust | ConvertTo-Json -Depth 8 | Set-Content -Encoding ascii trust.json
(Get-Content -Raw runner-policy.template.json).Replace('ACCOUNT_ID',$account) |
    Set-Content -Encoding ascii runner-policy.json
aws iam create-role --role-name scales-two-runner --assume-role-policy-document file://trust.json --profile $AdminProfile
if ($LASTEXITCODE) { throw 'Role creation failed; inspect any existing role before retrying' }
aws iam put-role-policy --role-name scales-two-runner --policy-name TwoTests --policy-document file://runner-policy.json --profile $AdminProfile
if ($LASTEXITCODE) { throw 'Policy attachment failed' }
# The source profile must authenticate the identity named in the trust policy.
$SourceProfile = 'default'
aws configure set role_arn "arn:aws:iam::${account}:role/scales-two-runner" --profile scales-demo
aws configure set source_profile $SourceProfile --profile scales-demo
aws configure set region us-east-1 --profile scales-demo
aws sts get-caller-identity --profile scales-demo

