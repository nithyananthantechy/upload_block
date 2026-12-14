#Requires -Version 2.0
<#
.SYNOPSIS
    Install a browser that actually runs on Windows 7 SP1 - offline, silently, with a
    version check so you do not waste time on an installer that refuses to run.

.DESCRIPTION
    Windows 7 support ended with Chrome 109 (Jan 2023). Google does NOT keep old Chrome
    builds on its servers: today's download is Chrome 14x and the installer stops with
    "This application requires Windows 10 or later". That is why a fresh Chrome download
    cannot be installed on Windows 7.

    This script does three things:

      1. -Check      shows the OS and every installed browser version, and tells you whether
                     the installed Chrome can still run on this OS.
      2. Chrome       installs a Chrome 109 MSI/EXE that you already have, after reading the
                     ProductVersion inside the file and refusing anything that is not 109.x.
      3. Firefox      installs Firefox 115 ESR, which Mozilla still archives and still builds
                     for Windows 7 SP1. -Download fetches it from archive.mozilla.org.

    It only uses APIs that exist in PowerShell 2.0, so it runs on a stock Windows 7 machine
    before Windows Management Framework is upgraded.

.PARAMETER Browser
    chrome or firefox. Default: firefox (the only one with an official download left).

.PARAMETER Source
    Path to a local installer (recommended, works offline from the server share) or an http(s)
    URL when -Download is used with it.

.PARAMETER Download
    Fetch the installer when -Source is a URL. Without -Source, Firefox uses the official
    Mozilla 115 ESR link.

.PARAMETER WorkDir
    Where the installer is downloaded to. Default: <system drive>\Deploy

.PARAMETER Check
    Report only - install nothing.

.PARAMETER Force
    Install even if the detected version is not the supported one. Not recommended.

.EXAMPLE
    .\Install-BrowserWin7.ps1 -Check

.EXAMPLE
    .\Install-BrowserWin7.ps1 -Browser chrome -Source \\PSSUPPORT\NoUploadDeploy\Chrome109\googlechromestandaloneenterprise64.msi

.EXAMPLE
    .\Install-BrowserWin7.ps1 -Browser firefox -Download
#>
[CmdletBinding()]
param(
    [ValidateSet('chrome', 'firefox')]
    [string]$Browser = 'firefox',
    [string]$Source = '',
    [switch]$Download,
    [string]$WorkDir = (Join-Path $env:SystemDrive 'Deploy'),
    [switch]$Check,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$ChromeLastVersion   = 109
$FirefoxESRUrl       = 'https://archive.mozilla.org/pub/firefox/releases/115.21.0esr/win32/en-US/Firefox%20Setup%20115.21.0esr.exe'
$ChromeExePaths      = @(
    (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
    (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe')
)
$FirefoxExePath      = Join-Path $env:ProgramFiles 'Mozilla Firefox\firefox.exe'
$ChromeUninstallKey  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Google Chrome'
$ChromeUninstallKeyW = 'HKLM:\SOFTWARE\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Google Chrome'

function Write-Step  { param([string]$Text) Write-Host ('[*] {0}' -f $Text) }
function Write-Ok    { param([string]$Text) Write-Host ('[OK] {0}' -f $Text) -ForegroundColor Green }
function Write-Warn2 { param([string]$Text) Write-Host ('[!] {0}' -f $Text) -ForegroundColor Yellow }
function Write-Err   { param([string]$Text) Write-Host ('[X] {0}' -f $Text) -ForegroundColor Red }

# ---------------------------------------------------------------- OS information
$os = Get-WmiObject -Class Win32_OperatingSystem
$osVersion = [Version]$os.Version
$osName = $os.Caption
$isWin7 = ($osVersion.Major -eq 6 -and $osVersion.Minor -eq 1)

Write-Host ''
Write-Host ('Upload Block - Windows 7 browser helper  (OS: {0}, build {1})' -f $osName, $osVersion)
Write-Host ('PowerShell {0}' -f $PSVersionTable.PSVersion)
Write-Host ''

# ---------------------------------------------------------------- Version probing
function Get-ChromeVersion {
    foreach ($p in $ChromeExePaths) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            try { return [string]([System.Diagnostics.FileVersionInfo]::GetVersionInfo($p).FileVersion) } catch { }
        }
    }
    foreach ($key in @($ChromeUninstallKey, $ChromeUninstallKeyW)) {
        if (Test-Path -LiteralPath $key) {
            $v = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).DisplayVersion
            if ($v) { return [string]$v }
        }
    }
    return $null
}

