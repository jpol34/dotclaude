param(
    [string]$Description = "",
    [int]$GifCapSeconds = 60,
    [double]$TrimSeconds = 0
)

$ErrorActionPreference = "Stop"

$stateDir = Join-Path $env:TEMP "claude-record"
$stateFile = Join-Path $stateDir "state.json"

if (-not (Test-Path $stateFile)) {
    Write-Error "No recording in progress."
    exit 1
}

$state = Get-Content $stateFile -Raw | ConvertFrom-Json
$desc = if ($Description) { $Description } elseif ($state.Description) { $state.Description } else { $null }
if (-not $desc) {
    Write-Error "No description available. Pass -Description to name the output file."
    exit 1
}

# A forceful kill (/F, TerminateProcess) gives ffmpeg no chance to flush its
# buffered output and finalize the mp4's moov box - confirmed live, killing
# ffmpeg with /F reliably produces a near-empty file ("moov atom not found")
# if the process hadn't yet written its first fragment, which quick/short
# recordings hit easily. Dropping /F sends a close signal (WM_CLOSE /
# CTRL_CLOSE_EVENT) that ffmpeg's own console control handler intercepts to
# shut down gracefully and write a valid trailer instead - the standard,
# documented way to stop ffmpeg cleanly from a script.
taskkill /PID $state.Pid /T 2>&1 | Out-Null

# Wait for it to actually exit before touching the file, since graceful
# shutdown isn't instantaneous. Poll instead of a single fixed sleep so short
# recordings don't wait longer than needed and longer ones aren't cut short.
# Fall back to a forceful kill only if it's still alive after a generous
# timeout, so stopping never hangs indefinitely - accepting a possibly
# truncated file in that (abnormal) case rather than never returning.
$waited = 0
while ((Get-Process -Id $state.Pid -ErrorAction SilentlyContinue) -and $waited -lt 10) {
    Start-Sleep -Milliseconds 500
    $waited += 0.5
}
if (Get-Process -Id $state.Pid -ErrorAction SilentlyContinue) {
    Write-Output "WARNING: ffmpeg did not exit gracefully within 10s - force-killing. Output may be truncated."
    taskkill /PID $state.Pid /T /F 2>&1 | Out-Null
    Start-Sleep -Seconds 1
}

if (-not (Test-Path $state.TmpFile)) {
    Remove-Item $stateFile -Force
    Write-Error "Recording process stopped but no capture file was produced."
    exit 1
}

# Slugify description -> lowercase kebab-case
$slug = $desc.ToLower()
$slug = [regex]::Replace($slug, "[^a-z0-9]+", "-")
$slug = $slug.Trim("-")

$outDir = Join-Path $env:USERPROFILE "Videos\claude-recordings"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

function Get-FreePath($dir, $slug, $ext) {
    $base = Join-Path $dir "$slug.$ext"
    if (-not (Test-Path $base)) { return $base }
    $n = 2
    while (Test-Path (Join-Path $dir "${slug}_v$n.$ext")) { $n++ }
    return Join-Path $dir "${slug}_v$n.$ext"
}

$finalMp4 = Get-FreePath $outDir $slug "mp4"
$finalGif = [System.IO.Path]::ChangeExtension($finalMp4, "gif")

# Cropping (unless -FullDesktop was passed) already happened live at capture
# time in start-recording.ps1 (gdigrab's offset_x/offset_y/video_size), so
# this is always a plain, lossless stream-copy remux - no filter needed.
& ffmpeg -y -i $state.TmpFile -c copy -movflags +faststart $finalMp4 2>&1 | Out-Null

# -TrimSeconds: cut a static lead-in (e.g. the page just loaded and the real
# action - an animation, a form fill, whatever - hasn't started yet) so the
# deliverable opens right as the actual demo does. This takes an EXPLICIT
# offset rather than trying to auto-detect "motion" from pixels: an earlier
# version used ffmpeg's freezedetect filter for that, but it measures
# whole-frame average pixel difference, and a small moving UI element (e.g. a
# marker/cursor a few px wide against an otherwise static page) changes that
# average by a negligible amount - confirmed live, it misread nearly an
# entire 12s clip of a small dot animating across a map as "frozen" and
# trimmed almost all of it away. Whoever is driving the recorded task (often
# this agent itself, via chrome-devtools MCP) already knows the real
# wall-clock gap between calling start-recording.ps1 and the moment the real
# action began - passing that number directly is both simpler and reliable
# where pixel heuristics aren't.
if ($TrimSeconds -gt 0) {
    $trimmedMp4 = Join-Path $stateDir "trimmed-tmp.mp4"
    & ffmpeg -y -i $finalMp4 -ss $TrimSeconds -c:v libx264 -preset medium -crf 20 -pix_fmt yuv420p -movflags +faststart $trimmedMp4 2>&1 | Out-Null
    Move-Item -Force $trimmedMp4 $finalMp4
    Write-Output "Trimmed $TrimSeconds`s of lead-in."
}

# Duration, for GIF cap notice
$durationStr = & ffprobe -v error -show_entries format=duration -of csv=p=0 $finalMp4
$duration = [double]$durationStr
$gifTrimmed = $duration -gt $GifCapSeconds

$paletteTmp = Join-Path $stateDir "palette.png"
$vf = "fps=12,scale=800:-1:flags=lanczos"
if ($gifTrimmed) {
    & ffmpeg -y -t $GifCapSeconds -i $finalMp4 -vf "$vf,palettegen" $paletteTmp 2>&1 | Out-Null
    & ffmpeg -y -t $GifCapSeconds -i $finalMp4 -i $paletteTmp -filter_complex "$vf`[x];[x][1:v]paletteuse" $finalGif 2>&1 | Out-Null
} else {
    & ffmpeg -y -i $finalMp4 -vf "$vf,palettegen" $paletteTmp 2>&1 | Out-Null
    & ffmpeg -y -i $finalMp4 -i $paletteTmp -filter_complex "$vf`[x];[x][1:v]paletteuse" $finalGif 2>&1 | Out-Null
}

Remove-Item $paletteTmp -Force -ErrorAction SilentlyContinue
Remove-Item $state.TmpFile -Force -ErrorAction SilentlyContinue
Remove-Item $stateFile -Force -ErrorAction SilentlyContinue

Write-Output "MP4: $finalMp4"
Write-Output "GIF: $finalGif"
if ($gifTrimmed) {
    Write-Output "Note: GIF trimmed to first ${GifCapSeconds}s (full recording is $([math]::Round($duration,1))s, see mp4 for the complete demo)."
}
