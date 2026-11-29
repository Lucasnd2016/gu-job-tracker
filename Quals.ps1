<#
  Quals.ps1  (used by Update-Jobs.ps1; not run on its own)
  Reads each role's qualifications for the dashboard's resume matcher:
    - the "Required" and "Preferred" qualification bullets (shown when someone compares their resume to a job)
    - which skills from skills.json the posting asks for
    - degree, minimum years of experience and security clearance the posting asks for
  Results are kept in data\quals-cache.json (one entry per role, read once) and written to
    data\quals-index.js    skills + clearance/degree/years for every role (used to rank roles against a resume)
    data\quals\<co>.js     the qualification bullets, one small file per company (loaded only when someone compares)
  Job boards whose job lists include the description (Greenhouse, Ashby, Lever, ...) cost nothing extra.
  For the others, each posting is read once, newest first, within a time budget per run (-QualsMinutes).
#>

$QUALS_VERSION = 1   # bump to read EVERY posting again (slow: thousands of pages; only for big changes)
$QUALS_PARSE   = 2   # bump when Get-Quals changes: roles from job lists that include descriptions are re-parsed for free
$qualsPath  = Join-Path $dataDir 'quals-cache.json'
$qualsDir   = Join-Path $dataDir 'quals'
$qualsCache = @{}
if (Test-Path $qualsPath) {
  try { (Read-JsonFile $qualsPath).PSObject.Properties | ForEach-Object { $qualsCache[$_.Name] = $_.Value } }
  catch { Write-Warning 'data\quals-cache.json could not be read; qualifications will be read again' }
}

# ---------- skills (skills.json) ----------
$skillDefs = @((Read-JsonFile (Join-Path $root 'skills.json')).skills)
$skillRx = @(foreach ($s in $skillDefs) { New-Object Text.RegularExpressions.Regex("(?<![A-Za-z0-9])(?:$($s.re))(?![A-Za-z0-9])", $rxOpt) })
$skillIndex = @{}; for ($i = 0; $i -lt $skillDefs.Count; $i++) { $skillIndex[$skillDefs[$i].n] = $i }
function Get-SkillIds($text) {
  $ids = New-Object Collections.Generic.List[int]
  if ($text) { for ($i = 0; $i -lt $skillRx.Count; $i++) { if ($skillRx[$i].IsMatch($text)) { $ids.Add($i) } } }
  , $ids.ToArray()
}

# ---------- posting text -> lines ("* " marks a bullet) ----------
function ConvertFrom-Markdownish($md) {
  $md = $md -replace '\*\*', '' -replace '\\([-*#+.()\[\]_])', '$1'
  (@(foreach ($ln in ($md -split '\r?\n')) {
    $t = $ln.Trim()
    if ($t -match '^#{1,6}\s*(.+)$') { "<h3>$($matches[1])</h3>" }
    elseif ($t -match '^([*+-]|\d+[.)])\s+(.+)$') { "<li>$($matches[2])</li>" }
    elseif ($t) { "<p>$t</p>" }
  })) -join "`n"
}
function ConvertTo-QualLines($html) {
  $h = "$html"
  if ($h -match '&lt;\s*/?\s*(p|li|ul|div|br|h\d|strong|span)\b') { $h = [Net.WebUtility]::HtmlDecode($h) }
  $h = $h -replace '(?is)<(script|style)[^>]*>.*?</\1>', ' '
  $h = $h -replace '(?i)<li\b[^>]*>', "`n* "
  $h = $h -replace '(?i)</?(p|div|br|h[1-6]|ul|ol|tr|td|section|header|article|dt|dd)\b[^>]*>', "`n"
  $h = $h -replace '<[^>]+>', ' '
  $h = [Net.WebUtility]::HtmlDecode($h)
  $h = $h -replace '[   ]', ' '
  $lines = New-Object Collections.Generic.List[string]
  foreach ($ln in ($h -split '\r?\n')) {
    $t = ($ln -replace '\s+', ' ').Trim()
    # bullet glyphs and numbered items -> "* "
    $t = $t -replace '^(?:[•·▪●◦‣⁃–—\-\*o>]|\d{1,2}[.)])\s+', '* '
    $t = $t -replace '^\*\s+\*\s+', '* '
    if ($t -and $t -ne '*') { $lines.Add($t) }
  }
  , $lines
}

