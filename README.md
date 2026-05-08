# ps-toolbox-helpers

A small collection of PowerShell scripts for Windows VMs / DBA / sysadmin workstations.
These exist because I got tired of doing the same things by hand on every "toolbox" VM I built.

Everything here is idempotent, parameterized, and safe to re-run.

## What's in here

| Script | What it does |
| --- | --- |
| [`Connect-VM.ps1`](#connect-vmps1) | Picker UI: choose a category → choose a VM → cached creds + RDP launch. |
| [`Install-RdpNoTimeout.ps1`](#install-rdpnotimeoutps1) | Stops Windows from logging out disconnected RDP sessions, **and re-applies the setting after every domain GPO refresh** so a corp policy can't undo it. |
| [`Install-RdpLockdown.ps1`](#install-rdplockdownps1) | Restricts who can log on to a VM (RDP + local) to a single named user, **also GPO-resilient**. |
| [`New-LauncherShortcut.ps1`](#new-launchershortcutps1) | Wraps any `.ps1` in a desktop shortcut that runs hidden (no PowerShell window flash) and uses any executable's icon. |

Tested on Windows 11 / Windows Server 2022. PowerShell 5.1+. Most scripts need to run elevated (the installers) or as the logged-in user (the picker).

---

## `Connect-VM.ps1`

A WinForms picker for RDP'ing into a list of servers. Inventory is baked in — categorize by app, env, role, whatever you like — and the script:

1. Shows a list-box picker for the category.
2. Shows a list-box picker for the VM in that category, with a **Back** button to return to step 1.
3. Stores creds in Windows Credential Manager (`cmdkey /generic:TERMSRV/<host>`) so the actual `mstsc.exe` window connects without a prompt.
4. Uses the hardcoded FQDN per VM as the connection target, so the mstsc title is readable.

Picker UX:
- **Double-click** a row to select.
- **Enter** to select the highlighted row.
- **Escape** to cancel/exit.
- **Backspace** (or the Back button) on the second screen to return to the category picker.

Customize the `$vms` array, the `$userFor` map, and `$pass` at the top of the file. Nothing else to configure.

```powershell
# Run it directly
powershell -NoProfile -ExecutionPolicy Bypass -File .\Connect-VM.ps1

# Or, prettier: wrap in a shortcut with mstsc's icon
.\New-LauncherShortcut.ps1 -ScriptPath .\Connect-VM.ps1 -ShortcutName "Connect VM" -IconExe "$env:SystemRoot\System32\mstsc.exe"
```

> ⚠️ The script holds passwords in plaintext (one entry per domain). That's a deliberate trade-off for personal admin tooling on a workstation only you log on to. If that's not your threat model, swap to DPAPI-encrypted blobs or a real secret store.

---

## `Install-RdpNoTimeout.ps1`

Sets four registry values (`MaxDisconnectionTime`, `MaxIdleTime`, `MaxConnectionTime`, `fResetBroken`) to `0` in *both*:

- `HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp`
- `HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services`

Then registers a Scheduled Task `RDP-NoTimeout-Override` that re-applies the same values on:

- **Boot** — for fresh-state safety after restarts.
- **Group Policy refresh** — listening for event `8004` from `Microsoft-Windows-GroupPolicy/Operational`. This fires within a second or two of every `gpupdate` or auto GP refresh, so even if a domain GPO pushes a timeout it gets reverted before it can take effect.

```powershell
.\Install-RdpNoTimeout.ps1
```

To remove:
```powershell
Unregister-ScheduledTask -TaskName "RDP-NoTimeout-Override" -Confirm:$false
Remove-Item "C:\ProgramData\rdp-no-timeout.ps1" -Force
```

---

## `Install-RdpLockdown.ps1`

Locks down logon (both interactive and Remote Desktop) to a single named user, plus the local `Administrators` group.

What it actually does:

- Empties the local `Remote Desktop Users` group, then adds only the user you specified.
- Uses `secedit` to set:
  - `SeRemoteInteractiveLogonRight` = `Administrators` + your user
  - `SeInteractiveLogonRight` = `Administrators` + your user
- Registers Scheduled Task `RDP-Lockdown-Override` that re-applies all the above on Boot + Group Policy refresh (event 8004) — so a domain GPO that pushes "Domain Users" into RDP Users gets reverted within seconds.

```powershell
.\Install-RdpLockdown.ps1 `
  -AllowedUserUpn      "alice@example.com" `
  -AllowedUserDownLevel "EXAMPLE\alice"
```

> ⚠️ Don't lock yourself out. Make sure you have a working local Administrator account or out-of-band access (Azure Bastion, vSphere console, iDRAC, etc.) before running this.

To remove:
```powershell
Unregister-ScheduledTask -TaskName "RDP-Lockdown-Override" -Confirm:$false
Remove-Item "C:\ProgramData\rdp-lockdown.ps1" -Force
# Re-add normal users to Remote Desktop Users group manually.
```

---

## `New-LauncherShortcut.ps1`

Creates a desktop `.lnk` that runs a PowerShell script with `-WindowStyle Hidden` and uses an arbitrary icon source (e.g. `mstsc.exe` or `Ssms.exe`). Useful for making PS scripts feel like first-class apps.

```powershell
.\New-LauncherShortcut.ps1 `
  -ScriptPath   "C:\Users\me\Documents\Scripts\my-thing.ps1" `
  -ShortcutName "My Thing" `
  -IconExe      "C:\Program Files\Microsoft SQL Server Management Studio 22\Release\Common7\IDE\SSMS.exe"
```

---

## Pattern: GPO-resilient overrides

The two installers (`RdpNoTimeout`, `RdpLockdown`) share a small reusable trick worth calling out:

> **A Scheduled Task that fires on `Microsoft-Windows-GroupPolicy/Operational` event ID 8004 — the "GP processing finished" event — runs immediately after every domain GPO refresh, and re-applies whatever local config you want to win.**

This works for almost any HKLM/security-policy setting. Useful when:
- You don't own the GPO and can't fix it at the source.
- You're temporarily covering a workload and need a setting overridden on one specific machine.
- You want belt-and-suspenders on top of GPO inheritance.

Reusable trigger snippet:

```powershell
$cim = New-CimInstance -CimClass (Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler) -ClientOnly
$cim.Subscription = '<QueryList><Query Id="0"><Select Path="Microsoft-Windows-GroupPolicy/Operational">*[System[(EventID=8004)]]</Select></Query></QueryList>'
$cim.Enabled = $true
```

---

## License

MIT — see [LICENSE](LICENSE).
