<#
.SYNOPSIS
  Runs make-synth.ps1's tree through the digup CLI with isolated --index and
  DIGUP_MODELS, and asserts keyword hit/miss, edit/delete/rename resync,
  single-file `status --in` (incl. lowercase drive), `status --all`,
  segment_ref form, bare-number show ambiguity, prefixed show readback, and
  the package.json project-marker toggle. Prints one PASS/FAIL line per assertion and a
  summary; exit code 0 = all pass, 1 = some assertion failed, 2 = the run
  could not start (missing argument / unsafe target).

.DESCRIPTION
  Safety (do not weaken):
  - -DigupExe and -WorkDir are required; missing -> exit 2 before anything runs.
  - Every digup invocation goes through Invoke-Digup, which always appends
    --index <WorkDir>\index. There is no code path that omits it.
  - $env:DIGUP_MODELS is set to <WorkDir>\models for this process.
  - The manifest's indexDir/modelsDir must resolve inside WorkDir, otherwise
    the run refuses to start. The real user index is never touched.

  Assertions, in order:
    1. index-main / index-code          full index of docs\ and code-root\
    2. search-<case id> (one per manifest case)
                                        keyword search hits/misses, with hit
                                        paths matched against the manifest
    3. mutate-apply, reindex-after-mutation, mut-after-hit, mut-before-miss,
       mut-delete-miss, mut-rename-hit, mut-main-segments-decreased
                                        edit mutable.md, delete deletable.md,
                                        rename rename-me.md -> renamed.md,
                                        re-index, re-assert tokens + row and
                                        segment counts
    4. status-in-single-file           `status --in <one file> --json` scopes
                                        to that file (1..n of the total)
       status-in-lowercase-drive      same with `c:\...` instead of `C:\...`
       status-all-double-store        `status --all --json` = main + code rows
    5. search-all-shared-token         `search --all --keyword` finds the token
       search-all-segment-ref-form     that lives in both stores; refs are
                                        main:<id> / code:<id> (main.swift:408-412,504)
    6. show-bare-number-ambiguous      bare numeric id present in both stores
                                        errors out (main.swift:573-575, exit 1 at :1008-1009)
    7. show-main-ref-readback /        `show main:N` / `show code:N` --json
       show-code-ref-readback           round-trip the segment_ref (main.swift:563-569,588-592)
    8. marker-before-hit,              adding docs\marker\package.json takes
       marker-after-package-json-miss  the doc out of the main index and
       marker-after-remove-hit         removing it brings the doc back
                                        (Crawler.swift:228-244)

  Results are also written to <WorkDir>\verify-results.json.
  Note: the mutation step changes the synth tree in place. Treat WorkDir as
  disposable; rerun make-synth.ps1 into a fresh root for a second run.

.PARAMETER DigupExe
  Path to digup.exe (Windows) from the build: .build\release\digup.exe, the
  helper folder copy (helper\digup.exe), or the installed app's helper.

.PARAMETER WorkDir
  The root make-synth.ps1 created (contains manifest.json). The model files
  (embeddinggemma-2-Q8_0.gguf and mmproj-embeddinggemma-2-Q8_0.gguf) must
  already be in <WorkDir>\models (copy, hardlink or junction).

