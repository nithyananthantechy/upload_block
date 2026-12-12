# 01 — Deploy to the domain with Group Policy

Target: every company PC runs the endpoint lockdown with no manual work, and a standard user
cannot undo it.

## Prerequisites

- Windows 10/11 Pro/Enterprise or Server 2016+ clients.
- A domain admin (or delegated GPO + SYSVOL write) account.
- PowerShell 5.1 on the clients (default).
- Pilot group with 2–3 users.

## Step 1 — Put the kit on SYSVOL

Copy the whole `no-upload-lockdown` folder to:

```
\\<domain>\SYSVOL\<domain>\scripts\NoUploadLockdown\
```

Example: `\\contoso.local\SYSVOL\contoso.local\scripts\NoUploadLockdown\`

Keep the folder together: the deploy script is standalone, but the extension folder and docs are
useful for later changes. SYSVOL replicates to every DC.

## Step 2 — Create the GPO

1. **Group Policy Management** → right-click the target OU → **Create a GPO in this domain, and Link it here…**
2. Name it `NoUpload-Lockdown`.
3. Right-click the GPO → **Edit**.
4. Navigate to:
   `Computer Configuration → Policies → Windows Settings → Scripts (Startup/Shutdown) → Startup`
5. **Add…**:
   - Script Name: `\\contoso.local\SYSVOL\contoso.local\scripts\NoUploadLockdown\Deploy-NoUpload.ps1`
   - Script Parameters: leave empty (or see Step 3)
6. On the same dialog set **PowerShell Scripts** if your template offers it, otherwise use the
   classic Scripts tab and enter `powershell.exe` as the script with these parameters:

```
-ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File "\\contoso.local\SYSVOL\contoso.local\scripts\NoUploadLockdown\Deploy-NoUpload.ps1"
```

> Use the **System32** PowerShell. A 32-bit PowerShell would write the policies into
> `WOW6432Node`, where Edge and Chrome never see them. The script refuses to run in 32-bit.

Startup scripts run as `SYSTEM`, so no execution-policy or credential prompt appears.

## Step 3 — Parameters you may need

Add to the parameter line:

| Purpose | Parameter |
|---|---|
| Keep your own webmail / intranet readable | `-AllowedHosts 'mail.contoso.com','portal.contoso.com'` |
| Block extra sites | `-ExtraBlockedHosts 'files.example.com'` |
| Also block web chat / AI upload tools | `-BlockChatTools` |
| Force-install the drag-and-drop blocker | `-ExtensionId <id> -ExtensionUpdateUrl https://intranet.contoso.local/ext/update.xml` |

Example:

```
-ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File "\\contoso.local\SYSVOL\contoso.local\scripts\NoUploadLockdown\Deploy-NoUpload.ps1" -AllowedHosts "mail.contoso.com"
```

## Step 4 — Pilot

1. In **Group Policy Management**, open the GPO → **Scope** → **Security Filtering**.
2. Remove `Authenticated Users`, add the pilot security group.
3. On a pilot PC: `gpupdate /force`, then reboot (needed for the USB driver change).
4. As a standard user, run:

```powershell
\\contoso.local\SYSVOL\contoso.local\scripts\NoUploadLockdown\Verify-NoUpload.ps1
```

5. Complete `05-Testing-Checklist.md`.

Deployment logs and journal:

```
C:\ProgramData\NoUploadLockdown\deploy-<timestamp>.log
C:\ProgramData\NoUploadLockdown\journal.json
```

## Step 5 — Widen the scope

Change security filtering to the real user/computer groups, or link the GPO one OU level up.
New machines get it at their next boot. Existing machines get it after a reboot (or
`gpupdate /force` + reboot).

## Step 6 — Making it un-undoable (critical)

Policies live in `HKLM`. Anyone in the local **Administrators** group can delete them.

1. **Remove local admin rights** from employees. Either:
   - GPO: `Computer Configuration → Preferences → Control Panel Settings → Local Users and Groups`
     → update `Administrators (built-in)` → remove domain users / the support group, or
   - Restricted Groups, or LAPS for the local Administrator account.
2. Keep a separate break-glass admin account with a documented process.
3. Verify on a pilot PC (`net localgroup administrators`) that the user is **not** listed.

Optional hardening, in priority order:

- **Uninstall** Dropbox, Google Drive, Box, MEGA, pCloud, iCloud, WeTransfer and any other
  file-sync client. If the program is not installed it cannot be used.
- **AppLocker / WDAC**: default-deny for standard users, allow `Program Files` and `Windows`,
  deny execution from `Downloads`, `Temp` and `AppData`. Test against Teams/Zoom first — some
  per-user installs live in `AppData` and will break.
- **Remove browsers you do not support** (Firefox, Brave, Opera) from the image; keeping one
  supported Chromium browser is easier to police.
- **Disable Bluetooth** on desktops that have it (file transfer path).
- Block installation of store apps / portable browsers via AppLocker packaged-app rules.

## Step 7 — Change the blocklist later

Re-run the script with the new list (from the GPO or manually). The script owns the
`URLBlocklist` index range `1000–1999` and the `DisallowRun` range `1–99`, clears them, and
journals whatever it removes. Original pre-deployment values are still restored by `-Rollback`.

## Troubleshooting

| Symptom | Check |
|---|---|
| Policies missing after reboot | `gpresult /h %TEMP%\gpo.html` — is the GPO applied to the **computer**? |
| Edge/Chrome still shows a file picker | Open `edge://policy` / `chrome://policy`, look for `AllowFileSelectionDialogs` = 0; confirm 64-bit PowerShell was used |
| Startup script fails | Read `C:\ProgramData\NoUploadLockdown\deploy-*.log`; run the script manually as admin to see the error |
| USB stick still works | Reboot after deployment; check `USBSTOR\Start` = 4 and `RemovableStorageDevices\Deny_All` = 1 |
| Users complain about downloads/"Save as" | Expected — file dialogs are disabled for every file operation, downloads go to the default folder |
| Need to undo | Unlink/disable the GPO, then `Deploy-NoUpload.ps1 -Rollback`, reboot |
