# NitechSpark Upload Block

Goal: an employee sitting at a company machine **cannot upload a file anywhere** - browser,
cloud drive, chat, USB, or a downloaded tool - with **company email through Outlook** as the
only remaining outbound file channel.

One policy model, three implementations:

| Platform | Script | Coverage |
|---|---|---|
| Windows 7 / 8.1 / 10 / 11 / Server | `Deploy-NoUpload.ps1` + `Verify-NoUpload.ps1` | Registry policy for Edge, Chrome, Firefox; removable storage; OneDrive sync; clipboard |
| Linux | `linux/block-uploads.sh` | `/etc` browser policy for Chrome, Chromium, Edge, Brave, Firefox; `usb-storage` refused |
| macOS | `macos/block-uploads.sh` + `UploadBlock.mobileconfig` | Managed preferences for Chrome, Edge, Brave, Vivaldi, Firefox; external media profile; AirDrop |

All three are journaled and reversible. Details per OS: `docs/06-Linux-Deployment.md`,
`docs/07-macOS-Deployment.md`, and the full coverage table in `docs/08-Platform-Matrix.md`.

---

## Read this first

There is **no single switch** on any OS that means "no uploads anywhere". The OS can remove the
upload *buttons* and the *drives*, but an application can still open a network connection and
send bytes. So the kit is built in layers, and only one of them gives a hard guarantee:

| Layer | What it stops | Where |
|---|---|---|
| Browser policy | File-picker dialogs, cloud & webmail sites | all three scripts |
| Managed extension (optional) | Drag-and-drop and file-paste uploads in Chromium browsers | `extension/` |
| App policy | OneDrive sync, Dropbox/Drive/Box/MEGA/iCloud/WeTransfer launch | Windows script |
| Device policy | USB sticks, external disks, burnable media, cross-device clipboard | all three scripts |
| **Network egress allowlist** | **Everything else - email clients, scripts, any app, any site** | **`docs/02-Network-Layer.md` (required for the "never" guarantee)** |
| Mail-flow rule (optional) | Attachments to external recipients | `docs/03-Exchange-MailRule.md` |

If you deploy only the endpoint scripts, a determined employee can still upload through a
third-party app or a personal webmail account. Deploy the network layer too, and remove local
admin/root rights. That combination is what makes "it never happens" realistic.

---

## Repository layout

```
Deploy-NoUpload.ps1        Windows: apply (or -Rollback) the endpoint lockdown
Verify-NoUpload.ps1        Windows: read-only PASS/FAIL report
Install-BrowserWin7.ps1    Windows 7: install/check the last supported Chrome or Firefox 115 ESR
linux/block-uploads.sh     Linux: apply, --status, --rollback, --dry-run
macos/block-uploads.sh     macOS: apply, --status, --rollback, --dry-run
macos/UploadBlock.mobileconfig   External-media restriction profile
shared/blocked-hosts.txt   Canonical blocklist (68 hosts); scripts embed a copy
extension/                 Optional Chromium drag-and-drop blocker + ID helper
docs/                      GPO, network layer, Exchange rule, extension, checklist,
                           Linux, macOS, platform matrix
site/                      Local website: index.html, build-site.ps1, Serve-Website.ps1
```

`site/build-site.ps1` copies the kit into `site/downloads/`, rebuilds `NoUploadLockdown.zip`,
and fails if a platform script's embedded blocklist drifts from `shared/blocked-hosts.txt`.

---

## Quick start

### Windows

Requires 64-bit PowerShell 3.0+ (5.1 recommended on Windows 7 and 8.1).

```powershell
Set-Location C:\Temp\NoUploadLockdown
.\Deploy-NoUpload.ps1 -WhatIf          # preview, no changes, no admin needed
.\Deploy-NoUpload.ps1                  # elevated
# reboot, log in as a standard user
.\Verify-NoUpload.ps1
```

### Linux

```bash
./linux/block-uploads.sh --dry-run     # preview, no root needed
sudo ./linux/block-uploads.sh
sudo reboot
./linux/block-uploads.sh --status
```

### macOS

```bash
./macos/block-uploads.sh --dry-run
sudo ./macos/block-uploads.sh          # approve the profile if macOS asks
./macos/block-uploads.sh --status
```

