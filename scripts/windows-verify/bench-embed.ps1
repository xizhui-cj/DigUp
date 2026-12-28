<#
.SYNOPSIS
  CPU vs auto-device (GPU when available) benchmark for image-embedding index
  builds: times `digup index` twice over the same generated PNGs, once with
  DIGUP_DEVICE=cpu and once with DIGUP_DEVICE cleared (default device
  selection), each time on a fresh isolated --index, then prints
  "cpu=<Ns> gpu=<Ns> speedup=<x> <multiplier>" plus one verify-style detail
  line (PASS/FAIL bench-embed - ...). Exit 0 = both passes ok with equal
  segment/vector counts, 1 = generation / index / status / count mismatch,
  2 = could not start (missing argument or binary, unsafe/stale target).

.DESCRIPTION
  This measures image-embedding index-build speed - the GPU payoff point.

  上游设计（不要在此脚本里绕过）:
  - 文字查询编码在 Windows 上强制 CPU（Sources\digup\main.swift:976-981:
    非 macOS 的 search-service 设 cpuOnly=true，注释见 :977-978）；本基准
    只测图片嵌入建库，不测查询延迟。
  - llama 的 Vulkan 后端是动态加载（GGML_BACKEND_DL=ON，
    scripts\build-llama.sh:113）：第二趟清掉 DIGUP_DEVICE 走默认设备选择，
    有 Vulkan 驱动时为 GPU，没装驱动的机器自动回退 CPU，此时 speedup 约 1
    是预期回退，不是脚本错误；明细行第二趟标为 gpu-auto 表示此语义。

  Image generation:
  - Primary: repo Vendor\ffmpeg\bin\ffmpeg.exe, lavfi testsrc
    (640x480, rate=30, output-seek to second <i> so frame/timecode content
    differs per image), PNG into <WorkDir>\imgs\img-NNNN.png.
  - Fallback (flagged as imgGen=fallback-drawing in the detail line): the
    vendored ffmpeg is a minimal build (scripts\build-ffmpeg.sh:47-62
    enables neither lavfi sources nor a PNG encoder), so if testsrc
    rendering fails the script generates the same-size, per-file-distinct
    PNGs with System.Drawing inside <WorkDir>\imgs instead. Both passes
    index the identical folder, so the comparison stays fair either way.
  - The ffmpeg executable itself missing is still a hard start error
    (exit 2, below); the fallback only covers "present but cannot render".

  Safety (do not weaken):
  - -DigupExe, -WorkDir, -ModelsDir are required; missing -> exit 2.
  - Index dir is the single subdir <WorkDir>\index. Every digup call goes
    through Invoke-Digup, which always appends --index <WorkDir>\index.
    There is no code path that omits it.
  - If <WorkDir>\index already exists before the run, the script refuses
    to start (exit 2) instead of overwriting an old index. A non-empty
    <WorkDir>\imgs is refused the same way: WorkDir is single-use.
  - $env:DIGUP_MODELS points at the caller-supplied -ModelsDir (the real
    model dir, read-only reference; this script copies nothing there and
    writes no index outside WorkDir). Generated images live only in
    <WorkDir>\imgs.
  - Between passes the script deletes only <WorkDir>\index (leaf name and
    WorkDir containment are re-asserted before the recursive delete) and
    recreates it empty, so pass 2 builds from scratch like pass 1.
  - Per pass it records the `digup index` subprocess elapsed seconds,
    its exit code, and segments/vectors parsed from `status --json`
    (Sources\digup\main.swift:614-626: fields "segments"/"vectors").

.PARAMETER DigupExe
  Path to the installed helper digup.exe (required).

.PARAMETER WorkDir
  Disposable temp root (required). Created if missing. Holds imgs\ and the
  single isolated index\ subdir; must not already contain an old index.

.PARAMETER ModelsDir
  Real model directory holding the .gguf files (required). Referenced via
  DIGUP_MODELS only; never copied, never written by this script.

.PARAMETER Count
  Number of 640x480 PNGs to generate and index. Default: 16.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\bench-embed.ps1 `
    -DigupExe D:\path\to\helper\digup.exe -WorkDir C:\Temp\digup-bench-... `
    -ModelsDir D:\path\to\models -Count 16
#>
[CmdletBinding()]
param(
    [string]$DigupExe,
    [string]$WorkDir,
    [string]$ModelsDir,
    [int]$Count = 16
)

$ErrorActionPreference = 'Continue'

function Exit-StartError {
    param([string]$Detail)
    [Console]::Error.WriteLine('ERROR: ' + $Detail)
    exit 2
}

function Norm-Path {
    param([string]$Path)
    if ([string]::IsNullOrEmpty($Path)) { return '' }
    return ($Path -replace '\\', '/').TrimEnd('/').ToLowerInvariant()
}