function Get-FirefoxVersion {
    if (Test-Path -LiteralPath $FirefoxExePath) {
        try { return [string]([System.Diagnostics.FileVersionInfo]::GetVersionInfo($FirefoxExePath).FileVersion) } catch { }
    }
    return $null
}

function Get-MsiProductVersion {
    param([string]$Path)
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $db = $installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installer, @($Path, 0))
    $sql = "SELECT Value FROM Property WHERE Property='ProductVersion'"
    $view = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db, @($sql))
    [void]$view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
    $record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
    if (-not $record) { return $null }
    $value = $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(1))
    return ([string]$value)
}

function Get-MajorVersion {
    param([string]$Version)
    $major = 0
    if ($Version) { [void][int]::TryParse(($Version -split '\.')[0], [ref]$major) }
    return $major
}

# ---------------------------------------------------------------- -Check
if ($Check) {
    $chrome = Get-ChromeVersion
    $firefox = Get-FirefoxVersion

    if ($chrome) {
        $chromeMajor = Get-MajorVersion $chrome
        if ($chromeMajor -gt $ChromeLastVersion) {
            Write-Err ('Chrome {0} - needs Windows 10 or later, it will not start here' -f $chrome)
            Write-Warn2 ('Install Chrome {0}.x, or use -Browser firefox.' -f $ChromeLastVersion)
        } else {
            Write-Ok ('Chrome {0} - can run on this OS' -f $chrome)
        }
    } else {
        Write-Warn2 'Chrome not installed.'
    }

    if ($firefox) {
        Write-Ok ('Firefox {0}' -f $firefox)
    } else {
        Write-Warn2 'Firefox not installed.'
    }

    if ($isWin7) {
        Write-Host ''
        Write-Host 'Windows 7 notes:'
        Write-Host ('  - Last Chrome that runs here: {0}.x (Jan 2023). Google no longer hosts it.' -f $ChromeLastVersion)
        Write-Host '  - Chrome 109 and Firefox 115 ESR no longer receive security fixes for new attacks.'
        Write-Host '  - Upload Block on Windows 7 relies on Chrome 109 (file-picker policy) or, with'
        Write-Host '    Firefox, on WebsiteFilter plus the network egress allowlist.'
    }
    Write-Host ''
    exit 0
}

# ---------------------------------------------------------------- Resolve the installer
if ($Browser -eq 'chrome' -and -not $Source) {
    Write-Err 'Chrome 109 cannot be downloaded from Google any more.'
    Write-Host '  Get googlechromestandaloneenterprise64.msi (109.0.5414.x) from your own archive,'
    Write-Host '  SCCM/WSUS package cache or a machine that still has it, then run:'
    Write-Host '    .\Install-BrowserWin7.ps1 -Browser chrome -Source <path-or-URL> [-Download]'
    Write-Host ''
    Write-Host '  No copy of Chrome 109? Use the browser Mozilla still publishes for Windows 7:'
    Write-Host '    .\Install-BrowserWin7.ps1 -Browser firefox -Download'
    exit 2
}

if ($Browser -eq 'firefox' -and -not $Source) { $Source = $FirefoxESRUrl; $Download = $true }

