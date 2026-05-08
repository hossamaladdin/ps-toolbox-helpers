<#
.SYNOPSIS
  WinForms picker for RDP'ing into a list of VMs. Stores creds in Windows
  Credential Manager so mstsc connects without prompting.

.DESCRIPTION
  Two-step picker: choose a category, then a VM. Supports double-click,
  Enter, Escape (cancel), Backspace (back), and a Back button on the second
  screen.

  Customize the $vms array, the $userFor map, and the $pass placeholder
  before use. Then either run this directly or wrap it in a desktop shortcut
  via New-LauncherShortcut.ps1.

.NOTES
  Holds passwords in plaintext — fine for personal admin tooling on a single
  workstation, NOT fine for shared or production systems. Swap to DPAPI /
  Credential Manager / a real secret store if your threat model demands it.
#>

$ErrorActionPreference = "Continue"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ----- EDIT THESE -----------------------------------------------------------
$pass = "REPLACE_ME"

# Map each domain to the UPN you want to authenticate with there.
$userFor = @{
  "example.com"     = "alice@example.com"
  "legacy.local"    = "alice@legacy.local"
}

# Inventory. FQDN is hardcoded per VM — if a computer's actual AD name differs
# from a friendly Azure name, just put the real FQDN here. Domain key must
# exist in $userFor above.
$vms = @(
  [pscustomobject]@{Cat="App";    FQDN="appsrv-01.example.com";     IP="10.0.1.10"; Domain="example.com"}
  [pscustomobject]@{Cat="App";    FQDN="appsrv-02.example.com";     IP="10.0.1.11"; Domain="example.com"}
  [pscustomobject]@{Cat="DB";     FQDN="dbsrv-01.example.com";      IP="10.0.2.10"; Domain="example.com"}
  [pscustomobject]@{Cat="Legacy"; FQDN="oldbox.legacy.local";       IP="10.0.9.10"; Domain="legacy.local"}
)
# ---------------------------------------------------------------------------

function Show-Picker {
  param(
    [string]   $Title,
    [object[]] $Items,
    [string]   $DisplayProp,
    [switch]   $ShowBack
  )

  $form = New-Object Windows.Forms.Form
  $form.Text = $Title
  $form.Size = New-Object Drawing.Size(560, 520)
  $form.StartPosition = 'CenterScreen'
  $form.KeyPreview = $true

  $list = New-Object Windows.Forms.ListBox
  $list.Top = 10; $list.Left = 10; $list.Width = 525; $list.Height = 420
  $list.Anchor = 'Top,Left,Right,Bottom'
  $list.Font = New-Object Drawing.Font("Segoe UI", 10)
  $list.IntegralHeight = $false
  foreach ($i in $Items) {
    if ($DisplayProp) { [void]$list.Items.Add($i.$DisplayProp) }
    else              { [void]$list.Items.Add($i) }
  }
  if ($list.Items.Count -gt 0) { $list.SelectedIndex = 0 }

  $okBtn = New-Object Windows.Forms.Button
  $okBtn.Text = 'OK'; $okBtn.Width = 100; $okBtn.Height = 32
  $okBtn.Top = 440; $okBtn.Left = 435
  $okBtn.Anchor = 'Bottom,Right'
  $okBtn.DialogResult = 'OK'

  $controls = @($list, $okBtn)

  if ($ShowBack) {
    $backBtn = New-Object Windows.Forms.Button
    $backBtn.Text = 'Back'; $backBtn.Width = 100; $backBtn.Height = 32
    $backBtn.Top = 440; $backBtn.Left = 10
    $backBtn.Anchor = 'Bottom,Left'
    $backBtn.DialogResult = 'Retry'
    $controls += $backBtn
  }

  $form.AcceptButton = $okBtn
  $form.Controls.AddRange($controls)

  # Double-click selects
  $list.Add_DoubleClick({
    if ($list.SelectedIndex -ge 0) { $form.DialogResult = 'OK'; $form.Close() }
  })

  # Enter selects, Escape cancels, Backspace = Back (when shown)
  $list.Add_KeyDown({
    if ($_.KeyCode -eq 'Return') {
      $_.Handled = $true
      if ($list.SelectedIndex -ge 0) { $form.DialogResult = 'OK'; $form.Close() }
    }
    elseif ($_.KeyCode -eq 'Escape') { $form.DialogResult = 'Cancel'; $form.Close() }
    elseif ($_.KeyCode -eq 'Back' -and $ShowBack) { $form.DialogResult = 'Retry'; $form.Close() }
  })

  $r = $form.ShowDialog()
  if ($r -eq 'OK')    { return $list.SelectedIndex }
  if ($r -eq 'Retry') { return -2 }   # back signal
  return -1                           # cancel
}

$cats = @($vms | Select-Object -ExpandProperty Cat -Unique | Sort-Object)

while ($true) {
  $catIdx = Show-Picker -Title "Connect-VM — pick a category" -Items $cats
  if ($catIdx -lt 0) { return }
  $cat = $cats[$catIdx]

  $sub = @($vms | Where-Object { $_.Cat -eq $cat } | Sort-Object FQDN)
  $vmIdx = Show-Picker -Title ("Connect-VM — pick a VM in " + $cat) -Items $sub -DisplayProp "FQDN" -ShowBack
  if ($vmIdx -eq -2) { continue }   # Back → re-show category picker
  if ($vmIdx -lt 0)  { return }      # Cancel → exit

  $pick = $sub[$vmIdx]
  $target = $pick.FQDN
  $user   = $userFor[$pick.Domain]
  if (-not $user) { Write-Error "No user mapping for domain $($pick.Domain)"; return }

  cmdkey /generic:("TERMSRV/" + $target) /user:$user /pass:$pass | Out-Null
  Start-Process -FilePath "mstsc.exe" -ArgumentList ("/v:" + $target)
  return
}
