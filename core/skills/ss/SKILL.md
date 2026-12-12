---
name: ss
description: Grab whatever image is currently on the Windows clipboard (e.g. a Snagit capture) and view it, without saving a file and dragging it in manually.
disable-model-invocation: true
shell: powershell
---

## Clipboard capture

!`Add-Type -AssemblyName System.Windows.Forms,System.Drawing; if ([System.Windows.Forms.Clipboard]::ContainsImage()) { $img = [System.Windows.Forms.Clipboard]::GetImage(); $path = Join-Path $env:TEMP 'claude-ss.png'; $img.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); Write-Output $path } else { Write-Output 'NO_IMAGE_ON_CLIPBOARD' }`

## Instructions

The line above is the result of checking the Windows clipboard for an image.

- If it reads `NO_IMAGE_ON_CLIPBOARD`, tell the user no image was found on the clipboard. Remind them to capture with Snagit using its "Copy to Clipboard" output option (Capture window → Image tab → check "Copy to Clipboard"), then run `/ss` again.
- Otherwise it is a file path. Use the Read tool to view the PNG at that path, then respond to the user's request below.

$ARGUMENTS
