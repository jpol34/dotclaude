#Requires -Version 7
<#
.SYNOPSIS
  Falsifies [src: ...] provenance markers in plan documents, and primary-quoted quotes in research reports.

.DESCRIPTION
  Enforces the provenance rule in ~/.claude/CLAUDE.md "Claims in a plan carry their provenance". A marker nobody can check is decoration,
  so [src:] carries a verbatim quote and this greps for it.

  Checks only what is mechanically decidable:
    - the cited file exists
    - the quoted text actually appears in it
    - the cited line number lands on the quote

  In a research report (<task>-research-<anything>.md) it also looks for each primary-quoted quote in
  the pages saved under raw/<task>/ beside the report. With no saved pages it says so in one line.

  It does not judge whether a claim is true, whether a marker is missing, or whether the right
  thing was cited. Those need a reader who opens the file.

  Advisory. Exit 0 always, findings to stderr. Blocking a write would teach authors to drop the
  markers instead of fixing the claims.

.NOTES
  Marker grammar:  [src: relative/or/abs/path.ext:LINE "verbatim quote"]
  Paths resolve against the git root of the edited file, then its directory, then as given.
  Quote matching is whitespace-insensitive so a reflowed source line still matches.

  Primary-quoted grammar:  - primary-quoted, https://page.example/path: "verbatim quote"
  [primary-quoted] and [PQ] count too. The marker covers every "..." in its paragraph, list item or
  table row, outside code. " ... " inside a quote marks a cut. Raw pages are text: HTML, markdown,
  or the output of pdftotext.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

try {
    $raw = [Console]::In.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }
    $payload = $raw | ConvertFrom-Json
    $path = $payload.tool_input.file_path
} catch { exit 0 }   # Never let a malformed payload break the user's edit.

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

if ($problems.Count -gt 0) {
    $doc = Split-Path -Leaf $path
    [Console]::Error.WriteLine("claim-check: $($problems.Count) of $checked [src:] marker(s) in $doc did not verify.")
    foreach ($p in $problems) { [Console]::Error.WriteLine($p) }
    [Console]::Error.WriteLine("Re-read the cited file. If the claim no longer holds, fix the claim rather than the marker.")
}

$tagRegex = [regex]::new('<(?:!--.*?-->|/?[a-zA-Z][^<>]*>|![^<>]*>)', 'Singleline, Compiled')
# Characters that never count: every kind of white space, invisible marks, and markdown marks.
[char[]]$dropped = @(9..13; 0x20; 0x85; 0xA0; 0xAD; 0x1680; 0x2000..0x200B; 0x2028; 0x2029; 0x202F; 0x205F; 0x3000; 0xFEFF; [int[]][char[]]'*`[]')

# Reduces a page or a quote to its bare characters, so markup, entities, spacing and quote style don't count.
function Get-BareText([string]$s) {
    $s = [Net.WebUtility]::HtmlDecode($tagRegex.Replace($s, ''))
    # The second pass drops tags a page shows as text, which a quote carries unescaped.
    $s = $tagRegex.Replace($s, '') -replace '\]\([^()\s]*\)', ''
    foreach ($q in 0x2018, 0x2019, 0x201C, 0x201D, 0x22) { $s = $s.Replace([char]$q, [char]"'") }
    # Split and join runs far faster than a regex on a page of 1 MB.
    return [string]::Concat($s.Split($dropped, [StringSplitOptions]::RemoveEmptyEntries))
}

# True when the parts occur in the page in order.
function Test-InOrder([string]$page, [string[]]$parts) {
    $at = 0
    foreach ($part in $parts) {
        $at = $page.IndexOf($part, $at, [StringComparison]::Ordinal)
        if ($at -lt 0) { return $false }
        $at += $part.Length
    }
    return $true
}

try {
    $doc = Split-Path -Leaf $path
    if ($path -notmatch '[\\/]reports[\\/][^\\/]+$' -or $doc -notmatch '^(\w[\w.-]*?)-research-') { exit 0 }
    $task = $Matches[1]

    $quotes = [System.Collections.Generic.List[object]]::new()
    foreach ($block in ($text -split '\r?\n(?=\s*(?:[-*+]\s|\d+[.)]\s|[|#>]|\r?\n))')) {
        if ($block -notmatch '\bprimary-quoted\b|\[PQ\b[^\]]*\]') { continue }
        $prose = $block -replace $pattern, '' -replace '`[^`"]*"[^`]*`', ''
        foreach ($m in [regex]::Matches($prose, '(?<![\w"])"(?=\S)([^"]{3,})"(?!\w)|\u201C([^\u201D]{3,})\u201D')) {
            $quote = $m.Groups[1].Value + $m.Groups[2].Value
            $parts = @($quote -split '\[?(?:\.{3}|\u2026)\]?' |
                ForEach-Object { (Get-BareText $_) -replace '[.,;:]+$', '' } | Where-Object { $_ })
            if ($parts.Count) { $quotes.Add([pscustomobject]@{ Text = ($quote -replace '\s+', ' ').Trim(); Parts = $parts }) }
        }
    }
    if ($quotes.Count -eq 0) { exit 0 }

    $rawDir = Join-Path $docDir 'raw' $task
    $pages = @(if (Test-Path -LiteralPath $rawDir -PathType Container) { Get-ChildItem -LiteralPath $rawDir -File -Recurse })
    if ($pages.Count -eq 0) {
        [Console]::Error.WriteLine("claim-check: $($quotes.Count) primary-quoted quote(s) in $doc have no saved pages in raw/$task/, so they were not checked.")
        exit 0
    }

    $missing = @($quotes)
    foreach ($page in $pages) {
        if ($missing.Count -eq 0) { break }
        try { $bare = Get-BareText ([IO.File]::ReadAllText($page.FullName)) } catch { continue }
        $missing = @($missing | Where-Object { -not (Test-InOrder $bare $_.Parts) })
    }

    if ($missing.Count -gt 0) {
        [Console]::Error.WriteLine("claim-check: $($missing.Count) of $($quotes.Count) primary-quoted quote(s) in $doc are in no page saved in raw/$task/.")
        foreach ($q in $missing) { [Console]::Error.WriteLine("  `"$($q.Text)`"") }
        [Console]::Error.WriteLine("Copy the page's own words from the saved file, or drop the primary-quoted marker.")
    }
} catch { }   # Advisory: a failure here never breaks the user's edit.

exit 0