function Assert-InsideWorkDir {
    param([string]$Path, [string]$Label)
    $workNorm = (Norm-Path $script:WorkDirResolved) + '/'
    if (-not ((Norm-Path $Path).StartsWith($workNorm))) {
        Exit-StartError ("refusing to run: " + $Label + " escapes WorkDir: " + $Path)
    }
}

function First-Line {
    param([string]$Text, [int]$Max = 160)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $line = ($Text -split "`r?`n")[0].Trim()
    if ($line.Length -gt $Max) { $line = $line.Substring(0, $Max) }
    return $line
}

function Format-Seconds {
    param([double]$Seconds)
    return $Seconds.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
}

# The ONLY way digup is invoked. --index is appended here, unconditionally.
function Invoke-Digup {
    param([string[]]$ArgumentList)
    $fullArgs = @($ArgumentList) + @('--index', $script:IndexDirResolved)
    $errFile = Join-Path $script:WorkDirResolved ('bench-stderr-' + [guid]::NewGuid().ToString('N') + '.txt')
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

function Get-StatusCounts {
    param($Data)
    $segments = -1
    $vectors = -1
    if ($null -ne $Data) {
        try { $segments = [int]$Data.segments } catch { $segments = -1 }
        try { $vectors = [int]$Data.vectors } catch { $vectors = -1 }
    }
    return [pscustomobject]@{ Segments = $segments; Vectors = $vectors }
}

# One timed index build on the (already recreated, empty) isolated index.
# DIGUP_DEVICE is set by the caller before each pass; only the `index`
# subprocess is timed, status is read afterwards and not timed.
function Invoke-IndexPass {
    param([string]$Label)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Digup @('index', $script:ImgsDirResolved)
    $sw.Stop()
    $status = Invoke-DigupJson @('status', '--json')
    $counts = Get-StatusCounts $status.Data
    return [pscustomobject]@{
        Label = $Label
        Seconds = $sw.Elapsed.TotalSeconds
        ExitCode = $r.ExitCode
        Segments = $counts.Segments
        Vectors = $counts.Vectors
        StatusExitCode = $status.ExitCode
        Stderr = (First-Line $r.Stderr)
    }
}

function Invoke-FfmpegTestsrc {
    param([int]$Index, [string]$OutPath)
    $script:LastFfmpegError = ''
    $errFile = Join-Path $script:WorkDirResolved 'bench-ffmpeg-stderr.txt'
    $ffmpegArgs = @('-hide_banner', '-y', '-f', 'lavfi', '-i', 'testsrc=size=640x480:rate=30',
        '-ss', [string]$Index, '-frames:v', '1', '-update', '1', $OutPath)
    $null = & $script:FfmpegExeResolved @ffmpegArgs 2>$errFile
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 1 }
    if (Test-Path -LiteralPath $errFile) {
        $script:LastFfmpegError = First-Line ([IO.File]::ReadAllText($errFile))
    }
    if ($code -ne 0) { return $false }
    if (-not (Test-Path -LiteralPath $OutPath -PathType Leaf)) { return $false }
    return ((Get-Item -LiteralPath $OutPath).Length -gt 0)
}

# Fallback only (see header): distinct 640x480 PNG per index via System.Drawing.
function New-ImageViaDrawing {
    param([int]$Index, [string]$OutPath)
    $script:LastDrawingError = ''
    try {
        $seed = 1000 + $Index
        $r1 = ($seed * 37) % 256
        $g1 = ($seed * 91 + 40) % 256
        $b1 = ($seed * 53 + 120) % 256
        $r2 = ($seed * 67 + 90) % 256
        $g2 = ($seed * 29 + 160) % 256
        $b2 = ($seed * 113 + 30) % 256
        $x1 = ($seed * 47) % 440
        $y1 = ($seed * 31) % 320
        $bmp = New-Object System.Drawing.Bitmap(640, 480)
        $graphics = [System.Drawing.Graphics]::FromImage($bmp)
        $brush1 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, $r2, $g2, $b2))
        $brush2 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 255 - $r1, 255 - $g1, 255 - $b1))
        $penColor = [System.Drawing.Color]::FromArgb(255, $r1, $g1, $b1)
        $pen = New-Object System.Drawing.Pen($penColor, 6.0)
        $graphics.Clear([System.Drawing.Color]::FromArgb(255, $r1, $g1, $b1))
        $graphics.FillRectangle($brush1, 0, 0, 640, 480)
        $graphics.FillEllipse($brush2, $x1, $y1, 160, 120)
        $graphics.DrawLine($pen, 0, 480 - $y1, 640, $y1)
        $graphics.DrawRectangle($pen, $x1 % 320, $y1 % 240, 200, 150)
        $pen.Dispose()
        $brush2.Dispose()
        $brush1.Dispose()
        $graphics.Dispose()
        $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
    } catch {
        $script:LastDrawingError = $_.Exception.Message
        return $false
    }
    if (-not (Test-Path -LiteralPath $OutPath -PathType Leaf)) { return $false }
    return ((Get-Item -LiteralPath $OutPath).Length -gt 0)
}

