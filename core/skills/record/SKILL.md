---
name: record
description: Record the screen while performing or narrating a task and produce a shareable mp4 (plus a short capped-length gif preview). Use for "/record", "record a demo of X", "start recording" / "stop recording", or any request to capture a UI walkthrough or bug repro as a video to share with teammates. Silent by default; pass --audio for system/mic audio.
disable-model-invocation: false
---

PURPOSE

Turn a task you perform on screen (typically driving a browser via playwright or Claude in Chrome, but any on-screen activity) into a shareable video file. 30fps, native resolution, h264 mp4 as the primary deliverable, plus an automatically generated gif (capped at 60s) for inline previews in Slack/Teams/PRs.

By default (unless `-FullDesktop` is passed), capture is cropped LIVE to exactly the currently-focused window's region (gdigrab's offset_x/offset_y/video_size) — not full-desktop-then-crop-after. This matters for more than framing: encoding a full desktop (especially 4K) competes for CPU with whatever's being recorded, and on a modest box that contention can throttle the very thing being demoed to a crawl — confirmed live, an animation that normally finishes in ~12s took 40+ seconds under a full-desktop capture running alongside it. There is no title or process-name matching involved — the target is simply whatever window has OS focus at the moment recording starts, so this works identically for a browser, an Electron app, or any native Win32 app. If nothing has focus, or the focused window has no usable bounds, `start-recording.ps1` hard-fails rather than silently falling back to full desktop.

Two invocation shapes map to the same underlying start/stop mechanics — pick based on how the request is phrased.

## Auto mode — "/record <description>" or "record a demo of X"

One shot: you start capture, perform the task, stop capture, hand back paths. Use when the request names a task to do and record in the same breath.

1. Parse the request for an optional `--audio` flag, an optional `--full-desktop` flag, and the remaining text as the description (e.g. "record a demo of the login flow --audio" → description "demo of the login flow", audio on).
2. Decide whether this is one of the rare full-desktop cases (see "Deciding whether to crop to a window" below); if so, plan to pass `-FullDesktop`. Otherwise no window-related decision is needed — cropping to whatever's focused is the default.
3. Ask the user a blocking confirmation question — is the target app open and in focus right now? — and wait for a yes. This step is required in auto mode every time; it does not apply to manual mode (see below).
4. Run `scripts/start-recording.ps1 -Description "<description>"` (add `-Audio` and/or `-FullDesktop` as decided) via the PowerShell tool. The script itself will tell the user to switch to the target app and pause a few seconds before it resolves the capture target — no separate wait is needed on the agent's side beyond letting the script's own output return.
5. Perform the task exactly as you normally would (e.g. drive the browser via playwright or Claude in Chrome). Don't narrate extra steps just to pad the recording — record only what the task actually requires.
6. When the task is done, run `scripts/stop-recording.ps1 -Description "<description>"` via PowerShell. If the request asked to trim a static lead-in (or you know one exists, e.g. a page-load pause before the real action starts), add `-TrimSeconds <N>` — see "Trimming a static lead-in" below for how to get N.
7. Report back the full mp4 path and full gif path from the script's output verbatim — never guess or reconstruct the path yourself. Also relay which window `start-recording.ps1` reported it detected (from its stdout), so the user can confirm it captured the right thing, and mention if `-FullDesktop` was used. Mention if the script noted the gif was trimmed.

## Manual mode — "/record start [description] [--audio] [--full-desktop]" and "/record stop [description]"

Use when start and stop are explicitly separated (they may land in different turns of the conversation).

- On "start": parse `--audio`, `--full-desktop`, and any remaining text as an optional description (description can be blank here and supplied at stop instead). Decide the full-desktop question the same way as auto mode. Run `scripts/start-recording.ps1 -Description "<description>"` with `-Audio`/`-FullDesktop` as decided. Report that recording has begun; do not perform any task automatically — wait for further instructions. No blocking confirmation question is needed here — the separate start/stop turns already mean you're in control of timing, so by the time you say "start" the target should already be focused.
- On "stop": parse any trailing text as the description. Run `scripts/stop-recording.ps1 -Description "<description>"`. If neither start nor stop ever received a description, the script will error — ask the user for one rather than inventing it.
- Report back the full mp4 and gif paths from the script's output verbatim, along with which window `start-recording.ps1` reported it detected.

## Deciding whether to crop to a window

Cropping to whatever window currently has OS focus is now the default and requires no parameter — `start-recording.ps1` resolves the target itself (`GetForegroundWindow`) at start time. This works identically for a browser, an Electron app, or any native Win32 app; there's no title or process matching involved, so there's no decoy-window risk to reason about.

Pass `-FullDesktop` to skip this default only when the task genuinely spans multiple windows/monitors that all matter to the viewer (e.g. "record me dragging a file from Explorer into the browser") — that's the case full-desktop capture exists for, not the default case — or when the user explicitly asks for the whole screen ("record my whole screen", "don't crop it").

If the focused window can't be resolved to a usable rect (nothing has focus, or the resolved rect is degenerate), `start-recording.ps1` hard-fails rather than silently falling back to full desktop — don't paper over that failure; surface it to the user (see Rules below). The crop rect is fixed at start time — a window that moves or resizes mid-recording will drift out of frame, an accepted trade-off for "record this app" capture (see the code comment in `start-recording.ps1`).

## Trimming a static lead-in — `-TrimSeconds <N>`

If the recorded task has an idle/static moment at the start (e.g. a page just loaded and the actual animation/action hasn't begun yet), pass `-TrimSeconds <N>` to `stop-recording.ps1` to cut that many seconds off the front, so the deliverable opens right as the real action does. Parse a request like "trim the beginning", "start when it starts moving", "cut the static part" as a request for this.

This takes an EXPLICIT offset, not an auto-detected one — an earlier version tried auto-detecting "motion" via ffmpeg's `freezedetect` filter, which measures whole-frame average pixel difference. That's fine for a genuinely frozen video feed, but fails for the common case here: a small moving UI element (a cursor, a marker, a small animated dot) against an otherwise static page changes that whole-frame average by a negligible amount, so freezedetect reads the ENTIRE clip as "frozen" and would trim almost all of it away — confirmed live, it destroyed a demo this way. You (the one driving the recorded task, often via playwright or Claude in Chrome) already know the real wall-clock gap between calling `start-recording.ps1` and the moment the actual action began — measure that (e.g. note the time right after `start-recording.ps1` returns, then again right before the real action starts) and pass it directly as `-TrimSeconds`. That's simpler and correct where a pixel heuristic isn't.

## Rules

- Never fabricate a file path. Only report paths the scripts actually printed.
- If `start-recording.ps1` reports a recording is already in progress, don't start a second one — tell the user and offer to stop the existing one first.
- If `--audio` was requested but the script warns no dshow audio device was found, tell the user the recording proceeded silently instead of failing the whole task.
- If `start-recording.ps1` hard-fails because no window is focused (or the focused window has no usable bounds), don't retry blindly — tell the user, and confirm the target app is open/focused (or that `-FullDesktop` is what they actually want) before trying again.
- Output files live in `%USERPROFILE%\Videos\claude-recordings\` as `<descriptive-kebab-case-name>.mp4` / `.gif`, colliding names get `_v2`, `_v3`, etc. — never invent a different naming scheme.
- This captures the visible screen only. It has no relationship to the screenshot/trace tools of playwright or Claude in Chrome — don't mix them into the same deliverable.
