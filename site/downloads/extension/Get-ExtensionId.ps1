<#
.SYNOPSIS
    Derives the Chrome/Edge extension ID from a packed extension's .pem private key.

.DESCRIPTION
    Chrome builds a CRX ID from the SHA-256 of the DER-encoded SubjectPublicKeyInfo,
    using the first 16 bytes and mapping each hex digit 0-f to the letters a-p.

    Needs either:
      * openssl on PATH (Git for Windows, OpenSSL), or
      * PowerShell 7+ (.NET 5+ RSA.ImportFromPem / ExportSubjectPublicKeyInfo)

.PARAMETER PemPath
    Path to the .pem file produced by chrome://extensions -> Pack extension.

.EXAMPLE
    .\Get-ExtensionId.ps1 -PemPath .\extension.pem
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$PemPath
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $PemPath)) {
    throw ('PEM file not found: {0}' -f $PemPath)
}

function Convert-HexToExtensionId {
    param([string]$Hex)
    if ($Hex.Length -lt 32) { throw 'Hash is too short to build an extension ID.' }
    $short = $Hex.Substring(0, 32).ToLowerInvariant()
    return (-join ($short.ToCharArray() | ForEach-Object {
        [char](97 + [Convert]::ToInt32([string]$_, 16))
    }))
}

$der = $null

$openssl = Get-Command openssl -ErrorAction SilentlyContinue
if ($openssl) {
    $temp = Join-Path $env:TEMP ('extpub-{0}.der' -f [guid]::NewGuid().ToString('N'))
    try {
        & $openssl.Source pkey -in $PemPath -pubout -outform DER -out $temp 2>$null
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $temp)) {
            throw 'openssl could not read the private key.'
        }
        $der = [System.IO.File]::ReadAllBytes($temp)
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    }
} elseif ($PSVersionTable.PSVersion.Major -ge 7) {
    $rsa = [System.Security.Cryptography.RSA]::Create()
    try {
        $rsa.ImportFromPem((Get-Content -Raw -LiteralPath $PemPath))
        $der = $rsa.ExportSubjectPublicKeyInfo()
    } finally {
        $rsa.Dispose()
    }
} else {
    throw 'Neither openssl nor PowerShell 7+ is available. Install Git for Windows (openssl) or run this in PowerShell 7.'
}

$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    $hash = $sha.ComputeHash($der)
} finally {
    $sha.Dispose()
}

$hex = -join ($hash | ForEach-Object { $_.ToString('x2') })
$id = Convert-HexToExtensionId -Hex $hex

Write-Host ''
Write-Host ('Extension ID: {0}' -f $id) -ForegroundColor Green
Write-Host ''
Write-Host 'Use it with the deploy script:'
Write-Host ('  .\Deploy-NoUpload.ps1 -ExtensionId {0} -ExtensionUpdateUrl https://intranet.example.local/ext/update.xml' -f $id)