# ---------- section headings ----------
$rxPrefHead  = New-Object Text.RegularExpressions.Regex('^(preferred|desired|desirable|nice[- ]to[- ]haves?|bonus|pluses|plus|additional (qualifications|skills|experience)|extra credit|it.{0,6}d be (great|nice)|even better|ideally|ways to stand out|stand out)\b', $rxOpt)
$rxReqHead   = New-Object Text.RegularExpressions.Regex('^((basic|minimum|required|essential|mandatory|key|core|job|position|candidate)\s+(qualifications?|requirements|skills|experience|education|knowledge)|requirements|must[- ]haves?|qualifications|skills( and| &) (experience|qualifications|abilities)|knowledge,? skills|education( and| &|/)? ?(experience|requirements|qualifications)?|experience( and| &) (skills|education|qualifications)|what (you.{0,6}|we.{0,6}) (need|bring|look(ing)? for|require|re looking for)|who you are|you (have|bring|are|might be|will have|should have)|about you|your (background|experience|qualifications|profile|skills)|ideal candidate|the candidate|you.{0,4}ll (need|have|bring)|what makes you|what it takes|to be successful|security clearance|clearance( requirements?)?)\b', $rxOpt)
$rxOtherHead = New-Object Text.RegularExpressions.Regex('^(responsibilities|key responsibilities|primary responsibilities|duties|essential (duties|functions)|what you.{0,6}ll do|what you will do|the role|role overview|about the (role|job|position|team|company|opportunity)|about (us|the company)|about (?!you\b|yourself\b|\d)\S|to learn more|learn more|who we are|overview|summary|job (description|summary)|benefits|perks|compensation|salary|pay (range|transparency)|base pay|why (join|work)|equal (employment|opportunity)|eeo|what we offer|our (mission|culture|values|team)|location|work location|working conditions|physical (requirements|demands)|travel|day[- ]to[- ]day|in this role|position (summary|overview)|how to apply|additional information|other information|life at|this position|the opportunity|the team|share|apply|similar jobs|view all jobs|join (our )?talent network|disclaimer|privacy|terms of use|cookies?|back to|search jobs|follow us|connect with us|recently viewed|job alerts?|sign up|copyright|our commitment|our values|values|leadership at|meet |required travel|employment type|requisition|level of experience|employee referral|anticipated salary|schedule|shift)\b', $rxOpt)
$rxQualLine  = New-Object Text.RegularExpressions.Regex('\b(\d{1,2}\+?\s*(years?|yrs)|experience (in|with|managing|leading|working)|degree|bachelor|master|\bMBA\b|proficien|knowledge of|familiar(ity)? with|ability to|clearance|certifi|track record|demonstrated|expertise in|background in|understanding of)', $rxOpt)
$rxPrefInline = New-Object Text.RegularExpressions.Regex('\b(preferred|is a plus|a plus|nice to have|desired|desirable|bonus|ideally)\b', $rxOpt)
$rxMustInline = New-Object Text.RegularExpressions.Regex('\b(required|must|minimum|at least)\b', $rxOpt)
$rxPayLine    = New-Object Text.RegularExpressions.Regex('salary|pay (range|rate)|compensation range|hourly rate|\$\s?\d{2,3}(,\d{3}|k\b)|\$\d{4,}', $rxOpt)

function Get-HeadingKind($line) {
  # returns @(kind, rest-of-line) for a heading line, else $null.  kind = req | pref | other
  $ci = $line.IndexOf(':')
  if ($line.StartsWith('* ')) { if ($ci -lt 0) { return $null }; $line = $line.Substring(2); $ci -= 2 }   # a bullet is only a heading as "* Heading: ..."
  $head = $line; $rest = ''
  if ($ci -gt 0 -and $ci -le 60) { $head = $line.Substring(0, $ci); $rest = $line.Substring($ci + 1).Trim() }
  elseif ($line.Length -gt 70 -or ($line -split ' ').Count -gt 9) { return $null }   # a sentence, not a heading
  $head = $head.Trim(' ', '*', '#', '-', '.')
  if ($head.Length -gt 60) { return $null }
  # a one-line "Clearance: Secret" field: keep that line, but don't treat what follows as qualifications
  if ($head -match '(?i)^(security )?clearance( level| type| requirements?)?$') { return @('clr', $rest) }
  if ($rxPrefHead.IsMatch($head))  { return @('pref', $rest) }
  if ($rxOtherHead.IsMatch($head)) { return @('other', $rest) }
  if ($rxReqHead.IsMatch($head))   { return @('req', $rest) }
  $null
}

