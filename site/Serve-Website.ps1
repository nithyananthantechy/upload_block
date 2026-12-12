<#
.SYNOPSIS
    Serves the No-Upload Lockdown website from this folder.

.DESCRIPTION
    Minimal dependency-free static web server (TcpListener, no URL ACL, no admin needed).
    Serves index.html, assets and the downloads folder on http://localhost:<port>/.

.EXAMPLE
    .\Serve-Website.ps1

.EXAMPLE
    .\Serve-Website.ps1 -Port 9000 -NoBrowser
#>
[CmdletBinding()]
param(
    [int]$Port = 8080,
    [string]$Root,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
}

if (-not (Test-Path -LiteralPath (Join-Path $Root 'index.html'))) {
    throw ('index.html not found in {0}. Run build-site.ps1 first.' -f $Root)
}

$rootFull = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\')

$mime = @{
    '.html' = 'text/html; charset=utf-8'
    '.htm'  = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.md'   = 'text/plain; charset=utf-8'
    '.txt'  = 'text/plain; charset=utf-8'
    '.ps1'  = 'text/plain; charset=utf-8'
    '.zip'  = 'application/zip'
    '.crx'  = 'application/x-chrome-extension'
    '.pem'  = 'application/x-pem-file'
    '.svg'  = 'image/svg+xml'
    '.png'  = 'image/png'
    '.ico'  = 'image/x-icon'
}

$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
try {
    $listener.Start()
} catch {
    throw ('Could not listen on port {0}. Try -Port 8081. {1}' -f $Port, $_.Exception.Message)
}

$url = 'http://localhost:{0}/' -f $Port
Write-Host ''
Write-Host ('Serving {0}' -f $rootFull) -ForegroundColor DarkGray
Write-Host ('Open    {0}' -f $url) -ForegroundColor Green
Write-Host 'Press Ctrl+C to stop.' -ForegroundColor DarkGray
Write-Host ''

if (-not $NoBrowser) {
    try { Start-Process $url | Out-Null } catch { }
}

function Send-Response {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$StatusCode,
        [string]$StatusText,
        [string]$ContentType,
        [byte[]]$Body,
        [bool]$HeadOnly
    )
    $header = "HTTP/1.1 $StatusCode $StatusText`r`n" +
              "Content-Type: $ContentType`r`n" +
              "Content-Length: $($Body.Length)`r`n" +
              "Cache-Control: no-store`r`n" +
              "Connection: close`r`n" +
              "X-Content-Type-Options: nosniff`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    if (-not $HeadOnly) {
        $Stream.Write($Body, 0, $Body.Length)
    }
    $Stream.Flush()
}

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 5000
            $stream = $client.GetStream()
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 2048, $true)

            $requestLine = $reader.ReadLine()
            if ([string]::IsNullOrWhiteSpace($requestLine)) { continue }

            # Drain request headers.
            while ($true) {
                $line = $reader.ReadLine()
                if ($null -eq $line -or $line -eq '') { break }
            }

            $parts  = $requestLine.Split(' ')
            $method = $parts[0].ToUpperInvariant()
            $rawPath = if ($parts.Length -ge 2) { $parts[1] } else { '/' }

            if ($method -ne 'GET' -and $method -ne 'HEAD') {
                $body = [System.Text.Encoding]::UTF8.GetBytes('Method Not Allowed')
                Send-Response -Stream $stream -StatusCode 405 -StatusText 'Method Not Allowed' -ContentType 'text/plain; charset=utf-8' -Body $body -HeadOnly $false
                continue
            }

            $pathOnly = ($rawPath -split '\?', 2)[0]
            $decoded  = [System.Uri]::UnescapeDataString($pathOnly)
            if ($decoded -eq '/' -or $decoded -eq '') { $decoded = '/index.html' }

            $relative = $decoded.TrimStart('/') -replace '/', '\'
            $full = [System.IO.Path]::GetFullPath((Join-Path $rootFull $relative))

            if (-not $full.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase) -and
                $full -ne $rootFull) {
                $body = [System.Text.Encoding]::UTF8.GetBytes('Forbidden')
                Send-Response -Stream $stream -StatusCode 403 -StatusText 'Forbidden' -ContentType 'text/plain; charset=utf-8' -Body $body -HeadOnly ($method -eq 'HEAD')
                continue
            }

            if (Test-Path -LiteralPath $full -PathType Container) {
                $full = Join-Path $full 'index.html'
            }

            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
                $body = [System.Text.Encoding]::UTF8.GetBytes('404 Not Found')
                Send-Response -Stream $stream -StatusCode 404 -StatusText 'Not Found' -ContentType 'text/plain; charset=utf-8' -Body $body -HeadOnly ($method -eq 'HEAD')
                continue
            }

            $extension = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
            $contentType = if ($mime.ContainsKey($extension)) { $mime[$extension] } else { 'application/octet-stream' }
            $body = [System.IO.File]::ReadAllBytes($full)
            Send-Response -Stream $stream -StatusCode 200 -StatusText 'OK' -ContentType $contentType -Body $body -HeadOnly ($method -eq 'HEAD')
        } catch {
            Write-Host ('Request error: {0}' -f $_.Exception.Message) -ForegroundColor DarkYellow
        } finally {
            $client.Close()
        }
    }
} finally {
    $listener.Stop()
    Write-Host ''
    Write-Host 'Server stopped.' -ForegroundColor DarkGray
}
