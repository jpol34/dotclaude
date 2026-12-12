Set-StrictMode -Version Latest

# Separate from Get-ClaudeVersion so tests can mock the external call.
function Read-ClaudeVersionOutput {
    & claude --version 2>$null
}

function Get-ClaudeVersion {
    [OutputType([version])]
    param()
    try {
        $output = @(Read-ClaudeVersionOutput) -join "`n"
    }
    catch {
        throw "Cannot read Claude Code version: $($_.Exception.Message)"
    }
    $match = [regex]::Match($output, '\d+\.\d+\.\d+')
    if (-not $match.Success) {
        throw 'Cannot read Claude Code version: no version number in `claude --version` output'
    }
    [version]$match.Value
}

function Get-FrontmatterKeys {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Frontmatter file not found: $Path"
    }
    $lines = (Get-Content -LiteralPath $Path -Raw) -split '\r?\n'
    if ($lines.Count -eq 0 -or $lines[0].Trim() -ne '---') { return @() }
    $keys = [System.Collections.Generic.List[string]]::new()
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') { return $keys.ToArray() }
        # Only unindented keys are frontmatter fields; indented lines belong to a nested value.
        $m = [regex]::Match($lines[$i], '^([A-Za-z][A-Za-z0-9_-]*)\s*:')
        if ($m.Success) { $keys.Add($m.Groups[1].Value) }
    }
    throw "Unterminated frontmatter in $Path"
}

function Get-MaxVersion {
    param([Parameter(Mandatory)][version[]]$Versions)
    ($Versions | Sort-Object -Descending | Select-Object -First 1)
}

function Get-ItemOverride {
    param([hashtable]$Requirements, [string]$Key)
    if ($Requirements.ContainsKey('items') -and $Requirements['items'] -and $Requirements['items'].ContainsKey($Key)) {
        return [version]$Requirements['items'][$Key]
    }
    $null
}

function Get-ItemMinVersion {
    [OutputType([version])]
    param(
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][string]$Id,
        [AllowNull()][AllowEmptyString()][string]$Path,
        [Parameter(Mandatory)][hashtable]$Requirements
    )
    if (-not $Requirements['default'].ContainsKey($Kind)) {
        throw "No default minimum version for kind '$Kind' in requirements"
    }
    $versions = [System.Collections.Generic.List[version]]::new()
    $versions.Add([version]$Requirements['default'][$Kind])

    $table = switch ($Kind) {
        'skill' { 'skillFrontmatter' }
        'agent' { 'agentFrontmatter' }
        default { $null }
    }
    if ($table) {
        $entries = $Requirements[$table]
        foreach ($key in Get-FrontmatterKeys -Path $Path) {
            if (-not $entries.ContainsKey($key)) {
                throw "Frontmatter key '$key' in $Path has no entry in requirements $table"
            }
            $versions.Add([version]$entries[$key])
        }
    }

    $override = Get-ItemOverride -Requirements $Requirements -Key "${Kind}:$Id"
    if ($override) { $versions.Add($override) }
    Get-MaxVersion -Versions $versions
}

function Get-SettingMinVersion {
    [OutputType([version])]
    param(
        [Parameter(Mandatory)][string]$SettingsPath,
        [AllowNull()][object]$Value,
        [Parameter(Mandatory)][hashtable]$Requirements
    )
    $versions = [System.Collections.Generic.List[version]]::new()
    $versions.Add([version]$Requirements['default']['setting'])

    # A key matches the whole path, or a prefix ending at a '/' or '[]' boundary,
    # so 'tui' never matches 'tuiOther'.
    $best = $null
    foreach ($key in $Requirements['settings'].Keys) {
        $isMatch = $SettingsPath -eq $key -or
            $SettingsPath.StartsWith("$key/", [StringComparison]::Ordinal) -or
            $SettingsPath.StartsWith("$key[]", [StringComparison]::Ordinal)
        if ($isMatch -and (-not $best -or $key.Length -gt $best.Length)) { $best = $key }
    }
    if ($best) { $versions.Add([version]$Requirements['settings'][$best]) }

    if ($SettingsPath -match '^hooks/(.+)$') {
        $hookEvent = $Matches[1]
        if (-not $Requirements['hookEvents'].ContainsKey($hookEvent)) {
            throw "Hook event '$hookEvent' (settings path $SettingsPath) has no entry in requirements hookEvents"
        }
        $versions.Add([version]$Requirements['hookEvents'][$hookEvent])
    }

    $override = Get-ItemOverride -Requirements $Requirements -Key "setting:$SettingsPath"
    if ($override) { $versions.Add($override) }
    Get-MaxVersion -Versions $versions
}

function Test-Fits {
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][version]$Min,
        [Parameter(Mandatory)][version]$Current
    )
    $Current -ge $Min
}