function Get-Clearance($t) {
  $lvl = 0
  if ($t -match '(?i)\bTS\s*/\s*SCI\b|\bTS[- ]SCI\b|top secret\s*/\s*(SCI|sensitive)|top secret[- ]SCI|\bSCI eligib') { $lvl = 3 }
  elseif ($t -match '(?i)top secret|\bTS\b (security )?clearance') { $lvl = 2 }
  elseif ($t -match '(?i)\bsecret\b.{0,30}\bclearance|\bclearance\b.{0,30}\bsecret\b|\b(active|interim|current|DoD) secret\b') { $lvl = 1 }
  if (-not $lvl) { return '' }
  $s = "$lvl"
  if ($t -match '(?i)polygraph|\bpoly\b|full[- ]scope') { $s += 'p' }
  $s
}

$rxYears = New-Object Text.RegularExpressions.Regex('(\d{1,2})\)?\s*\+?\s*(?:-|–|to)?\s*(?:\d{1,2}\s*)?\+?\s*(?:or more\s+|plus\s+)?(?:years|yrs)\b', $rxOpt)
# the smallest "N years" a posting asks for, taking the first number on each line
# ("5+ years, including 3+ in program management" = 5; separate degree/years options = the lowest option)
function Get-MinYears($t) {
  $best = $null
  foreach ($ln in ("$t" -split "`n")) {
    $ln = $ln -replace '(?i)\d{1,2}\s*years? (of age|old)', ''   # "at least 18 years of age"
    $m = $rxYears.Match($ln)
    if ($m.Success) { $n = [int]$m.Groups[1].Value; if ($n -ge 1 -and $n -le 25 -and ($null -eq $best -or $n -lt $best)) { $best = $n } }
  }
  $best
}

function Short-Line($s) { $s = $s.Trim(); if ($s.StartsWith('* ')) { $s = $s.Substring(2) }; if ($s.Length -gt 260) { $s = $s.Substring(0, 257).TrimEnd() + '...' }; $s }

# html (or plain text) of a posting -> qualifications object
function Get-Quals($html) {
  if (-not "$html".Trim()) { return [pscustomobject]@{ v = $QUALS_VERSION; none = 1; at = $today } }
  $lines = ConvertTo-QualLines $html
  $req = New-Object Collections.Generic.List[string]; $pref = New-Object Collections.Generic.List[string]
  $section = ''
  foreach ($ln in $lines) {
    $hk = Get-HeadingKind $ln
    if ($hk) {
      if ($hk[0] -eq 'clr') {
        if ($hk[1] -and $hk[1] -notmatch '(?i)^(none|n/?a|not applicable|no clearance)') { $s = Short-Line "Security clearance: $($hk[1])"; if ($req.Count -lt 14 -and -not $req.Contains($s)) { $req.Add($s) } }
        continue
      }
      $section = $hk[0]
      if (-not $hk[1]) { continue }
      $ln = $hk[1]
      if ($section -eq 'other') { continue }
    }
    if ($section -ne 'req' -and $section -ne 'pref') { continue }
    if ($rxPayLine.IsMatch($ln)) { continue }   # pay ranges sometimes sit right under the qualifications
    $isBullet = $ln.StartsWith('* ')
    $words = ($ln -split ' ').Count
    if (-not $isBullet -and ($words -lt 5 -or -not $rxQualLine.IsMatch($ln))) { continue }   # loose paragraphs only if they read like a requirement
    if ($isBullet -and $words -lt 4) { continue }                                              # "* Business", "* View All Jobs"
    $pieces = if (-not $isBullet -and $ln.Length -gt 300) { @($ln -split '(?<=[.;])\s+(?=[A-Z])' | Where-Object { ($_ -split ' ').Count -ge 5 }) } else { @($ln) }
    foreach ($pc in $pieces) {
      $s = Short-Line $pc
      $toPref = $section -eq 'pref' -or ($rxPrefInline.IsMatch($s) -and -not $rxMustInline.IsMatch($s))
      if ($toPref) { if ($pref.Count -lt 10 -and -not $pref.Contains($s)) { $pref.Add($s) } }
      elseif ($req.Count -lt 14 -and -not $req.Contains($s)) { $req.Add($s) }
    }
  }
  # no headings we recognize: use bullets that read like qualifications
  if ($req.Count -eq 0 -and $pref.Count -eq 0) {
    foreach ($ln in $lines) {
      if (($ln.StartsWith('* ') -or ($ln -split ' ').Count -ge 6) -and $rxQualLine.IsMatch($ln) -and $ln.Length -lt 400) {
        $s = Short-Line $ln
        if ($rxPrefInline.IsMatch($s) -and -not $rxMustInline.IsMatch($s)) { if ($pref.Count -lt 8) { $pref.Add($s) } }
        elseif ($req.Count -lt 12) { $req.Add($s) }
      }
    }
  }
  $all     = ($lines -join "`n")
  $reqText = ($req -join "`n"); $prefText = ($pref -join "`n")
  $skReq   = if ($reqText -or $prefText) { Get-SkillIds $reqText } else { Get-SkillIds $all }
  $pIds    = Get-SkillIds $prefText   # (assign first: the function returns one array, which a pipe wouldn't unroll)
  $skPref  = @($pIds | Where-Object { $skReq -notcontains $_ })
  $eduText = if ($reqText) { $reqText } else { $all }
  $edu = if ($eduText -match "(?i)bachelor|\bB\.[AS]\.?|\bBA/BS\b|\bBS/BA\b|\bB\.?S\.? degree|undergraduate degree|4[- ]year degree|four[- ]year degree") { 'bachelor' }
         elseif ($eduText -match "(?i)\bMBA\b|master'?s|advanced degree|graduate degree|\bJ\.?D\.?\b|juris doctor|Ph\.?D") { 'grad' } else { '' }
  $yrs = Get-MinYears $(if ($reqText) { $reqText } else { $all })
  [pscustomobject]@{
    v = $QUALS_VERSION; pv = $QUALS_PARSE; at = $today
    r = [string[]]$req.ToArray(); p = [string[]]$pref.ToArray()
    sk = ($skReq -join '.'); sp = ($skPref -join '.')
    skn = [string[]]@($skReq | ForEach-Object { $skillDefs[$_].n })   # names too, so edits to skills.json can't scramble them
    clr = (Get-Clearance $all); edu = $edu; yrs = $yrs
  }
}

