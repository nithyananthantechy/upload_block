#Requires -Version 3.0
<#
.SYNOPSIS
    Blocks file uploads from a Windows domain PC: browser file pickers, drag-and-drop,
    cloud-sync clients, removable media and cross-device clipboard, while leaving the
    company mailbox (Outlook / Exchange) as the only outbound file channel.

.DESCRIPTION
    Applies machine-wide (HKLM) policy so that:
      * Edge / Chrome / Firefox can no longer open file selection dialogs.
      * Cloud storage, webmail, file-transfer, paste and remote-access websites are blocked.
      * DoH is turned off so your DNS filtering cannot be bypassed.
      * OneDrive file sync is disabled.
      * Removable storage (USB sticks, external disks, optical media) is denied.
      * The USB mass-storage driver is disabled.
      * Cross-device clipboard sync is disabled.
      * Explorer launch of common cloud-sync clients is blocked.

    Every value is journaled to <StateDir>\journal.json, so -Rollback restores the exact
    state that existed before the first run.

.PARAMETER Rollback
    Undo a previous deployment using the journal.

.PARAMETER AllowedHosts
    Hostnames that must NOT be added to the browser blocklist (e.g. your own webmail host).

.PARAMETER ExtraBlockedHosts
    Additional hostnames to add to the browser blocklist.

.PARAMETER BlockChatTools
    Also block web chat / AI tools that accept file uploads (Teams web, Slack web, WhatsApp
    web, ChatGPT, ...). Enable only if those are not approved work tools.

.PARAMETER BlockRemoteTools
    Also stop and disable UltraViewer, AnyDesk, TeamViewer, RustDesk and Splashtop, and add
    their executables to DisallowRun. This is a speed bump, not a guarantee: a renamed or
    portable copy can still run. Do not enable it while you are supporting the PC through
    one of those tools - the session will drop. The real control is the network egress
    allowlist in docs/02-Network-Layer.md.

.PARAMETER ExtensionId
    Chromium extension ID for the optional Upload Blocker extension.

.PARAMETER ExtensionUpdateUrl
    Self-hosted update URL for that extension, e.g.
    https://intranet.contoso.local/ext/update.xml

.PARAMETER StateDir
    Journal / log / Firefox backup location. Default: C:\ProgramData\NoUploadLockdown

.EXAMPLE
    .\Deploy-NoUpload.ps1 -WhatIf

.EXAMPLE
    .\Deploy-NoUpload.ps1 -AllowedHosts 'mail.contoso.com'

.EXAMPLE
    .\Deploy-NoUpload.ps1 -Rollback
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [switch]$Rollback,
    [string[]]$AllowedHosts = @(),
    [string[]]$ExtraBlockedHosts = @(),
    [switch]$BlockChatTools,
    [switch]$BlockRemoteTools,
    [string]$ExtensionId,
    [string]$ExtensionUpdateUrl,
    [string]$StateDir = (Join-Path $env:ProgramData 'NoUploadLockdown')
)

$ErrorActionPreference = 'Stop'

# Windows 7 SP1 ships PowerShell 2.0. The policy logic needs 3.0+ (ConvertTo-Json,
# ordered dictionaries). WMF 5.1 is recommended and is a normal GPO/SCCM package.
if ($PSVersionTable.PSVersion.Major -lt 3) {
    Write-Host ''
    Write-Host 'Upload Block needs PowerShell 3.0 or newer (WMF 5.1 recommended on Windows 7).' -ForegroundColor Red
    Write-Host ('Detected PowerShell {0}.' -f $PSVersionTable.PSVersion) -ForegroundColor Red
    Write-Host 'Install Windows Management Framework, then re-run. No changes were made.' -ForegroundColor Red
    exit 2
}

# ---------------------------------------------------------------------------
# Registry locations
# ---------------------------------------------------------------------------
$ChromePolicy    = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
$EdgePolicy      = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
$FirefoxPolicy   = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox'
$RemovablePolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices'
$UsbStorKey      = 'HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR'
$OneDrivePolicy  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive'
$SystemPolicy    = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
$ExplorerPolicy  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
$DisallowRunKey  = Join-Path $ExplorerPolicy 'DisallowRun'

$FirefoxInstall      = Join-Path $env:ProgramFiles 'Mozilla Firefox'
$FirefoxPoliciesFile = Join-Path $FirefoxInstall 'distribution\policies.json'

