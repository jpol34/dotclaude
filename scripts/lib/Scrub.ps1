Set-StrictMode -Version Latest

# Every pattern is split by concatenation so this file never matches a rule when the repo scans itself.
function Get-ScrubRules {
    $defs = [ordered]@{
        'github-token'       = 'gh' + '[pousr]_[A-Za-z0-9]{36,}'
        'github-pat'         = 'github' + '_pat_'
        'anthropic-key'      = 'sk' + '-ant-'
        'generic-sk'         = 'sk' + '-[A-Za-z0-9]{20,}'
        'aws-access-key'     = 'AK' + 'IA[0-9A-Z]{16}'
        'slack-token'        = 'xo' + 'x[abprs]-'
        'google-api-key'     = 'AI' + 'za[0-9A-Za-z_\-]{35}'
        'twilio-sid'         = '(AC|SK)' + '[0-9a-f]{32}'
        'private-key'        = '-----BEGIN' + ' ([A-Z0-9]+ )*PRIV' + 'ATE KEY-----'
        'url-credentials'    = ':/' + '/[^/\s:@]+:[^/\s@]+@'
        'bearer-token'       = 'Bear' + 'er [A-Za-z0-9._\-]{20,}'
        'keyword-assignment' = '(?i)(api[_-]?key|sec' + 'ret|tok' + 'en|pass' + 'word)["'']?\s*[:=]\s*["'']?[A-Za-z0-9_\-]{16,}'
    }
    foreach ($name in $defs.Keys) {
        [pscustomobject]@{ Name = $name; Regex = [regex]::new($defs[$name]) }
    }
}

