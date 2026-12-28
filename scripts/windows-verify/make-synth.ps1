<#
.SYNOPSIS
  Creates an isolated synthetic tree + manifest.json for later Windows CLI
  verification of digup. Run this only on a throwaway root: it never touches
  any real index, model folder or settings.

.DESCRIPTION
  Layout created under -Root:
    docs\                     main-index root (basic docs, mutation fixtures,
                              duplicate-name pair, hidden/.noindex/cache dirs)
    code-root\                code-index root (a small git repo)
    index\                    empty; pass to digup as --index
    models\                   empty; copy/link the model files here, then
                              point DIGUP_MODELS at it (see verify-cli.ps1)
    manifest.json             paths + tokens + expected hit/miss cases

  Tokens (keyword-search targets; also in manifest.json "tokens"/"cases"):
    main hit   alpha    docs\alpha.md                    zzsynthalphaquokka
               report   docs\notes\report.md             zzsynthbravootter
               plain    docs\plain.md                    zzsynthplainheron
               dup-a    docs\dup-a\notes.txt             zzsynthdupfirstbadger
               dup-b    docs\dup-b\notes.txt             zzsynthdupsecondmole
               mutable-before docs\mutable.md            zzsynthbeforeheron
               mutable-after  docs\mutable.md (edited)   zzsynthafterheron
               deletable      docs\deletable.md          zzsynthdeleteibex
               rename         docs\rename-me.md          zzsynthrenamedjay
               shared       docs\shared-token.md          zzsynthsharedzebra
               marker       docs\marker\marker-doc.md     zzsynthmarkerlynx
    main miss  hidden   docs\.hidden-dir\hidden.md       zzsynthhiddenvole
               noindex  docs\blocked.noindex\blocked.md  zzsynthnoindexoryx
               cache    docs\cache\cached.md             zzsynthcachengerbil
    code hit   code-main  code-root\app\main.py          zzsynthcodepyfalcon
               code-shared  code-root\shared-code.md      zzsynthsharedzebra
    code miss  scratch    code-root\app\scratch.py       zzsynthscratchviper
                          (listed in code-root\.gitignore)
               generated  code-root\generated\gen-output.py
                                                            zzsynthgeneratedcobra

  CACHEDIR.TAG signature below is copied verbatim from
  Sources\DigUpKit\Rules.swift:170 (isCacheDirectory reads exactly these
  bytes; a wrong signature makes the cache assertion a false positive).

.PARAMETER Root
  Folder to create. Default: a unique folder under $env:TEMP. If the folder
  already exists and is not empty, the script refuses to overwrite it.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\make-synth.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File .\make-synth.ps1 -Root C:\Temp\digup-mytest
#>
[CmdletBinding()]
param([string]$Root)

$ErrorActionPreference = 'Stop'

# Verbatim from Sources\DigUpKit\Rules.swift:170:
#   let signature = Data("Signature: 8a477f597d28d172789f06886806bc55".utf8)
$CacheTagSignature = 'Signature: 8a477f597d28d172789f06886806bc55'

$TokenAlpha        = 'zzsynthalphaquokka'
$TokenReport       = 'zzsynthbravootter'
$TokenPlain        = 'zzsynthplainheron'
$TokenDupFirst     = 'zzsynthdupfirstbadger'
$TokenDupSecond    = 'zzsynthdupsecondmole'
$TokenBefore       = 'zzsynthbeforeheron'
$TokenAfter        = 'zzsynthafterheron'
$TokenDeletable    = 'zzsynthdeleteibex'
$TokenRename       = 'zzsynthrenamedjay'
$TokenShared       = 'zzsynthsharedzebra'
$TokenMarker       = 'zzsynthmarkerlynx'
$TokenHidden       = 'zzsynthhiddenvole'
$TokenNoindex      = 'zzsynthnoindexoryx'
$TokenCache        = 'zzsynthcachengerbil'
$TokenCodeMain     = 'zzsynthcodepyfalcon'
$TokenScratch      = 'zzsynthscratchviper'
$TokenGenerated    = 'zzsynthgeneratedcobra'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $suffix = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $Root = Join-Path $env:TEMP ("digup-windows-verify-" + $stamp + "-" + $suffix)
}
$Root = [IO.Path]::GetFullPath($Root)

if (Test-Path -LiteralPath $Root) {
    $existing = @(Get-ChildItem -LiteralPath $Root -Force)
    if ($existing.Count -gt 0) {
        throw "Root already exists and is not empty; refusing to overwrite: $Root"
    }
} else {
    New-Item -ItemType Directory -Path $Root -Force | Out-Null
}

