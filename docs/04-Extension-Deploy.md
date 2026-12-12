# 04 — Optional: force-install the drag-and-drop blocker

Browser policy stops the file picker. It does **not** stop dropping a file from Explorer onto a
page, and it does not stop the File System Access API. The extension in `extension/` closes those
three holes in Edge and Chrome (Chromium 111+).

This step is optional. If you skip it, rely on the URL blocklist plus the network allowlist.

## Step 1 — Pack the extension

1. Open `edge://extensions` (or `chrome://extensions`).
2. Enable **Developer mode**.
3. **Pack extension…**
   - Extension root directory: the `extension` folder from this kit.
   - Private key file: leave empty the first time.
4. Chrome/Edge writes `<name>.crx` and `<name>.pem` next to the folder.
   - **Keep the `.pem` file.** The extension ID is derived from it; a new key = a new ID = every
     deployed force-install breaks.
   - Keep the `.pem` out of the SYSVOL share (it is a private key).

## Step 2 — Get the extension ID

```powershell
.\extension\Get-ExtensionId.ps1 -PemPath .\extension.pem
```

Needs `openssl` on PATH (Git for Windows ships one) or PowerShell 7+. The script prints the ID and
the exact deploy command.

Alternative: install the CRX once on a test machine (dev mode), read the ID on `edge://extensions`,
then uninstall it.

## Step 3 — Host the CRX + update manifest

Chrome requires an HTTP(S) update URL for force-install. On any internal web server (IIS is fine):

```
https://intranet.contoso.local/ext/upload-blocker.crx
https://intranet.contoso.local/ext/update.xml
```

`update.xml` (replace the ID and version):

```xml
<?xml version='1.0' encoding='UTF-8'?>
<gupdate xmlns='http://www.google.com/update2/response' protocol='2.0'>
  <app appid='YOUR_EXTENSION_ID'>
    <updatecheck codebase='https://intranet.contoso.local/ext/upload-blocker.crx' version='1.0.0' />
  </app>
</gupdate>
```

Requirements:
- The site must be trusted by the clients (internal CA certificate).
- `.crx` served as `application/x-chrome-extension` (IIS: add MIME type).
- No authentication prompt — `SYSTEM` and the browser must fetch it silently.

## Step 4 — Force-install

```powershell
.\Deploy-NoUpload.ps1 -ExtensionId <id> -ExtensionUpdateUrl https://intranet.contoso.local/ext/update.xml
```

Or via GPO for the whole fleet: add the two parameters to the startup-script line in
`docs/01-GPO-Deployment.md`.

What the script writes (for Edge and Chrome):

```
HKLM\SOFTWARE\Policies\Microsoft\Edge\ExtensionInstallForcelist\1 = "<id>;https://intranet.contoso.local/ext/update.xml"
HKLM\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist\1 = "<id>;https://intranet.contoso.local/ext/update.xml"
```

## Step 5 — Verify

1. On a pilot PC, open `edge://extensions` / `chrome://extensions`.
2. The extension must be present, **enabled**, and marked *Installed by your organization*.
3. As a standard user:
   - Drag a file from Explorer onto a web page → nothing is uploaded.
   - Paste a file from the clipboard into a page → blocked.
   - Click a "Choose file" control → no dialog opens.
4. Confirm the network layer blocks the same action to an unapproved host.

## Updating the extension

1. Bump `"version"` in `extension/manifest.json` (e.g. `1.0.1`).
2. Pack again **using the same `.pem`**.
3. Replace the CRX, update `version` in `update.xml`.
4. Browsers pick it up on their next update check (or `edge://extensions` → Update).

## Firefox

Firefox's manifest V3 does not support a main-world content script the same way, so the
drag-and-drop blocker is Chromium-only. Firefox is covered by `AllowFileSelectionDialogs=0` plus
`WebsiteFilter`, and by the network layer for drag-and-drop. If Firefox is not a required company
browser, remove it from the image — one supported browser is much easier to keep locked down.
