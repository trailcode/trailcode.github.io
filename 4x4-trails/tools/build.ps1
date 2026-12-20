<#
.SYNOPSIS
  Builds trails.js and trails.geojson from trails\*\trail.json (+ track.gpx, notes.md, photos\).
.DESCRIPTION
  Run any time you add or edit a trail:   powershell -ExecutionPolicy Bypass -File C:\docs\4x4-trails\tools\build.ps1
  - Reads every trails\<folder>\trail.json
  - If track.gpx exists: computes track distance (km + mi), elevation gain/loss, start point, highest/lowest point
    and embeds simplified [lat, lon, ele_m] coordinates per track segment for the map.
    distanceMi in trail.json wins when set; otherwise the GPX distance is used.
  - Embeds notes.md text, auto-discovers photos\*.jpg/png/webp/gif.
  - Writes trails.js (window.TRAILS = [...], works from file://) and trails.geojson (GIS-friendly mirror).
  trail.json files are never modified.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$Root      = Split-Path -Parent $PSScriptRoot
$TrailsDir = Join-Path $Root 'trails'
$inv       = [System.Globalization.CultureInfo]::InvariantCulture
$utf8      = New-Object System.Text.UTF8Encoding($false)
$MaxTrackPoints = 1200

function Get-Haversine([double]$lat1, [double]$lon1, [double]$lat2, [double]$lon2) {
    $R  = 6371008.8
    $p1 = $lat1 * [math]::PI / 180.0
    $p2 = $lat2 * [math]::PI / 180.0
    $dp = ($lat2 - $lat1) * [math]::PI / 180.0
    $dl = ($lon2 - $lon1) * [math]::PI / 180.0
    $a  = [math]::Sin($dp / 2) * [math]::Sin($dp / 2) + [math]::Cos($p1) * [math]::Cos($p2) * [math]::Sin($dl / 2) * [math]::Sin($dl / 2)
    return 2.0 * $R * [math]::Atan2([math]::Sqrt($a), [math]::Sqrt(1.0 - $a))
}

function Read-GpxSegments([string]$path) {
    # Returns one entry per <trkseg> (or one route) with Lat/Lon/Ele arrays
    $xml = New-Object System.Xml.XmlDocument
    $xml.XmlResolver = $null
    $xml.Load($path)
    $segNodes = @($xml.SelectNodes("//*[local-name()='trkseg']"))
    $groups = New-Object System.Collections.Generic.List[object]
    foreach ($sn in $segNodes) { $groups.Add(@($sn.SelectNodes("*[local-name()='trkpt']"))) }
    if ($groups.Count -eq 0) {
        foreach ($rn in @($xml.SelectNodes("//*[local-name()='rte']"))) { $groups.Add(@($rn.SelectNodes("*[local-name()='rtept']"))) }
    }
    $segs = New-Object System.Collections.Generic.List[object]
    foreach ($nodes in $groups) {
        $lat = New-Object 'System.Collections.Generic.List[double]'
        $lon = New-Object 'System.Collections.Generic.List[double]'
        $ele = New-Object 'System.Collections.Generic.List[double]'
        foreach ($n in $nodes) {
            $la = [double]::Parse($n.GetAttribute('lat'), $inv)
            $lo = [double]::Parse($n.GetAttribute('lon'), $inv)
            $e  = [double]::NaN
            foreach ($c in $n.ChildNodes) {
                if ($c.LocalName -eq 'ele') {
                    $tmp = 0.0
                    if ([double]::TryParse($c.InnerText.Trim(), [System.Globalization.NumberStyles]::Float, $inv, [ref]$tmp)) { $e = $tmp }
                }
            }
            $lat.Add($la); $lon.Add($lo); $ele.Add($e)
        }
        if ($lat.Count -ge 2) { $segs.Add([pscustomobject]@{ Lat = $lat.ToArray(); Lon = $lon.ToArray(); Ele = $ele.ToArray() }) }
    }
    return ,($segs.ToArray())
}

# Iterative Douglas-Peucker on planar (meters) coordinates; returns sorted kept indices
function Get-SimplifiedIndices([double[]]$xs, [double[]]$ys, [double]$tol) {
    $n = $xs.Length
    $keep = New-Object 'bool[]' $n
    $keep[0] = $true; $keep[$n - 1] = $true
    $stack = New-Object 'System.Collections.Generic.Stack[int[]]'
    $stack.Push([int[]]@(0, ($n - 1)))
    while ($stack.Count -gt 0) {
        $r = $stack.Pop(); $s = $r[0]; $e = $r[1]
        if (($e - $s) -lt 2) { continue }
        $dx = $xs[$e] - $xs[$s]; $dy = $ys[$e] - $ys[$s]
        $len = [math]::Sqrt($dx * $dx + $dy * $dy)
        $maxd = -1.0; $maxi = -1
        for ($i = $s + 1; $i -lt $e; $i++) {
            if ($len -eq 0) {
                $d = [math]::Sqrt(($xs[$i] - $xs[$s]) * ($xs[$i] - $xs[$s]) + ($ys[$i] - $ys[$s]) * ($ys[$i] - $ys[$s]))
            } else {
                $d = [math]::Abs($dy * ($xs[$i] - $xs[$s]) - $dx * ($ys[$i] - $ys[$s])) / $len
            }
            if ($d -gt $maxd) { $maxd = $d; $maxi = $i }
        }
        if ($maxd -gt $tol) {
            $keep[$maxi] = $true
            $stack.Push([int[]]@($s, $maxi))
            $stack.Push([int[]]@($maxi, $e))
        }
    }
    $out = New-Object 'System.Collections.Generic.List[int]'
    for ($i = 0; $i -lt $n; $i++) { if ($keep[$i]) { $out.Add($i) } }
    return $out.ToArray()
}

function Convert-MediaPath([string]$p, [string]$folder) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    $p = $p.Trim()
    if ($p -match '^(https?|file)://') { return $p }
    if ($p -match '^[A-Za-z]:[\\/]' -or $p.StartsWith('\\')) {
        $u = 'file:///' + ($p -replace '\\', '/')
    } else {
        $u = 'trails/' + $folder + '/' + (($p -replace '\\', '/') -replace '^\./', '')
    }
    return (($u -replace '%', '%25') -replace ' ', '%20' -replace '#', '%23')
}