# Rule names carry the scrub.txt line number, never the entry itself.
function Get-EmployerRules {
    param([Parameter(Mandatory)][string]$LocalDir)
    $path = Join-Path $LocalDir 'scrub.txt'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
    $lines = (Get-Content -LiteralPath $path -Raw) -split '\r?\n'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $entry = $lines[$i].Trim()
        if ($entry -eq '' -or $entry.StartsWith('#')) { continue }
        $name = 'employer-' + ($i + 1)
        if ($entry.StartsWith('re:')) {
            try {
                $regex = [regex]::new($entry.Substring(3))
            }
            catch {
                throw "scrub.txt line $($i + 1) is not a valid regex"
            }
        }
        else {
            $regex = [regex]::new([regex]::Escape($entry), [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
        [pscustomobject]@{ Name = $name; Regex = $regex }
    }
}

# One rule per quote of Jordan's of 12 characters or more in the House Rules list, named by its line in the list.
# Letter case, quote mark style, line wrapping and comment marks at a line start make no difference.
function Get-HouseRules {
    param([Parameter(Mandatory)][string]$Path)
    $lines = [IO.File]::ReadAllLines($Path)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if (-not $lines[$i].TrimStart().StartsWith('<!--')) { continue }
        $note = $null
        if ($lines[$i] -match '^\s*<!-- (.*) -->\s*$') {
            try { $note = ConvertFrom-Json -InputObject $Matches[1] -AsHashtable -ErrorAction Stop } catch { $note = $null }
        }
        if ($note -isnot [Collections.IDictionary] -or $note['source'] -isnot [Collections.IDictionary]) {
            [pscustomobject]@{ Name = 'house-list-unreadable'; Regex = $null; Line = $i + 1 }
            continue
        }
        foreach ($field in 'words', 'optionText') {
            $quote = ([string]$note['source'][$field] -replace '\s+', ' ').Trim()
            if ($quote.Length -lt 12) { continue }
            $quote = $quote.TrimEnd('.', ',', ';', ':', '!', '?') -replace '[\u2018\u2019]', "'" -replace '[\u201C\u201D]', '"'
            $words = foreach ($word in $quote -split ' ') {
                [regex]::Escape($word).Replace("'", '[''\u2018\u2019]').Replace('"', '\\?["\u201C\u201D]')
            }
            $regex = [regex]::new(($words -join '[\s\x00][\s\x00>#/*|-]*'), [Text.RegularExpressions.RegexOptions]::IgnoreCase)
            [pscustomobject]@{ Name = 'house-quote-' + ($i + 1); Regex = $regex; Line = $i + 1 }
        }
    }
}

$script:ScrubExempt = [regex]::new('\{\{strong' + 'box:[^}\x00]*\}\}|\$\{[^}\x00]*\}')

function Get-ScrubLineRules {
    param([AllowEmptyString()][string]$Line, [object[]]$Rules)
    $text = $script:ScrubExempt.Replace($Line, { param($m) ' ' * $m.Length })
    foreach ($rule in $Rules) {
        if ($rule.Regex.IsMatch($text)) { $rule.Name }
    }
}

function Invoke-ScrubGit {
    param([string]$Repo, [string[]]$Arguments)
    $previous = [Console]::OutputEncoding
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    try {
        $out = & git -C $Repo -c core.quotePath=false @Arguments 2>$null
        if ($LASTEXITCODE -ne 0) { throw "git $($Arguments[0]) failed in $Repo (exit $LASTEXITCODE)" }
        @($out)
    }
    finally {
        [Console]::OutputEncoding = $previous
    }
}

# Yields @{ File; Line; Text } for every added line of a unified diff, numbered in the new file,
# plus a Line 0 entry whose Text is the path itself for every added, renamed or changed file.
function Get-DiffAddedLines {
    param([AllowEmptyCollection()][string[]]$DiffLines)
    $file = $null
    $lineNo = 0
    # Header lines only precede a file's first hunk; inside hunks "+++" can be real content.
    $inHeader = $false
    # An empty or binary new file has no "+++" line, so its path comes from the "diff --git" line.
    $headerPath = $null
    $isNew = $false
    $pathEmitted = $false
    foreach ($raw in $DiffLines) {
        if ($raw.StartsWith('diff --git ')) {
            if ($isNew -and -not $pathEmitted -and $headerPath) { @{ File = $headerPath; Line = 0; Text = $headerPath } }
            $file = $null; $inHeader = $true; $isNew = $false; $pathEmitted = $false
            # With --no-renames both sides name the same path: "a/<p> b/<p>".
            $rest = $raw.Substring(11)
            $headerPath = if ($rest.StartsWith('a/') -and ($rest.Length - 5) % 2 -eq 0) { $rest.Substring(2, ($rest.Length - 5) / 2) } else { $null }
            continue
        }
        if ($inHeader) {
            if ($raw.StartsWith('new file mode')) { $isNew = $true; continue }
            if ($raw.StartsWith('+++ ')) {
                $target = $raw.Substring(4)
                $file = if ($target -eq '/dev/null') { $null } elseif ($target.StartsWith('b/')) { $target.Substring(2) } else { $target }
                if ($null -ne $file) { @{ File = $file; Line = 0; Text = $file }; $pathEmitted = $true }
                continue
            }
            if (-not $raw.StartsWith('@@')) { continue }
            $inHeader = $false
        }
        if ($raw.StartsWith('@@')) {
            $hunk = [regex]::Match($raw, '^@@+ [^@]*\+(\d+)(,\d+)? @@')
            if ($hunk.Success) { $lineNo = [int]$hunk.Groups[1].Value; continue }
        }
        if ($null -eq $file) { continue }
        if ($raw.StartsWith('+')) {
            @{ File = $file; Line = $lineNo; Text = $raw.Substring(1) }
            $lineNo++
        }
        elseif ($raw.StartsWith(' ')) {
            $lineNo++
        }
    }
    if ($isNew -and -not $pathEmitted -and $headerPath) { @{ File = $headerPath; Line = 0; Text = $headerPath } }
}

# Rules run once over all lines joined by NUL (which only the house list rules match across), because a
# per-line regex call in PowerShell is too slow for a full history scan.
function Add-ScrubFindings {
    param([System.Collections.Generic.List[hashtable]]$Findings, [object[]]$Entries, [object[]]$Rules)
    if ($Entries.Count -eq 0) { return }
    $starts = [int[]]::new($Entries.Count)
    $offset = 0
    for ($i = 0; $i -lt $Entries.Count; $i++) {
        $starts[$i] = $offset
        $offset += $Entries[$i].Text.Length + 1
    }
    $joined = [string]::Join([char]0, [string[]]@($Entries | ForEach-Object { $_.Text }))
    $clean = $script:ScrubExempt.Replace($joined, { param($m) ' ' * $m.Length })
    foreach ($rule in $Rules) {
        $seen = [System.Collections.Generic.HashSet[int]]::new()
        foreach ($match in $rule.Regex.Matches($clean)) {
            $index = [Array]::BinarySearch($starts, $match.Index)
            if ($index -lt 0) { $index = (-bnot $index) - 1 }
            if ($seen.Add($index)) {
                $Findings.Add(@{ File = $Entries[$index].File; Line = $Entries[$index].Line; Rule = $rule.Name })
            }
        }
    }
}

# Splits `git log -p --format=%x01%H%n%B%x01` output into message lines and added diff lines.
function Get-LogEntries {
    param([AllowEmptyCollection()][string[]]$LogLines)
    $header = [regex]::new('^\x01([0-9a-f]{40})$')
    $i = 0
    while ($i -lt $LogLines.Count) {
        $m = $header.Match($LogLines[$i])
        if (-not $m.Success) { $i++; continue }
        $file = 'commit message ' + $m.Groups[1].Value.Substring(0, 7)
        $i++
        $body = [System.Collections.Generic.List[string]]::new()
        while ($i -lt $LogLines.Count) {
            $line = $LogLines[$i]
            $i++
            if ($line.EndsWith([char]1)) {
                $body.Add($line.Substring(0, $line.Length - 1))
                break
            }
            $body.Add($line)
        }
        Get-MessageLines -File $file -Message ($body -join "`n").TrimEnd()
        $start = $i
        while ($i -lt $LogLines.Count -and -not $header.IsMatch($LogLines[$i])) { $i++ }
        if ($i -gt $start) { Get-DiffAddedLines -DiffLines $LogLines[$start..($i - 1)] }
    }
}

function Get-MessageLines {
    param([string]$File, [AllowEmptyString()][string]$Message)
    $lines = $Message -split '\r?\n'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        @{ File = $File; Line = $i + 1; Text = $lines[$i] }
    }
}

