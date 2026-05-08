<#
.SYNOPSIS
  Stops Windows from logging out disconnected RDP sessions, and re-applies
  the setting after every domain GPO refresh.

.DESCRIPTION
  Sets MaxDisconnectionTime, MaxIdleTime, MaxConnectionTime, fResetBroken to 0
  in both the WinStations key and the Terminal Services Policies key. Then
  registers a Scheduled Task that re-applies those values:

    - At boot
    - On Microsoft-Windows-GroupPolicy/Operational event 8004 (end of GP processing)

  This means even if a domain GPO pushes a session timeout, it gets reverted
  within seconds of the GP refresh.

.NOTES
  Run elevated. Removable with:
    Unregister-ScheduledTask -TaskName "RDP-NoTimeout-Override" -Confirm:$false
    Remove-Item "C:\ProgramData\rdp-no-timeout.ps1" -Force
#>

$ErrorActionPreference = "Stop"

$workerPath = "C:\ProgramData\rdp-no-timeout.ps1"
$taskName   = "RDP-NoTimeout-Override"

# ----- Worker (idempotent, re-runnable) -----
$worker = @'
$ErrorActionPreference = "SilentlyContinue"

$ws = "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp"
Set-ItemProperty -Path $ws -Name "MaxDisconnectionTime" -Value 0 -Type DWord -Force
Set-ItemProperty -Path $ws -Name "MaxIdleTime"          -Value 0 -Type DWord -Force
Set-ItemProperty -Path $ws -Name "MaxConnectionTime"    -Value 0 -Type DWord -Force
Set-ItemProperty -Path $ws -Name "fResetBroken"         -Value 0 -Type DWord -Force

$pol = "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services"
if (-not (Test-Path $pol)) { New-Item -Path $pol -Force | Out-Null }
Set-ItemProperty -Path $pol -Name "MaxDisconnectionTime" -Value 0 -Type DWord -Force
Set-ItemProperty -Path $pol -Name "MaxIdleTime"          -Value 0 -Type DWord -Force
Set-ItemProperty -Path $pol -Name "MaxConnectionTime"    -Value 0 -Type DWord -Force
Set-ItemProperty -Path $pol -Name "fResetBroken"         -Value 0 -Type DWord -Force

Add-Content -Path "C:\ProgramData\rdp-no-timeout.log" -Value ((Get-Date).ToString("u") + " applied")
'@

Set-Content -Path $workerPath -Value $worker -Force -Encoding ASCII
Write-Host "Wrote: $workerPath"

# ----- Scheduled Task: AtStartup + GP event 8004 -----
$action = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument ("-NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"" + $workerPath + "`"")

$trigStart = New-ScheduledTaskTrigger -AtStartup

# Custom event-based trigger — there's no native PowerShell cmdlet for this,
# so we build it via the WMI/CIM class directly.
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
  -Description "Re-applies MaxDisconnectionTime/MaxIdleTime/MaxConnectionTime/fResetBroken = 0 after every domain GPO refresh." `
  -Force | Out-Null

Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 2

Write-Host "`n=== Task ==="
Get-ScheduledTask -TaskName $taskName | Select-Object TaskName, State

Write-Host "`n=== Last run ==="
Get-ScheduledTaskInfo -TaskName $taskName | Select-Object LastRunTime, LastTaskResult

Write-Host "`nDone. Triggers: at boot and on Microsoft-Windows-GroupPolicy/Operational event 8004."
