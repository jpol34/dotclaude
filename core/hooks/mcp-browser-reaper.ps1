# SessionStart hook. Stops browser-tool Chromium (profile folder ms-playwright-mcp\mcp-<browser>-<hash>) whose
# owner is gone: the root's parent id names no process, or a process that started after it. Anything unknown (no
# start time, a live parent of any kind) leaves it running. A live @playwright/mcp node owner whose claude ancestor
# is gone is logged as case-B and left running. Always exits 0.
param(
    [switch]$DryRun,
    [object[]]$Processes,
    [string]$LogPath = (Join-Path $HOME '.claude' 'logs' 'mcp-browser-reaper.log')
)

try {
    if (-not $PSBoundParameters.ContainsKey('Processes')) {
        $Processes = @(Get-CimInstance Win32_Process -OperationTimeoutSec 10 -ErrorAction Stop)
    }
} catch { exit 0 }

try {
    $byId = @{}
    foreach ($p in $Processes) { $byId[[int]$p.ProcessId] = $p }

    # A parent counts only if both start times are known and it started no later than the child, so a reused pid
    # is not taken for it.
    function Get-Parent($p) {
        $parent = $byId[[int]$p.ParentProcessId]
        if ($null -eq $parent -or [int]$parent.ProcessId -eq [int]$p.ProcessId) { return $null }
        if ($null -eq $p.CreationDate -or $null -eq $parent.CreationDate) { return $null }
        if ($parent.CreationDate -gt $p.CreationDate) { return $null }
        $parent
    }
    function Get-Profile($p) {
        $cmd = "$($p.CommandLine)"
        if ($cmd -match '"--user-data-dir=([^"]*)"') { return $Matches[1] }
        if ($cmd -match '--user-data-dir=(?:"([^"]*)"|(\S+))') { if ($Matches[1]) { return $Matches[1] } else { return $Matches[2] } }
        ''
    }
    function Test-ToolChrome($p) {
        $p.Name -eq 'chrome.exe' -and (Get-Profile $p) -match '[\\/]ms-playwright-mcp[\\/]mcp-[a-z]+-[0-9a-f]+[\\/]?$'
    }
    function Test-McpNode($p) { $p.Name -eq 'node.exe' -and "$($p.CommandLine)" -match '@playwright[\\/]mcp' }
    function Test-Claude($p) {
        $p.Name -match '^claude(\.exe)?$' -or ($p.Name -eq 'node.exe' -and "$($p.CommandLine)" -match '@anthropic-ai[\\/]claude-code')
    }
    # True only when the chain is known to break at the root: its parent id names no process, or names one that
    # started more than 60 s after it. The margin keeps a backward clock step from making a live owner look reused.
    function Test-Orphan($root) {
        if ($null -eq $root.CreationDate) { return $false }
        $parent = $byId[[int]$root.ParentProcessId]
        if ($null -eq $parent) { return $true }
        if ($null -eq $parent.CreationDate) { return $false }
        $parent.CreationDate -gt $root.CreationDate.AddSeconds(60)
    }
    # Re-reads the id and returns the live process only if its name and start time still match the snapshot.
    # Opening the handle first pins the process, so its pid can't be reused between this check and the stop.
    # get_Handle() rather than .Handle: PowerShell turns a property getter's exception into $null, and an
    # unopened handle would leave Kill() to open its own at kill time.
    function Get-SameProcess($snap) {
        try { $live = Get-Process -Id ([int]$snap.ProcessId) -ErrorAction Stop; $null = $live.get_Handle() } catch { return $null }
        if ("$($live.ProcessName).exe" -ne $snap.Name) { return $null }
        if ($null -eq $live.StartTime -or $null -eq $snap.CreationDate) { return $null }
        if ([math]::Abs(([datetime]$live.StartTime - [datetime]$snap.CreationDate).TotalMilliseconds) -gt 1) { return $null }
        $live
    }

    # Stops through the pinned process object, never by looking the id up again.
    function Stop-Same($Process) { $Process.Kill() }

    $chromes = @($Processes | Where-Object { Test-ToolChrome $_ })
    $roots = @($chromes | Where-Object { $parent = Get-Parent $_; -not ($parent -and (Test-ToolChrome $parent)) })

    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($root in $roots) {
        $profileDir = Get-Profile $root
        $now = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
        if (-not (Test-Orphan $root)) {
            $owner = Get-Parent $root
            if ($owner -and (Test-McpNode $owner)) {
                $claude = $null; $seen = @{}
                $a = Get-Parent $owner
                while ($a -and -not $seen.ContainsKey([int]$a.ProcessId)) {
                    $seen[[int]$a.ProcessId] = $true
                    if (Test-Claude $a) { $claude = $a; break }
                    $a = Get-Parent $a
                }
                if (-not $claude) { $lines.Add("$now case-B mcp-node $($owner.ProcessId) $profileDir") }
            }
            continue
        }
        # Deepest first, so no child id is freed by the root's exit before its own check.
        $tree = @($chromes | ForEach-Object {
                $c = $_; $depth = 0
                while ($c -and [int]$c.ProcessId -ne [int]$root.ProcessId) { $c = Get-Parent $c; $depth++ }
                if ($null -ne $c) { [pscustomobject]@{ Proc = $_; Depth = $depth } }
            } | Sort-Object Depth -Descending -Stable | ForEach-Object Proc)
        foreach ($c in $tree) {
            if ($DryRun) { $lines.Add("$now would-stop $($c.ProcessId) $profileDir"); continue }
            $live = Get-SameProcess $c
            if (-not $live) { continue }
            try {
                Stop-Same $live
                $lines.Add("$now stopped $($c.ProcessId) $profileDir")
            } catch { }
        }
    }

    foreach ($line in $lines) { Write-Output $line }
    if ($lines.Count -gt 0) {
        $dir = Split-Path $LogPath -Parent
        if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::AppendAllLines($LogPath, [string[]]$lines)
    }
} catch { }
exit 0