$JournalFile    = Join-Path $StateDir 'journal.json'
$FirefoxMarker  = Join-Path $StateDir 'firefox.marker.json'
$FirefoxBackup  = Join-Path $StateDir 'firefox-policies.backup.json'
$LogFile        = Join-Path $StateDir ('deploy-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

# ---------------------------------------------------------------------------
# Hosts blocked in the browsers (defence in depth; see docs/02-Network-Layer.md)
# ---------------------------------------------------------------------------
$DefaultBlockedHosts = @(
    # Cloud storage / file sharing
    'dropbox.com','dropboxusercontent.com','drive.google.com','docs.google.com',
    'onedrive.live.com','1drv.ms','sharepoint.com','box.com','mega.nz','mega.io',
    'pcloud.com','icedrive.net','sync.com','tresorit.com','koofr.net',
    'mediafire.com','4shared.com','sendspace.com','filedropper.com','file.io',
    'transfer.sh','gofile.io','pixeldrain.com','catbox.moe','bayfiles.com',
    'krakenfiles.com','zippyshare.com','workupload.com','filetransfer.io',
    'swisstransfer.com','filemail.com','send-anywhere.com','wormhole.app',
    'easyupload.io','filebin.net','wetransfer.com','we.tl','litterbox.catbox.moe',
    # Webmail
    'gmail.com','mail.google.com','outlook.com','outlook.live.com','hotmail.com',
    'mail.yahoo.com','mail.proton.me','protonmail.com','tutanota.com','tutamail.com',
    'mail.zoho.com','mail.yandex.com','mail.ru','gmx.com','gmx.net','mail.com',
    'aol.com','icloud.com','me.com','fastmail.com','hushmail.com',
    # Text / paste exfiltration
    'pastebin.com','paste.ee','hastebin.com','ghostbin.com',
    # Remote-access web clients
    'remotedesktop.google.com','anydesk.com','teamviewer.com','splashtop.com','rustdesk.com'
)

$ChatBlockedHosts = @(
    'chatgpt.com','chat.openai.com','claude.ai','gemini.google.com','copilot.microsoft.com',
    'web.whatsapp.com','web.telegram.org','discord.com','slack.com','teams.microsoft.com','zoom.us'
)

$DisallowRunApps = @(
    'Dropbox.exe','GoogleDriveFS.exe','GoogleDrive.exe','Box.exe','BoxSync.exe',
    'MEGAsync.exe','pCloud.exe','pCloudDrive.exe','iCloud.exe','iCloudServices.exe','WeTransfer.exe'
)

if ($BlockRemoteTools) {
    $DisallowRunApps += @(
        'UltraViewer.exe','UltraViewer_Service.exe','UltraViewer_Desktop.exe',
        'AnyDesk.exe','TeamViewer.exe','TeamViewer_Service.exe','tv_w32.exe','tv_x64.exe',
        'RustDesk.exe','Splashtop.exe','SRService.exe','strwinclt.exe'
    )
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO'
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        default { Write-Host $line }
    }
    if (-not $WhatIfPreference) {
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    }
}

function Get-RegSnapshot {
    param([string]$Path, [string]$Name)
    $result = [pscustomobject]@{ Exists = $false; Value = $null; Kind = $null }
    if (-not (Test-Path -LiteralPath $Path)) { return $result }
    $key = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($null -eq $key) { return $result }
    try {
        $result.Kind   = $key.GetValueKind($Name)
        $result.Value  = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $result.Exists = $true
    } catch {
        # value does not exist
    }
    return $result
}

function Set-ManagedValue {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Value,
        [Microsoft.Win32.RegistryValueKind]$Kind = [Microsoft.Win32.RegistryValueKind]::DWord
    )
    $old = Get-RegSnapshot -Path $Path -Name $Name
    if (-not $PSCmdlet.ShouldProcess(('{0}\{1}' -f $Path, $Name), ('Set to "{0}" ({1})' -f $Value, $Kind))) { return }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Kind -Force | Out-Null
    $script:Journal.Add([pscustomobject]@{
        Path     = $Path
        Name     = $Name
        Kind     = $Kind.ToString()
        HadValue = $old.Exists
        OldValue = $(if ($old.Exists) { $old.Value } else { $null })
        NewValue = $Value
    }) | Out-Null
    Write-Log ('SET  {0}\{1} = {2}' -f $Path, $Name, $Value)
}

function Remove-ManagedValue {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name)
    $old = Get-RegSnapshot -Path $Path -Name $Name
    if (-not $old.Exists) { return }
    if (-not $PSCmdlet.ShouldProcess(('{0}\{1}' -f $Path, $Name), 'Remove')) { return }
    Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    $script:Journal.Add([pscustomobject]@{
        Path     = $Path
        Name     = $Name
        Kind     = $old.Kind.ToString()
        HadValue = $true
        OldValue = $old.Value
        NewValue = $null
    }) | Out-Null
    Write-Log ('DEL  {0}\{1}' -f $Path, $Name)
}