Keep `UploadBlock.mobileconfig` next to the macOS script: it is the piece that denies external
storage. On macOS 11+ the manual install needs a one-time approval in System Settings.

> If the company webmail or intranet must stay reachable, pass it as an exception:
> Windows `-AllowedHosts 'mail.contoso.com'`, Linux/macOS `--allow mail.contoso.com`.
> Uploads stay blocked in the browser; the site just remains readable.

### Windows 7: the browser problem first

Windows 7 support ended with **Chrome 109** (Jan 2023), and Google no longer hosts old builds -
today's Chrome download refuses to install with *"requires Windows 10 or later"*. `Install-BrowserWin7.ps1`
handles that, and runs on a stock Windows 7 PowerShell 2.0:

```powershell
# what is installed, and can it still run here?
.\Install-BrowserWin7.ps1 -Check

# install a Chrome 109 MSI/EXE from your own archive or the server share (offline)
.\Install-BrowserWin7.ps1 -Browser chrome -Source \\PSSUPPORT\NoUploadDeploy\Chrome109\googlechromestandaloneenterprise64.msi

# no Chrome 109 anywhere? the only browser Mozilla still publishes for Windows 7
.\Install-BrowserWin7.ps1 -Browser firefox -Download
```

The script reads the version out of the installer and **refuses anything newer than 109** instead of
letting setup fail halfway. Firefox 115 ESR does not support `AllowFileSelectionDialogs` (that
policy arrived in Firefox 124), so on Windows 7 the file-picker block needs **Chrome 109** - keep a
copy of that MSI in your own archive before the old downloads disappear.

---

## Local website

The kit ships with a dependency-free local site that lists every file and hands you the zip:

```
.\site\Serve-Website.ps1     # or double-click site\Open-Site.cmd
```

It opens `http://localhost:8080/` (no admin rights, no Node/Python needed). If you change the
kit, rebuild the downloads and zip with:

```powershell
.\site\build-site.ps1
```

