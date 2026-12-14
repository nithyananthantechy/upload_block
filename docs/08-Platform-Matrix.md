# Platform matrix

One policy model, three implementations. This table states exactly what is covered where, so
nobody has to guess from a marketing page.

## Operating systems

| OS | Version floor | Browser policy | External media | Notes |
|---|---|---|---|---|
| Windows 11 | 21H2+ | Full | Removable storage denied + `USBSTOR` disabled | Edge, Chrome, Firefox 124+ |
| Windows 10 | 1809+ | Full | Same | Edge Chromium, Chrome, Firefox 124+ |
| Windows 10 (older) / 8.1 | any | Full for Chrome/Chromium 109, partial for Firefox | Same | Last Chromium is 109; Edge Chromium needs Windows 10 1809+ |
| Windows 7 SP1 | SP1 + WMF 3.0 (5.1 recommended) | Chrome/Chromium 109 only | Same | No Edge. Firefox 115 ESR ignores `AllowFileSelectionDialogs` (added in 124) - remove Firefox or rely on the network layer |
| Windows Server 2016/2019/2022 | any | Full | Same | For terminal servers, also set the per-user policy on the session host |
| Linux | bash 4.2+, systemd, udev | Full (Chrome, Chromium, Edge, Brave) + Firefox | `usb-storage` refused + udev deauthorise | Needs `python3` or `jq` only to merge an existing Firefox policy |
| macOS | 10.13+ policy, 11+ media key | Full (Chrome, Chrome Beta, Edge, Brave, Vivaldi) + Firefox | Configuration profile: `allowExternalMediaDataStorage=false` + legacy mount controls | Manual profile install needs approval on macOS 11+ |

The Windows kit needs 64-bit PowerShell 3.0 or newer. Windows 7 SP1 ships PowerShell 2.0, so
install Windows Management Framework 3.0+ (5.1 is the last supported version for Win7/Win8.1).
The script refuses to run on 2.0 and tells you why instead of writing half the policy.

## Coverage by channel

| Channel | Windows | Linux | macOS |
|---|---|---|---|
| Browser file picker | `AllowFileSelectionDialogs=0` | `AllowFileSelectionDialogs=false` | `AllowFileSelectionDialogs=false` |
| Cloud storage / webmail / paste / remote-access sites | `URLBlocklist` (68 hosts, 136 patterns) | same | same |
| Drag and drop into a page | Optional managed extension (Chromium 111+) | not covered - browser policy does not stop drops | not covered |
| File paste into a page | Optional extension | not covered | not covered |
| Cloud sync clients | OneDrive sync off + `DisallowRun` for Dropbox/Drive/Box/MEGA/pCloud/iCloud/WeTransfer | package removal or AppArmor/SELinux - not automated | MDM restriction or app removal - not automated |
| Remote-support file transfer (UltraViewer, AnyDesk, TeamViewer, RustDesk, Splashtop) | Optional `-BlockRemoteTools`: services disabled + `DisallowRun` (speed bump) | remove the app or block egress - not automated | remove the app or block egress - not automated |
| USB / external disks / optical | Removable storage denied, `USBSTOR` disabled | `usb-storage` refused, udev deauthorise | configuration profile denies mounting |
| Cross-device clipboard | `AllowCrossDeviceClipboard=0` | not applicable | Universal Clipboard needs an MDM/Apple ID restriction |
| AirDrop | not applicable | not applicable | system preference disabled (per-user override possible) |
| Any application opening a socket | **network egress allowlist** | **network egress allowlist** | **network egress allowlist** |

The last row is the only one that turns "the buttons are gone" into "it cannot happen". The
endpoint scripts are the first three quarters of the job; `docs/02-Network-Layer.md` is the
rest.

## Browser policy support detail

| Browser | Windows registry | Linux JSON | macOS plist | Minimum version |
|---|---|---|---|---|
| Chrome | `HKLM\SOFTWARE\Policies\Google\Chrome` | `/etc/opt/chrome/policies/managed/` | `com.google.Chrome` | 12 for file dialogs, 111 for the extension |
| Chromium | `HKLM\SOFTWARE\Policies\Chromium` | `/etc/chromium/policies/managed/` | community build - bundle identifier varies | 12 |
| Edge | `HKLM\SOFTWARE\Policies\Microsoft\Edge` | `/etc/opt/edge/policies/managed/` | `com.microsoft.Edge` | 77 |
| Brave / Vivaldi | Chrome key (they read it) | Brave: `/etc/brave/policies/managed/` | `com.brave.Browser`, `com.vivaldi.Vivaldi` | current |
| Firefox | `HKLM\SOFTWARE\Policies\Mozilla\Firefox` + `distribution\policies.json` | `/etc/firefox/policies/policies.json` | `/Library/Application Support/Mozilla/policies/policies.json` | 124 for `AllowFileSelectionDialogs`, 60 for `WebsiteFilter` |

Safari, Opera and other browsers are not covered by this kit. Safari on macOS has no
file-picker policy - remove it from the login items/image or rely on the network layer.

## The same gaps on every platform

- Typing or pasting data into a web form (no file involved).
- A downloaded uploader tool, if unmanaged code is allowed to run.
- Phone camera, screenshots, printing, dictation.
- Personal hotspot plus a personal laptop or phone - device policy and HR, not endpoint policy.
- Local administrator / root / sudo rights: an administrator can undo every row above.

Test all of this on a VM snapshot before rollout, using `docs/05-Testing-Checklist.md`.
