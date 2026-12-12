# 03 — Company email only: mail-flow rules

The endpoint kit leaves Outlook/Exchange as the only file channel. Two things can still happen:

1. An employee sends an attachment **to an external address** from Outlook.
2. Someone configures a personal account (Gmail, Outlook.com) in Outlook and uploads through it.

Decide which of these you allow, then enforce it at the mail server rather than on the PC.

## Option A — Internal mail only (strictest)

Rejects every message to an external recipient. With browser webmail already blocked and no USB,
this makes the company mailbox an internal-only channel.

**Exchange Online (Microsoft 365):**

```powershell
Connect-ExchangeOnline

New-TransportRule -Name 'Block external recipients' `
  -SentToScope NotInOrganization `
  -RejectMessageReasonText 'External email is disabled by company policy. Contact IT for an approved transfer.' `
  -Priority 0
```

**On-premises Exchange:** run the same command from the Exchange Management Shell.

Test first with `-WhatIf`, then send one internal and one external test message.

## Option B — Allow external mail, block external attachments

Use this when sales/support must email customers. Requires a content-inspection rule; the native
transport rule has no plain "has any attachment" condition, so the practical route is:

- **Microsoft Purview DLP** (M365 E3/E5 or DLP add-on): create a policy "Block external sharing of
  documents", scope it to Exchange, action = block with override for a security group.
- On-premises without Purview: create a transport rule that rejects attachment **extensions** you
  care about, or route all outbound mail through an SMTP gateway that can inspect attachments.

## Option C — Approved senders only

If only a few people need external email, combine A with an exception:

```powershell
New-TransportRule -Name 'Block external recipients' `
  -SentToScope NotInOrganization `
  -ExceptIfFromMemberOf 'ExternalMailAllowed' `
  -RejectMessageReasonText 'External email is disabled by company policy.' `
  -Priority 0
```

## Personal accounts in Outlook

- Block adding non-corporate accounts with the Office policy
  `HKCU\Software\Policies\Microsoft\Office\16.0\Outlook\Options\Mail\...` is not reliable across
  versions; prefer **blocking the provider domains at the network layer** (`docs/02-Network-Layer.md`)
  plus a mail-flow rule that only accepts authenticated company domains.
- With IMAP/POP/SMTP to personal providers blocked by the egress allowlist, a personal account
  cannot sync even if it is added.

## What this does not cover

- Internal recipient forwarding an attachment to their personal mail later (needs DLP / awareness).
- Attachments sent from a phone on mobile data (device policy, not this kit).
- OWA: browser file pickers are already disabled, so OWA cannot add attachments; reading mail is
  still possible unless you also block the OWA hostname.

## Verify

```powershell
Get-TransportRule | Where-Object Name -like '*external*' | Format-Table Name,State,Priority
Get-TransportRule 'Block external recipients' | Format-List
```

Keep the rule disabled for 10 minutes during the pilot so you can compare behaviour, then enable.
