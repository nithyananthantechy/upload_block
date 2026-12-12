# macOS deployment

`macos/block-uploads.sh` applies the same policy as the Windows and Linux kits, using macOS
managed preferences plus one configuration profile. Everything is backed up and reversible.

## Supported systems

| Requirement | Detail |
|---|---|
| macOS | 10.13 High Sierra or newer for browser policy; 11 Big Sur or newer for the native external-media restriction |
| Privileges | root (`sudo`) for apply and rollback; `--status` runs as a normal user |
| Browsers | Chrome, Chrome Beta, Edge, Brave, Vivaldi, Firefox |
| Firefox merge | `python3` from the Command Line Tools, only needed when a `policies.json` already exists |

On macOS 11+ a manually installed profile needs a one-time approval in
**System Settings > General > Device Management**. Managed fleets should push
`UploadBlock.mobileconfig` through MDM instead, which skips the prompt.

## What it changes

| Path | Purpose |
|---|---|
| `/Library/Managed Preferences/com.google.Chrome.plist` | `AllowFileSelectionDialogs=false`, `DnsOverHttpsMode=off`, `URLBlocklist` |
| `/Library/Managed Preferences/com.microsoft.Edge.plist` | Same |
| `/Library/Managed Preferences/com.brave.Browser.plist` | Same, when Brave is installed |
| `/Library/Managed Preferences/com.vivaldi.Vivaldi.plist` | Same, when Vivaldi is installed |
| `/Library/Application Support/Mozilla/policies/policies.json` | Firefox: file dialogs, WebsiteFilter, DoH off |
| `UploadBlock.mobileconfig` (installed profile) | Denies mounting external disks, USB flash drives, optical media |
| `/Library/Preferences/com.apple.NetworkBrowser.plist` | AirDrop disabled at system level (best effort) |
| `/Library/Application Support/NitechSpark/UploadBlock/` | Backup manifest and file copies |

The profile contains two payloads:

- `com.apple.applicationaccess` with `allowExternalMediaDataStorage = false` - the current,
  supported restriction.
- `com.apple.systemuiserver` with `mount-controls` set to `deny` - the legacy restriction for
  releases before the key above existed.

Keyboards, mice, headsets, webcams and other non-storage USB devices keep working.

## Run it

```bash
# 1. preview - writes nothing, no root needed
./macos/block-uploads.sh --dry-run

# 2. apply
sudo ./macos/block-uploads.sh

# 3. approve the profile if macOS asks, then quit and reopen the browsers
open "x-apple.systempreferences:com.apple.preference.security"

# 4. verify as a normal user
./macos/block-uploads.sh --status

# 5. rehearse the undo
sudo ./macos/block-uploads.sh --rollback
```

Options mirror the Linux script:

```bash
sudo ./macos/block-uploads.sh --allow mail.contoso.com
sudo ./macos/block-uploads.sh --block-chat
sudo ./macos/block-uploads.sh --skip-media
sudo ./macos/block-uploads.sh --hosts-file extra-hosts.txt
```

## Verify by hand

```bash
# Chrome / Edge / Brave / Vivaldi: chrome://policy or edge://policy
#   AllowFileSelectionDialogs = false
#   URLBlocklist = (many entries)

# Firefox: about:policies#active

# Managed preferences actually landed:
defaults read "/Library/Managed Preferences/com.google.Chrome" AllowFileSelectionDialogs   # 0

# Profile:
profiles show -type configuration | grep -A4 com.nitechspark.uploadblock

# USB: plug in a stick - it should not appear in Finder or on the desktop
```

## MDM instead of the script

The script is a convenience wrapper. On a managed fleet:

1. Upload `UploadBlock.mobileconfig` as a custom profile (Jamf, Intune, Kandji, Mosyle...).
2. Push the browser preferences as a custom settings payload for `com.google.Chrome`,
   `com.microsoft.Edge`, `com.brave.Browser`, `com.vivaldi.Vivaldi`.
3. Push `policies.json` for Firefox with your software distribution tool, or use the Firefox
   enterprise policy payload.

MDM changes do not create a local rollback journal - removing the profile and the custom
settings is the rollback.

## Known gaps

- **App-level uploads are untouched.** Mail.app attachments, `curl`, `scp`, browser dev tools
  using a remote debugging session, and any signed app can still send bytes. The network
  egress allowlist in `docs/02-Network-Layer.md` is the real guarantee.
- **AirDrop** is the one file channel that ignores browser policy. The script sets the system
  preference, but a user can re-enable it in Control Center on current macOS releases. Remove
  the capability with an MDM restriction if it matters.
- **iCloud Drive / Desktop & Documents sync** keeps working unless you disable it per user or
  with an MDM restriction. The Windows script disables OneDrive sync; the macOS equivalent is
  the `allowCloudDocumentSync` restriction, which needs a profile.
- **Local admin users can undo everything.** Staff must be standard users.
- **A profile installed manually needs approval.** Without approval, external storage stays
  mountable and `--status` will report a failure.
- **Screen capture, camera, printing, dictation** are outside this kit.

## Rollback

```bash
sudo ./macos/block-uploads.sh --rollback
```

This restores or removes every plist and JSON file, removes the profile, and flushes the
preferences cache with `killall cfprefsd`. Reboot if the media profile was installed, because
macOS keeps media restrictions until the next boot after profile removal.
