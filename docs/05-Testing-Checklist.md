# 05 — Test checklist

Run this on a **pilot PC**, signed in as a **standard user** (not your admin account), after
`Deploy-NoUpload.ps1` and a reboot. Tick every row before widening the GPO scope.

Record: PC name, Windows build, browser versions, date, tester.

## A. Automated check

```powershell
.\Verify-NoUpload.ps1
```

Expected: `0 failed`. Warnings are acceptable only if you understand them (e.g. Firefox not
installed, removable media still plugged in).

## B. Browser — file picker

| # | Action | Expected |
|---|---|---|
| B1 | Edge: open `https://example.com`, click any "Choose file"/upload control | No dialog; action treated as Cancel |
| B2 | Chrome: same | Same |
| B3 | Firefox (if installed): same | Same |
| B4 | `edge://policy` / `chrome://policy` | `AllowFileSelectionDialogs` = 0 |
| B5 | Try "Save link as…" / "Import bookmarks" | Dialog suppressed (expected side effect) |

## C. Browser — drag-and-drop (only if the extension is deployed)

| # | Action | Expected |
|---|---|---|
| C1 | Drag a file from Explorer onto a page with a drop zone | Nothing uploads |
| C2 | Copy a file, Ctrl+V into a page | Nothing uploads |
| C3 | Drag text / a kanban card inside a web app | Still works (the blocker only targets files) |
| C4 | `edge://extensions` | Extension enabled, "Installed by your organization" |

If the extension is not deployed, C1/C2 are only stopped by the network layer. Verify C1 against an
unapproved host and record the result.

## D. Blocked destinations

| # | Action | Expected |
|---|---|---|
| D1 | `https://www.dropbox.com` | Blocked page |
| D2 | `https://drive.google.com` | Blocked |
| D3 | `https://wetransfer.com` | Blocked |
| D4 | `https://mail.google.com` | Blocked |
| D5 | `https://outlook.com` | Blocked unless explicitly allowed |
| D6 | `https://transfer.sh`, `https://file.io` | Blocked |
| D7 | `https://anydesk.com`, `https://remotedesktop.google.com` | Blocked |

## E. Removable media

| # | Action | Expected |
|---|---|---|
| E1 | Insert a USB stick with data | Drive not accessible / access denied |
| E2 | Plug in an external HDD | Not accessible |
| E3 | Connect an Android/iPhone by USB | File transfer not available (test — MTP can vary) |
| E4 | Insert a blank CD/DVD (if drive present) | Burning blocked |
| E5 | USB keyboard/mouse | Still work (HID is not mass storage) |

If E1 fails: reboot, re-plug, check `USBSTOR\Start=4` and `RemovableStorageDevices\Deny_All=1`.
Windows caches the driver — the device must be re-enumerated after the change.

## F. Sync and clipboard

| # | Action | Expected |
|---|---|---|
| F1 | Launch OneDrive | Sync disabled by policy, no file upload |
| F2 | Launch Dropbox / Google Drive / Box / MEGA (if installed) | Blocked from launching |
| F3 | Copy text, check another device's clipboard history | Nothing appears (cross-device sync off) |

## G. Approved channel still works

| # | Action | Expected |
|---|---|---|
| G1 | Outlook: send an email **with an attachment to an internal recipient** | Delivered |
| G2 | Outlook: send an attachment to an external address | Depends on `03-Exchange-MailRule.md` — record allowed/blocked |
| G3 | Intranet / LOB app | Still reachable |

This is the one place where "block everything" must not break the business. If G1 fails, stop and
check the firewall/mail rules before rollout.

## H. Bypass attempts (must fail)

| # | Action | Expected |
|---|---|---|
| H1 | Download a portable browser EXE and run it | Blocked (AppLocker/network) or cannot upload (egress) |
| H2 | `curl.exe -X POST --data-binary "@C:\Windows\win.ini" https://transfer.sh/x` | Blocked |
| H3 | Rename `Dropbox.exe` to `sync.exe` and run | Network layer blocks the destination |
| H4 | Incognito / InPrivate window | Policies still apply |
| H5 | `Test-NetConnection smtp.gmail.com -Port 587` | Blocked |
| H6 | Try to edit `HKLM` policy as the standard user | Access denied |
| H7 | `net localgroup administrators` | User is not listed |

H1/H3/H5 require the network layer from `02-Network-Layer.md`. If they succeed with only the
endpoint script installed, that is expected — finish the network layer before claiming the
machine is locked down.

## I. Rollback rehearsal (once, on the pilot)

```powershell
.\Deploy-NoUpload.ps1 -Rollback
# reboot
```

Confirm: file pickers return, USB storage works again, cloud sites are reachable, OneDrive sync
resumes. Then redeploy and reboot. Do not skip this — it proves you can recover from a bad rollout.

## Sign-off

| Item | Result | Tester | Date |
|---|---|---|---|
| A automated check | | | |
| B browser pickers | | | |
| C drag-and-drop | | | |
| D blocked destinations | | | |
| E removable media | | | |
| F sync / clipboard | | | |
| G approved channel | | | |
| H bypass attempts | | | |
| I rollback rehearsal | | | |

Only after a full pass: widen the GPO security filtering / link it to more OUs.
