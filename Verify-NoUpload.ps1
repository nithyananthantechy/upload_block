#Requires -Version 3.0
<#
.SYNOPSIS
    Read-only check that the NoUpload lockdown policies are actually applied on this PC.

.DESCRIPTION
    Inspects HKLM policies, Firefox policies.json, removable-storage settings and local
    admin membership, then prints PASS / FAIL / WARN per item. Exit code 1 if anything
    failed. Safe to run as a normal user; run it on the target PC after deploy + reboot.

.EXAMPLE
    .\Verify-NoUpload.ps1
#>
[CmdletBinding()]
param(
    [string]$StateDir = (Join-Path $env:ProgramData 'NoUploadLockdown')
)

$ErrorActionPreference = 'Continue'

# Windows 7 SP1 ships PowerShell 2.0; the report uses Get-CimInstance (3.0+).
if ($PSVersionTable.PSVersion.Major -lt 3) {
    Write-Host ''
    Write-Host 'Verify-NoUpload.ps1 needs PowerShell 3.0 or newer (WMF 5.1 on Windows 7).' -ForegroundColor Red
    Write-Host ('Detected PowerShell {0}.' -f $PSVersionTable.PSVersion) -ForegroundColor Red
    exit 2
}

$ChromePolicy    = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
$EdgePolicy      = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
$FirefoxPolicy   = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox'
$RemovablePolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices'
$UsbStorKey      = 'HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR'
$OneDrivePolicy  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive'
$SystemPolicy    = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
$ExplorerPolicy  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'

$FirefoxInstall      = Join-Path $env:ProgramFiles 'Mozilla Firefox'
$FirefoxPoliciesFile = Join-Path $FirefoxInstall 'distribution\policies.json'

$script:Pass = 0
$script:Fail = 0
$script:Warn = 0

function Write-Result {
    param([string]$Status, [string]$Label, [string]$Detail = '')
    switch ($Status) {
        'PASS' { $script:Pass++; Write-Host ('[PASS] {0}' -f $Label) -ForegroundColor Green }
        'FAIL' { $script:Fail++; Write-Host ('[FAIL] {0}' -f $Label) -ForegroundColor Red }
        'WARN' { $script:Warn++; Write-Host ('[WARN] {0}' -f $Label) -ForegroundColor Yellow }
    }
    if ($Detail) { Write-Host ('       {0}' -f $Detail) -ForegroundColor DarkGray }
}

function Get-RegValue {
    param([string]$Path, [string]$Name)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        return (Get-Item -LiteralPath $Path).GetValue($Name, $null)
    } catch {
        return $null
    }
}

function Test-Dword {
    param([string]$Path, [string]$Name, [int]$Expected, [string]$Label)
    $value = Get-RegValue -Path $Path -Name $Name
    if ($null -eq $value) {
        Write-Result 'FAIL' $Label ("{0}\{1} is missing" -f $Path, $Name)
    } elseif ([int64]$value -eq $Expected) {
        Write-Result 'PASS' $Label ("{0} = {1}" -f $Name, $value)
    } else {
        Write-Result 'FAIL' $Label ("{0} = {1}, expected {2}" -f $Name, $value, $Expected)
    }
}

function Get-BlocklistCount {
    param([string]$Root)
    $path = Join-Path $Root 'URLBlocklist'
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    return (Get-Item -LiteralPath $path).GetValueNames().Count
}

Write-Host ''
Write-Host 'NoUpload lockdown - verification report' -ForegroundColor Cyan
Write-Host ('Computer: {0}   Date: {1}' -f $env:COMPUTERNAME, (Get-Date)) -ForegroundColor DarkGray
Write-Host ''

# Browsers
Test-Dword -Path $ChromePolicy  -Name 'AllowFileSelectionDialogs' -Expected 0 -Label 'Chrome file dialogs disabled'
Test-Dword -Path $EdgePolicy    -Name 'AllowFileSelectionDialogs' -Expected 0 -Label 'Edge file dialogs disabled'
Test-Dword -Path $FirefoxPolicy -Name 'AllowFileSelectionDialogs' -Expected 0 -Label 'Firefox file dialogs disabled (registry)'

foreach ($pair in @(@('Chrome', $ChromePolicy), @('Edge', $EdgePolicy))) {
    $count = Get-BlocklistCount -Root $pair[1]
    if ($count -gt 0) { Write-Result 'PASS' ("{0} URL blocklist" -f $pair[0]) ("{0} blocked patterns" -f $count) }
    else { Write-Result 'FAIL' ("{0} URL blocklist" -f $pair[0]) 'URLBlocklist key is empty or missing' }
}