function Test-QualsFresh($key) {
  $q = $qualsCache[$key]
  if (-not $q -or $q.v -ne $QUALS_VERSION) { return $false }
  if ($q.err -and "$($q.at)" -lt (Get-Date).AddDays(-3).ToString('yyyy-MM-dd')) { return $false }   # retry failed reads after 3 days
  $true
}

# ---------- reading one posting ----------
function Get-DetailHtml($ats, $srcId, $jobId, $url) {
  $url = [Net.WebUtility]::HtmlDecode("$url")
  switch ($ats) {
    'workday'    { $wdHost, $tenant, $site = $srcId -split '\|'; return "$((Get-Json "https://$wdHost/wday/cxs/$tenant/$site$jobId").jobPostingInfo.jobDescription)" }
    'bamboohr'   { return "$((Get-Json "https://$srcId.bamboohr.com/careers/$jobId/detail").result.jobOpening.description)" }
    'workable'   { $d = Get-Json "https://apply.workable.com/api/v2/accounts/$srcId/jobs/$jobId"; return "$($d.description)<h3>Requirements</h3>$($d.requirements)" }
    'greenhouse' { return [Net.WebUtility]::HtmlDecode("$((Get-Json "https://boards-api.greenhouse.io/v1/boards/$srcId/jobs/$jobId").content)") }
    'icims'      { $url = ($url -replace '\?.*$', '') + '?in_iframe=1' }
  }
  $h = Get-Text $url
  # 1) the standard JobPosting data block many career sites include for search engines
  foreach ($m in [regex]::Matches($h, '(?is)<script[^>]*application/ld\+json[^>]*>(.*?)</script>')) {
    try { $o = $m.Groups[1].Value | ConvertFrom-Json } catch { continue }
    foreach ($x in (@($o) + @($o.'@graph'))) {
      if ($x -and $x.'@type' -eq 'JobPosting' -and $x.description) {
        $desc = "$($x.description)"
        if ($desc -notmatch '<\s*(p|li|br|div|ul|h\d)\b|&lt;') { $desc = ConvertFrom-Markdownish $desc }   # plain / markdown text (e.g. Eightfold)
        return $desc
      }
    }
  }
  # 2) Eightfold keeps it in the page's data as markdown-style text
  if ($ats -eq 'eightfold') {
    $best = ''
    foreach ($m in [regex]::Matches($h, '"description"\s*:\s*("(?:[^"\\]|\\.)*")')) { if ($m.Groups[1].Value.Length -gt $best.Length) { $best = $m.Groups[1].Value } }
    if ($best) { return (ConvertFrom-Markdownish ($best | ConvertFrom-Json)) }
  }
  # 3) where known career-site templates put the description
  foreach ($pat in 'class="ats-description', 'class="jobdescription', 'class="iCIMS_JobContent', 'class="job-description', 'id="job-description', 'class="description') {
    $i = $h.IndexOf($pat)
    if ($i -ge 0) {
      $part = $h.Substring($i, [Math]::Min(80000, $h.Length - $i))
      $end = [regex]::Match($part, '(?i)<footer\b|class="[^"]*footer|cookie|similar jobs|class="[^"]*social')   # stop before the page footer
      if ($end.Success -and $end.Index -gt 200) { $part = $part.Substring(0, $end.Index) }
      return $part
    }
  }
  # 4) the whole page
  $b = [regex]::Match($h, '(?is)<body[^>]*>(.*)</body>')
  if ($b.Success) { $b.Groups[1].Value } else { $h }
}

function Save-QualsCache($keep) {
  $c = @{}
  foreach ($k in $qualsCache.Keys) { if (-not $keep -or $keep.ContainsKey($k)) { $c[$k] = $qualsCache[$k] } }
  Save-Text $qualsPath ($c | ConvertTo-Json -Depth 4 -Compress)
}

# read postings that don't have qualifications yet (newest first) until time runs out
function Update-Quals($rows, [double]$minutes) {
  $srcMap = @{}
  foreach ($c in $companies) { foreach ($s in (Get-Sources $c)) { $srcMap["$($c.name)|$("$($s.unit)")"] = $s } }
  $todo = @($rows | Where-Object { $_.active -and -not (Test-QualsFresh $_.key) } | Sort-Object { "$($_.firstSeen)" } -Descending)
  $deadline = (Get-Date).AddMinutes($minutes)

  # boards whose job list already includes descriptions: one request per board instead of one per role
  $listFeeds = @{ greenhouse = 'Fetch-Greenhouse'; ashby = 'Fetch-Ashby'; lever = 'Fetch-Lever'; pinpoint = 'Fetch-Pinpoint'; gem = 'Fetch-Gem'; paylocity = 'Fetch-Paylocity' }
  # (also re-parse those whose saved result came from older parsing rules: free, since the job list is fetched anyway)
  $bySrc = @{}
  foreach ($r in @($rows | Where-Object { $_.active -and (-not (Test-QualsFresh $_.key) -or $qualsCache[$_.key].pv -ne $QUALS_PARSE) })) {
    $parts = $r.key -split '\|'; $unit = if ($parts.Count -ge 3) { $parts[1] } else { '' }
    $sk = "$($r.company)|$unit"; $s = $srcMap[$sk]
    if ($s -and $listFeeds.ContainsKey($s.ats)) { if (-not $bySrc[$sk]) { $bySrc[$sk] = New-Object Collections.Generic.List[object] }; $bySrc[$sk].Add($r) }
  }
  foreach ($sk in $bySrc.Keys) {
    if ((Get-Date) -gt $deadline) { break }
    $s = $srcMap[$sk]
    try {
      $html = @{}; foreach ($j in (& $listFeeds[$s.ats] $s.id)) { if ($j.html) { $html[$j.id] = $j.html } }
      foreach ($r in $bySrc[$sk]) { $jid = ($r.key -split '\|')[-1]; if ($html.ContainsKey($jid)) { $qualsCache[$r.key] = Get-Quals $html[$jid] } }
    } catch { Write-Warning "Qualifications: couldn't read the $sk job list ($($_.Exception.Message))" }
  }
  $todo = @($todo | Where-Object { -not (Test-QualsFresh $_.key) })
  if (-not $todo.Count) { Write-Host 'Qualifications: every current role has been read'; return }
  $read = 0; $failed = 0; $n = 0
  foreach ($r in $todo) {
    if ((Get-Date) -gt $deadline) { break }
    $n++
    $parts = $r.key -split '\|'; $unit = if ($parts.Count -ge 3) { $parts[1] } else { '' }; $jid = $parts[-1]
    $src = $srcMap["$($r.company)|$unit"]
    if (-not $src) { continue }
    try {
      $qualsCache[$r.key] = Get-Quals (Get-DetailHtml $src.ats $src.id $jid $r.url)
      $read++
    } catch {
      $failed++
      $qualsCache[$r.key] = [pscustomobject]@{ v = $QUALS_VERSION; none = 1; err = 1; at = $today }
      if ($src.ats -eq 'eightfold') { Start-Sleep -Seconds 30 }   # that site asks callers to slow down
    }
    if ($src.ats -eq 'eightfold') { Start-Sleep -Seconds ([double]$(if ($src.delaySeconds) { $src.delaySeconds } else { 2 })) }
    else { Start-Sleep -Milliseconds 200 }
    if ($n % 100 -eq 0) { Save-QualsCache $null; Write-Host "  qualifications: $n of $($todo.Count) read..." }
  }
  Write-Host ("Qualifications: read {0} posting(s), {1} couldn't be read, {2} left for the next run" -f $read, $failed, ($todo.Count - $n))
}

# ---------- files for the dashboard ----------
function Get-QualsSlug($name) { (("$name".ToLower() -replace '[^a-z0-9]+', '-').Trim('-')) }
function Write-QualsFiles($rows) {
  if (-not (Test-Path $qualsDir)) { New-Item -ItemType Directory $qualsDir | Out-Null }
  $index = [ordered]@{}; $byCo = [ordered]@{}; $keep = @{}
  foreach ($r in $rows) {
    $keep[$r.key] = $true
    $q = $qualsCache[$r.key]
    if (-not $q -or $q.none) { continue }
    $nb = @($q.r).Count + @($q.p).Count
    # skills are matched again from the saved qualification lines every run, so changes to skills.json apply everywhere
    if ($nb) {
      $skR = Get-SkillIds (@($q.r) -join "`n"); $pIds = Get-SkillIds (@($q.p) -join "`n"); $skP = @($pIds | Where-Object { $skR -notcontains $_ })
      $sk = $skR -join '.'; $sp = $skP -join '.'
    } elseif ($q.skn) {
      $sk = (@($q.skn | ForEach-Object { $skillIndex[$_] } | Where-Object { $null -ne $_ })) -join '.'; $sp = ''
    } else { $sk = "$($q.sk)"; $sp = "$($q.sp)" }
    # [required skill ids, preferred-only skill ids, clearance, degree, min years (-1 = not stated), has bullets]
    $index[$r.key] = @($sk, $sp, "$($q.clr)", "$($q.edu)", $(if ($null -ne $q.yrs -and "$($q.yrs)" -ne '') { [int]$q.yrs } else { -1 }), $(if ($nb) { 1 } else { 0 }))
    if ($nb) {
      if (-not $byCo.Contains($r.company)) { $byCo[$r.company] = [ordered]@{} }
      $byCo[$r.company][$r.key] = @(, [object[]]@($q.r)) + @(, [object[]]@($q.p))
    }
  }
  $payload = [ordered]@{
    generated = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
    skills    = @($skillDefs | ForEach-Object { [ordered]@{ n = $_.n; re = $_.re; c = @($_.c); k = $_.k } })
    cats      = @($filters.categories | ForEach-Object { [ordered]@{ n = $_.name; re = $_.pattern } })
    exclude   = $filters.exclude
    jobs      = $index
  }
  Save-Text (Join-Path $dataDir 'quals-index.js') ('window.QUALS_INDEX = ' + (ConvertTo-Json -InputObject $payload -Depth 6 -Compress) + ';')
  $files = @{}
  foreach ($co in $byCo.Keys) {
    $slug = Get-QualsSlug $co; $files["$slug.js"] = $true
    Save-Text (Join-Path $qualsDir "$slug.js") ('window.QUALS_ADD && window.QUALS_ADD(' + (ConvertTo-Json -InputObject $byCo[$co] -Depth 5 -Compress) + ');')
  }
  Get-ChildItem $qualsDir -Filter '*.js' -File | Where-Object { -not $files.ContainsKey($_.Name) } | Remove-Item -Force
  Save-QualsCache $keep
  Write-Host ("Qualifications ready for {0} of {1} current roles ({2} with qualification lists)" -f $index.Count, @($rows | Where-Object active).Count, @($index.Values | Where-Object { $_[5] -eq 1 }).Count)
}
