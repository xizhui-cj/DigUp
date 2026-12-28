<#
.SYNOPSIS
  Runs make-synth.ps1's tree through the digup CLI with isolated --index and
  DIGUP_MODELS, and asserts keyword hit/miss, edit/delete/rename resync, and
  single-file `status --in`. Prints one PASS/FAIL line per assertion and a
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
foreach ($case in @(As-Array $manifest.cases)) {
    $token = [string]$case.token
    $res = Search-Keyword ([string]$case.scope) $token
    $rows = @($res.Rows)
    $rowsBeforeMutation[$token] = $rows.Count
    if ([string]$case.expect -eq 'hit') {
        $ok = ($res.ExitCode -eq 0 -and $rows.Count -ge 1 -and (Test-HitPath $rows ([string]$case.path)))
        Add-Result ("search-" + [string]$case.id) $ok ("rows=" + $rows.Count + " token=" + $token + " expect-hit " + [string]$case.path + " " + (First-Line $res.Stderr))
    } else {
        $ok = ($res.ExitCode -eq 0 -and $rows.Count -eq 0)
        Add-Result ("search-" + [string]$case.id) $ok ("rows=" + $rows.Count + " token=" + $token + " expect-miss " + [string]$case.path + " " + (First-Line $res.Stderr))
    }
}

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

# --- summary ---
$failed = @($script:Results | Where-Object { -not $_.pass }).Count
$exitCode = if ($failed -gt 0) { 1 } else { 0 }
Write-Summary $exitCode | Out-Null
exit $exitCode
