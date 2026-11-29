<#
  Convert-PdfJs.ps1
  Turns Mozilla's pdf.js (pdfjs-dist, files pdf.min.mjs + pdf.worker.min.mjs, Apache-2.0, see LICENSE)
  into plain <script> files, so the dashboard can read PDF resumes both on the website and when
  dashboard.html is opened straight from the folder (browsers don't load modules from file://).
  The reader then runs on the page itself (no separate worker), which is fine for a 1-3 page resume.

  To update pdf.js: download the two .mjs files from the pdfjs-dist package into this folder, then run
    powershell -ExecutionPolicy Bypass -File .\lib\pdfjs\Convert-PdfJs.ps1
#>
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Convert-One($src, $dst, $globalName) {
  $t = [IO.File]::ReadAllText((Join-Path $dir $src), $utf8)
  $i = $t.LastIndexOf('export{')
  if ($i -lt 0) { throw "$src : no export statement found (pdf.js format changed?)" }
  $j = $t.IndexOf('}', $i)
  $names = $t.Substring($i + 7, $j - $i - 7) -split ','
  $pairs = foreach ($n in $names) { $n = $n.Trim(); if (-not $n) { continue }; if ($n -match '^(\S+)\s+as\s+(\S+)$') { "$($matches[2]):$($matches[1])" } else { "$($n):$($n)" } }
  $body = $t.Substring(0, $i) + $t.Substring($j + 1).TrimStart(';')
  # import.meta only appears in code paths for Node.js / optional image decoders; give it a harmless value
  $body = $body -replace 'import\.meta\.url', '(globalThis.__pdfjsBase||location.href)'
  if ($body -match 'import\.meta') { throw "$src : unexpected import.meta use" }
  $out = "/* pdf.js (pdfjs-dist) by Mozilla, Apache-2.0 - see LICENSE. Wrapped as a classic script by Convert-PdfJs.ps1 */`n" +
         "globalThis.$globalName = (async function () {`n`"use strict`";`n" + $body + "`nreturn {" + ($pairs -join ',') + "};`n})();`n"
  [IO.File]::WriteAllText((Join-Path $dir $dst), $out, $utf8)
  "{0} -> {1} ({2:n0} KB, {3} exports)" -f $src, $dst, ((Get-Item (Join-Path $dir $dst)).Length / 1KB), @($pairs).Count
}
Convert-One 'pdf.worker.min.mjs' 'pdf.worker.classic.js' 'pdfjsWorkerReady'
Convert-One 'pdf.min.mjs'        'pdf.classic.js'        'pdfjsLibReady'
