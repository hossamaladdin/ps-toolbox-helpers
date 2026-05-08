<#
.SYNOPSIS
  Picker UI for RDP'ing into a list of VMs. Stores creds in Windows Credential
  Manager so mstsc connects without prompting. Falls back from FQDN to IP if
  DNS doesn't resolve.

.DESCRIPTION
  Customize the $vms array and $userFor map below for your environment, then
  either run this directly or wrap it in a desktop shortcut via
  New-LauncherShortcut.ps1.

.NOTES
  Holds passwords in plaintext — fine for personal admin tooling on a single
  workstation, NOT fine for shared or production systems. Swap to DPAPI /
  Credential Manager / a real secret store if your threat model demands it.
#>

$ErrorActionPreference = "Continue"

# ----- EDIT THESE -----------------------------------------------------------
$pass = "REPLACE_ME"

# Map each domain to the UPN you want to authenticate with there.
$userFor = @{
  "example.com"     = "alice@example.com"
  "legacy.local"    = "alice@legacy.local"
}

# Inventory. Categorize however you like (Cat is whatever you want it to be).
# Domain key must exist in $userFor above.
$vms = @(
  [pscustomobject]@{Cat="App";     Name="appsrv-01";  IP="10.0.1.10"; Domain="example.com"}
  [pscustomobject]@{Cat="App";     Name="appsrv-02";  IP="10.0.1.11"; Domain="example.com"}
  [pscustomobject]@{Cat="DB";      Name="dbsrv-01";   IP="10.0.2.10"; Domain="example.com"}
  [pscustomobject]@{Cat="Legacy";  Name="oldbox";     IP="10.0.9.10"; Domain="legacy.local"}
)
# ---------------------------------------------------------------------------

$cat  = $vms | Select-Object -ExpandProperty Cat -Unique | Sort-Object |
        Out-GridView -Title "Connect-VM — pick a category" -OutputMode Single
if (-not $cat) { return }

$pick = $vms | Where-Object { $_.Cat -eq $cat } | Sort-Object Name |
        Out-GridView -Title ("Connect-VM — pick a VM in " + $cat) -OutputMode Single
if (-not $pick) { return }

# Prefer FQDN for a nicer mstsc title; fall back to IP if DNS is unhappy.
$fqdn   = "$($pick.Name).$($pick.Domain)"
$target = $fqdn
try {
  $r = Resolve-DnsName -Name $fqdn -Type A -ErrorAction Stop |
       Where-Object { $_.Type -eq 'A' } | Select-Object -First 1
  if (-not $r) { $target = $pick.IP }
} catch { $target = $pick.IP }

$user = $userFor[$pick.Domain]
if (-not $user) { Write-Error "No user mapping for domain $($pick.Domain)"; return }

cmdkey /generic:("TERMSRV/" + $target) /user:$user /pass:$pass | Out-Null
Start-Process -FilePath "mstsc.exe" -ArgumentList ("/v:" + $target)
