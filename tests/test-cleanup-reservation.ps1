# Offline checks: all AWS commands are mocked; no resources are changed.
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('scales-cleanup-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $root | Out-Null
$source=Get-Content -Raw (Join-Path (Split-Path $PSScriptRoot -Parent) 'cleanup.ps1')
$source=$source.Replace('REPLACE_WITH_RUN_DIRECTORY',$root)
$scriptPath=Join-Path $root 'cleanup.ps1'
Set-Content $scriptPath $source
function Start-Sleep {param($Seconds)}
function aws {
 $a=@($args);$global:LASTEXITCODE=0
 $global:cleanupTestCalls+=,$a
 $op=$a[1]
 if($op -eq 'get-capacity-reservation'){
  $global:cleanupTestReads++
  $status=if($global:cleanupTestReads -eq 1){$global:cleanupTestInitial}else{'CANCELLED'}
  @{CapacityReservation=@{Status=$status;AllocatedDpus=$(if($status -eq 'CANCELLED'){0}else{16})}} | ConvertTo-Json -Compress
 } elseif($op -eq 'cancel-capacity-reservation' -and $global:cleanupTestFail){$global:LASTEXITCODE=1}
 elseif($op -like 'delete-*' -and $global:cleanupTestInitial -ne 'NONE'){
  if($global:cleanupTestInitial -ne 'CANCELLED' -and $global:cleanupTestReads -lt 2){throw 'Deletion occurred before release confirmation'}
 }
}
foreach($case in @('ACTIVE','PENDING','CANCELLING','CANCELLED','NONE','FAIL')){
 $global:cleanupTestInitial=if($case -eq 'FAIL'){'ACTIVE'}else{$case}
 $global:cleanupTestFail=$case -eq 'FAIL';$global:cleanupTestReads=0;$global:cleanupTestCalls=@()
 $r=@{Profile='test-query';CapacityProfile='test-capacity';Region='us-east-1';Database='test';Bucket='test';Workgroups=@('test')}
 if($case -ne 'NONE'){$r.CapacityReservation='scales-two-test-reservation'}
 $r | ConvertTo-Json | Set-Content (Join-Path $root 'resources.json')
 $failed=$false
 try {& $scriptPath | Out-Null} catch {if($_ -notmatch 'Reservation cancellation failed'){throw};$failed=$true}
 $cancels=@($global:cleanupTestCalls | Where-Object {$_[1] -eq 'cancel-capacity-reservation'})
 $deletes=@($global:cleanupTestCalls | Where-Object {$_[1] -like 'delete-*'})
 $expected=if($case -in @('ACTIVE','PENDING','FAIL')){1}else{0}
 if($cancels.Count -ne $expected){throw "Wrong cancellation count: $case"}
 if($case -eq 'FAIL' -and (!$failed -or $deletes.Count)){throw 'Cancellation failure did not prevent deletion'}
 if($case -ne 'FAIL' -and ($failed -or !$deletes.Count)){throw 'Successful cleanup did not finish'}
 foreach($call in $cancels){if('test-capacity' -notin $call -or 'scales-two-test-reservation' -notin $call){throw 'Wrong profile or reservation'}}
 Write-Output "PASS: cleanup from $case"
}