$script:RootPath = $Root
$script:CreatedFiles = New-Object System.Collections.Generic.List[object]
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-SynthFile {
    param([string]$RelativePath, [string]$Content)
    $full = Join-Path $script:RootPath ($RelativePath -replace '/', '\')
    $dir = Split-Path -Parent $full
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [IO.File]::WriteAllText($full, $Content, $Utf8NoBom)
    $script:CreatedFiles.Add($RelativePath)
    Write-Host "created $RelativePath"
}

function New-DocContent {
    param([string]$Title, [string]$Token)
    return ("# " + $Title + "`n`nSynthetic verification sentence containing the token " + $Token + ".`n")
}

$MainRoot  = Join-Path $Root 'docs'
$CodeRoot  = Join-Path $Root 'code-root'
$IndexDir  = Join-Path $Root 'index'
$ModelsDir = Join-Path $Root 'models'

# --- code root: a small git repo first, so .gitignore is in place ---
if ($null -eq (Get-Command git -ErrorAction SilentlyContinue)) {
    throw 'git not found on PATH; code-root must be a git repo (install Git for Windows)'
}
New-Item -ItemType Directory -Path $CodeRoot -Force | Out-Null
Push-Location $CodeRoot
try {
    & git init -q
    if ($LASTEXITCODE -ne 0) { throw "git init failed (exit $LASTEXITCODE)" }
} finally {
    Pop-Location
}
Write-Host "created code-root (git init)"

# --- main-index docs ---
Write-SynthFile 'docs/alpha.md'            (New-DocContent 'Alpha' $TokenAlpha)
Write-SynthFile 'docs/notes/report.md'    (New-DocContent 'Report' $TokenReport)
Write-SynthFile 'docs/plain.md'           (New-DocContent 'Plain' $TokenPlain)
Write-SynthFile 'docs/dup-a/notes.txt'    (New-DocContent 'Duplicate A' $TokenDupFirst)
Write-SynthFile 'docs/dup-b/notes.txt'    (New-DocContent 'Duplicate B' $TokenDupSecond)
Write-SynthFile 'docs/mutable.md'         (New-DocContent 'Mutable' $TokenBefore)
Write-SynthFile 'docs/deletable.md'       (New-DocContent 'Deletable' $TokenDeletable)
Write-SynthFile 'docs/rename-me.md'       (New-DocContent 'Rename me' $TokenRename)
Write-SynthFile 'docs/shared-token.md'    (New-DocContent 'Shared' $TokenShared)
Write-SynthFile 'docs/marker/marker-doc.md' (New-DocContent 'Marker' $TokenMarker)
Write-SynthFile 'docs/.hidden-dir/hidden.md'      (New-DocContent 'Hidden' $TokenHidden)
Write-SynthFile 'docs/blocked.noindex/blocked.md' (New-DocContent 'Noindex' $TokenNoindex)
Write-SynthFile 'docs/cache/CACHEDIR.TAG' ($CacheTagSignature + "`n# Cached data`n")
Write-SynthFile 'docs/cache/cached.md'    (New-DocContent 'Cached' $TokenCache)

# --- code-index root ---
Write-SynthFile 'code-root/.gitignore' ("scratch.py`n*.log`n")
$codeMain = (@(
    '"""Synthetic code sample for DigUp Windows verification."""',
    ('def ' + $TokenCodeMain + '():'),
    ('    return "' + $TokenCodeMain + '"')
) -join "`n") + "`n"
Write-SynthFile 'code-root/app/main.py' $codeMain
Write-SynthFile 'code-root/shared-code.md' (New-DocContent 'Shared code' $TokenShared)
Write-SynthFile 'code-root/app/scratch.py' ("# Ignored by .gitignore; must not be code-indexed.`n`n" + $TokenScratch + " = 1`n")
Write-SynthFile 'code-root/generated/gen-output.py' ("# Generated code; must not be code-indexed.`n`n" + $TokenGenerated + " = 2`n")

# --- isolated index/models dirs (empty on purpose) ---
New-Item -ItemType Directory -Path $IndexDir -Force | Out-Null
New-Item -ItemType Directory -Path $ModelsDir -Force | Out-Null
Write-Host 'created index\ (empty; digup --index target)'
Write-Host 'created models\ (empty; copy/link model files here before verify-cli.ps1)'

# --- manifest ---
$manifest = [ordered]@{
    version           = 1
    generator         = 'scripts/windows-verify/make-synth.ps1'
    createdAt         = (Get-Date).ToString('o')
    root              = $Root
    mainRoot          = $MainRoot
    codeRoot          = $CodeRoot
    indexDir          = $IndexDir
    modelsDir         = $ModelsDir
    gitInitialized    = $true
    cacheTagSignature = $CacheTagSignature
    cacheTagSource    = 'Sources/DigUpKit/Rules.swift:170'
    tokens = [ordered]@{
        alpha        = $TokenAlpha
        report       = $TokenReport
        plain        = $TokenPlain
        dupFirst     = $TokenDupFirst
        dupSecond    = $TokenDupSecond
        mutableBefore = $TokenBefore
        mutableAfter  = $TokenAfter
        deletable    = $TokenDeletable
        rename       = $TokenRename
        shared       = $TokenShared
        marker       = $TokenMarker
        hidden       = $TokenHidden
        noindex      = $TokenNoindex
        cache        = $TokenCache
        codeMain     = $TokenCodeMain
        scratch      = $TokenScratch
        generated    = $TokenGenerated
    }
    cases = @(
        @{ id = 'main-alpha';        token = $TokenAlpha;     scope = 'main'; expect = 'hit';  path = 'docs/alpha.md' }
        @{ id = 'main-report';       token = $TokenReport;    scope = 'main'; expect = 'hit';  path = 'docs/notes/report.md' }
        @{ id = 'main-plain';        token = $TokenPlain;     scope = 'main'; expect = 'hit';  path = 'docs/plain.md' }
        @{ id = 'main-dup-first';    token = $TokenDupFirst;  scope = 'main'; expect = 'hit';  path = 'docs/dup-a/notes.txt' }
        @{ id = 'main-dup-second';   token = $TokenDupSecond; scope = 'main'; expect = 'hit';  path = 'docs/dup-b/notes.txt' }
        @{ id = 'main-mutable';      token = $TokenBefore;    scope = 'main'; expect = 'hit';  path = 'docs/mutable.md' }
        @{ id = 'main-deletable';    token = $TokenDeletable; scope = 'main'; expect = 'hit';  path = 'docs/deletable.md' }
        @{ id = 'main-rename';       token = $TokenRename;    scope = 'main'; expect = 'hit';  path = 'docs/rename-me.md' }
        @{ id = 'main-shared';       token = $TokenShared;    scope = 'main'; expect = 'hit';  path = 'docs/shared-token.md' }
        @{ id = 'main-marker';       token = $TokenMarker;    scope = 'main'; expect = 'hit';  path = 'docs/marker/marker-doc.md' }
        @{ id = 'main-hidden';       token = $TokenHidden;    scope = 'main'; expect = 'miss'; path = 'docs/.hidden-dir/hidden.md' }
        @{ id = 'main-noindex';      token = $TokenNoindex;   scope = 'main'; expect = 'miss'; path = 'docs/blocked.noindex/blocked.md' }
        @{ id = 'main-cache';        token = $TokenCache;     scope = 'main'; expect = 'miss'; path = 'docs/cache/cached.md' }
        @{ id = 'code-main';         token = $TokenCodeMain;  scope = 'code'; expect = 'hit';  path = 'code-root/app/main.py' }
        @{ id = 'code-shared';       token = $TokenShared;    scope = 'code'; expect = 'hit';  path = 'code-root/shared-code.md' }
        @{ id = 'code-scratch';      token = $TokenScratch;   scope = 'code'; expect = 'miss'; path = 'code-root/app/scratch.py' }
        @{ id = 'code-generated';    token = $TokenGenerated; scope = 'code'; expect = 'miss'; path = 'code-root/generated/gen-output.py' }
    )
    mutation = [ordered]@{
        mutableFile  = 'docs/mutable.md'
        beforeToken  = $TokenBefore
        afterToken   = $TokenAfter
        deleteFile   = 'docs/deletable.md'
        deleteToken  = $TokenDeletable
        renameFrom   = 'docs/rename-me.md'
        renameTo     = 'docs/renamed.md'
        renameToken  = $TokenRename
    }
    markerToggle = [ordered]@{
        dir         = 'docs/marker'
        file        = 'docs/marker/marker-doc.md'
        token       = $TokenMarker
        packageJson = 'docs/marker/package.json'
    }
    files = @($script:CreatedFiles.ToArray())
}

$manifestPath = Join-Path $Root 'manifest.json'
[IO.File]::WriteAllText($manifestPath, (($manifest | ConvertTo-Json -Depth 6) + "`n"), $Utf8NoBom)
Write-Host "created manifest.json"
Write-Host "root: $Root"
Write-Host "next: put the model files in models\, then run verify-cli.ps1 -DigupExe <digup.exe> -WorkDir `"$Root`""
exit 0
