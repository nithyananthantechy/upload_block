# 02 — Network layer: the only real guarantee

Browser policies remove the upload **button**. They do not stop a program from opening a socket.
Once an employee can run any code — a downloaded EXE, a browser they installed themselves, a
script, `curl` — the file leaves through HTTPS and no endpoint registry value can tell the
difference between an upload and a normal page request.

The guarantee "it never happens" comes from **default-deny egress**: a PC may reach your approved
destinations and nothing else. Endpoint policy then removes the obvious UI so people do not
waste time fighting it.

## Target allowlist (adjust to your estate)

| Allowed outbound | Why |
|---|---|
| Exchange / Microsoft 365 mail endpoints (or your on-prem Exchange) | the one approved file channel |
| Your intranet / line-of-business apps | work |
| Windows Update + Microsoft update/CDN endpoints | patching |
| Antivirus / EDR cloud | security |
| DNS to your domain controllers only; NTP | infrastructure |
| Approved SaaS explicitly needed for the job (CRM, ERP, …) | business |

Everything else — default **deny**. In particular block categories/apps:

- File sharing and cloud storage (Dropbox, Google Drive, OneDrive personal, Box, MEGA, WeTransfer…)
- Webmail and personal mail (Gmail, Outlook.com, Yahoo, Proton…)
- Remote access / screen sharing (AnyDesk, TeamViewer, Chrome Remote Desktop, RustDesk…)
- VPN, proxy, anonymizers, Tor
- Direct SMTP/IMAP/POP from clients (mail must go through your mail server)
- Chat/messaging apps that are not approved work tools

## Option A — Firewall with application control (recommended)

Any business firewall can do this; the exact screens differ.

- **FortiGate**: *Security Profiles → Application Control* — block `File.Sharing`, `Cloud.Storage`,
  `Email.Webmail`, `Remote.Access`, `Proxy`. Then a *Firewall Policy* for the workstation subnet with
  **Internet Service / Application allowlist** and implicit deny.
- **Sophos XGS**: *Web → Category blocking* (File Storage & Sharing, Web-based Email, Remote Access)
  plus *Application Control* (cloud sync, remote desktop) and a default-deny outbound rule.
- **Palo Alto**: URL Filtering profile + App-ID allowlist; deny `file-sharing`, `cloud-storage`,
  `webmail`, `remote-access`.
- **pfSense/OPNsense**: pfBlockerNG category feeds + Suricata/App-ID, plus explicit allow rules and
  a final `block all` on the LAN interface.

If the firewall supports **TLS inspection**, also block HTTP `POST`/`PUT` with `multipart/form-data`
to non-allowlisted destinations. Without inspection, an allowlisted host can still receive an
upload — treat every allowlisted host as an approved channel.

## Option B — Egress proxy with an allowlist

Put every PC behind a proxy (GPO: *Internet Options → Connections → LAN settings*, or browser
policy `ProxySettings`) and only allow the approved destinations. Example Squid policy:

```squid
# /etc/squid/squid.conf (excerpt)
acl allowed_domains dstdomain .contoso.com .contoso.local .windowsupdate.com .microsoft.com
acl allowed_ports port 443 80
acl CONNECT method CONNECT

http_access allow allowed_domains allowed_ports
http_access deny all
```

With `ssl_bump` + a trusted internal CA you can additionally deny upload methods on allowed sites.
Without bump, HTTPS is opaque — the allowlist is the control.

## Option C — DNS filtering (fast, good first step)

- **Cloudflare Gateway / DNSFilter / NextDNS / Sophos DNS**: block the categories above, and enable
  "block all except allowlist" if your plan supports it.
- Point clients at the filtering resolver via DHCP, and keep DoH off (the deploy script already sets
  `DnsOverHttpsMode=off` for Edge/Chrome/Firefox) so users cannot bypass it.
- Limitation: DNS filtering blocks names, not raw IPs or apps that use their own resolvers. Combine
  with A or a firewall rule that permits DNS only to your resolvers.

## Option D — AD DNS sinkhole (no extra product)

Works with any Windows DNS server, uses the AD DNS infrastructure you already have. Point the
blocked domains at `0.0.0.0`:

```powershell
Import-Module DnsServer

$domains = @(
  'dropbox.com','wetransfer.com','drive.google.com','docs.google.com',
  'onedrive.live.com','box.com','mega.nz','gmail.com','mail.google.com',
  'outlook.com','mail.yahoo.com','protonmail.com','anydesk.com','teamviewer.com'
)

foreach ($d in $domains) {
  if (-not (Get-DnsServerZone -Name $d -ErrorAction SilentlyContinue)) {
    Add-DnsServerPrimaryZone -Name $d -ReplicationScope Domain -DynamicUpdate None
  }
  foreach ($record in @('@','*')) {
    if (-not (Get-DnsServerResourceRecord -ZoneName $d -Name $record -RRType A -ErrorAction SilentlyContinue)) {
      Add-DnsServerResourceRecordA -ZoneName $d -Name $record -IPv4Address '0.0.0.0' -TimeToLive 00:05:00
    }
  }
}
```

Notes:
- Only use this on domains the company does not own/host.
- It affects every client using AD DNS — including servers. Test on one subnet/DNS policy first if
  you have server workloads that call these domains.
- Clients with hard-coded resolvers or DoH ignore it — block outbound 53/853 and DoH endpoints at
  the firewall.
- Removing a sinkhole: `Remove-DnsServerZone -Name <domain> -Force`.

## Also block direct mail ports on workstations

Prevents "upload via SMTP to a personal provider" without touching Outlook (which talks to
Exchange over MAPI/HTTPS). Push via GPO firewall policy or run on each PC:

```powershell
New-NetFirewallRule -DisplayName 'Block direct client mail ports' -Direction Outbound `
  -Protocol TCP -RemotePort 25,465,587,110,143,993,995 -Action Block
```

If any application must use an SMTP relay, add an allow rule for that relay IP **above** the block.
Keep port 25 blocked from workstations as a rule — most ransomware and exfil tools rely on it.

## Verification (do this from a standard user account)

```powershell
# Should fail: raw upload to a public file host
curl.exe -s -X POST --data-binary "@C:\Windows\win.ini" https://transfer.sh/test.txt

# Should fail: cloud storage web UI
Start-Process https://www.dropbox.com

# Should fail: direct SMTP to the internet
Test-NetConnection smtp.gmail.com -Port 587
```

Add the results to `05-Testing-Checklist.md`. If any of those succeed, the egress policy is not
finished — the endpoint layer alone cannot stop them.
