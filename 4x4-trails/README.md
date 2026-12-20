# 4x4 Trail Log

A small, offline-friendly trail documentation system. One folder per trail (data + notes + GPS track + photos),
a build script that merges everything into one data file, and a single-page map viewer.

No server, no database, no build tooling beyond PowerShell. Everything is plain text/GPX/GeoJSON, so it diffs well in git and loads in GIS tools.

## Open the viewer

Double-click **`index.html`** (works from `file://`). It shows:

- Map (Esri Topo / Esri Imagery / OpenTopoMap / OpenStreetMap switcher, top-right) with every trail's track colored by difficulty
- Sidebar cards with search, filters (difficulty / status / area), and sorting
- Click a card or a track: zoom + details (facts, requirements, hazards, elevation profile, photos, videos, notes, GPX download)

Leaflet is vendored in `vendor\leaflet\`, so the UI works offline; only map *tiles* need internet.
If a browser blocks OpenStreetMap tiles on `file://` (no Referer), use another basemap or run `tools\serve.ps1` and open http://localhost:8080/.

## Add a trail

```powershell
powershell -ExecutionPolicy Bypass -File C:\docs\4x4-trails\tools\new-trail.ps1
```

Prompts for name, area, county, state, date, difficulty, status; creates `trails\<yyyy-mm-dd>-<slug>\` from the template and rebuilds.
Non-interactive:

```powershell
powershell -ExecutionPolicy Bypass -File C:\docs\4x4-trails\tools\new-trail.ps1 -Name "Trail Name" -Area "Region" -County "County" -State CO -Date 2026-09-12 -Difficulty 3 -Gpx C:\path\to\track.gpx
```

Then:

1. Edit `trail.json` (facts) and `notes.md` (write-up) in the new folder.
2. Drop `track.gpx` in the folder (if you did not pass `-Gpx`) and photos in `photos\`.
3. Re-run the build: `powershell -ExecutionPolicy Bypass -File C:\docs\4x4-trails\tools\build.ps1`
4. Refresh `index.html`.

Delete the sample: remove `trails\example-trail` and re-run the build.

## Layout

```
4x4-trails\
  index.html            viewer (Leaflet map + cards + filters)
  trails.js             GENERATED  window.TRAILS = [...]  (loaded by index.html via <script>)
  trails.geojson        GENERATED  FeatureCollection (LineString per trail, Point if no track) for GIS tools
  README.md
  tools\
    new-trail.ps1       scaffold a trail from the template (+ build)
    build.ps1           scan trails\*\trail.json (+ track.gpx, notes.md, photos\) -> trails.js + trails.geojson
    serve.ps1           optional localhost web server
  templates\trail-template\   trail.json, notes.md, photos\, track.gpx.README.txt
  trails\
    example-trail\      EXAMPLE (delete me): placeholder data + fake GPX near Windsor, CO
    2026-09-12-some-trail\
      trail.json  notes.md  track.gpx  photos\
  vendor\leaflet\       Leaflet 1.9.4 (BSD-2)
```

Edit `trail.json` / `notes.md` / `track.gpx`; **never hand-edit** `trails.js` or `trails.geojson` (they are overwritten by the build).

## What the build computes from `track.gpx`

Distance (km + mi, haversine), elevation gain/loss (3 m hysteresis to ignore GPS noise), highest/lowest point,
start point (unless you set `startCoords`), and a simplified track (Douglas-Peucker, max ~1200 points) embedded for the map.
`distanceMi` in `trail.json` wins when it is set (GPX length is shown separately as `trackDistanceMi`); leave it `null` to use the GPX distance. Multi-track GPX files (side spurs) are kept as separate segments. Without a GPX, your manual `distanceMi` and `startCoords` are used.
`trail.json` is never modified. Photos found in `photos\` are added automatically.

## `trail.json` fields

| Field | Type | Notes |
|---|---|---|
| `name`, `slug` | string | slug = folder name for scaffolded trails; used as the viewer link `index.html#<slug>` |
| `example` | bool | `true` shows an EXAMPLE badge and excludes it from header stats |
| `status` | `planned` / `driven` / `revisit` / `avoid` | |
| `region` | string | broad region (e.g. Northern Front Range, Central Mountains, San Juans) - drives the region filter |
| `area`, `county`, `state` | string | `area` drives the area filter |
| `dateDriven` | `yyyy-mm-dd` | |
| `difficulty` | 1-5 or `null` | see scale below; `difficultyScaleNote` carries the scale text |
| `distanceMi`, `durationHrs`, `highestPointFt` | number/null | distance and highest point are filled from GPX when available |
| `surface` | string[] | e.g. `["dirt","rock","sand","mud","snow"]` |
| `season`, `closures`, `permits`, `fees`, `landManager` | string | landManager e.g. USFS / BLM / State / Private |
| `requires` | string[] | e.g. `["high clearance","4LO","lockers","winch"]` |
| `vehicle`, `airDownPsi` | string / number | |
| `hazards` | string[] | |
| `recoveryNotes`, `campsites`, `cellCoverage` | string | |
| `wouldReturn` | bool/null | |
| `rating` | 1-5 or `null` | |
| `tags` | string[] | |
| `media.photos` | (string \| `{path,caption}`)[] | relative to the trail folder; `photos\` is auto-scanned too |
| `media.videos` | (string \| `{path,title}`)[] | relative path, absolute path (`C:\\Pictures\\Robert\\IMG_0229.mp4` - escape backslashes in JSON, or use `C:/Pictures/...`) or URL |
| `startCoords` | `{lat, lon}` | optional override |
| `trackSource` | string | where `track.gpx` came from (e.g. your recording, 4X4Explore download) |
| `links` | `{title,url}`[] | |

### Difficulty scale (personal, edit to taste)

1. Graded dirt road, any AWD
2. Rough / washboard / ruts, high clearance
3. Moderate 4x4: rocks and steps, 4LO helpful
4. Difficult: lockers, spotter, line choice needed
5. Extreme: built rig, winch, recovery gear

## Planned trails library

25 well-known Colorado trails were added as `planned` (plain slugs, no date prefix) with facts from 4X4Explore, USFS MVUM, USFS/NPS/county pages. Their `track.gpx` files are 4X4Explore's public GPX downloads (their drives, not yours) - see `trackSource`. When you drive one, set `status` to `driven` and `dateDriven`, and swap in your own GPX if you record one.

## Tips

- **Your footage:** dirt Jeep clips live in `C:\Pictures\Robert` (e.g. `IMG_0229`, `IMG_0231`, `IMG_0246`, `IMG_0248`, `IMG_0323`, `IMG_7829`). When you know which trail a clip belongs to, add it under that trail's `media.videos`, e.g. `"C:/Pictures/Robert/IMG_0229.mp4"`. Videos are not copied; the viewer plays them from there.
- **GIS:** `trails.geojson` loads straight into ArcGIS Pro (JSON To Features), QGIS, or geojson.io. Each trail's `track.gpx` works with ArcGIS "GPX To Features". Properties include everything in `trail.json` plus computed distance/elevation.
- **GPS tracks:** record with Gaia GPS / onX Offroad / OsmAnd / Garmin / a watch and export GPX.
- **Backup / history:** `git init` in this folder works well (everything is text apart from photos).
- **Deep link:** `index.html#2026-09-12-some-trail` opens straight to a trail.