function Clear-ManagedRange {
    param([string]$Path, [int]$From, [int]$To)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $key = Get-Item -LiteralPath $Path
    foreach ($name in $key.GetValueNames()) {
        $n = 0
        if ([int]::TryParse($name, [ref]$n) -and $n -ge $From -and $n -le $To) {
            Remove-ManagedValue -Path $Path -Name $name
        }
    }
}

function Save-Journal {
    $existing = @()
    if (Test-Path -LiteralPath $JournalFile) {
        try { $existing = @(Get-Content -Raw -LiteralPath $JournalFile | ConvertFrom-Json) } catch { $existing = @() }
    }
    $merged = [ordered]@{}
    foreach ($e in $existing) {
        $merged[('{0}|{1}' -f $e.Path.ToLowerInvariant(), $e.Name.ToLowerInvariant())] = $e
    }
    foreach ($e in $script:Journal) {
        $k = '{0}|{1}' -f $e.Path.ToLowerInvariant(), $e.Name.ToLowerInvariant()
        if (-not $merged.Contains($k)) { $merged[$k] = $e }
    }
    if ($merged.Count -gt 0) {
        $merged.Values | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $JournalFile -Encoding UTF8
        Write-Log ('Journal saved: {0} entries -> {1}' -f $merged.Count, $JournalFile)
    }
}

function Test-AllowedHost {
    param([string]$Name, [string[]]$Allow)
    foreach ($a in $Allow) {
        if ($Name -eq $a -or $Name.EndsWith('.' + $a)) { return $true }
    }
    return $false
}