The zip excludes `site\`, so the downloaded kit is only the deployment files.

The same `site/` folder is deployed to Vercel and GitHub Pages. `vercel.json` serves
`site/index.html` at `/` and maps `/downloads/*` to `site/downloads/*`.

---

## What the scripts change

### Windows (machine-wide, HKLM)

**Edge + Chrome**
- `AllowFileSelectionDialogs = 0` - no file picker for uploads, "choose file", save-link.
- `URLBlocklist` - cloud storage, webmail, file-transfer/paste sites, remote-access web apps
  (68 hostnames, `1000+` index range; the script owns that range and clears it on re-run).
- `DnsOverHttpsMode = off` - so your DNS filtering cannot be bypassed with DoH.
- Optional forced extension (drag-and-drop blocker).

**Firefox**
- `AllowFileSelectionDialogs = 0` (registry, Firefox 124+).
- `policies.json` with `AllowFileSelectionDialogs: false`, `WebsiteFilter`, `DNSOverHTTPS` off,
  `DisableDeveloperTools`.

**Windows**
- OneDrive file sync disabled (`DisableFileSyncNGSC`).
- Removable storage: all classes denied (`Deny_All`) and USB mass-storage driver disabled
  (`USBSTOR Start=4`).
- Cross-device clipboard sync off.
- `DisallowRun` for Dropbox, Google Drive, Box, MEGA, pCloud, iCloud, WeTransfer.

### Linux

Chromium JSON in `/etc/opt/chrome`, `/etc/chromium`, `/etc/opt/edge`, `/etc/brave`
(`AllowFileSelectionDialogs`, `DnsOverHttpsMode`, `URLBlocklist`), a merged Firefox
`policies.json`, a modprobe rule that refuses `usb-storage`, and a udev rule that deauthorises
mass-storage interfaces.

### macOS

Managed preferences for `com.google.Chrome`, `com.google.Chrome.beta`, `com.microsoft.Edge`,
`com.brave.Browser`, `com.vivaldi.Vivaldi`, a Firefox `policies.json`, the
`UploadBlock.mobileconfig` profile for external media, and the system AirDrop preference.

Nothing is deleted: every change is journaled (Windows `C:\ProgramData\NoUploadLockdown\`,
Linux `/var/lib/nitechspark-upload-block/`, macOS
`/Library/Application Support/NitechSpark/UploadBlock/`) and `-Rollback` / `--rollback`
restores the previous values exactly.

---

## Deploy to the fleet

- **Windows domain:** startup script through Group Policy - step-by-step in
  `docs/01-GPO-Deployment.md`. Short version: copy the folder to SYSVOL, create a GPO with a
  **Computer Configuration -> Windows Settings -> Scripts -> Startup** entry calling
  `powershell.exe -ExecutionPolicy Bypass -NoProfile -File "...\Deploy-NoUpload.ps1"`, filter it
  to a pilot group, reboot, verify, then widen the scope.
- **Linux:** Ansible, Puppet or a systemd oneshot unit - examples in
  `docs/06-Linux-Deployment.md`.
- **macOS:** push `UploadBlock.mobileconfig` and the browser custom settings through your MDM
  (Jamf, Intune, Kandji, Mosyle). The script is the unmanaged-machine equivalent -
  see `docs/07-macOS-Deployment.md`.

---

## Rollback

```powershell
.\Deploy-NoUpload.ps1 -Rollback      # Windows, then reboot
```

```bash
sudo ./linux/block-uploads.sh --rollback    # Linux, then reboot
sudo ./macos/block-uploads.sh --rollback    # macOS, reboot if the media profile was installed
```

If a Windows deployment came from a GPO startup script, unlink/disable that GPO first or it
will re-apply at the next boot. On Linux/macOS, deleting the MDM assignment is the equivalent.

---

## The honest limits (test for these)

Endpoint policy closes the UI, not human ingenuity. These remain and must be covered by the
network layer, device policy or HR policy:

- **Typing/copying data into a web form** (no file involved) - only a content-inspecting DLP
  proxy catches that.
- **Drag-and-drop in a browser without the extension** - browser policy removes the picker, not
  drops. The extension covers Chromium only.
- **Downloaded uploader tools** - blocked only if execution is restricted (AppLocker/WDAC,
  Linux `noexec`/AppArmor, macOS notarisation policy) and internet egress is allowlisted.
- **Remote-support tools** (UltraViewer, AnyDesk, TeamViewer, RustDesk, Splashtop) - they carry
  their own file transfer and ignore browser policy. There is no supported setting that keeps
  remote control and removes file transfer. Use Quick Assist (no file transfer) or RDP with
  drive/clipboard redirection disabled; `-BlockUltraViewerTransfer` only hardens one direction.
  See `docs/02-Network-Layer.md`.
- **Phone camera / photos of the screen**, printing, dictation - no software stops this.
- **Personal hotspot + personal laptop / phone** - nothing on the company device matters; this
  is a device-policy and HR issue.
- **Bluetooth file transfer** - disable Bluetooth on desktops via GPO/MDM if the hardware has it.
- **AirDrop on macOS** - the script sets the system preference, but Control Center can re-enable
  it on current releases; use an MDM restriction if it matters.
- **Local admin / root / sudo users** - an administrator can undo every policy. Staff must be
  standard users.
- **Office "Save to OneDrive" / Teams desktop uploads** - the sync client is blocked, but desktop
  apps can still reach Microsoft 365 endpoints; the network allowlist is the backstop.
- **Other browsers** (portable Chrome/Firefox, Opera, unmanaged Flatpak browsers) - remove them
  from the image, and block unknown executables.

If some of those matter in your risk model, say so and the network layer gets tightened
accordingly.

---

## Before you deploy (do not skip)

- Tell employees in writing what is blocked and why; update the acceptable-use policy.
- Check local labour law / works-council requirements for monitoring and endpoint restrictions.
- Apply to **company-owned** machines only. Never to personal/BYOD devices.
- Pilot on 2-3 users, including one who legitimately needs to send files externally - decide the
  approved process *before* rollout sends them to a personal Gmail.
- Take a VM or filesystem snapshot first; run the rollback rehearsal as part of the test.
- Keep the `.pem` key (if you use the extension) somewhere safe; losing it means the extension ID
  changes and every deployed force-install breaks.