.PARAMETER ModelsDir
  Optional override; must still resolve inside WorkDir.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\verify-cli.ps1 `
    -DigupExe D:\path\to\helper\digup.exe -WorkDir C:\Temp\digup-windows-verify-...
#>
[CmdletBinding()]
param(
    [string]$DigupExe,
    [string]$WorkDir,
    [string]$ModelsDir
)

# --- missing arguments: exit before doing anything ---
if ([string]::IsNullOrWhiteSpace($DigupExe) -or [string]::IsNullOrWhiteSpace($WorkDir)) {
    [Console]::Error.WriteLine('ERROR: -DigupExe and -WorkDir are required (see -? / header of this script).')
    exit 2
}

$ErrorActionPreference = 'Continue'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:Results = New-Object System.Collections.Generic.List[object]
$script:SearchCache = @{}
$script:StartedAt = (Get-Date).ToString('o')

function Add-Result {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    $word = if ($Ok) { 'PASS' } else { 'FAIL' }
    Write-Host ($word + ' ' + $Name + ' - ' + $Detail)
    $script:Results.Add([pscustomobject][ordered]@{ name = $Name; pass = $Ok; detail = $Detail })
}

function Write-Summary {
    param([int]$ExitCode)
    $passed = @($script:Results | Where-Object { $_.pass }).Count
    $failed = @($script:Results | Where-Object { -not $_.pass }).Count
    Write-Host ("SUMMARY: " + $passed + " passed, " + $failed + " failed, " + $script:Results.Count + " total")
    Write-Host ("exit code: " + $ExitCode)
    if (-not [string]::IsNullOrWhiteSpace($script:WorkDirResolved) -and (Test-Path -LiteralPath $script:WorkDirResolved)) {
        $out = [ordered]@{
            tool = 'verify-cli.ps1'; digupExe = $script:DigupExeResolved; workDir = $script:WorkDirResolved
            indexDir = $script:IndexDirResolved; modelsDir = $script:ModelsDirResolved
            startedAt = $script:StartedAt; passed = $passed; failed = $failed; exitCode = $ExitCode
            results = @($script:Results.ToArray())
        }
        try {
            [IO.File]::WriteAllText((Join-Path $script:WorkDirResolved 'verify-results.json'),
                (($out | ConvertTo-Json -Depth 5) + "`n"), $Utf8NoBom)
        } catch {
            Write-Host ("WARN could not write verify-results.json: " + $_.Exception.Message)
        }
    }
    return 0
}

function Fail-Start {
    param([string]$Detail)
    Add-Result 'precheck' $false $Detail
    Write-Summary | Out-Null
    exit 2
}

function Norm-Path {
    param([string]$Path)
    if ([string]::IsNullOrEmpty($Path)) { return '' }
    return ($Path -replace '\\', '/').TrimEnd('/').ToLowerInvariant()
}

function First-Line {
    param([string]$Text, [int]$Max = 160)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $line = ($Text -split "`r?`n")[0].Trim()
    if ($line.Length -gt $Max) { $line = $line.Substring(0, $Max) }
    return $line
}

function As-Array {
    param($Value)
    if ($null -eq $Value) { return @() }
    return @($Value)
}

# The ONLY way digup is invoked. --index is appended here, unconditionally.
function Invoke-Digup {
    param([string[]]$ArgumentList)
    $fullArgs = @($ArgumentList) + @('--index', $script:IndexDirResolved)
    $errFile = Join-Path ([IO.Path]::GetTempPath()) ('digup-verify-stderr-' + [guid]::NewGuid().ToString('N') + '.txt')
    $lines = & $script:DigupExeResolved @fullArgs 2>$errFile
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
    $stderr = ''
    if (Test-Path -LiteralPath $errFile) {
        $stderr = [IO.File]::ReadAllText($errFile)
        Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue
    }
    return [pscustomobject]@{ ExitCode = $code; Stdout = (@($lines) -join "`n"); Stderr = $stderr }
}

function Invoke-DigupJson {
    param([string[]]$ArgumentList)
    $r = Invoke-Digup $ArgumentList
    $data = $null
    $parseError = ''
    if (-not [string]::IsNullOrWhiteSpace($r.Stdout)) {
        try { $data = $r.Stdout | ConvertFrom-Json -ErrorAction Stop }
        catch { $parseError = $_.Exception.Message }
    }
    return [pscustomobject]@{ ExitCode = $r.ExitCode; Data = $data; Raw = $r.Stdout; Stderr = $r.Stderr; ParseError = $parseError }
}

function Search-Keyword {
    param([string]$Scope, [string]$Token)
    $key = $Scope + '|' + $Token
    if ($script:SearchCache.ContainsKey($key)) { return $script:SearchCache[$key] }
    $args = @('search', $Token, '--keyword', '--json', '-n', '50')
    if ($Scope -eq 'code') { $args += '--code' }
    elseif ($Scope -eq 'all') { $args += '--all' }
    $r = Invoke-DigupJson $args
    $result = [pscustomobject]@{ ExitCode = $r.ExitCode; Rows = @(As-Array $r.Data); Raw = $r.Raw; Stderr = $r.Stderr; ParseError = $r.ParseError }
    $script:SearchCache[$key] = $result
    return $result
}

function Get-Status {
    param([string[]]$ExtraArgs)
    return (Invoke-DigupJson (@('status') + @($ExtraArgs) + @('--json')))
}

function Get-Segments {
    param($Data)
    if ($null -eq $Data) { return -1 }
    try { return [int]$Data.segments } catch { return -1 }
}

