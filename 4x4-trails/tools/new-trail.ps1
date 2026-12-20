<#
.SYNOPSIS
  Creates a new trail folder from templates\trail-template and rebuilds the viewer data.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File C:\docs\4x4-trails\tools\new-trail.ps1
  (prompts for the details)
.EXAMPLE
  .\new-trail.ps1 -Name "Black Bear Pass" -Area "San Juans" -County "San Miguel" -State CO -Date 2026-09-12 -Difficulty 4 -Gpx C:\Downloads\bbp.gpx
#>
[CmdletBinding()]
param(
    [string]$Name,
    [string]$Area,
    [string]$County,
    [string]$State,
    [string]$Date,
    [ValidateRange(0, 5)][int]$Difficulty = 0,
    [ValidateSet('planned', 'driven', 'revisit', 'avoid')][string]$Status,
    [string]$Gpx,
    [switch]$NoBuild,
    [switch]$Open
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Template = Join-Path $Root 'templates\trail-template'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$inv = [System.Globalization.CultureInfo]::InvariantCulture

function New-Slug([string]$s) {
    $s = [regex]::Replace($s.ToLowerInvariant(), '[^a-z0-9]+', '-').Trim('-')
    if (-not $s) { $s = 'trail' }
    return $s
}
function Esc-Json([string]$s) {
    if ($null -eq $s) { return '' }
    return ($s.Replace('\', '\\').Replace('"', '\"') -replace '[\r\n\t]+', ' ')
}

$interactive = [string]::IsNullOrWhiteSpace($Name)
if ($interactive) {
    $Name = Read-Host 'Trail name'
    if ([string]::IsNullOrWhiteSpace($Name)) { throw 'A trail name is required.' }
    if (-not $Area)   { $Area   = Read-Host 'Area / region (e.g. San Juan Mountains)' }
    if (-not $County) { $County = Read-Host 'County' }
    if (-not $State)  { $State  = Read-Host 'State [CO]' }
    if (-not $Date)   { $Date   = Read-Host 'Date driven yyyy-mm-dd [today]' }
    if ($Difficulty -eq 0) { $d = Read-Host 'Difficulty 1-5 (blank = unrated)'; if ($d -match '^[1-5]$') { $Difficulty = [int]$d } }
    if (-not $Status) { $s = Read-Host 'Status planned/driven/revisit/avoid [driven]'; if ($s) { $Status = $s } }
}
if (-not $State)  { $State = 'CO' }
if (-not $Status) { $Status = 'driven' }
if ($Date) {
    $dt = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Date, 'yyyy-MM-dd', $inv, [System.Globalization.DateTimeStyles]::None, [ref]$dt)) { throw "Date must be yyyy-MM-dd (got '$Date')." }
} else { $dt = Get-Date }
$dateStr = $dt.ToString('yyyy-MM-dd', $inv)

$slug = New-Slug $Name
$folderName = "$dateStr-$slug"
$dest = Join-Path $Root "trails\$folderName"
if (Test-Path $dest) { throw "Trail folder already exists: $dest" }
if (-not (Test-Path $Template)) { throw "Template not found: $Template" }
if (-not (Test-Path (Join-Path $Root 'trails'))) { New-Item -ItemType Directory -Path (Join-Path $Root 'trails') | Out-Null }

Copy-Item -Path $Template -Destination $dest -Recurse

$tokens = @{
    '{{NAME}}'   = (Esc-Json $Name)
    '{{SLUG}}'   = $folderName
    '{{AREA}}'   = (Esc-Json $Area)
    '{{COUNTY}}' = (Esc-Json $County)
    '{{STATE}}'  = (Esc-Json $State)
    '{{STATUS}}' = $Status
    '{{DATE}}'   = $(if ($Status -eq 'planned') { '' } else { $dateStr })
}
$diffText = $(if ($Difficulty -ge 1) { [string]$Difficulty } else { 'null' })
foreach ($file in @('trail.json', 'notes.md')) {
    $p = Join-Path $dest $file
    $txt = [System.IO.File]::ReadAllText($p, $utf8)
    foreach ($k in $tokens.Keys) { $txt = $txt.Replace($k, $tokens[$k]) }
    $txt = $txt.Replace('"{{DIFFICULTY}}"', $diffText)
    if ($file -eq 'notes.md') { $txt = $txt.Replace('{{NAME}}', $Name) }
    [System.IO.File]::WriteAllText($p, $txt, $utf8)
}

if ($Gpx) {
    if (-not (Test-Path $Gpx)) { Write-Warning "GPX not found: $Gpx (skipped)" }
    else {
        Copy-Item -Path $Gpx -Destination (Join-Path $dest 'track.gpx')
        Remove-Item -Path (Join-Path $dest 'track.gpx.README.txt') -ErrorAction SilentlyContinue
    }
}

Write-Host "Created $dest" -ForegroundColor Green
Write-Host '  - edit trail.json and notes.md, drop photos in photos\, and track.gpx in the folder'
Write-Host '  - then re-run tools\build.ps1 (or new-trail.ps1 already did if you did not pass -NoBuild)'
if (-not $NoBuild) { & (Join-Path $PSScriptRoot 'build.ps1') }
if ($Open) { Start-Process (Join-Path $Root 'index.html') }
