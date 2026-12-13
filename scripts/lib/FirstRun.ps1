Set-StrictMode -Version Latest

$script:FirstRunPolicyKeys = @(
    'strictPluginOnlyCustomization', 'strictKnownMarketplaces', 'blockedMarketplaces',
    'enabledPlugins', 'allowManagedHooksOnly', 'disableAllHooks',
    'allowManagedPermissionRulesOnly', 'allowedMcpServers', 'deniedMcpServers',
    'allowManagedMcpServersOnly', 'disableSkillShellExecution', 'requiredMinimumVersion',
    'requiredMaximumVersion', 'disableSideloadFlags')

# Other policy values can name internal servers or marketplaces, so only these are echoed.
$script:FirstRunValueKeys = @('requiredMinimumVersion', 'requiredMaximumVersion')

$script:FirstRunServerManagedNote = 'Settings pushed from the claude.ai admin console are not visible from files on this machine, so this report cannot show them.'

# External probes live in their own functions so tests can mock them.
function Read-FirstRunClaudeVersion {
    & claude --version 2>$null
}

function Test-FirstRunCommand {
    param([Parameter(Mandatory)][string]$Name)
    [bool](Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue)
}

function Read-FirstRunGhAuthStatus {
    # Older gh versions write the status to stderr.
    & gh auth status 2>&1 | ForEach-Object { "$_" }
}

function Test-FirstRunStrongboxModule {
    [bool](Get-Module -ListAvailable -Name Strongbox)
}

function Invoke-FirstRunStrongboxTest {
    Import-Module Strongbox -DisableNameChecking -ErrorAction Stop
    # Test-Strongbox writes drift lines straight to the console error stream; keep them out of the report run.
    $saved = [Console]::Error
    [Console]::SetError([IO.TextWriter]::Null)
    try { Test-Strongbox | Out-Null }
    finally { [Console]::SetError($saved) }
}

function New-FirstRunLink {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Target)
    # Matches how skill links are made: junctions need no privilege on Windows.
    $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
    New-Item -ItemType $type -Path $Path -Target $Target -ErrorAction Stop | Out-Null
}

function Get-FirstRunDefaultManagedPaths {
    if ($IsWindows) {
        @('C:\Program Files\ClaudeCode\managed-settings.json', 'C:\Program Files\ClaudeCode\managed-settings.d\*.json')
    }
    elseif ($IsMacOS) { @('/Library/Application Support/ClaudeCode/') }
    else { @('/etc/claude-code/') }
}

function Invoke-FirstRunProbe {
    param([Parameter(Mandatory)][scriptblock]$Probe)
    try { & $Probe }
    catch { "error: $($_.Exception.Message)" }
}

function Get-FirstRunClaudeVersion {
    $output = @(Read-FirstRunClaudeVersion) -join "`n"
    $match = [regex]::Match($output, '\d+\.\d+\.\d+')
    if (-not $match.Success) { throw 'no version number in `claude --version` output' }
    $match.Value
}

function Get-FirstRunGhAccount {
    if (-not (Test-FirstRunCommand -Name 'gh')) { return 'absent' }
    $text = @(Read-FirstRunGhAuthStatus) -join "`n"
    $match = [regex]::Match($text, 'Logged in to \S+ (?:account|as) ([A-Za-z0-9-]+)')
    if ($match.Success) { $match.Groups[1].Value } else { 'none' }
}

function Get-FirstRunStrongbox {
    $present = Test-FirstRunStrongboxModule
    $test = if (-not $present) { 'skipped: module absent' }
    else { Invoke-FirstRunProbe { Invoke-FirstRunStrongboxTest; 'ok' } }
    @{ ModulePresent = $present; Test = $test }
}

function Test-FirstRunLinkProbe {
    $root = Join-Path ([IO.Path]::GetTempPath()) "dotclaude-linkprobe-$([guid]::NewGuid().ToString('N'))"
    try {
        $target = Join-Path $root 'target'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        New-FirstRunLink -Path (Join-Path $root 'link') -Target $target
        $true
    }
    finally {
        if (Test-Path -LiteralPath $root) {
            # Remove the link entry first so a recursive delete never walks through it.
            $link = Join-Path $root 'link'
            if (Test-Path -LiteralPath $link) { (Get-Item -LiteralPath $link -Force).Delete() }
            Remove-Item -LiteralPath $root -Recurse -Force
        }
    }
}

