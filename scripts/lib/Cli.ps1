Set-StrictMode -Version Latest

$script:CliRepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:CliItemFields = @('Kind', 'Id', 'Action', 'Source', 'Target', 'Detail')

function Write-CliLine {
    param([AllowEmptyString()][string]$Text)
    Write-Host $Text
}

function Read-CliConfig {
    param([Parameter(Mandatory)][string]$LocalDir)
    $path = Join-Path $LocalDir 'config.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $config = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    if ($config -isnot [hashtable] -or -not $config['profile'] -or -not $config['repo']) {
        throw "Invalid $path (needs profile and repo)"
    }
    $config
}

function ConvertTo-CliPlanJson {
    param([AllowEmptyCollection()][object[]]$Items)
    # Libraries attach extra carrier properties (Text, Value, SourcePath); the JSON shape is the six plan fields only.
    $rows = foreach ($item in $Items) {
        $row = [ordered]@{}
        foreach ($f in $script:CliItemFields) { $row[$f] = $item.$f }
        [pscustomobject]$row
    }
    ConvertTo-Json -InputObject @($rows) -Depth 5
}

function Get-CliPlan {
    param($Repo, $Profile, $ClaudeHome, $ClaudeJsonPath, $LocalDir, $Manifest, $Version, $Resolver)
    $requirements = Get-Content -Raw -LiteralPath (Join-Path $Repo 'requirements.json') | ConvertFrom-Json -AsHashtable
    $desiredSettings = Get-DesiredSettings -Repo $Repo -Profile $Profile
    $mcpParams = @{ Repo = $Repo; Profile = $Profile; ClaudeJsonPath = $ClaudeJsonPath; Manifest = $Manifest; Version = $Version; Requirements = $requirements }
    if ($Resolver) { $mcpParams.Resolver = $Resolver }

    $files = @(Get-FilesPlan -Repo $Repo -Profile $Profile -ClaudeHome $ClaudeHome -Manifest $Manifest -Version $Version -Requirements $requirements)
    $claudeMd = @(Get-ClaudeMdPlan -Repo $Repo -Profile $Profile -LocalDir $LocalDir -ClaudeHome $ClaudeHome -Manifest $Manifest)
    $settings = @(Get-SettingsPlan -Desired $desiredSettings -ClaudeHome $ClaudeHome -Manifest $Manifest -Version $Version -Requirements $requirements)
    $mcp = @(Get-McpPlan @mcpParams)
    @{
        Files       = $files
        ClaudeMd    = $claudeMd
        Settings    = $settings
        Mcp         = $mcp
        All         = @($files + $claudeMd + $settings + $mcp)
        DesiredKeys = (Get-SettingsPathMap -Settings $desiredSettings)
    }
}

# The action a conflict resolved to "repo" takes: D replaces C, or C is removed when D is absent.
function Get-CliRepoAction {
    param($Item, $DesiredKeys)
    switch ($Item.Kind) {
        'setting' {
            if ($Item.Detail -like 'needs *') { return 'remove-version' }
            if ($DesiredKeys.Contains([string]$Item.Id)) { return 'update' }
            return 'remove'
        }
        'mcp' {
            if ($Item.Detail -like 'needs *') { return 'remove-version' }
            if ($Item.Source) { return 'update' } else { return 'remove' }
        }
        { $_ -in 'agent', 'command', 'hook' } { if ($Item.SourcePath) { return 'update' } else { return 'remove' } }
        default { 'update' }
    }
}

