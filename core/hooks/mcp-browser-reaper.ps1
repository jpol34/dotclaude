# SessionStart hook. Stops browser-tool Chromium (profile under ms-playwright-mcp) whose owning
# @playwright/mcp node process no longer exists, by id, one log line per stop. A live owner whose
# claude ancestor is gone is logged as case-B and left running. Always exits 0.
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

    # A parent counts only if it started no later than the child, so a reused pid is not taken for it.
    function Get-Parent($p) {
        $parent = $byId[[int]$p.ParentProcessId]
        if ($null -eq $parent -or [int]$parent.ProcessId -eq [int]$p.ProcessId) { return $null }
        if ($parent.CreationDate -gt $p.CreationDate) { return $null }
        $parent
    }
    function Test-ToolChrome($p) {
        $p.Name -eq 'chrome.exe' -and "$($p.CommandLine)" -match '--user-data-dir="?[^"]*ms-playwright-mcp'
    }
    function Get-Profile($p) {
        if ("$($p.CommandLine)" -match '--user-data-dir="?([^" ]+)') { $Matches[1] } else { '' }
    }

    $chromes = @($Processes | Where-Object { Test-ToolChrome $_ })
    $roots = @($chromes | Where-Object { $parent = Get-Parent $_; -not ($parent -and (Test-ToolChrome $parent)) })

    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($root in $roots) {
        $owner = $null; $claude = $null
        $seen = @{}
        $a = Get-Parent $root
        while ($a -and -not $seen.ContainsKey([int]$a.ProcessId)) {
            $seen[[int]$a.ProcessId] = $true
            if (-not $owner -and $a.Name -eq 'node.exe' -and "$($a.CommandLine)" -match '@playwright[\\/]mcp') { $owner = $a }
            elseif ($owner -and $a.Name -match '^claude(\.exe)?$') { $claude = $a; break }
            $a = Get-Parent $a
        }
        $profileDir = Get-Profile $root
        $now = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
        if ($owner) {
            if (-not $claude) { $lines.Add("$now case-B mcp-node $($owner.ProcessId) $profileDir") }
            continue
        }
        $tree = @($chromes | Where-Object {
            $c = $_
            while ($c -and [int]$c.ProcessId -ne [int]$root.ProcessId) { $c = Get-Parent $c }
            $null -ne $c
        })
        foreach ($c in $tree) {
            if ($DryRun) { $lines.Add("$now would-stop $($c.ProcessId) $profileDir"); continue }
            try {
                Stop-Process -Id ([int]$c.ProcessId) -Force -ErrorAction Stop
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
