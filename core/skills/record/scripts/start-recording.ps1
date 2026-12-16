param(
    [string]$Description = "",
    [switch]$Audio,
    [switch]$FullDesktop
)

$ErrorActionPreference = "Stop"

$stateDir = Join-Path $env:TEMP "claude-record"
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
$stateFile = Join-Path $stateDir "state.json"

if (Test-Path $stateFile) {
    $existing = Get-Content $stateFile -Raw | ConvertFrom-Json
    Write-Error "A recording is already in progress (PID $($existing.Pid), started for '$($existing.Description)'). Stop it first."
    exit 1
}

$tmpFile = Join-Path $stateDir "capture-tmp.mp4"
if (Test-Path $tmpFile) { Remove-Item $tmpFile -Force }

# Default capture target is whatever window currently has OS focus - not a
# named/matched window. This is app-agnostic by construction: no title or
# process-name matching, so it works identically for a browser, an Electron
# app, or any native Win32 app, with no risk of matching a decoy window among
# several open ones. Because the target is by definition already focused,
# none of the old machinery to force a *named* window into a capturable state
# (minimize/restore, synthetic Alt keypress to steal focus, SetForegroundWindow)
# is needed anymore - that machinery only existed to handle a window that
# wasn't already the one in focus.
$captureArgs = @()
if (-not $FullDesktop) {
    Add-Type -Name WinFind -Namespace ClaudeRecord -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern int GetWindowTextLength(IntPtr hWnd);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, System.Text.StringBuilder lpString, int nMaxCount);
[DllImport("user32.dll")] public static extern int GetSystemMetrics(int nIndex);
[DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
'@

    # The calling agent just asked the user to confirm the target app is open
    # and focused - but answering that question necessarily leaves whatever
    # asked it (this terminal/IDE) focused, not the target. Give the user a
    # window to switch back before resolving the capture target, or every
    # recording would silently capture the wrong (chat/terminal) window.
    Write-Output "Switch to the target app now - capturing in 5 seconds..."
    Start-Sleep -Seconds 5

    $hwnd = [ClaudeRecord.WinFind]::GetForegroundWindow()
    if ($hwnd -eq [IntPtr]::Zero) {
        Write-Error "No window currently has focus. Focus the target app and retry, or pass -FullDesktop to record the whole screen."
        exit 1
    }

    # DWMWA_EXTENDED_FRAME_BOUNDS = 9. Returns the visually accurate window
    # edge, already excluding the invisible resize-border/shadow padding that
    # GetWindowRect includes (the source of the old +/-8px "DWM quirk" clamp
    # this replaces). Not DPI-adjusted, and only valid once a window has been
    # shown - both are moot here since the target is already visible and
    # focused by the time this runs.
    $rect = New-Object ClaudeRecord.WinFind+RECT
    $hr = [ClaudeRecord.WinFind]::DwmGetWindowAttribute($hwnd, 9, [ref]$rect, 16)
    if ($hr -ne 0) {
        Write-Error "DwmGetWindowAttribute failed (HRESULT $hr) for the focused window. Pass -FullDesktop to record the whole screen instead."
        exit 1
    }

    $cx = $rect.Left
    $cy = $rect.Top
    $cw = $rect.Right - $rect.Left
    $ch = $rect.Bottom - $rect.Top
    if ($cw -le 0 -or $ch -le 0) {
        Write-Error "Focused window resolved to a zero/negative-size rect ($($cw)x$($ch)). Pass -FullDesktop to record the whole screen instead."
        exit 1
    }

    # Defensive clamp: a safety net against partially-off-screen or
    # multi-monitor edge cases (e.g. a window dragged half off a display
    # edge), not a routine correction like the old GetWindowRect-based clamp
    # was - DWM's extended frame bounds shouldn't normally need this. gdigrab
    # hard-errors on an out-of-bounds offset/size rather than clamping itself,
    # so this turns a would-be opaque ffmpeg failure into a clear one instead.
    $vLeft = [ClaudeRecord.WinFind]::GetSystemMetrics(76)   # SM_XVIRTUALSCREEN
    $vTop = [ClaudeRecord.WinFind]::GetSystemMetrics(77)    # SM_YVIRTUALSCREEN
    $vWidth = [ClaudeRecord.WinFind]::GetSystemMetrics(78)  # SM_CXVIRTUALSCREEN
    $vHeight = [ClaudeRecord.WinFind]::GetSystemMetrics(79) # SM_CYVIRTUALSCREEN
    if ($cx -lt $vLeft) { $cw += ($cx - $vLeft); $cx = $vLeft }
    if ($cy -lt $vTop) { $ch += ($cy - $vTop); $cy = $vTop }
    if ($cx + $cw -gt $vLeft + $vWidth) { $cw = $vLeft + $vWidth - $cx }
    if ($cy + $ch -gt $vTop + $vHeight) { $ch = $vTop + $vHeight - $cy }
    if ($cw -le 0 -or $ch -le 0) {
        Write-Error "Focused window's bounds fall entirely outside the virtual screen after clamping. Cannot record it."
        exit 1
    }
    # libx264 with yuv420p needs even width/height.
    if ($cw % 2 -ne 0) { $cw-- }
    if ($ch % 2 -ne 0) { $ch-- }
    $captureArgs = @("-offset_x", "$cx", "-offset_y", "$cy", "-video_size", "${cw}x${ch}")

    # Informational only - never fail the recording over a missing title
    # (e.g. UIPI can block reading another process's window text).
    $titleLen = [ClaudeRecord.WinFind]::GetWindowTextLength($hwnd)
    $sb = New-Object System.Text.StringBuilder ($titleLen + 1)
    [void][ClaudeRecord.WinFind]::GetWindowText($hwnd, $sb, $sb.Capacity)
    $windowTitle = $sb.ToString()
    if (-not $windowTitle) { $windowTitle = "(untitled window)" }
    Write-Output "Capturing focused window: '$windowTitle' ($cw x $ch at $cx,$cy)."
} else {
    Write-Output "Full desktop capture requested (-FullDesktop) - recording entire screen, uncropped."
}

