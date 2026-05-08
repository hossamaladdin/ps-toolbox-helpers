<#
.SYNOPSIS
  Restricts logon (interactive + Remote Desktop) to a single named user plus
  the local Administrators group. Re-applies after every domain GPO refresh.

.PARAMETER AllowedUserUpn
  UPN form of the user to allow, e.g. "alice@example.com". Used in logs.

.PARAMETER AllowedUserDownLevel
  Down-level form, e.g. "EXAMPLE\alice". Required by Add-LocalGroupMember and
  by secedit's User Rights Assignments.

.DESCRIPTION
  - Empties the local "Remote Desktop Users" group, then adds only the user.
  - Uses secedit to set:
      SeRemoteInteractiveLogonRight = Administrators + your user
      SeInteractiveLogonRight       = Administrators + your user
  - Registers Scheduled Task "RDP-Lockdown-Override" that re-applies the above
    on boot and on Microsoft-Windows-GroupPolicy/Operational event 8004.

  This means even if a domain GPO pushes "Domain Users" or "Authenticated
  Users" into RDP Users, it gets reverted within seconds of GP refresh.

.NOTES
  Run elevated.

  DON'T LOCK YOURSELF OUT. Make sure you have a working local Administrator
  account and out-of-band access (Bastion / vSphere console / iDRAC / etc.)
  before running this. The local Administrators group is intentionally still
  allowed, so a known-good local admin password is your safety valve.

  To remove:
    Unregister-ScheduledTask -TaskName "RDP-Lockdown-Override" -Confirm:$false
    Remove-Item "C:\ProgramData\rdp-lockdown.ps1" -Force
    # then re-add normal users to "Remote Desktop Users" as needed
#>
param(
  [Parameter(Mandatory=$true)] [string]$AllowedUserUpn,
  [Parameter(Mandatory=$true)] [string]$AllowedUserDownLevel
)

$ErrorActionPreference = "Stop"

$workerPath = "C:\ProgramData\rdp-lockdown.ps1"
$taskName   = "RDP-Lockdown-Override"

# ----- Worker (parameterized at install time) -----
$worker = @"
`$ErrorActionPreference = "SilentlyContinue"
`$allowedUpn       = '$AllowedUserUpn'
`$allowedDownLevel = '$AllowedUserDownLevel'
Add-Content -Path 'C:\ProgramData\rdp-lockdown.log' -Value ((Get-Date).ToString('u') + ' starting')

# 1. Empty 'Remote Desktop Users' local group, then add only the allowed user
try {
  `$rduMembers = (Get-LocalGroupMember -Group 'Remote Desktop Users' -ErrorAction SilentlyContinue)
  foreach (`$m in `$rduMembers) {
    Remove-LocalGroupMember -Group 'Remote Desktop Users' -Member `$m -ErrorAction SilentlyContinue
  }
  Add-LocalGroupMember -Group 'Remote Desktop Users' -Member `$allowedDownLevel -ErrorAction SilentlyContinue
} catch {}

# 2. User Rights Assignment via secedit:
#    SeRemoteInteractiveLogonRight = local Administrators + allowed user
#    SeInteractiveLogonRight       = local Administrators + allowed user
`$tmp = Join-Path `$env:TEMP ('lockdown-' + [guid]::NewGuid().ToString('N') + '.inf')
`$db  = Join-Path `$env:TEMP ('lockdown-' + [guid]::NewGuid().ToString('N') + '.sdb')
`$inf = @'
[Unicode]
Unicode=yes
[Version]
signature="`$CHICAGO`$"
Revision=1
[Privilege Rights]
SeRemoteInteractiveLogonRight = *S-1-5-32-544,_ALLOWED_
SeInteractiveLogonRight = *S-1-5-32-544,_ALLOWED_
'@
`$inf = `$inf.Replace('_ALLOWED_', `$allowedDownLevel)
[System.IO.File]::WriteAllText(`$tmp, `$inf, [System.Text.Encoding]::Unicode)
& secedit /configure /db `$db /cfg `$tmp /areas USER_RIGHTS /quiet | Out-Null
Remove-Item `$tmp,`$db -Force -ErrorAction SilentlyContinue

Add-Content -Path 'C:\ProgramData\rdp-lockdown.log' -Value ((Get-Date).ToString('u') + ' applied for ' + `$allowedDownLevel)
"@
Set-Content -Path $workerPath -Value $worker -Force -Encoding ASCII
Write-Host "Wrote: $workerPath"

# ----- Scheduled Task: AtStartup + GP event 8004 -----
$action = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument ("-NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"" + $workerPath + "`"")

$trigStart = New-ScheduledTaskTrigger -AtStartup

$cim = New-CimInstance -CimClass (Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler) -ClientOnly
$cim.Subscription = '<QueryList><Query Id="0"><Select Path="Microsoft-Windows-GroupPolicy/Operational">*[System[(EventID=8004)]]</Select></Query></QueryList>'
$cim.Enabled = $true

$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
              -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew

Register-ScheduledTask -TaskName $taskName `
  -Action    $action `
  -Trigger   @($trigStart, $cim) `
  -Principal $principal `
  -Settings  $settings `
  -Description "Re-applies RDP/local-logon lockdown to allowed user only after every GP refresh." `
  -Force | Out-Null

Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 3

Write-Host "`n=== Task ==="
Get-ScheduledTask -TaskName $taskName | Select-Object TaskName, State

Write-Host "`n=== Remote Desktop Users group members now ==="
Get-LocalGroupMember -Group 'Remote Desktop Users' -ErrorAction SilentlyContinue