function Exit-GenerationFailure {
    param([string]$Detail)
    Write-Host ("FAIL bench-embed - image generation failed: " + $Detail)
    exit 1
}

# --- missing arguments: exit before doing anything ---
if ([string]::IsNullOrWhiteSpace($DigupExe) -or [string]::IsNullOrWhiteSpace($WorkDir) -or [string]::IsNullOrWhiteSpace($ModelsDir)) {
    Exit-StartError '-DigupExe, -WorkDir and -ModelsDir are required (see -? / header of this script).'
}
if ($Count -lt 1) {
    Exit-StartError ("-Count must be >= 1, got " + $Count)
}
if ([string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    Exit-StartError 'cannot locate script folder ($PSScriptRoot empty); run as a file, not dot-sourced.'
}

# --- prechecks: resolve everything, prove isolation, then set DIGUP_MODELS ---
$script:DigupExeResolved = [IO.Path]::GetFullPath($DigupExe)
$script:WorkDirResolved = [IO.Path]::GetFullPath($WorkDir)
$script:ModelsDirResolved = [IO.Path]::GetFullPath($ModelsDir)
$script:RepoRootResolved = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$script:FfmpegExeResolved = Join-Path $script:RepoRootResolved 'Vendor\ffmpeg\bin\ffmpeg.exe'
$script:IndexDirResolved = Join-Path $script:WorkDirResolved 'index'
$script:ImgsDirResolved = Join-Path $script:WorkDirResolved 'imgs'

if (-not (Test-Path -LiteralPath $script:DigupExeResolved -PathType Leaf)) {
    Exit-StartError ("digup exe not found: " + $script:DigupExeResolved)
}
if (-not (Test-Path -LiteralPath $script:ModelsDirResolved -PathType Container)) {
    Exit-StartError ("models dir not found: " + $script:ModelsDirResolved)
}
if (-not (Test-Path -LiteralPath $script:FfmpegExeResolved -PathType Leaf)) {
    Exit-StartError ("ffmpeg not found: " + $script:FfmpegExeResolved + " (expected the repo Vendor ffmpeg derived from this script's location; restore it via scripts\build-ffmpeg.sh. This script does not fall back to a PATH ffmpeg, by design.)")
}
if ((Test-Path -LiteralPath $script:WorkDirResolved -PathType Leaf)) {
    Exit-StartError ("WorkDir exists as a file, not a folder: " + $script:WorkDirResolved)
}
if (-not (Test-Path -LiteralPath $script:WorkDirResolved -PathType Container)) {
    New-Item -ItemType Directory -Path $script:WorkDirResolved -Force | Out-Null
}
Assert-InsideWorkDir $script:IndexDirResolved '--index target'
Assert-InsideWorkDir $script:ImgsDirResolved 'imgs dir'
if (Test-Path -LiteralPath $script:IndexDirResolved) {
    Exit-StartError ("refusing to overwrite old index dir (use a fresh WorkDir): " + $script:IndexDirResolved)
}
if (Test-Path -LiteralPath $script:ImgsDirResolved -PathType Leaf) {
    Exit-StartError ("imgs path exists as a file (use a fresh WorkDir): " + $script:ImgsDirResolved)
}
if (Test-Path -LiteralPath $script:ImgsDirResolved -PathType Container) {
    if (@(Get-ChildItem -LiteralPath $script:ImgsDirResolved -Force).Count -gt 0) {
        Exit-StartError ("refusing to reuse non-empty imgs dir (use a fresh WorkDir): " + $script:ImgsDirResolved)
    }
} else {
    New-Item -ItemType Directory -Path $script:ImgsDirResolved -Force | Out-Null
}

$env:DIGUP_MODELS = $script:ModelsDirResolved
Write-Host ("index (isolated): " + $script:IndexDirResolved)
Write-Host ("DIGUP_MODELS (read-only ref): " + $env:DIGUP_MODELS)
Write-Host ("imgs (generated in WorkDir): " + $script:ImgsDirResolved)

# --- generate Count distinct 640x480 PNGs into <WorkDir>\imgs ---
$script:ImgGenMode = 'ffmpeg-lavfi'
$firstPath = Join-Path $script:ImgsDirResolved ('img-{0:D4}.png' -f 0)
if (Invoke-FfmpegTestsrc 0 $firstPath) {
    for ($i = 1; $i -lt $Count; $i++) {
        $path = Join-Path $script:ImgsDirResolved ('img-{0:D4}.png' -f $i)
        if (-not (Invoke-FfmpegTestsrc $i $path)) {
            Exit-GenerationFailure ("ffmpeg testsrc failed at index=" + $i + " exit/stderr: " + $script:LastFfmpegError)
        }
    }
} else {
    [Console]::Error.WriteLine('WARN vendor ffmpeg could not render lavfi testsrc PNG (' + $script:LastFfmpegError + '); falling back to System.Drawing PNG generation (imgGen=fallback-drawing).')
    $script:ImgGenMode = 'fallback-drawing'
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    } catch {
        Exit-GenerationFailure ("System.Drawing unavailable for fallback: " + $_.Exception.Message)
    }
    Remove-Item -LiteralPath $firstPath -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt $Count; $i++) {
        $path = Join-Path $script:ImgsDirResolved ('img-{0:D4}.png' -f $i)
        if (-not (New-ImageViaDrawing $i $path)) {
            Exit-GenerationFailure ("System.Drawing PNG failed at index=" + $i + ": " + $script:LastDrawingError)
        }
    }
}

