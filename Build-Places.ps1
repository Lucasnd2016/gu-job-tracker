<#
  Build-Places.ps1
  Turns the US Census Bureau "Gazetteer" places file (public domain) into the compact
  place list the tracker uses for the distance filter: data\places.js

  Source: https://www2.census.gov/geo/docs/maps-data/data/gazetteer/  (…_Gaz_place_national.zip)
  Run:    powershell -ExecutionPolicy Bypass -File .\Build-Places.ps1 -Source <path to the unzipped .txt>
#>
param([Parameter(Mandatory)] [string]$Source)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8 = New-Object System.Text.UTF8Encoding($false)

# "Abbeville city", "Clarksburg CDP", "Nashville-Davidson metropolitan government (balance)" -> plain place name
$suffix = '\s+(city and borough|consolidated government.*|unified government.*|metropolitan government.*|urban county|' +
          'city|town|village|CDP|borough|municipality|comunidad|zona urbana|plantation|corporation)$'

$best = @{}   # "name|ST" -> @(name, ST, lat, lon, area); keep the larger place when a name repeats in a state
$lines = [IO.File]::ReadAllLines($Source, $utf8)
$hdr = $lines[0] -split "`t" | ForEach-Object { $_.Trim() }
$iSt = [Array]::IndexOf($hdr, 'USPS'); $iName = [Array]::IndexOf($hdr, 'NAME'); $iLand = [Array]::IndexOf($hdr, 'ALAND')
$iLat = [Array]::IndexOf($hdr, 'INTPTLAT'); $iLon = [Array]::IndexOf($hdr, 'INTPTLONG')
foreach ($line in ($lines | Select-Object -Skip 1)) {
  $c = $line -split "`t"
  if ($c.Count -le $iLon) { continue }
  $name = (($c[$iName].Trim() -replace '\s*\(balance\)', '') -replace $suffix, '').Trim()
  $st = $c[$iSt].Trim()
  if (-not $name -or $st -notmatch '^[A-Z]{2}$') { continue }
  $lat = [double]$c[$iLat].Trim(); $lon = [double]$c[$iLon].Trim(); $area = [double]$c[$iLand].Trim()
  $k = "$($name.ToLower())|$st"
  if (-not $best.ContainsKey($k) -or $best[$k][4] -lt $area) { $best[$k] = @($name, $st, [Math]::Round($lat, 4), [Math]::Round($lon, 4), $area) }
}
# census "internal points" that sit far from where people work (San Francisco's includes the Farallon Islands)
$fix = @{ 'san francisco|CA' = @(37.7749, -122.4194) }
foreach ($k in $fix.Keys) { if ($best.ContainsKey($k)) { $best[$k][2] = $fix[$k][0]; $best[$k][3] = $fix[$k][1] } }

$rows = $best.Values | Sort-Object { $_[1] }, { $_[0] } | ForEach-Object {
  # [name, state, lat, lon, land area in km2] - area lets the tracker pick the main city when a posting gives no state
  '["' + ($_[0] -replace '\\', '\\' -replace '"', '\"') + '","' + $_[1] + '",' + $_[2].ToString([Globalization.CultureInfo]::InvariantCulture) + ',' + $_[3].ToString([Globalization.CultureInfo]::InvariantCulture) + ',' + [int]($_[4] / 1e6) + ']'
}
$dataDir = Join-Path $root 'data'; if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory $dataDir | Out-Null }
[IO.File]::WriteAllText((Join-Path $dataDir 'places.js'), "window.PLACES = [`n" + ($rows -join ",`n") + "`n];", $utf8)
Write-Host "Wrote $($rows.Count) places to data\places.js"