function Invoke-CliInit {
    param($Repo, $LocalDir, $Profile, [bool]$SkipHook)
    if (-not $Profile) { Write-CliLine 'init needs -Profile home, work or lapis.'; return 1 }
    $existing = Read-CliConfig -LocalDir $LocalDir
    if ($existing -and $existing.profile -ne $Profile) {
        Write-CliLine "This machine is already set up with profile '$($existing.profile)'; refusing to switch it to '$Profile'."
        return 1
    }
    if (-not (Test-Path -LiteralPath $LocalDir)) { New-Item -ItemType Directory -Path $LocalDir -Force | Out-Null }
    $config = [ordered]@{ profile = $Profile; repo = ($Repo -replace '\\', '/') }
    $json = (ConvertTo-Json -InputObject $config).Replace("`r`n", "`n") + "`n"
    [IO.File]::WriteAllText((Join-Path $LocalDir 'config.json'), $json, [Text.UTF8Encoding]::new($false))
    Write-CliLine "Saved profile '$Profile' in $(Join-Path $LocalDir 'config.json')."

    if (-not $SkipHook) {
        # --git-path follows worktrees, where .git is a file rather than a folder.
        $hooksRel = & git -C $Repo rev-parse --git-path hooks 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $hooksRel) { Write-CliLine "$Repo is not a git clone; pre-push hook not installed."; return 1 }
        $hooksDir = if ([IO.Path]::IsPathRooted($hooksRel)) { $hooksRel } else { Join-Path $Repo $hooksRel }
        if (-not (Test-Path -LiteralPath $hooksDir)) { New-Item -ItemType Directory -Path $hooksDir -Force | Out-Null }
        $hookPath = Join-Path $hooksDir 'pre-push'
        [IO.File]::WriteAllText($hookPath, (Get-PrePushHookText), [Text.UTF8Encoding]::new($false))
        if (-not $IsWindows) { & chmod +x $hookPath }
        Write-CliLine "Installed the pre-push scrub hook at $hookPath."
    }
    0
}

function Invoke-CliFirstRun {
    param($ClaudeHome, [bool]$Json)
    $report = Get-FirstRunReport -ClaudeHome $ClaudeHome
    if ($Json) { Write-CliLine (ConvertTo-Json -InputObject $report -Depth 8); return 0 }
    foreach ($key in $report.Keys | Sort-Object) {
        $value = $report[$key]
        $text = if ($value -is [Collections.IDictionary] -or $value -is [array]) { ConvertTo-Json -InputObject $value -Depth 8 -Compress } else { [string]$value }
        Write-CliLine "${key}: $text"
    }
    0
}

# Scans the clone or worktree being worked in (the pre-push hook runs in the pushing worktree);
# config supplies only the profile, and its repo is the fallback outside any git checkout.
function Invoke-CliScrub {
    param($Repo, [bool]$RepoGiven, $LocalDir, $Profile, $Range, [bool]$Staged, $Message)
    $config = Read-CliConfig -LocalDir $LocalDir
    if ($config) { $Profile = $config.profile }
    if (-not $RepoGiven) {
        $top = & git -C (Get-Location).ProviderPath rev-parse --show-toplevel 2>$null
        if ($LASTEXITCODE -eq 0 -and $top) { $Repo = [string]@($top)[0] }
        elseif ($config) { $Repo = $config.repo }
    }
    if (-not $Profile) { Write-CliLine 'No config.json found and no -Profile given; run first-run, then init, or pass -Profile.'; return 3 }
    $params = @{ Repo = $Repo; LocalDir = $LocalDir; Profile = $Profile }
    if ($Staged) { $params.Staged = $true; if ($Message) { $params.Message = $Message } }
    elseif ($Range) { $params.Range = $Range }
    $result = Invoke-Scrub @params
    if ($result.Ok) { Write-CliLine 'Scrub passed: nothing secret-shaped, employer-related or quoted from the House Rules list in the outgoing changes.'; return 0 }
    Write-CliLine 'Scrub found problems (matched text is not shown):'
    foreach ($f in $result.Findings) { Write-CliLine "  $($f.File):$($f.Line) $($f.Rule)" }
    1
}

function Invoke-CliStatusGit {
    param($Repo)
    $status = @(& git -C $Repo status --short 2>$null)
    $counts = & git -C $Repo rev-list --left-right --count '@{u}...HEAD' 2>$null
    $behind = $null; $ahead = $null
    if ($LASTEXITCODE -eq 0 -and $counts -match '^(\d+)\s+(\d+)$') { $behind = [int]$Matches[1]; $ahead = [int]$Matches[2] }
    @{ Status = $status; Ahead = $ahead; Behind = $behind }
}