function Invoke-Scrub {
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$LocalDir,
        [Parameter(Mandatory)][ValidateSet('home', 'work', 'lapis')][string]$Profile,
        [string]$Range,
        [switch]$Staged,
        [AllowEmptyString()][string]$Message,
        [string]$HouseList = (Join-Path (Split-Path -Parent $LocalDir) 'rules' 'house' 'rules.md')
    )
    $findings = [System.Collections.Generic.List[hashtable]]::new()
    $employer = @(Get-EmployerRules -LocalDir $LocalDir)
    if ($Profile -eq 'work' -and $employer.Count -eq 0) {
        $findings.Add(@{ File = (Join-Path $LocalDir 'scrub.txt'); Line = 0; Rule = 'employer-list-missing' })
    }
    $house = @(if (Test-Path -LiteralPath $HouseList -PathType Leaf) { Get-HouseRules -Path $HouseList })
    foreach ($bad in $house | Where-Object { -not $_.Regex }) {
        $findings.Add(@{ File = $HouseList; Line = $bad.Line; Rule = $bad.Name })
    }
    if ($Profile -in 'home', 'lapis' -and $house.Count -eq 0) {
        $findings.Add(@{ File = $HouseList; Line = 0; Rule = 'house-list-missing' })
    }
    $rules = @(Get-ScrubRules) + $employer + @($house | Where-Object Regex)
    $diffArgs = @('-U0', '--no-color', '--no-ext-diff', '--no-renames', '--src-prefix=a/', '--dst-prefix=b/')

    if ($Staged) {
        $diff = @(Invoke-ScrubGit -Repo $Repo -Arguments (@('diff', '--cached') + $diffArgs))
        Add-ScrubFindings -Findings $findings -Entries @(Get-DiffAddedLines -DiffLines $diff) -Rules $rules
        if ($Message) {
            Add-ScrubFindings -Findings $findings -Entries @(Get-MessageLines -File 'commit message' -Message $Message) -Rules $rules
        }
    }
    else {
        & git -C $Repo rev-parse --verify -q HEAD 2>$null | Out-Null
        $hasHead = $LASTEXITCODE -eq 0
        if (-not $Range -and $hasHead) {
            & git -C $Repo rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>$null | Out-Null
            $Range = if ($LASTEXITCODE -eq 0) { '@{u}..HEAD' } else { 'HEAD' }
        }
        if ($hasHead) {
            # One git call for the whole range: process start-up dominates on Windows.
            # A range may be several revision arguments, such as "<sha> --not --remotes".
            $revs = @($Range -split '\s+' | Where-Object { $_ })
            $logArgs = @('log', '--root', '--diff-merges=first-parent', '--format=%x01%H%n%B%x01', '-p') + $diffArgs + $revs
            $log = @(Invoke-ScrubGit -Repo $Repo -Arguments $logArgs)
            Add-ScrubFindings -Findings $findings -Entries @(Get-LogEntries -LogLines $log) -Rules $rules
        }
    }
    @{ Ok = ($findings.Count -eq 0); Findings = $findings.ToArray() }
}

# Runs in the pushing worktree, so linked worktrees share the one hook in the common hooks dir.
# git passes "<local ref> <local sha> <remote ref> <remote sha>" per pushed ref on stdin.
function Get-PrePushHookText {
    $lines = @(
        '#!/bin/sh'
        'top=$(git rev-parse --show-toplevel) || exit 1'
        'status=0'
        'while read -r local_ref local_sha remote_ref remote_sha; do'
        '  case "$local_sha" in *[!0]*) ;; *) continue ;; esac'
        '  range="$local_sha --not --remotes"'
        '  case "$remote_sha" in'
        '    *[!0]*) git cat-file -e "$remote_sha^{commit}" 2>/dev/null && range="$remote_sha..$local_sha" ;;'
        '  esac'
        '  pwsh -NoProfile -File "$top/scripts/dotclaude.ps1" scrub -Range "$range" </dev/null || status=1'
        'done'
        'exit $status'
    )
    ($lines -join "`n") + "`n"
}
