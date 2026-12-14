<#
.SYNOPSIS
    Rebuilds the website's downloads folder from the kit.

.DESCRIPTION
    Copies every kit file (excluding site\) into site\downloads, creates
    NoUploadLockdown.zip, and writes downloads\manifest.json with the SHA-256 and sizes
    that index.html displays.

.EXAMPLE
    .\build-site.ps1
#>
[CmdletBinding()]
param(
    [string]$SiteDir
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($SiteDir)) {
    $SiteDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
}

$SiteDir  = (Resolve-Path -LiteralPath $SiteDir).Path
$KitRoot  = Split-Path -Parent $SiteDir
$Downloads = Join-Path $SiteDir 'downloads'

Write-Host ('Kit root : {0}' -f $KitRoot)
Write-Host ('Site dir : {0}' -f $SiteDir)

# ---------------------------------------------------------------------------
# Guard: every platform script must carry the canonical blocklist.
# ---------------------------------------------------------------------------
function Test-BlocklistParity {
    param([string]$Root)

    $canonicalFile = Join-Path $Root 'shared\blocked-hosts.txt'
    if (-not (Test-Path -LiteralPath $canonicalFile)) {
        throw ('Missing canonical blocklist: {0}' -f $canonicalFile)
    }

    $hosts = @(Get-Content -LiteralPath $canonicalFile -Encoding UTF8 |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -and -not $_.StartsWith('#') })

    $targets = @(
        @{ Path = 'Deploy-NoUpload.ps1';        Style = 'quoted' },
        @{ Path = 'linux\block-uploads.sh';     Style = 'line'   },
        @{ Path = 'macos\block-uploads.sh';     Style = 'line'   }
    )

    foreach ($target in $targets) {
        $full = Join-Path $Root $target.Path
        if (-not (Test-Path -LiteralPath $full)) {
            throw ('Blocklist target not found: {0}' -f $full)
        }
        $text = Get-Content -LiteralPath $full -Raw -Encoding UTF8
        $lines = @($text -split "`r?`n" | ForEach-Object { $_.Trim() })
        $missing = @()
        foreach ($blockHost in $hosts) {
            if ($target.Style -eq 'quoted') {
                if (-not $text.Contains("'$blockHost'")) { $missing += $blockHost }
            } elseif ($lines -notcontains $blockHost) {
                $missing += $blockHost
            }
        }
        if ($missing.Count -gt 0) {
            throw ('{0} is missing {1} host(s) from shared\blocked-hosts.txt: {2}' -f `
                $target.Path, $missing.Count, ($missing -join ', '))
        }
        Write-Host ('Blocklist OK: {0} ({1} hosts)' -f $target.Path, $hosts.Count)
    }
}

Test-BlocklistParity -Root $KitRoot

# Collect kit files: never the site folder, git metadata or secrets.
$skipRoots = @(
    $SiteDir,
    (Join-Path $KitRoot '.git'),
    (Join-Path $KitRoot '.github')
) | ForEach-Object { $_.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar }

$skipNames = @('*.pem', '*.pfx', '*.log', 'journal*.json', 'firefox-policies.backup.json', 'firefox.marker.json', '.gitignore', '.gitattributes', 'vercel.json')

$files = @(Get-ChildItem -LiteralPath $KitRoot -Recurse -File -Force | Where-Object {
    $candidate = $_
    $skip = $false
    foreach ($root in $skipRoots) {
        if ($candidate.FullName.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            $skip = $true
            break
        }
    }
    if (-not $skip) {
        foreach ($pattern in $skipNames) {
            if ($candidate.Name -like $pattern) { $skip = $true; break }
        }
    }
    -not $skip
})

if ($files.Count -eq 0) { throw 'No kit files found. Is build-site.ps1 inside the kit folder?' }

if (Test-Path -LiteralPath $Downloads) {
    Remove-Item -LiteralPath $Downloads -Recurse -Force
}
New-Item -ItemType Directory -Path $Downloads -Force | Out-Null

function Get-RelativePath {
    param([string]$Base, [string]$FullName)
    return $FullName.Substring($Base.Length).TrimStart('\', '/')
}

foreach ($file in $files) {
    $relative = Get-RelativePath -Base $KitRoot -FullName $file.FullName
    $destination = Join-Path $Downloads $relative
    $parent = Split-Path -Parent $destination
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
}

# Zip with .NET so entry names use forward slashes and site\ is excluded.
$zipPath = Join-Path $Downloads 'NoUploadLockdown.zip'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$archive = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($file in $files) {
        $relative = (Get-RelativePath -Base $KitRoot -FullName $file.FullName) -replace '\\', '/'
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $archive, $file.FullName, $relative,
            [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally {
    $archive.Dispose()
}

$sha256 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
$zipItem = Get-Item -LiteralPath $zipPath

$fileList = foreach ($file in $files) {
    [ordered]@{
        path = ((Get-RelativePath -Base $KitRoot -FullName $file.FullName) -replace '\\', '/')
        size = $file.Length
    }
}

$manifest = [ordered]@{
    name      = 'NoUploadLockdown'
    version   = '1.1.0'
    generated = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    zip       = 'NoUploadLockdown.zip'
    sizeBytes = $zipItem.Length
    sha256    = $sha256
    files     = @($fileList)
}

$manifestJson = $manifest | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText((Join-Path $Downloads 'manifest.json'), $manifestJson, (New-Object System.Text.UTF8Encoding($false)))

Write-Host ''
Write-Host ('Files copied : {0}' -f $files.Count)
Write-Host ('Zip created  : {0} ({1:N0} bytes)' -f $zipPath, $zipItem.Length)
Write-Host ('SHA-256      : {0}' -f $sha256)
Write-Host ''
Write-Host 'Run .\Serve-Website.ps1 to open the site.' -ForegroundColor Green