function Invoke-CliApply {
    param($Plan, $Repo, $Profile, $ClaudeHome, $ClaudeJsonPath, $LocalDir, $Manifest, $Version, $Resolve, $Resolver, $McpCli, [bool]$Json)
    $choices = @{}
    if ($Resolve) {
        try { $choices = ConvertFrom-Json -InputObject $Resolve -AsHashtable -ErrorAction Stop }
        catch { Write-CliLine "-Resolve is not valid JSON: $($_.Exception.Message)"; return 1 }
        if ($choices -isnot [hashtable]) { Write-CliLine '-Resolve must be a JSON object of "<Kind>:<Id>": "repo"|"local".'; return 1 }
    }

    $unresolved = @()
    $keepLocal = [Collections.Generic.HashSet[object]]::new()
    foreach ($item in $Plan.All | Where-Object Action -eq 'conflict') {
        $key = "$($item.Kind):$($item.Id)"
        $choice = if ($choices.ContainsKey($key)) { $choices[$key] } else { $null }
        if ($choice -eq 'repo') { $item.Action = Get-CliRepoAction -Item $item -DesiredKeys $Plan.DesiredKeys }
        elseif ($choice -eq 'local') { $item.Action = 'noop'; $null = $keepLocal.Add($item) }
        else { $unresolved += $key }
    }
    if ($unresolved.Count) {
        Write-CliLine 'Nothing applied. These items changed both here and in the repo and need a choice (pass -Resolve with "repo" or "local" for each):'
        foreach ($k in $unresolved) { Write-CliLine "  $k" }
        return 2
    }

    # A conflict kept as "local" stays out of the apply calls, so its manifest entry is untouched.
    $toApply = { param($items) , @($items | Where-Object { -not $keepLocal.Contains($_) }) }
    $backupDir = Join-Path $ClaudeHome 'backups' ('dotclaude-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    $firstApply = -not (Test-Path -LiteralPath (Join-Path $LocalDir 'manifest.json') -PathType Leaf)

    $exit = 0
    try {
        if ($firstApply) {
            foreach ($p in @((Join-Path $ClaudeHome 'settings.json'), (Join-Path $ClaudeHome 'CLAUDE.md'), $ClaudeJsonPath)) {
                if (Test-Path -LiteralPath $p -PathType Leaf) {
                    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
                    Copy-Item -LiteralPath $p -Destination (Join-Path $backupDir (Split-Path -Leaf $p)) -Force
                }
            }
        }
        $notes = @(Invoke-FilesApply -Items (& $toApply $Plan.Files) -ClaudeHome $ClaudeHome -BackupDir $backupDir -Manifest $Manifest)
        foreach ($item in (& $toApply $Plan.ClaudeMd)) {
            Invoke-ClaudeMdApply -Item $item -ClaudeHome $ClaudeHome -BackupDir $backupDir -Manifest $Manifest
        }
        Invoke-SettingsApply -Items (& $toApply $Plan.Settings) -ClaudeHome $ClaudeHome -BackupDir $backupDir -Manifest $Manifest
        $mcpParams = @{ Items = (& $toApply $Plan.Mcp); Manifest = $Manifest; BackupDir = $backupDir; Repo = $Repo; ClaudeJsonPath = $ClaudeJsonPath }
        if ($Resolver) { $mcpParams.Resolver = $Resolver }
        if ($McpCli) { $mcpParams.Cli = $McpCli }
        Invoke-McpApply @mcpParams
        foreach ($n in $notes) { if ($n) { Write-CliLine $n } }
    }
    catch {
        Write-CliLine "Apply stopped: $($_.Exception.Message)"
        $exit = 1
    }
    finally {
        $Manifest.repo = ($Repo -replace '\\', '/')
        $Manifest.profile = $Profile
        $Manifest.claudeVersion = $Version.ToString()
        $Manifest.appliedAt = (Get-Date).ToString('o')
        Write-Manifest -LocalDir $LocalDir -Manifest $Manifest
    }

    if ($Json) { Write-CliLine (ConvertTo-CliPlanJson -Items $Plan.All) }
    else { Write-CliLine (Format-Plan -Items $Plan.All -Version $Version.ToString()) }
    if (Test-Path -LiteralPath $backupDir) { Write-CliLine "Backups: $backupDir" }
    $exit
}

function Invoke-Dotclaude {
    [OutputType([int])]
    param(
        [Parameter(Mandatory, Position = 0)][ValidateSet('first-run', 'init', 'plan', 'apply', 'status', 'scrub')][string]$Verb,
        [string]$ClaudeHome = (Join-Path $HOME '.claude'),
        [string]$ClaudeJsonPath = (Join-Path $HOME '.claude.json'),
        [string]$LocalDir,
        [switch]$Json,
        [string]$Resolve,
        [ValidateSet('home', 'work', 'lapis')][string]$Profile,
        [string]$Range,
        [switch]$Staged,
        [string]$Message,
        [version]$Version,
        [scriptblock]$Resolver,
        [scriptblock]$McpCli,
        [switch]$SkipHook,
        # Test seam: the clone that init records and scrub falls back to; defaults to this module's repo.
        [string]$Repo = $script:CliRepoRoot
    )
    if (-not $LocalDir) { $LocalDir = Join-Path $ClaudeHome 'dotclaude-local' }

    try {
        switch ($Verb) {
            'first-run' { return Invoke-CliFirstRun -ClaudeHome $ClaudeHome -Json $Json.IsPresent }
            'init' { return Invoke-CliInit -Repo $Repo -LocalDir $LocalDir -Profile $Profile -SkipHook $SkipHook.IsPresent }
            'scrub' { return Invoke-CliScrub -Repo $Repo -RepoGiven $PSBoundParameters.ContainsKey('Repo') -LocalDir $LocalDir -Profile $Profile -Range $Range -Staged $Staged.IsPresent -Message $Message }
        }

        $config = Read-CliConfig -LocalDir $LocalDir
        if (-not $config) { Write-CliLine "No dotclaude config at $(Join-Path $LocalDir 'config.json'): run first-run, then init."; return 3 }
        $configRepo = [string]$config.repo
        $configProfile = [string]$config.profile
        if (-not $Version) { $Version = Get-ClaudeVersion }
        $manifest = Read-Manifest -LocalDir $LocalDir
        $plan = Get-CliPlan -Repo $configRepo -Profile $configProfile -ClaudeHome $ClaudeHome -ClaudeJsonPath $ClaudeJsonPath `
            -LocalDir $LocalDir -Manifest $manifest -Version $Version -Resolver $Resolver

        switch ($Verb) {
            'plan' {
                if ($Json) { Write-CliLine (ConvertTo-CliPlanJson -Items $plan.All) }
                else { Write-CliLine (Format-Plan -Items $plan.All -Version $Version.ToString()) }
                return 0
            }
            'status' {
                $git = Invoke-CliStatusGit -Repo $configRepo
                if ($Json) {
                    $items = ConvertFrom-Json -InputObject (ConvertTo-CliPlanJson -Items $plan.All)
                    Write-CliLine (ConvertTo-Json -InputObject ([ordered]@{ Items = @($items); GitStatus = $git.Status; Ahead = $git.Ahead; Behind = $git.Behind }) -Depth 6)
                    return 0
                }
                Write-CliLine (Format-Plan -Items $plan.All -Version $Version.ToString())
                Write-CliLine ''
                Write-CliLine 'Repo'
                if ($null -eq $git.Ahead) { Write-CliLine '  No upstream to compare with.' }
                else { Write-CliLine "  $($git.Ahead) commit(s) to push, $($git.Behind) to pull." }
                if ($git.Status.Count) { foreach ($s in $git.Status) { Write-CliLine "  $s" } }
                else { Write-CliLine '  No uncommitted changes.' }
                return 0
            }
            'apply' {
                return Invoke-CliApply -Plan $plan -Repo $configRepo -Profile $configProfile -ClaudeHome $ClaudeHome `
                    -ClaudeJsonPath $ClaudeJsonPath -LocalDir $LocalDir -Manifest $manifest -Version $Version `
                    -Resolve $Resolve -Resolver $Resolver -McpCli $McpCli -Json $Json.IsPresent
            }
        }
    }
    catch {
        Write-CliLine "dotclaude $Verb failed: $($_.Exception.Message)"
        return 1
    }
}