function Test-HitPath {
    param($Rows, [string]$RelativePath)
    $want = Norm-Path $RelativePath
    foreach ($row in @($Rows)) {
        if ((Norm-Path ([string]$row.path)).EndsWith($want)) { return $true }
    }
    return $false
}

# --- prechecks: resolve everything, prove isolation, then set DIGUP_MODELS ---
$script:DigupExeResolved = [IO.Path]::GetFullPath($DigupExe)
$script:WorkDirResolved = [IO.Path]::GetFullPath($WorkDir)
$script:IndexDirResolved = $null
$script:ModelsDirResolved = $null

if (-not (Test-Path -LiteralPath $script:DigupExeResolved -PathType Leaf)) {
    Fail-Start ("digup exe not found: " + $script:DigupExeResolved)
}
if (-not (Test-Path -LiteralPath $script:WorkDirResolved -PathType Container)) {
    Fail-Start ("WorkDir not found: " + $script:WorkDirResolved)
}
$manifestPath = Join-Path $script:WorkDirResolved 'manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    Fail-Start ("manifest.json not found in WorkDir (run make-synth.ps1 first): " + $manifestPath)
}
try {
    $script:Manifest = [IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json -ErrorAction Stop
} catch {
    Fail-Start ("manifest.json does not parse: " + $_.Exception.Message)
}
$manifest = $script:Manifest

$indexDir = if (-not [string]::IsNullOrWhiteSpace([string]$manifest.indexDir)) { [string]$manifest.indexDir } else { Join-Path $script:WorkDirResolved 'index' }
$script:IndexDirResolved = [IO.Path]::GetFullPath($indexDir)
$modelsDir = if (-not [string]::IsNullOrWhiteSpace($ModelsDir)) { $ModelsDir }
             elseif (-not [string]::IsNullOrWhiteSpace([string]$manifest.modelsDir)) { [string]$manifest.modelsDir }
             else { Join-Path $script:WorkDirResolved 'models' }
$script:ModelsDirResolved = [IO.Path]::GetFullPath($modelsDir)

$workNorm = (Norm-Path $script:WorkDirResolved) + '/'
if (-not ((Norm-Path $script:IndexDirResolved).StartsWith($workNorm))) {
    Fail-Start ("refusing to run: --index target escapes WorkDir: " + $script:IndexDirResolved)
}
if (-not ((Norm-Path $script:ModelsDirResolved).StartsWith($workNorm))) {
    Fail-Start ("refusing to run: DIGUP_MODELS target escapes WorkDir: " + $script:ModelsDirResolved)
}
if (-not (Test-Path -LiteralPath $script:ModelsDirResolved -PathType Container)) {
    Fail-Start ("models dir not found (put the model files there first): " + $script:ModelsDirResolved)
}
$textModel = Join-Path $script:ModelsDirResolved 'embeddinggemma-2-Q8_0.gguf'
if (-not (Test-Path -LiteralPath $textModel -PathType Leaf)) {
    Fail-Start ("text model file missing in isolated models dir: " + $textModel)
}
if (-not (Test-Path -LiteralPath (Join-Path $script:ModelsDirResolved 'mmproj-embeddinggemma-2-Q8_0.gguf') -PathType Leaf)) {
    Write-Host 'WARN mmproj-embeddinggemma-2-Q8_0.gguf not in models dir (text-only run may still work)'
}
New-Item -ItemType Directory -Path $script:IndexDirResolved -Force | Out-Null
$env:DIGUP_MODELS = $script:ModelsDirResolved
Write-Host ("index (isolated): " + $script:IndexDirResolved)
Write-Host ("DIGUP_MODELS (isolated): " + $env:DIGUP_MODELS)

$MainRoot = [string]$manifest.mainRoot
$CodeRoot = [string]$manifest.codeRoot

# --- 1. full index: main + code ---
$r = Invoke-Digup @('index', $MainRoot)
Add-Result 'index-main' ($r.ExitCode -eq 0 -and $r.Stdout -match 'sync:') ("exit=" + $r.ExitCode + " " + (First-Line $r.Stderr))

$r = Invoke-Digup @('index', $CodeRoot, '--code')
Add-Result 'index-code' ($r.ExitCode -eq 0 -and $r.Stdout -match 'sync:') ("exit=" + $r.ExitCode + " " + (First-Line $r.Stderr))

$mainStatusBefore = Get-Status @()
$mainSegmentsBefore = Get-Segments $mainStatusBefore.Data

# --- 2. keyword hit/miss cases from the manifest ---
$rowsBeforeMutation = @{}
$refFormChecked = 0
$refFormBad = 0
foreach ($case in @(As-Array $manifest.cases)) {
    $token = [string]$case.token
    $res = Search-Keyword ([string]$case.scope) $token
    $rows = @($res.Rows)
    $rowsBeforeMutation[$token] = $rows.Count
    if ([string]$case.expect -eq 'hit') {
        $wantPrefix = if ([string]$case.scope -eq 'code') { '^code:\d+$' } else { '^main:\d+$' }
        foreach ($row in $rows) {
            $refFormChecked++
            if ([string]$row.segment_ref -notmatch $wantPrefix) { $refFormBad++ }
        }
        $ok = ($res.ExitCode -eq 0 -and $rows.Count -ge 1 -and (Test-HitPath $rows ([string]$case.path)))
        Add-Result ("search-" + [string]$case.id) $ok ("rows=" + $rows.Count + " token=" + $token + " expect-hit " + [string]$case.path + " " + (First-Line $res.Stderr))
    } else {
        $ok = ($res.ExitCode -eq 0 -and $rows.Count -eq 0)
        Add-Result ("search-" + [string]$case.id) $ok ("rows=" + $rows.Count + " token=" + $token + " expect-miss " + [string]$case.path + " " + (First-Line $res.Stderr))
    }
}

# Contract (ef2a8b1): every `search --json` row carries segment_ref
# "main:<id>"/"code:<id>" (Sources/digup/main.swift:408-412, written at :504).
Add-Result 'search-json-segment-ref-form' ($refFormChecked -gt 0 -and $refFormBad -eq 0) ("rows checked=" + $refFormChecked + " bad=" + $refFormBad)

# --- 3. edit / delete / rename, re-index, re-assert ---
$mut = $manifest.mutation
$mutableAbs  = Join-Path $script:WorkDirResolved ([string]$mut.mutableFile -replace '/', '\')
$deleteAbs   = Join-Path $script:WorkDirResolved ([string]$mut.deleteFile -replace '/', '\')
$renameFromA = Join-Path $script:WorkDirResolved ([string]$mut.renameFrom -replace '/', '\')
$renameToA   = Join-Path $script:WorkDirResolved ([string]$mut.renameTo -replace '/', '\')

$prepOk = $true
$prepDetail = ''
if (-not (Test-Path -LiteralPath $mutableAbs -PathType Leaf)) { $prepOk = $false; $prepDetail = 'mutable file missing' }
elseif (-not (Test-Path -LiteralPath $deleteAbs -PathType Leaf)) { $prepOk = $false; $prepDetail = 'delete file missing' }
elseif (-not (Test-Path -LiteralPath $renameFromA -PathType Leaf)) { $prepOk = $false; $prepDetail = 'rename source missing' }

if ($prepOk) {
    try {
        $text = [IO.File]::ReadAllText($mutableAbs)
        if (-not $text.Contains([string]$mut.beforeToken)) { throw 'mutable file does not contain the before token' }
        [IO.File]::WriteAllText($mutableAbs, $text.Replace([string]$mut.beforeToken, [string]$mut.afterToken), $Utf8NoBom)
        Remove-Item -LiteralPath $deleteAbs -Force
        Move-Item -LiteralPath $renameFromA -Destination $renameToA
        Add-Result 'mutate-apply' $true ("edited=" + [string]$mut.mutableFile + " deleted=" + [string]$mut.deleteFile + " renamed=" + [string]$mut.renameFrom + "->" + [string]$mut.renameTo)
    } catch {
        $prepOk = $false
        $prepDetail = $_.Exception.Message
        Add-Result 'mutate-apply' $false $prepDetail
    }
} else {
    Add-Result 'mutate-apply' $false $prepDetail
}

if ($prepOk) {
    $r = Invoke-Digup @('index', $MainRoot)
    Add-Result 'reindex-after-mutation' ($r.ExitCode -eq 0 -and $r.Stdout -match 'sync:') ("exit=" + $r.ExitCode + " " + (First-Line $r.Stderr))
    $script:SearchCache.Clear()

    $res = Search-Keyword 'main' ([string]$mut.afterToken)
    Add-Result 'mut-after-hit' ($res.ExitCode -eq 0 -and $res.Rows.Count -ge 1 -and (Test-HitPath $res.Rows ([string]$mut.mutableFile))) ("rows=" + $res.Rows.Count + " token=" + [string]$mut.afterToken)

    $res = Search-Keyword 'main' ([string]$mut.beforeToken)
    $beforeRows = if ($rowsBeforeMutation.ContainsKey([string]$mut.beforeToken)) { $rowsBeforeMutation[[string]$mut.beforeToken] } else { -1 }
    Add-Result 'mut-before-miss' ($res.ExitCode -eq 0 -and $res.Rows.Count -eq 0) ("rows before=" + $beforeRows + " after=" + $res.Rows.Count + " token=" + [string]$mut.beforeToken)

    $res = Search-Keyword 'main' ([string]$mut.deleteToken)
    $deleteRows = if ($rowsBeforeMutation.ContainsKey([string]$mut.deleteToken)) { $rowsBeforeMutation[[string]$mut.deleteToken] } else { -1 }
    Add-Result 'mut-delete-miss' ($res.ExitCode -eq 0 -and $res.Rows.Count -eq 0) ("rows before=" + $deleteRows + " after=" + $res.Rows.Count + " token=" + [string]$mut.deleteToken)

    $res = Search-Keyword 'main' ([string]$mut.renameToken)
    $renameToken = [string]$mut.renameToken
    $oldPathRows = 0
    foreach ($row in @($res.Rows)) {
        if ((Norm-Path ([string]$row.path)).EndsWith((Norm-Path ([string]$mut.renameFrom)))) { $oldPathRows++ }
    }
    Add-Result 'mut-rename-hit' ($res.ExitCode -eq 0 -and $res.Rows.Count -ge 1 -and (Test-HitPath $res.Rows ([string]$mut.renameTo)) -and $oldPathRows -eq 0) ("rows=" + $res.Rows.Count + " old-path-rows=" + $oldPathRows + " token=" + $renameToken)

    $mainStatusAfter = Get-Status @()
    $mainSegmentsAfter = Get-Segments $mainStatusAfter.Data
    Add-Result 'mut-main-segments-decreased' ($mainSegmentsBefore -gt 0 -and $mainSegmentsAfter -ge 0 -and $mainSegmentsAfter -lt $mainSegmentsBefore) ("segments before=" + $mainSegmentsBefore + " after=" + $mainSegmentsAfter)
    $script:MainSegmentsAfter = $mainSegmentsAfter
} else {
    foreach ($name in @('reindex-after-mutation', 'mut-after-hit', 'mut-before-miss', 'mut-delete-miss', 'mut-rename-hit', 'mut-main-segments-decreased')) {
        Add-Result $name $false 'skipped: mutate-apply failed'
    }
    $script:MainSegmentsAfter = $mainSegmentsBefore
}

# --- 4. status --in <single file> ---
$alphaAbs = Join-Path $script:WorkDirResolved 'docs\alpha.md'
$r = Get-Status @('--in', $alphaAbs)
$scopedSegments = Get-Segments $r.Data
$totalSegments = $script:MainSegmentsAfter
$ok = ($r.ExitCode -eq 0 -and $scopedSegments -ge 1 -and $totalSegments -gt $scopedSegments)
Add-Result 'status-in-single-file' $ok ("scoped segments=" + $scopedSegments + " of total=" + $totalSegments + " file=" + $alphaAbs + " " + (First-Line $r.Stderr))

# --- 4b. status --in with a lowercase drive letter ---
# Contract (ef2a8b1): FolderSelection.upperDrive uppercases the drive letter of
# a scope path (Sources/DigUpKit/FolderSelection.swift:192-201), searchTargets
# feeds both spellings (:151-152) and matches() is case-insensitive on Windows
# (:210-216); CLI status scopes via setSearchScope (IndexStore.swift:41-44).
if ($alphaAbs -match '^([A-Za-z]):(.*)$') {
    $lowerDriveAbs = $Matches[1].ToLowerInvariant() + ':' + $Matches[2]
    $rLower = Get-Status @('--in', $lowerDriveAbs)
    $lowerSegments = Get-Segments $rLower.Data
    Add-Result 'status-in-lowercase-drive' ($rLower.ExitCode -eq 0 -and $lowerSegments -ge 1 -and $lowerSegments -eq $scopedSegments) ("scoped segments=" + $lowerSegments + " vs normal=" + $scopedSegments + " file=" + $lowerDriveAbs + " " + (First-Line $rLower.Stderr))
} else {
    Add-Result 'status-in-lowercase-drive' $false ("alpha path has no drive letter to lowercase: " + $alphaAbs)
}

# --- 5. status --all: both stores ---
# Contract: status --all --json lists the main store, then the code store when
# code.sqlite exists (Sources/digup/main.swift:652-666; file names in
# IndexStore.swift:79-82).
$rAll = Get-Status @('--all')
$statusRows = @(As-Array $rAll.Data)
$idxPaths = @($statusRows | ForEach-Object { Norm-Path ([string]$_.index) })
$hasMainStore = $false
$hasCodeStore = $false
$allSegmentsPositive = $statusRows.Count -gt 0
foreach ($row in $statusRows) {
    $p = Norm-Path ([string]$row.index)
    if ($p.EndsWith('/index.sqlite')) { $hasMainStore = $true }
    if ($p.EndsWith('/code.sqlite')) { $hasCodeStore = $true }
    if ((Get-Segments $row) -lt 1) { $allSegmentsPositive = $false }
}
Add-Result 'status-all-double-store' ($rAll.ExitCode -eq 0 -and $statusRows.Count -eq 2 -and $hasMainStore -and $hasCodeStore -and $allSegmentsPositive) ("stores=" + $statusRows.Count + " indexes=" + ($idxPaths -join ',') + " " + (First-Line $rAll.Stderr))

# --- 6. search --all --keyword: shared token hits both stores, refs well-formed ---
# Contract: with --all, one keyword search queries both stores and every JSON
# row carries segment_ref with the store's own prefix
# (Sources/digup/main.swift:408-412, :431-467, :500-506).
$sharedToken = [string]$manifest.tokens.shared
$resAllSearch = Search-Keyword 'all' $sharedToken
$sharedRows = @($resAllSearch.Rows)
$sharedRefs = @($sharedRows | ForEach-Object { [string]$_.segment_ref })
$refsFormOk = $sharedRows.Count -ge 1
$hasMainRef = $false
$hasCodeRef = $false
foreach ($ref in $sharedRefs) {
    if ($ref -match '^main:\d+$') { $hasMainRef = $true }
    elseif ($ref -match '^code:\d+$') { $hasCodeRef = $true }
    else { $refsFormOk = $false }
}
$sharedOk = ($resAllSearch.ExitCode -eq 0 -and $sharedRows.Count -ge 2 -and $refsFormOk -and $hasMainRef -and $hasCodeRef -and (Test-HitPath $sharedRows 'docs/shared-token.md') -and (Test-HitPath $sharedRows 'code-root/shared-code.md'))
Add-Result 'search-all-shared-token' $sharedOk ("rows=" + $sharedRows.Count + " refs=" + ($sharedRefs -join ',') + " token=" + $sharedToken)
Add-Result 'search-all-segment-ref-form' ($refsFormOk -and $hasMainRef -and $hasCodeRef) ("refs=" + ($sharedRefs -join ','))

# --- 7. bare numeric show is ambiguous across the two stores ---
# Contract (ef2a8b1): a bare id found in both stores throws
# "ambiguous segment <id>: use main:<id> or code:<id>"
# (Sources/digup/main.swift:573-575); the top-level catch writes "error: ..."
# to stderr and exits 1 (:1008-1009). Probe ids until one is ambiguous.
$codeStatusNow = Get-Status @('--code')
$codeSegmentsNow = Get-Segments $codeStatusNow.Data
$maxProbe = [Math]::Min([int]$script:MainSegmentsAfter, $codeSegmentsNow)
if ($maxProbe -gt 60) { $maxProbe = 60 }
$foundAmbiguous = 0
if ($maxProbe -ge 1) {
    for ($n = 1; $n -le $maxProbe; $n++) {
        $rShow = Invoke-Digup @('show', [string]$n)
        if ($rShow.ExitCode -ne 0 -and (($rShow.Stdout + "`n" + $rShow.Stderr) -match 'ambiguous')) { $foundAmbiguous = $n; break }
    }
}
Add-Result 'show-bare-number-ambiguous' ($foundAmbiguous -ge 1) ("probe range=1.." + $maxProbe + " (main segments=" + $script:MainSegmentsAfter + ", code segments=" + $codeSegmentsNow + ") found=" + $foundAmbiguous)

# --- 8. show main:N / code:N readback ---
# Contract: show selects one store by the ref prefix (main.swift:563-569) and
# its --json rows carry segment_ref (main.swift:588-592; row shape in
# Sources/digup/SearchService.swift:395).
$mainRef = $sharedRefs | Where-Object { $_ -match '^main:\d+$' } | Select-Object -First 1
$codeRef = $sharedRefs | Where-Object { $_ -match '^code:\d+$' } | Select-Object -First 1
foreach ($pair in @(
    @{ name = 'show-main-ref-readback'; ref = $mainRef; path = 'docs/shared-token.md' },
    @{ name = 'show-code-ref-readback'; ref = $codeRef; path = 'code-root/shared-code.md' }
)) {
    if ([string]::IsNullOrWhiteSpace([string]$pair.ref)) {
        Add-Result ([string]$pair.name) $false 'skipped: no ref of this prefix from step 6'
    } else {
        $rShowJson = Invoke-DigupJson @('show', [string]$pair.ref, '--json')
        $showRows = @(As-Array $rShowJson.Data)
        $okShow = ($rShowJson.ExitCode -eq 0 -and $showRows.Count -ge 1 -and ([string]$showRows[0].segment_ref -eq [string]$pair.ref) -and (Test-HitPath $showRows ([string]$pair.path)) -and ($rShowJson.Raw -match [regex]::Escape($sharedToken)))
        Add-Result ([string]$pair.name) $okShow ("ref=" + [string]$pair.ref + " rows=" + $showRows.Count + " " + (First-Line $rShowJson.Stderr))
    }
}

# --- 9. package.json project-marker toggle (main store) ---
# Contract: a folder holding a project marker (package.json is one,
# Sources/DigUpKit/Rules.swift:18-21) becomes a project root
# (Crawler.swift:136,171-172); main-store files inside a project root are
# left out except screenshots (Crawler.swift:228-244). Adding package.json
# must therefore un-hit the doc; removing it must hit again.
$marker = $manifest.markerToggle
$markerToken = [string]$marker.token
$packageAbs = Join-Path $script:WorkDirResolved ([string]$marker.packageJson -replace '/', '\')
$resMarker = Search-Keyword 'main' $markerToken
Add-Result 'marker-before-hit' ($resMarker.ExitCode -eq 0 -and $resMarker.Rows.Count -ge 1 -and (Test-HitPath $resMarker.Rows ([string]$marker.file))) ("rows=" + $resMarker.Rows.Count + " token=" + $markerToken)
[IO.File]::WriteAllText($packageAbs, ('{"name":"digup-synth-marker","private":true}' + "`n"), $Utf8NoBom)
$r = Invoke-Digup @('index', $MainRoot)
Add-Result 'marker-reindex-after-add' ($r.ExitCode -eq 0 -and $r.Stdout -match 'sync:') ("exit=" + $r.ExitCode + " " + (First-Line $r.Stderr))
$script:SearchCache.Clear()
$resMarker = Search-Keyword 'main' $markerToken
Add-Result 'marker-after-package-json-miss' ($resMarker.ExitCode -eq 0 -and $resMarker.Rows.Count -eq 0) ("rows=" + $resMarker.Rows.Count + " token=" + $markerToken)
Remove-Item -LiteralPath $packageAbs -Force
$r = Invoke-Digup @('index', $MainRoot)
Add-Result 'marker-reindex-after-remove' ($r.ExitCode -eq 0 -and $r.Stdout -match 'sync:') ("exit=" + $r.ExitCode + " " + (First-Line $r.Stderr))
$script:SearchCache.Clear()
$resMarker = Search-Keyword 'main' $markerToken
Add-Result 'marker-after-remove-hit' ($resMarker.ExitCode -eq 0 -and $resMarker.Rows.Count -ge 1 -and (Test-HitPath $resMarker.Rows ([string]$marker.file))) ("rows=" + $resMarker.Rows.Count + " token=" + $markerToken)

# --- summary ---
$failed = @($script:Results | Where-Object { -not $_.pass }).Count
$exitCode = if ($failed -gt 0) { 1 } else { 0 }
Write-Summary $exitCode | Out-Null
exit $exitCode