$audioDevice = $null
if ($Audio) {
    $listOutput = & ffmpeg -list_devices true -f dshow -i dummy 2>&1 | Out-String
    $audioLines = @([regex]::Matches($listOutput, '"([^"]+)"\s*\(audio\)') | ForEach-Object { $_.Groups[1].Value })
    if ($audioLines) {
        $stereoMix = $audioLines | Where-Object { $_ -match "Stereo Mix|What U Hear|Loopback" } | Select-Object -First 1
        $audioDevice = if ($stereoMix) { $stereoMix } else { $audioLines[0] }
    }
}

$ffmpegArgs = @("-f", "gdigrab", "-framerate", "30") + $captureArgs + @("-i", "desktop")
if ($audioDevice) {
    $ffmpegArgs += @("-f", "dshow", "-i", "audio=`"$audioDevice`"")
    $ffmpegArgs += @("-c:a", "aac", "-b:a", "160k")
}
$ffmpegArgs += @(
    "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
    "-movflags", "+frag_keyframe+empty_moov",
    "-y", "`"$tmpFile`""
)

$logOut = Join-Path $stateDir "ffmpeg-out.log"
$logErr = Join-Path $stateDir "ffmpeg-err.log"

$proc = Start-Process -FilePath "ffmpeg" -ArgumentList $ffmpegArgs -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput $logOut -RedirectStandardError $logErr

Start-Sleep -Milliseconds 800
if ($proc.HasExited) {
    Write-Error "ffmpeg exited immediately. Check $logErr for details."
    exit 1
}

$state = @{
    Pid         = $proc.Id
    TmpFile     = $tmpFile
    Description = $Description
    Audio       = [bool]$Audio
    AudioDevice = $audioDevice
}
$state | ConvertTo-Json | Set-Content -Path $stateFile

Write-Output "Recording started (PID $($proc.Id))."
if ($Audio -and -not $audioDevice) {
    Write-Output "WARNING: --audio requested but no dshow audio device was found (e.g. 'Stereo Mix' not enabled). Recording video only."
} elseif ($audioDevice) {
    Write-Output "Audio device: $audioDevice"
}
