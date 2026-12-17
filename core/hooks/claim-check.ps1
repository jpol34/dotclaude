#Requires -Version 7
<#
.SYNOPSIS
  Falsifies [src: ...] provenance markers in plan documents.

.DESCRIPTION
  Enforces the provenance rule in ~/.claude/CLAUDE.md "Claims in a plan carry their provenance". A marker nobody can check is decoration,
  so [src:] carries a verbatim quote and this greps for it.

  Checks only what is mechanically decidable:
    - the cited file exists
    - the quoted text actually appears in it
    - the cited line number lands on the quote

  It does not judge whether a claim is true, whether a marker is missing, or whether the right
  thing was cited. Those need a reader who opens the file.

  Advisory. Exit 0 always, findings to stderr. Blocking a write would teach authors to drop the
  markers instead of fixing the claims.

.NOTES
  Marker grammar:  [src: relative/or/abs/path.ext:LINE "verbatim quote"]
  Paths resolve against the git root of the edited file, then its directory, then as given.
  Quote matching is whitespace-insensitive so a reflowed source line still matches.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

try {
    $raw = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }
    $payload = $raw | ConvertFrom-Json
} catch { exit 0 }   # Never let a malformed payload break the user's edit.

$path = $payload.tool_input.file_path
if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path)) { exit 0 }

# Scope: plan documents only. Other markdown is not held to this rule.
if ($path -notmatch '[\\/]plans[\\/].*\.md$') { exit 0 }

try { $text = Get-Content -LiteralPath $path -Raw -ErrorAction Stop } catch { exit 0 }
if ([string]::IsNullOrWhiteSpace($text)) { exit 0 }

# Resolve cited paths relative to the repo root of the document being edited.
$docDir = Split-Path -Parent $path
$repoRoot = $null
try {
    Push-Location $docDir
    $r = git rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -eq 0 -and $r) { $repoRoot = $r.Trim() }
} catch { } finally { Pop-Location -ErrorAction SilentlyContinue }

function Resolve-Cited([string]$cited) {
    foreach ($base in @($repoRoot, $docDir)) {
        if ($base) {
            $candidate = Join-Path $base $cited
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
        }
    }
    if (Test-Path -LiteralPath $cited -PathType Leaf) { return $cited }
    return $null
}

# [src: path:line "quote"] — quote required, that is the whole point of the marker.
$pattern = '\[src:\s*([^\s:\]]+(?::[^\s:\]]+)*?):(\d+)\s+"([^"]{3,})"\s*\]'
$markers = [regex]::Matches($text, $pattern)

$checked = 0
$problems = [System.Collections.Generic.List[string]]::new()

foreach ($m in $markers) {
    $checked++
    $cited = $m.Groups[1].Value
    $line  = [int]$m.Groups[2].Value
    $quote = $m.Groups[3].Value

    $resolved = Resolve-Cited $cited
    if (-not $resolved) {
        $problems.Add("  [src: ${cited}:${line}] - file not found")
        continue
    }

    try { $lines = Get-Content -LiteralPath $resolved -ErrorAction Stop } catch {
        $problems.Add("  [src: ${cited}:${line}] - unreadable")
        continue
    }

    # Whitespace-insensitive containment: quoting code across a reflow should not fail.
    $needle = ($quote -replace '\s+', ' ').Trim()
    $hits = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $hay = ($lines[$i] -replace '\s+', ' ').Trim()
        if ($hay.Contains($needle)) { $hits += ($i + 1) }
    }

    if ($hits.Count -eq 0) {
        $problems.Add("  [src: ${cited}:${line}] - quote not found in file: `"$needle`"")
    }
    elseif (-not ($hits -contains $line)) {
        $near = ($hits | Sort-Object { [Math]::Abs($_ - $line) } | Select-Object -First 3) -join ', '
        $problems.Add("  [src: ${cited}:${line}] - quote found at line(s) $near, not $line")
    }
}

if ($checked -eq 0) { exit 0 }

if ($problems.Count -gt 0) {
    $doc = Split-Path -Leaf $path
    [Console]::Error.WriteLine("claim-check: $($problems.Count) of $checked [src:] marker(s) in $doc did not verify.")
    foreach ($p in $problems) { [Console]::Error.WriteLine($p) }
    [Console]::Error.WriteLine("Re-read the cited file. If the claim no longer holds, fix the claim rather than the marker.")
}

exit 0
