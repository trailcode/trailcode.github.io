<#
.SYNOPSIS
  OPTIONAL tiny local web server (http://localhost:8080/) for the viewer. Not required - index.html works via double-click.
  Use it if a browser blocks something on file:// (e.g. OpenStreetMap tiles want a Referer) or for video seeking.
#>
[CmdletBinding()]
param([int]$Port = 8080, [switch]$Open)
$Root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$mime = @{
    '.html' = 'text/html; charset=utf-8'; '.js' = 'application/javascript; charset=utf-8'; '.css' = 'text/css'
    '.json' = 'application/json'; '.geojson' = 'application/geo+json'; '.gpx' = 'application/gpx+xml'
    '.md' = 'text/plain; charset=utf-8'; '.txt' = 'text/plain; charset=utf-8'
    '.png' = 'image/png'; '.jpg' = 'image/jpeg'; '.jpeg' = 'image/jpeg'; '.gif' = 'image/gif'; '.webp' = 'image/webp'
    '.mp4' = 'video/mp4'; '.mov' = 'video/quicktime'; '.webm' = 'video/webm'
}
$l = New-Object System.Net.HttpListener
$l.Prefixes.Add("http://localhost:$Port/")
$l.Start()
Write-Host "Serving $Root at http://localhost:$Port/  (Ctrl+C to stop)" -ForegroundColor Green
if ($Open) { Start-Process "http://localhost:$Port/index.html" }
try {
    while ($l.IsListening) {
        $task = $l.GetContextAsync()
        while (-not $task.AsyncWaitHandle.WaitOne(250)) { }
        $ctx = $task.Result
        try {
            $rel = [System.Uri]::UnescapeDataString($ctx.Request.Url.AbsolutePath.TrimStart('/'))
            if (-not $rel) { $rel = 'index.html' }
            $full = [System.IO.Path]::GetFullPath((Join-Path $Root $rel))
            if (-not $full.StartsWith($Root) -or -not (Test-Path $full -PathType Leaf)) {
                $ctx.Response.StatusCode = 404
            } else {
                $ext = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
                $ctx.Response.ContentType = $(if ($mime.ContainsKey($ext)) { $mime[$ext] } else { 'application/octet-stream' })
                $bytes = [System.IO.File]::ReadAllBytes($full)
                $ctx.Response.ContentLength64 = $bytes.Length
                $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            }
        } catch { $ctx.Response.StatusCode = 500 }
        finally { $ctx.Response.Close() }
    }
} finally { $l.Stop() }