if ($Source -match '^(?i)https?://') {
    if (-not $Download) {
        Write-Err ('Source is a URL but -Download was not given: {0}' -f $Source)
        Write-Warn2 'Pass -Download, or copy the file to the server share and pass its UNC path.'
        exit 2
    }
    if (-not (Test-Path -LiteralPath $WorkDir)) { [void](New-Item -ItemType Directory -Path $WorkDir -Force) }
    $fileName = [System.IO.Path]::GetFileName([System.Uri]::UnescapeDataString($Source))
    $localFile = Join-Path $WorkDir $fileName

    if ((Test-Path -LiteralPath $localFile) -and -not $Force) {
        Write-Ok ('Using existing download: {0}' -f $localFile)
    } else {
        try {
            # Windows 7 defaults to TLS 1.0 on .NET 3.5; try TLS 1.2 and ignore the failure.
            try { [void][Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }
            Write-Step ('Downloading {0}' -f $Source)
            $wc = New-Object System.Net.WebClient
            $wc.Headers.Add('User-Agent', 'Mozilla/5.0 (Windows NT 6.1; WOW64)')
            $wc.DownloadFile($Source, $localFile)
            Write-Ok ('Saved {0}' -f $localFile)
        } catch {
            Write-Err ('Download failed: {0}' -f $_.Exception.Message)
            Write-Warn2 'Download on a PC with internet, copy the file to the server share, and pass its UNC path.'
            exit 3
        }
    }
} else {
    $localFile = $Source
    if (-not (Test-Path -LiteralPath $localFile)) {
        Write-Err ('Installer not found: {0}' -f $localFile)
        exit 2
    }
}

# ---------------------------------------------------------------- Validate before installing
$installerVersion = $null
if ($localFile -match '(?i)\.msi$') {
    try { $installerVersion = Get-MsiProductVersion -Path $localFile } catch { }
} else {
    try { $installerVersion = [string]([System.Diagnostics.FileVersionInfo]::GetVersionInfo($localFile).FileVersion) } catch { }
}

if ($Browser -eq 'chrome') {
    $installerMajor = Get-MajorVersion $installerVersion
    if (-not $installerVersion) {
        Write-Warn2 'Could not read the product version from the installer; continuing.'
    } elseif ($installerMajor -gt $ChromeLastVersion) {
        Write-Err ('This installer is Chrome {0} - Windows 10 or later only.' -f $installerVersion)
        Write-Warn2 ('Windows 7 needs Chrome {0}.x. Nothing was installed.' -f $ChromeLastVersion)
        exit 2
    } elseif ($installerMajor -lt $ChromeLastVersion -and -not $Force) {
        Write-Warn2 ('This installer is Chrome {0} - older than {1}.x.' -f $installerVersion, $ChromeLastVersion)
        Write-Warn2 'Add -Force only if you really want an older build. Nothing was installed.'
        exit 2
    } else {
        Write-Ok ('Installer is Chrome {0} - supported on this OS' -f $installerVersion)
    }
}

# ---------------------------------------------------------------- Install
Write-Step ('Installing {0} ...' -f (Split-Path -Leaf $localFile))

if ($localFile -match '(?i)\.msi$') {
    $args = @('/i', ('"{0}"' -f $localFile), '/qn', '/norestart')
    $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList $args -Wait -PassThru
    $code = $proc.ExitCode
} else {
    # Chrome: /silent /install ; Firefox: -ms
    if ($Browser -eq 'chrome') {
        $proc = Start-Process -FilePath $localFile -ArgumentList '/silent', '/install' -Wait -PassThru
    } else {
        $proc = Start-Process -FilePath $localFile -ArgumentList '-ms' -Wait -PassThru
    }
    $code = $proc.ExitCode
}

if ($code -ne 0 -and $code -ne 3010 -and $code -ne 1641) {
    Write-Err ('Installer exited with code {0}' -f $code)
    Write-Host '  1603 = setup failed; 5100 = not supported on this OS (wrong version).'
    exit 4
}
if ($code -eq 3010 -or $code -eq 1641) { Write-Warn2 'A reboot is required to finish the install.' }

# ---------------------------------------------------------------- Verify
Start-Sleep -Seconds 2
if ($Browser -eq 'chrome') {
    $installed = Get-ChromeVersion
    if ($installed) {
        Write-Ok ('Chrome {0} installed' -f $installed)
        if ((Get-MajorVersion $installed) -gt $ChromeLastVersion) {
            Write-Err ('Chrome {0} will not run on this OS. Reinstall {1}.x.' -f $installed, $ChromeLastVersion)
            exit 5
        }
    } else {
        Write-Err 'Chrome is not registered after the install.'
        exit 5
    }
} else {
    $installed = Get-FirefoxVersion
    if ($installed) {
        Write-Ok ('Firefox {0} installed' -f $installed)
    } else {
        Write-Err 'Firefox is not present after the install.'
        exit 5
    }
}

Write-Host ''
Write-Host 'Next:'
Write-Host '  1. Run Deploy-NoUpload.ps1 (needs PowerShell 3.0+ / WMF 5.1 on Windows 7).'
Write-Host '  2. Reboot, log in as a standard user, run Verify-NoUpload.ps1.'
Write-Host ''
exit 0