# --- pass 1: CPU, fresh index ---
$env:DIGUP_DEVICE = 'cpu'
New-Item -ItemType Directory -Path $script:IndexDirResolved -Force | Out-Null
$cpuPass = Invoke-IndexPass 'cpu'

# --- pass 2: default device selection (GPU when available), rebuilt index ---
Remove-Item Env:DIGUP_DEVICE -ErrorAction SilentlyContinue
Assert-InsideWorkDir $script:IndexDirResolved '--index target'
if ((Split-Path -Leaf $script:IndexDirResolved) -ne 'index') {
    Exit-StartError ("refusing to delete unexpected index path: " + $script:IndexDirResolved)
}
Remove-Item -LiteralPath $script:IndexDirResolved -Recurse -Force
New-Item -ItemType Directory -Path $script:IndexDirResolved -Force | Out-Null
$gpuPass = Invoke-IndexPass 'gpu-auto'

# --- summary line + verify-style detail line ---
$cpuSec = Format-Seconds $cpuPass.Seconds
$gpuSec = Format-Seconds $gpuPass.Seconds
$speedupText = 'n/a'
if ($gpuPass.Seconds -gt 0 -and $cpuPass.ExitCode -eq 0 -and $gpuPass.ExitCode -eq 0) {
    $speedupText = Format-Seconds ($cpuPass.Seconds / $gpuPass.Seconds)
}
$bei = [string]([char]0x500D)
$summary = 'cpu=' + $cpuSec + 's gpu=' + $gpuSec + 's speedup=' + $speedupText
if ($speedupText -ne 'n/a') { $summary = $summary + ' ' + $bei }

$ok = ($cpuPass.ExitCode -eq 0 -and $gpuPass.ExitCode -eq 0 -and
    $cpuPass.StatusExitCode -eq 0 -and $gpuPass.StatusExitCode -eq 0 -and
    $cpuPass.Segments -gt 0 -and $cpuPass.Vectors -gt 0 -and
    $cpuPass.Segments -eq $gpuPass.Segments -and $cpuPass.Vectors -eq $gpuPass.Vectors)
$word = if ($ok) { 'PASS' } else { 'FAIL' }
$detail = 'count=' + $Count + ' imgGen=' + $script:ImgGenMode +
    ' cpu(exit=' + $cpuPass.ExitCode + ',segments=' + $cpuPass.Segments + ',vectors=' + $cpuPass.Vectors + ',statusExit=' + $cpuPass.StatusExitCode + ',' + $cpuSec + 's)' +
    ' gpu-auto(exit=' + $gpuPass.ExitCode + ',segments=' + $gpuPass.Segments + ',vectors=' + $gpuPass.Vectors + ',statusExit=' + $gpuPass.StatusExitCode + ',' + $gpuSec + 's)' +
    ' speedup=' + $speedupText +
    ' index=' + $script:IndexDirResolved + ' imgs=' + $script:ImgsDirResolved +
    ' models=' + $script:ModelsDirResolved + ' digup=' + $script:DigupExeResolved
if (-not $ok) {
    if (-not [string]::IsNullOrWhiteSpace([string]$cpuPass.Stderr)) { $detail = $detail + ' cpu-stderr: ' + $cpuPass.Stderr }
    if (-not [string]::IsNullOrWhiteSpace([string]$gpuPass.Stderr)) { $detail = $detail + ' gpu-stderr: ' + $gpuPass.Stderr }
}

Write-Host $summary
Write-Host ($word + ' bench-embed - ' + $detail)
if ($ok) { exit 0 } else { exit 1 }