# Firefox policies.json
if (Test-Path -LiteralPath $FirefoxInstall) {
    if (Test-Path -LiteralPath $FirefoxPoliciesFile) {
        try {
            $ff = Get-Content -Raw -LiteralPath $FirefoxPoliciesFile | ConvertFrom-Json
            if ($ff.policies.AllowFileSelectionDialogs -eq $false) {
                Write-Result 'PASS' 'Firefox policies.json (file dialogs)'
            } else {
                Write-Result 'FAIL' 'Firefox policies.json does not disable file dialogs'
            }
            if ($null -ne $ff.policies.WebsiteFilter) {
                Write-Result 'PASS' 'Firefox WebsiteFilter present'
            } else {
                Write-Result 'WARN' 'Firefox WebsiteFilter missing'
            }
        } catch {
            Write-Result 'FAIL' 'Firefox policies.json is not valid JSON'
        }
    } else {
        Write-Result 'FAIL' 'Firefox installed but policies.json missing'
    }
} else {
    Write-Result 'WARN' 'Firefox not installed (nothing to check)' 'If Firefox is not a company browser, remove it from the image.'
}

# Storage / sync / clipboard
Test-Dword -Path $RemovablePolicy -Name 'Deny_All' -Expected 1 -Label 'Removable storage denied (all classes)'
Test-Dword -Path $UsbStorKey      -Name 'Start'    -Expected 4 -Label 'USB mass-storage driver disabled'
Test-Dword -Path $OneDrivePolicy  -Name 'DisableFileSyncNGSC' -Expected 1 -Label 'OneDrive file sync disabled'
Test-Dword -Path $SystemPolicy    -Name 'AllowCrossDeviceClipboard' -Expected 0 -Label 'Cross-device clipboard sync disabled'
Test-Dword -Path $ExplorerPolicy  -Name 'DisallowRun' -Expected 1 -Label 'Explorer DisallowRun enabled'

# Remote-support tools: they have their own file transfer and ignore browser policy.
$DisallowRunKey = Join-Path $ExplorerPolicy 'DisallowRun'
$remotePatterns = @('UltraViewer.exe','AnyDesk.exe','TeamViewer.exe','RustDesk.exe','Splashtop.exe')
$remoteBlocked = @()
if (Test-Path -LiteralPath $DisallowRunKey) {
    $remoteBlocked = @(Get-Item -LiteralPath $DisallowRunKey | Select-Object -ExpandProperty Property |
        ForEach-Object { (Get-Item -LiteralPath $DisallowRunKey).GetValue($_) } |
        Where-Object { $remotePatterns -contains $_ })
}
if ($remoteBlocked.Count -gt 0) {
    Write-Result 'PASS' ('Remote-support tools blocked in DisallowRun ({0})' -f $remoteBlocked.Count) ($remoteBlocked -join ', ')
}

$remoteRunning = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
    @('UltraViewer','UltraViewer_Desktop','AnyDesk','TeamViewer','RustDesk','Splashtop','SRService') -contains $_.ProcessName
} | Select-Object -ExpandProperty ProcessName -Unique)
$remoteServices = @(Get-Service -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -match '^(UltraViewer|AnyDesk|TeamViewer|RustDesk|Splashtop|SRService)' -and $_.Status -ne 'Stopped'
} | Select-Object -ExpandProperty Name)
if ($remoteRunning.Count -gt 0 -or $remoteServices.Count -gt 0) {
    Write-Result 'WARN' 'Remote-support tool is active on this PC' (('processes: {0}; services: {1}. It can transfer files outside browser policy. Remove it, use -BlockRemoteTools, or deny its egress.' -f ($remoteRunning -join ', '), ($remoteServices -join ', ')))
} else {
    Write-Result 'PASS' 'No remote-support tool running'
}

# Journal / deployment state
if (Test-Path -LiteralPath (Join-Path $StateDir 'journal.json')) {
    Write-Result 'PASS' 'Rollback journal present' (Join-Path $StateDir 'journal.json')
} else {
    Write-Result 'WARN' 'No rollback journal found' 'Deploy was not run from central state, or the journal was moved.'
}

# Local admin check (a local admin can undo all of the above)
$admin = $false
try {
    $whoami = & whoami /groups 2>$null
    $admin = [bool]($whoami | Select-String -SimpleMatch 'S-1-5-32-544')
} catch { }
if ($admin) {
    Write-Result 'WARN' 'Current user is a local Administrator' 'Employees must be standard users, or they can remove these policies.'
} else {
    Write-Result 'PASS' 'Current user is a standard user'
}

# Removable media currently attached
try {
    $removable = @(Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction SilentlyContinue |
        Where-Object { $_.MediaType -match 'Removable|External' })
    if ($removable.Count -gt 0) {
        Write-Result 'WARN' ('Removable media attached: {0}' -f $removable.Count) 'Reboot / re-plug the device after deployment, then confirm access is denied.'
    } else {
        Write-Result 'PASS' 'No removable media attached'
    }
} catch { }

Write-Host ''
Write-Host ('Result: {0} passed, {1} failed, {2} warnings' -f $script:Pass, $script:Fail, $script:Warn) -ForegroundColor Cyan
Write-Host ''
if ($script:Fail -gt 0) { exit 1 } else { exit 0 }