function Fmt([double]$v, [string]$f) { return $v.ToString($f, $inv) }

if (-not (Test-Path $TrailsDir)) { New-Item -ItemType Directory -Path $TrailsDir | Out-Null }

$trailJson   = New-Object System.Collections.Generic.List[string]
$featureJson = New-Object System.Collections.Generic.List[string]
$summary     = New-Object System.Collections.Generic.List[object]
$warnings    = New-Object System.Collections.Generic.List[string]
$idx = 0

foreach ($dir in (Get-ChildItem -Path $TrailsDir -Directory | Sort-Object Name)) {
    $folder   = $dir.Name
    $jsonPath = Join-Path $dir.FullName 'trail.json'
    if (-not (Test-Path $jsonPath)) { $warnings.Add("${folder}: no trail.json - skipped"); continue }
    try {
        $t = [System.IO.File]::ReadAllText($jsonPath, $utf8) | ConvertFrom-Json
    } catch {
        $warnings.Add("${folder}: trail.json is not valid JSON - skipped ($($_.Exception.Message))"); continue
    }

    # --- basic fields / validation
    if (-not $t.name) { $warnings.Add("${folder}: missing name"); $t | Add-Member -NotePropertyName name -NotePropertyValue $folder -Force }
    if (-not $t.slug) { $t | Add-Member -NotePropertyName slug -NotePropertyValue $folder -Force }
    $t | Add-Member -NotePropertyName folder -NotePropertyValue $folder -Force
    if ($null -ne $t.difficulty -and ([int]$t.difficulty -lt 1 -or [int]$t.difficulty -gt 5)) { $warnings.Add("${folder}: difficulty should be 1-5") }
    if ($null -ne $t.rating -and ([double]$t.rating -lt 1 -or [double]$t.rating -gt 5)) { $warnings.Add("${folder}: rating should be 1-5") }
    if (-not $t.status) { $t | Add-Member -NotePropertyName status -NotePropertyValue 'driven' -Force }

    # --- notes.md
    $notesPath = Join-Path $dir.FullName 'notes.md'
    $notes = ''
    if (Test-Path $notesPath) {
        $notes = [System.IO.File]::ReadAllText($notesPath, $utf8)
        $notes = [regex]::Replace($notes, '(?s)<!--.*?-->', '')
        $notes = $notes.TrimStart([char]0xFEFF)
    }
    $t | Add-Member -NotePropertyName notes -NotePropertyValue $notes -Force
    $t | Add-Member -NotePropertyName notesUrl -NotePropertyValue (Convert-MediaPath "notes.md" $folder) -Force

    # --- media
    $photos = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    if ($t.media -and $t.media.photos) {
        foreach ($ph in @($t.media.photos)) {
            if ($ph -is [string]) { $pp = $ph; $cap = '' } else { $pp = [string]$ph.path; $cap = [string]$ph.caption }
            $u = Convert-MediaPath $pp $folder
            if ($u -and -not $seen.ContainsKey($u)) { $seen[$u] = 1; $photos.Add([pscustomobject]@{ url = $u; caption = $cap }) }
        }
    }
    $photoDir = Join-Path $dir.FullName 'photos'
    if (Test-Path $photoDir) {
        foreach ($f in (Get-ChildItem -Path $photoDir -File | Where-Object { $_.Extension -match '^\.(jpe?g|png|webp|gif)$' } | Sort-Object Name)) {
            $u = Convert-MediaPath ('photos/' + $f.Name) $folder
            if (-not $seen.ContainsKey($u)) { $seen[$u] = 1; $photos.Add([pscustomobject]@{ url = $u; caption = '' }) }
        }
    }
    $videos = New-Object System.Collections.Generic.List[object]
    if ($t.media -and $t.media.videos) {
        foreach ($v in @($t.media.videos)) {
            if ($v -is [string]) { $vp = $v; $vt = '' } else { $vp = [string]$v.path; $vt = [string]$v.title }
            $u = Convert-MediaPath $vp $folder
            if ($u) {
                if (-not $vt) { $vt = [System.IO.Path]::GetFileName(($vp -replace '\\', '/')) }
                $videos.Add([pscustomobject]@{ title = $vt; url = $u })
            }
        }
    }
    $t | Add-Member -NotePropertyName media -NotePropertyValue ([pscustomobject]@{ photos = $photos.ToArray(); videos = $videos.ToArray() }) -Force

    # --- GPX
    $gpxPath = Join-Path $dir.FullName 'track.gpx'
    $trackStr = '[]'
    $geomStr  = $null
    $hasTrack = $false
    $miles = $null; $gainFt = $null
    if (Test-Path $gpxPath) {
        try {
            $segs = Read-GpxSegments $gpxPath
            $totalPts = 0; foreach ($sg in $segs) { $totalPts += $sg.Lat.Length }
            if ($segs.Length -ge 1) {
                $dist = 0.0; $gain = 0.0; $loss = 0.0; $emin = [double]::NaN; $emax = [double]::NaN
                $segStrs = New-Object System.Collections.Generic.List[string]
                $geoStrs = New-Object System.Collections.Generic.List[string]
                $embedded = 0
                foreach ($g in $segs) {
                    $n = $g.Lat.Length
                    for ($i = 1; $i -lt $n; $i++) { $dist += (Get-Haversine $g.Lat[$i - 1] $g.Lon[$i - 1] $g.Lat[$i] $g.Lon[$i]) }
                    # elevation gain/loss with 3 m hysteresis; min/max
                    $ref = [double]::NaN
                    foreach ($e in $g.Ele) {
                        if ([double]::IsNaN($e)) { continue }
                        if ([double]::IsNaN($emin) -or $e -lt $emin) { $emin = $e }
                        if ([double]::IsNaN($emax) -or $e -gt $emax) { $emax = $e }
                        if ([double]::IsNaN($ref)) { $ref = $e; continue }
                        $d = $e - $ref
                        if ($d -ge 3.0) { $gain += $d; $ref = $e } elseif ($d -le -3.0) { $loss += -$d; $ref = $e }
                    }
                    # simplification (point budget shared across segments)
                    $budget = [math]::Max(40, [int]($MaxTrackPoints * $n / [math]::Max(1, $totalPts)))
                    $lat0 = $g.Lat[0]
                    $kx = 111320.0 * [math]::Cos($lat0 * [math]::PI / 180.0)
                    $ky = 110540.0
                    $xs = New-Object 'double[]' $n; $ys = New-Object 'double[]' $n
                    for ($i = 0; $i -lt $n; $i++) { $xs[$i] = $g.Lon[$i] * $kx; $ys[$i] = $g.Lat[$i] * $ky }
                    $pre = New-Object 'System.Collections.Generic.List[int]'
                    $pre.Add(0); $last = 0
                    for ($i = 1; $i -lt $n - 1; $i++) {
                        $dx = $xs[$i] - $xs[$last]; $dy = $ys[$i] - $ys[$last]
                        if (($dx * $dx + $dy * $dy) -ge 4.0) { $pre.Add($i); $last = $i }
                    }
                    $pre.Add($n - 1)
                    $pn = $pre.Count
                    $pxs = New-Object 'double[]' $pn; $pys = New-Object 'double[]' $pn
                    for ($i = 0; $i -lt $pn; $i++) { $pxs[$i] = $xs[$pre[$i]]; $pys[$i] = $ys[$pre[$i]] }
                    $tol = 4.0
                    $kept = Get-SimplifiedIndices $pxs $pys $tol
                    while ($kept.Length -gt $budget) { $tol = $tol * 1.6; $kept = Get-SimplifiedIndices $pxs $pys $tol }
                    $embedded += $kept.Length
                    $tp = New-Object System.Collections.Generic.List[string]
                    $gp = New-Object System.Collections.Generic.List[string]
                    foreach ($k in $kept) {
                        $oi = $pre[$k]
                        $la = Fmt $g.Lat[$oi] '0.00000'; $lo = Fmt $g.Lon[$oi] '0.00000'
                        if ([double]::IsNaN($g.Ele[$oi])) {
                            $tp.Add("[$la,$lo]"); $gp.Add("[$lo,$la]")
                        } else {
                            $el = Fmt $g.Ele[$oi] '0.0'
                            $tp.Add("[$la,$lo,$el]"); $gp.Add("[$lo,$la,$el]")
                        }
                    }
                    $segStrs.Add('[' + ($tp -join ',') + ']')
                    $geoStrs.Add('[' + ($gp -join ',') + ']')
                }
                # track is always a list of segments: [[[lat,lon,ele],...], ...]
                $trackStr = '[' + ($segStrs -join ',') + ']'
                if ($geoStrs.Count -eq 1) { $geomStr = '{"type":"LineString","coordinates":' + $geoStrs[0] + '}' }
                else { $geomStr = '{"type":"MultiLineString","coordinates":[' + ($geoStrs -join ',') + ']}' }
                $hasTrack = $true
                $trackMi = [math]::Round($dist / 1609.344, 2)
                $t | Add-Member -NotePropertyName trackDistanceMi -NotePropertyValue $trackMi -Force
                $t | Add-Member -NotePropertyName trackDistanceKm -NotePropertyValue ([math]::Round($dist / 1000.0, 2)) -Force
                $t | Add-Member -NotePropertyName trackSegments -NotePropertyValue $segs.Length -Force
                # trail.json distanceMi wins when set; otherwise use the GPX distance
                if ($null -eq $t.distanceMi) { $t | Add-Member -NotePropertyName distanceMi -NotePropertyValue $trackMi -Force }
                $miles = $t.distanceMi
                if (-not [double]::IsNaN($emin)) {
                    $gainFt = [math]::Round($gain * 3.28084, 0)
                    $t | Add-Member -NotePropertyName elevationGainFt -NotePropertyValue $gainFt -Force
                    $t | Add-Member -NotePropertyName elevationLossFt -NotePropertyValue ([math]::Round($loss * 3.28084, 0)) -Force
                    $t | Add-Member -NotePropertyName lowestPointFt -NotePropertyValue ([math]::Round($emin * 3.28084, 0)) -Force
                    if ($null -eq $t.highestPointFt) { $t | Add-Member -NotePropertyName highestPointFt -NotePropertyValue ([math]::Round($emax * 3.28084, 0)) -Force }
                }
                if (-not ($t.startCoords -and $null -ne $t.startCoords.lat -and $null -ne $t.startCoords.lon)) {
                    $t | Add-Member -NotePropertyName startCoords -NotePropertyValue ([pscustomobject]@{ lat = [math]::Round($segs[0].Lat[0], 6); lon = [math]::Round($segs[0].Lon[0], 6) }) -Force
                }
                $t | Add-Member -NotePropertyName trackPointsOriginal -NotePropertyValue $totalPts -Force
                $t | Add-Member -NotePropertyName trackPointsEmbedded -NotePropertyValue $embedded -Force
            } else {
                $warnings.Add("${folder}: track.gpx has fewer than 2 track points - ignored")
            }
        } catch {
            $warnings.Add("${folder}: could not parse track.gpx ($($_.Exception.Message))")
        }
    }
    if ($null -ne $t.distanceMi) {
        $t | Add-Member -NotePropertyName distanceKm -NotePropertyValue ([math]::Round([double]$t.distanceMi * 1.609344, 2)) -Force
    }
    $t | Add-Member -NotePropertyName hasTrack -NotePropertyValue $hasTrack -Force
    $t | Add-Member -NotePropertyName gpxUrl -NotePropertyValue $(if ($hasTrack) { Convert-MediaPath 'track.gpx' $folder } else { $null }) -Force

    # --- GeoJSON feature (properties without notes)
    $props = $t | Select-Object -Property * -ExcludeProperty notes, track
    $propsJson = $props | ConvertTo-Json -Depth 20 -Compress
    if (-not $geomStr) {
        if ($t.startCoords -and $null -ne $t.startCoords.lat -and $null -ne $t.startCoords.lon) {
            $geomStr = '{"type":"Point","coordinates":[' + (Fmt ([double]$t.startCoords.lon) '0.000000') + ',' + (Fmt ([double]$t.startCoords.lat) '0.000000') + ']}'
        } else { $geomStr = 'null' }
    }
    $featureJson.Add('{"type":"Feature","id":' + ($folder | ConvertTo-Json -Compress) + ',"properties":' + $propsJson + ',"geometry":' + $geomStr + '}')

    # --- trails.js entry (track embedded as raw JSON)
    $marker = "__TRACK_${idx}__"
    $t | Add-Member -NotePropertyName track -NotePropertyValue $marker -Force
    $js = $t | ConvertTo-Json -Depth 20 -Compress
    $js = $js.Replace('"' + $marker + '"', $trackStr)
    $trailJson.Add($js)
    $idx++

    $summary.Add([pscustomobject]@{
        Folder  = $folder
        Region  = $t.region
        Name    = $t.name
        Track   = $(if ($hasTrack) { 'yes' } else { 'no' })
        Miles   = $(if ($null -ne $t.distanceMi) { $t.distanceMi } else { '-' })
        GainFt  = $(if ($null -ne $gainFt) { $gainFt } else { '-' })
        Example = $(if ($t.example) { 'EXAMPLE' } else { '' })
    })
}

$stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
$jsText = "// AUTO-GENERATED by tools/build.ps1 on $stamp - do not edit. Edit trails/*/trail.json and re-run the build.`n" +
          "window.TRAILS_BUILT = `"$stamp`";`n" +
          "window.TRAILS = [`n" + ($trailJson -join ",`n") + "`n];`n"
[System.IO.File]::WriteAllText((Join-Path $Root 'trails.js'), $jsText, $utf8)

$gjText = '{"type":"FeatureCollection","name":"4x4-trails","generated":"' + $stamp + '","features":[' + "`n" + ($featureJson -join ",`n") + "`n]}`n"
[System.IO.File]::WriteAllText((Join-Path $Root 'trails.geojson'), $gjText, $utf8)

Write-Host ''
Write-Host "4x4-trails build complete: $($summary.Count) trail(s)" -ForegroundColor Green
if ($summary.Count -gt 0) { $summary | Format-Table -AutoSize | Out-String | Write-Host }
foreach ($w in $warnings) { Write-Host "WARNING: $w" -ForegroundColor Yellow }
Write-Host "  wrote $(Join-Path $Root 'trails.js')"
Write-Host "  wrote $(Join-Path $Root 'trails.geojson')"
Write-Host "  open  $(Join-Path $Root 'index.html')"