function Resolve-FirstRunManagedFiles {
    param([string[]]$Paths)
    $files = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $Paths) {
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($p)) {
            $parent = Split-Path -Path $p -Parent
            if (Test-Path -LiteralPath $parent -PathType Container) {
                Get-ChildItem -Path $p -File -ErrorAction SilentlyContinue | Sort-Object Name |
                    ForEach-Object { $files.Add($_.FullName) }
            }
        }
        elseif (Test-Path -LiteralPath $p -PathType Container) {
            $main = Join-Path $p 'managed-settings.json'
            if (Test-Path -LiteralPath $main -PathType Leaf) { $files.Add($main) }
            $dropIn = Join-Path $p 'managed-settings.d'
            if (Test-Path -LiteralPath $dropIn -PathType Container) {
                Get-ChildItem -LiteralPath $dropIn -Filter '*.json' -File | Sort-Object Name |
                    ForEach-Object { $files.Add($_.FullName) }
            }
        }
        elseif (Test-Path -LiteralPath $p -PathType Leaf) { $files.Add($p) }
    }
    , @($files | Select-Object -Unique)
}

function Get-FirstRunManagedSettings {
    param([string[]]$Paths)
    $files = @()
    $allKeys = [System.Collections.Generic.List[string]]::new()
    $min = $null
    $max = $null
    foreach ($path in (Resolve-FirstRunManagedFiles -Paths $Paths)) {
        try {
            $json = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            if ($json -isnot [System.Collections.IDictionary]) { throw 'top level is not a JSON object' }
        }
        catch {
            $files += @{ Path = $path; Keys = @(); Values = @{}; Error = "error: $($_.Exception.Message)" }
            continue
        }
        $keys = @($script:FirstRunPolicyKeys | Where-Object { $json.Contains($_) })
        $values = @{}
        foreach ($k in $script:FirstRunValueKeys) {
            if ($json.Contains($k)) { $values[$k] = [string]$json[$k] }
        }
        # Later files win, matching drop-in precedence by name order.
        if ($values.ContainsKey('requiredMinimumVersion')) { $min = $values['requiredMinimumVersion'] }
        if ($values.ContainsKey('requiredMaximumVersion')) { $max = $values['requiredMaximumVersion'] }
        foreach ($k in $keys) { if (-not $allKeys.Contains($k)) { $allKeys.Add($k) } }
        $files += @{ Path = $path; Keys = $keys; Values = $values; Error = $null }
    }
    @{
        Files                  = $files
        Keys                   = @($allKeys)
        RequiredMinimumVersion = $min
        RequiredMaximumVersion = $max
    }
}

function Get-FirstRunReport {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$ClaudeHome,
        [string[]]$ManagedPaths
    )
    if (-not $PSBoundParameters.ContainsKey('ManagedPaths')) { $ManagedPaths = Get-FirstRunDefaultManagedPaths }

    @{
        ClaudeVersion     = Invoke-FirstRunProbe { Get-FirstRunClaudeVersion }
        Os                = Invoke-FirstRunProbe { [System.Runtime.InteropServices.RuntimeInformation]::OSDescription }
        Pwsh              = $PSVersionTable.PSVersion.ToString()
        Node              = Invoke-FirstRunProbe { if (Test-FirstRunCommand -Name 'node') { 'present' } else { 'absent' } }
        Git               = Invoke-FirstRunProbe { if (Test-FirstRunCommand -Name 'git') { 'present' } else { 'absent' } }
        GhAccount         = Invoke-FirstRunProbe { Get-FirstRunGhAccount }
        Strongbox         = Invoke-FirstRunProbe { Get-FirstRunStrongbox }
        CanLink           = Invoke-FirstRunProbe { Test-FirstRunLinkProbe }
        ManagedSettings   = Get-FirstRunManagedSettings -Paths $ManagedPaths
        ServerManagedNote = $script:FirstRunServerManagedNote
        LocalConfig       = if (Test-Path -LiteralPath (Join-Path $ClaudeHome 'dotclaude-local' 'config.json') -PathType Leaf) { 'present' } else { 'absent' }
    }
}