function Set-BrowserPolicies {
    param([string]$Root, [string]$Label, [string[]]$BlockHosts)
    Set-ManagedValue -Path $Root -Name 'AllowFileSelectionDialogs' -Value 0
    Set-ManagedValue -Path $Root -Name 'DnsOverHttpsMode' -Value 'off' -Kind String
    Clear-ManagedRange -Path (Join-Path $Root 'URLBlocklist') -From 1000 -To 1999
    $index = 1000
    foreach ($h in $BlockHosts) {
        foreach ($pattern in @(('*://{0}/*' -f $h), ('*://*.{0}/*' -f $h))) {
            Set-ManagedValue -Path (Join-Path $Root 'URLBlocklist') -Name ([string]$index) -Value $pattern -Kind String
            $index++
        }
    }
    if ($ExtensionId -and $ExtensionUpdateUrl) {
        Set-ManagedValue -Path (Join-Path $Root 'ExtensionInstallForcelist') -Name '1' `
            -Value ('{0};{1}' -f $ExtensionId, $ExtensionUpdateUrl) -Kind String
    }
    Write-Log ('{0}: file dialogs disabled, {1} URL patterns blocked.' -f $Label, ($index - 1000))
}

function Set-FirefoxPolicyFile {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string[]]$BlockHosts)
    if (-not (Test-Path -LiteralPath $FirefoxInstall)) {
        Write-Log 'Firefox is not installed on this machine - skipping policies.json.' 'WARN'
        return
    }

    $os = [Environment]::OSVersion.Version
    if ($os.Major -eq 6 -and $os.Minor -eq 1) {
        Write-Log 'Windows 7: Firefox 115 ESR has no AllowFileSelectionDialogs policy. Remove Firefox on Win7 or rely on the network layer.' 'WARN'
    }
    $distribution = Split-Path -Parent $FirefoxPoliciesFile
    if (-not (Test-Path -LiteralPath $distribution)) { New-Item -ItemType Directory -Path $distribution -Force | Out-Null }

    if (-not (Test-Path -LiteralPath $FirefoxMarker)) {
        if ($PSCmdlet.ShouldProcess($FirefoxMarker, 'Record Firefox policies.json backup state')) {
            $hadFile = Test-Path -LiteralPath $FirefoxPoliciesFile
            if ($hadFile) { Copy-Item -LiteralPath $FirefoxPoliciesFile -Destination $FirefoxBackup -Force }
            [pscustomobject]@{ HadFile = $hadFile } | ConvertTo-Json | Set-Content -LiteralPath $FirefoxMarker -Encoding UTF8
        }
    }

    $policies = [ordered]@{
        AllowFileSelectionDialogs = $false
        DNSOverHTTPS              = [ordered]@{ Enabled = $false }
        DisableDeveloperTools     = $true
    }
    if ($BlockHosts.Count -gt 0) {
        $patterns = @()
        foreach ($h in $BlockHosts) { $patterns += ('*://*.{0}/*' -f $h) }
        $policies['WebsiteFilter'] = [ordered]@{ Block = $patterns; Exceptions = @() }
    }
    $json = [ordered]@{ policies = $policies } | ConvertTo-Json -Depth 8
    if ($PSCmdlet.ShouldProcess($FirefoxPoliciesFile, 'Write Firefox policies.json')) {
        [System.IO.File]::WriteAllText($FirefoxPoliciesFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        Write-Log ('Firefox: policies.json written ({0} blocked patterns).' -f $BlockHosts.Count)
    }
}

function Restore-RegValue {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Path, [string]$Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind)
    if (-not $PSCmdlet.ShouldProcess(('{0}\{1}' -f $Path, $Name), 'Restore previous value')) { return }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    $v = $Value
    switch ($Kind) {
        ([Microsoft.Win32.RegistryValueKind]::DWord)       { $v = [int]$Value }
        ([Microsoft.Win32.RegistryValueKind]::QWord)       { $v = [long]$Value }
        ([Microsoft.Win32.RegistryValueKind]::MultiString) { $v = [string[]]@($Value) }
        default                                            { $v = [string]$Value }
    }
    New-ItemProperty -Path $Path -Name $Name -Value $v -PropertyType $Kind -Force | Out-Null
}

function Remove-RegValuePlain {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Path, [string]$Name)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $key = Get-Item -LiteralPath $Path
    if ($key.GetValueNames() -contains $Name) {
        if ($PSCmdlet.ShouldProcess(('{0}\{1}' -f $Path, $Name), 'Remove value')) {
            Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-Rollback {
    if (-not (Test-Path -LiteralPath $JournalFile)) {
        Write-Log ('No journal found at {0}. Nothing to roll back.' -f $JournalFile) 'WARN'
        return
    }
    $entries = @(Get-Content -Raw -LiteralPath $JournalFile | ConvertFrom-Json)
    Write-Log ('Rolling back {0} journal entries...' -f $entries.Count)
    for ($i = $entries.Count - 1; $i -ge 0; $i--) {
        $e = $entries[$i]
        Write-Log ('ROLLBACK {0}\{1}' -f $e.Path, $e.Name)
        if ($e.HadValue) {
            Restore-RegValue -Path $e.Path -Name $e.Name -Value $e.OldValue -Kind ([Microsoft.Win32.RegistryValueKind]$e.Kind)
        } else {
            Remove-RegValuePlain -Path $e.Path -Name $e.Name
        }
    }

    if (Test-Path -LiteralPath $FirefoxMarker) {
        $marker = Get-Content -Raw -LiteralPath $FirefoxMarker | ConvertFrom-Json
        if ($marker.HadFile -and (Test-Path -LiteralPath $FirefoxBackup)) {
            Copy-Item -LiteralPath $FirefoxBackup -Destination $FirefoxPoliciesFile -Force
            Write-Log 'Firefox: original policies.json restored.'
        } elseif (-not $marker.HadFile -and (Test-Path -LiteralPath $FirefoxPoliciesFile)) {
            Remove-Item -LiteralPath $FirefoxPoliciesFile -Force
            Write-Log 'Firefox: policies.json removed.'
        }
        Remove-Item -LiteralPath $FirefoxMarker -Force
    }

    $archive = Join-Path $StateDir ('journal.rolledback-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Move-Item -LiteralPath $JournalFile -Destination $archive -Force
    Write-Log 'Rollback complete. Reboot to re-enable the USB mass-storage driver and any disabled remote-tool services.' 'WARN'
}

# ---------------------------------------------------------------------------
# Pre-flight
# ---------------------------------------------------------------------------
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    throw 'Run this script from 64-bit PowerShell, otherwise HKLM\SOFTWARE policies land in WOW6432Node and never reach the browsers.'
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if (-not $WhatIfPreference) {
        throw 'Run this script from an elevated (Administrator) PowerShell window.'
    }
    Write-Host 'Preview mode (-WhatIf) without elevation - no registry or file changes will be made.' -ForegroundColor Yellow
}

if (($ExtensionId -and -not $ExtensionUpdateUrl) -or ($ExtensionUpdateUrl -and -not $ExtensionId)) {
    throw 'Provide both -ExtensionId and -ExtensionUpdateUrl, or neither.'
}

if (-not (Test-Path -LiteralPath $StateDir) -and -not $WhatIfPreference) {
    New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
}

$script:Journal = New-Object System.Collections.Generic.List[object]
$script:LogFile = $LogFile

Write-Log '=== NoUpload lockdown start ==='
Write-Log ("Computer: {0} | User: {1} | Admin: {2}" -f $env:COMPUTERNAME, $env:USERNAME, $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))

if ($Rollback) {
    Invoke-Rollback
    Write-Log '=== Rollback finished ==='
    return
}

# ---------------------------------------------------------------------------
# Build the host list
# ---------------------------------------------------------------------------
$allowed = @()
foreach ($h in $AllowedHosts) { $allowed += $h.Trim().ToLowerInvariant().TrimEnd('.') }

$blocked = @()
$blocked += $DefaultBlockedHosts
if ($BlockChatTools) { $blocked += $ChatBlockedHosts }
$blocked += $ExtraBlockedHosts
$blocked = $blocked |
    ForEach-Object { $_.Trim().ToLowerInvariant().TrimEnd('.') } |
    Where-Object { $_ -and -not (Test-AllowedHost -Name $_ -Allow $allowed) } |
    Sort-Object -Unique

Write-Log ("Browsers: {0} hosts will be blocked, {1} allowed exceptions." -f $blocked.Count, $allowed.Count)

# ---------------------------------------------------------------------------
# Deploy
# ---------------------------------------------------------------------------
Set-BrowserPolicies -Root $ChromePolicy -Label 'Chrome' -BlockHosts $blocked
Set-BrowserPolicies -Root $EdgePolicy   -Label 'Edge'   -BlockHosts $blocked

Set-ManagedValue -Path $FirefoxPolicy -Name 'AllowFileSelectionDialogs' -Value 0
Set-FirefoxPolicyFile -BlockHosts $blocked

# OneDrive sync (mailbox stays available through Outlook)
Set-ManagedValue -Path $OneDrivePolicy -Name 'DisableFileSyncNGSC' -Value 1

# Removable storage: all classes denied + driver disabled
Set-ManagedValue -Path $RemovablePolicy -Name 'Deny_All' -Value 1
Set-ManagedValue -Path $UsbStorKey -Name 'Start' -Value 4

# Cross-device clipboard sync
Set-ManagedValue -Path $SystemPolicy -Name 'AllowCrossDeviceClipboard' -Value 0

# Explorer launch of common cloud-sync clients
Set-ManagedValue -Path $ExplorerPolicy -Name 'DisallowRun' -Value 1
Clear-ManagedRange -Path $DisallowRunKey -From 1 -To 99
$i = 1
foreach ($app in $DisallowRunApps) {
    Set-ManagedValue -Path $DisallowRunKey -Name ([string]$i) -Value $app -Kind String
    $i++
}

# Optional: stop and disable remote-support tools. This is a speed bump: a renamed or
# portable copy can still run, and a network egress allowlist is the only hard control.
if ($BlockRemoteTools) {
    $remoteServicePatterns = @('UltraViewer*','AnyDesk','TeamViewer*','RustDesk','Splashtop*','SRService')
    $seenServices = @{}
    foreach ($pattern in $remoteServicePatterns) {
        foreach ($svc in @(Get-Service -Name $pattern -ErrorAction SilentlyContinue)) {
            if ($seenServices.ContainsKey($svc.Name)) { continue }
            $seenServices[$svc.Name] = $true
            $svcKey = ('HKLM:\SYSTEM\CurrentControlSet\Services\{0}' -f $svc.Name)
            Set-ManagedValue -Path $svcKey -Name 'Start' -Value 4 -Kind DWord
            if (-not $WhatIfPreference) {
                try {
                    Stop-Service -Name $svc.Name -Force -ErrorAction Stop
                    Write-Log ('Remote tool disabled: {0} ({1})' -f $svc.Name, $svc.DisplayName)
                } catch {
                    Write-Log ('Could not stop remote tool service {0}: {1}' -f $svc.Name, $_.Exception.Message) 'WARN'
                }
            }
        }
    }

    if (-not $WhatIfPreference) {
        foreach ($procName in @('UltraViewer','UltraViewer_Desktop','AnyDesk','TeamViewer','TeamViewer_Service','RustDesk','Splashtop','SRService')) {
            Get-Process -Name $procName -ErrorAction SilentlyContinue |
                Stop-Process -Force -ErrorAction SilentlyContinue
        }
    }
}

# ---------------------------------------------------------------------------
# Finish
# ---------------------------------------------------------------------------
if (-not $WhatIfPreference) { Save-Journal }

Write-Log '=== Deployment finished ==='
Write-Log 'Next: reboot, then run Verify-NoUpload.ps1 and the checklist in docs/05-Testing-Checklist.md.' 'WARN'
Write-Log 'Reminder: browser policies only stop the UI. A default-deny egress rule is what actually blocks uploads (docs/02-Network-Layer.md).' 'WARN'
