# No-Upload Lockdown (Windows / Active Directory)

Goal: an employee sitting at a company PC **cannot upload a file anywhere** — browser, cloud
drive, chat, USB, or a downloaded tool — with **company email through Outlook** as the only
remaining outbound file channel.

This folder is a complete, rollback-safe starting kit. It is written for your environment:
AD-joined Windows PCs, company email allowed, everything else blocked.

---

## Read this first

There is **no single Windows switch** that means "no uploads anywhere". Windows can remove the
upload *buttons* and the *drives*, but an application can still open a network connection and
send bytes. So the kit is built in layers, and only one of them gives a hard guarantee:

| Layer | What it stops | Where |
|---|---|---|
| Browser policy | File-picker dialogs in Edge / Chrome / Firefox, cloud & webmail sites | `Deploy-NoUpload.ps1` |
| Managed extension (optional) | Drag-and-drop and file-paste uploads in Chromium browsers | `extension/` |
| App / shell policy | OneDrive sync, Dropbox/Drive/Box/MEGA/iCloud sync clients | `Deploy-NoUpload.ps1` |
| Device policy | USB sticks, external disks, burnable media, cross-device clipboard | `Deploy-NoUpload.ps1` |
| **Network egress allowlist** | **Everything else — email clients, scripts, any app, any site** | **`docs/02-Network-Layer.md` (required for the "never" guarantee)** |
| Mail-flow rule (optional) | Attachments to external recipients | `docs/03-Exchange-MailRule.md` |

If you deploy only the endpoint script, a determined employee can still upload through a
third-party app or a personal webmail account. Deploy the network layer too, and remove local
admin rights. That combination is what makes "it never happens" realistic.

---

## Local website (this page)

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

---

## Quick start (one test PC)

1. Copy this folder to the test PC, e.g. `C:\Temp\NoUploadLockdown`.
2. Open **Windows PowerShell as Administrator** (64-bit, not the x86 one).
3. Preview, without changing anything:
   ```powershell
   Set-Location C:\Temp\NoUploadLockdown
   .\Deploy-NoUpload.ps1 -WhatIf
   ```
4. Apply:
   ```powershell
   .\Deploy-NoUpload.ps1
   ```
5. Reboot (needed for the USB driver change), log in as a **standard user**, then:
   ```powershell
   .\Verify-NoUpload.ps1
   ```
6. Walk through `docs/05-Testing-Checklist.md` before touching the rest of the fleet.

> If the company webmail or intranet must stay reachable, pass it as an exception:
> `.\Deploy-NoUpload.ps1 -AllowedHosts 'mail.contoso.com','portal.contoso.com'`
> Uploads stay blocked in the browser; the sites just remain readable.

---

## What the endpoint script changes

All values are machine-wide (`HKLM`), so they apply at the login screen and to every user.

**Edge + Chrome**
- `AllowFileSelectionDialogs = 0` — no file picker for uploads, "choose file", save-link, etc.
- `URLBlocklist` — cloud storage, webmail, file-transfer/paste sites, remote-access web apps
  (~70 hostnames, `1000+` index range; the script owns that range and clears it on re-run).
- `DnsOverHttpsMode = off` — so your DNS filtering cannot be bypassed with DoH.
- Optional forced extension (drag-and-drop blocker).

**Firefox**
- `AllowFileSelectionDialogs = 0` (registry, Firefox 124+).
- `policies.json` with `AllowFileSelectionDialogs: false`, `WebsiteFilter`, `DNSOverHTTPS` off,
  `DisableDeveloperTools`.

**Windows**
- OneDrive file sync disabled (`DisableFileSyncNGSC`).
- Removable storage: all classes denied (`Deny_All`) and USB mass-storage driver disabled (`USBSTOR Start=4`).
- Cross-device clipboard sync off.
- `DisallowRun` for Dropbox, Google Drive, Box, MEGA, pCloud, iCloud, WeTransfer.

Nothing is deleted: every change is journaled to `C:\ProgramData\NoUploadLockdown\journal.json`
and `-Rollback` restores the previous values exactly.

---

## Deploy to the domain

Startup script through Group Policy — step-by-step in `docs/01-GPO-Deployment.md`.
Short version: copy the folder to SYSVOL, create a GPO with a **Computer Configuration →
Windows Settings → Scripts → Startup** entry calling
`powershell.exe -ExecutionPolicy Bypass -NoProfile -File "...\Deploy-NoUpload.ps1"`,
filter it to a pilot group, reboot, verify, then widen the scope.

---

## Rollback

```powershell
.\Deploy-NoUpload.ps1 -Rollback
```

Then reboot. If the deployment came from a GPO startup script, unlink/disable that GPO first or it
will re-apply at the next boot.

---

## The honest limits (test for these)

Endpoint policy closes the UI, not human ingenuity. These remain and must be covered by the
network layer, device policy or HR policy:

- **Typing/copying data into a web form** (no file involved) — only a content-inspecting DLP proxy
  catches that.
- **Drag-and-drop in a browser without the extension** — browser policy removes the picker, not drops.
- **Downloaded uploader tools** — blocked only if execution is restricted (AppLocker/WDAC) and
  internet egress is allowlisted.
- **Phone camera / photos of the screen**, printing, dictation — no software stops this.
- **Personal hotspot + personal laptop / phone** — nothing on the company PC matters; this is a
  device-policy and HR issue.
- **Bluetooth file transfer** — disable Bluetooth on desktops via GPO if the hardware has it.
- **Local admin users** — an administrator can undo every policy. Employees must be standard users.
- **Office "Save to OneDrive" / Teams desktop uploads** — the sync client is blocked, but desktop
  apps can still reach Microsoft 365 endpoints; the network allowlist is the backstop.
- **Other browsers** (portable Chrome/Firefox, Brave, Opera) — remove them from the image, and block
  unknown executables with AppLocker/WDAC.

If some of those matter in your risk model, say so and the network layer gets tightened accordingly.

---

## Before you deploy (do not skip)

- Tell employees in writing what is blocked and why; update the acceptable-use policy.
- Check local labour law / works-council requirements for monitoring and endpoint restrictions.
- Apply to **company-owned** machines only. Never to personal/BYOD devices.
- Pilot on 2–3 users, including one who legitimately needs to send files externally — decide the
  approved process *before* rollout sends them to a personal Gmail.
- Keep the `.pem` key (if you use the extension) somewhere safe; losing it means the extension ID
  changes and every deployed force-install breaks.

---

## Folder contents

```
no-upload-lockdown/
  Deploy-NoUpload.ps1        apply (or -Rollback) the endpoint lockdown
  Verify-NoUpload.ps1        read-only PASS/FAIL report for a deployed PC
  extension/                 optional Chromium drag-and-drop blocker + ID helper
  site/                      local website: index.html, build-site.ps1, Serve-Website.ps1
  docs/
    01-GPO-Deployment.md     push to the domain, harden execution/admin rights
    02-Network-Layer.md      the default-deny egress layer (the real guarantee)
    03-Exchange-MailRule.md  keep mail internal / block external attachments
    04-Extension-Deploy.md   pack, host and force-install the extension
    05-Testing-Checklist.md  what to test before and after rollout
```
