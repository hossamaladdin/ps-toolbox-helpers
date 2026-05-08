<#
.SYNOPSIS
  Creates a desktop .lnk that launches a PowerShell script with -WindowStyle
  Hidden and uses an arbitrary executable's icon. Useful for making PS scripts
  feel like first-class apps.

.PARAMETER ScriptPath
  Absolute path to the .ps1 to run.

.PARAMETER ShortcutName
  Display name (no .lnk extension). Becomes "<ShortcutName>.lnk" on the desktop.

.PARAMETER IconExe
  Path to an .exe whose icon you want to use. Examples:
    "$env:SystemRoot\System32\mstsc.exe"
    "C:\Program Files\Microsoft SQL Server Management Studio 22\Release\Common7\IDE\SSMS.exe"

.PARAMETER DesktopPath
  Optional override for the destination folder. Defaults to the current user's
  Desktop.
#>
param(
  [Parameter(Mandatory=$true)] [string]$ScriptPath,
  [Parameter(Mandatory=$true)] [string]$ShortcutName,
  [Parameter(Mandatory=$true)] [string]$IconExe,
  [string]$DesktopPath = [Environment]::GetFolderPath('Desktop')
)

if (-not (Test-Path -LiteralPath $ScriptPath)) { throw "ScriptPath not found: $ScriptPath" }
if (-not (Test-Path -LiteralPath $IconExe))    { Write-Warning "IconExe not found: $IconExe (shortcut will use default icon)" }
if (-not (Test-Path -LiteralPath $DesktopPath)){ throw "DesktopPath not found: $DesktopPath" }

$lnkPath = Join-Path $DesktopPath ($ShortcutName + ".lnk")

$wsh = New-Object -ComObject WScript.Shell
$sc  = $wsh.CreateShortcut($lnkPath)
$sc.TargetPath       = "powershell.exe"
$sc.Arguments        = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ScriptPath + '"'
$sc.WorkingDirectory = (Split-Path -Parent $ScriptPath)
$sc.IconLocation     = $IconExe + ",0"
$sc.WindowStyle      = 7  # 7 = minimized; combined with -WindowStyle Hidden = no flash
$sc.Description      = "Launcher for $ShortcutName"
$sc.Save()

Write-Output "Created: $lnkPath"
