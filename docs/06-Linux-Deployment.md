# Linux deployment

`linux/block-uploads.sh` is the Linux counterpart of `Deploy-NoUpload.ps1`. It writes
machine-wide browser policy and disables USB mass storage. Every file is backed up first, so
`--rollback` restores the exact previous state.

## Supported systems

| Requirement | Detail |
|---|---|
| Shell | bash 4.2 or newer (RHEL/CentOS 7 is the oldest supported baseline) |
| Init / udev | systemd + udev (any modern distribution) |
| Tested layout | Ubuntu 20.04+, Debian 11+, RHEL/Rocky/Alma 8+, Fedora 38+, openSUSE Leap 15.5+, Arch |
| Firefox merge | `python3` (recommended) or `jq`; without either, an existing `policies.json` is left untouched |
| Privileges | root for apply and rollback; `--status` runs as a normal user |

Chromium-family browsers read policy from `/etc/.../policies/managed/*.json`, which works on
every distribution, including the Snap and Flatpak builds that keep the host policy path
read-only inside the sandbox. Flatpak Chromium variants that bundle their own policy path are
the exception - see *Known gaps*.

## What it changes

| Path | Purpose |
|---|---|
| `/etc/opt/chrome/policies/managed/nitechspark-upload-block.json` | Chrome: file dialogs off, URL blocklist, DoH off |
| `/etc/chromium/policies/managed/nitechspark-upload-block.json` | Chromium |
| `/etc/opt/edge/policies/managed/nitechspark-upload-block.json` | Edge for Linux |
| `/etc/brave/policies/managed/nitechspark-upload-block.json` | Brave |
| `/etc/firefox/policies/policies.json` | Firefox: same policy, merged into any existing file |
| `/etc/modprobe.d/nitechspark-usb-storage.conf` | Refuse to load `usb-storage` |
| `/etc/udev/rules.d/99-nitechspark-usb-storage.rules` | Deauthorise USB mass-storage interfaces on plug-in |
| `/var/lib/nitechspark-upload-block/` | Backup manifest and file copies |
| `/var/log/nitechspark-upload-block/` | Created for local logs |

Chromium policy written by the script:

```json
{
  "AllowFileSelectionDialogs": false,
  "DnsOverHttpsMode": "off",
  "URLBlocklist": [
    "*://dropbox.com/*",
    "*://*.dropbox.com/*",
    "..."
  ]
}
```

The blocklist is 68 hosts shared with the Windows and macOS scripts. Keep
`shared/blocked-hosts.txt` as the source of truth; `site/build-site.ps1` fails if the embedded
copies drift.

## Run it

```bash
# 1. copy the kit to the machine, then preview - writes nothing, no root needed
./linux/block-uploads.sh --dry-run

# 2. apply
sudo ./linux/block-uploads.sh

# 3. reboot, then check as a normal user
./linux/block-uploads.sh --status

# 4. rehearse the undo while the machine is still disposable
sudo ./linux/block-uploads.sh --rollback
```

Useful options:

```bash
sudo ./linux/block-uploads.sh --allow mail.contoso.com,portal.contoso.com
sudo ./linux/block-uploads.sh --block-chat          # Teams web, Slack web, WhatsApp web, ChatGPT...
sudo ./linux/block-uploads.sh --skip-usb
sudo ./linux/block-uploads.sh --hosts-file extra-hosts.txt
```

`--allow` only exempts a host from the browser blocklist. It does not grant uploads, because
the file picker stays disabled.

## Verify by hand

```bash
# Chrome / Chromium / Edge / Brave: open chrome://policy and look for
#   AllowFileSelectionDialogs = false
#   URLBlocklist = (many entries)

# Firefox: open about:policies#active
#   AllowFileSelectionDialogs, WebsiteFilter, DNSOverHTTPS

# USB: plug in a stick - it should not mount
lsblk -o NAME,SIZE,TRAN
lsmod | grep usb_storage
```

## Fleet rollout

Ansible example:

```yaml
- hosts: workstations
  become: true
  tasks:
    - name: copy kit
      copy:
        src: files/no-upload-lockdown/
        dest: /opt/nitechspark/
    - name: apply upload block
      command: /opt/nitechspark/linux/block-uploads.sh
      args:
        creates: /etc/opt/chrome/policies/managed/nitechspark-upload-block.json
```

Or run it once from a systemd unit:

```ini
[Unit]
Description=NitechSpark Upload Block
After=network.target

[Service]
Type=oneshot
ExecStart=/opt/nitechspark/linux/block-uploads.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
```

## Known gaps

- **Application-level uploads are untouched.** `curl`, `scp`, `rsync`, Thunderbird attachments
  and any script can still open a socket. The browser policy removes buttons, not the network.
  Deploy the default-deny egress rules from `docs/02-Network-Layer.md` if "never" is the goal.
- **A local root user can undo everything.** Staff must not be in `sudo`/`wheel`.
- **Flatpak browsers** with a bundled policy directory may ignore `/etc/.../policies/managed`.
  Prefer distribution packages, or remove Flatpak browser installs from the image.
- **Wayland file portals** are only as strong as the browser policy; the browser still asks the
  portal for a file, but `AllowFileSelectionDialogs=false` stops it before the portal is called.
- **Bluetooth, phone camera, printing, screen photos** are outside software control.
- **Kernel modules can be reloaded by root.** `install usb-storage /bin/false` survives reboots
  and package updates because it is a modprobe configuration, not a runtime `rmmod`.

## Rollback

```bash
sudo ./linux/block-uploads.sh --rollback
sudo reboot
```

The manifest is moved to `manifest.rolledback-<timestamp>.tsv`, so the history is kept. Files
that existed before the first run are restored byte-for-byte; files the script created are
removed, and directories it created are removed when empty.
