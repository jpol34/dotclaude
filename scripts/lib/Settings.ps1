Set-StrictMode -Version Latest

$script:SettingsOneLevelKeys = @('env', 'hooks', 'enabledPlugins', 'extraKnownMarketplaces', 'modelSettings', 'permissions')
$script:SettingsRuleKeys = @('allow', 'deny', 'ask')

function Read-SettingsJsonFile {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $value = Get-Content -Raw -LiteralPath $Path -ErrorAction Stop |
            ConvertFrom-Json -AsHashtable -DateKind String -Depth 100 -ErrorAction Stop
    }
    catch {
        throw "Invalid JSON in ${Path}: $($_.Exception.Message)"
    }
    if ($null -eq $value) { return [System.Management.Automation.OrderedHashtable]::new() }
    if ($value -isnot [Collections.IDictionary]) { throw "Invalid settings in ${Path}: top level is not an object" }
    $value
}

function Merge-SettingsValue {
    param($Base, $Overlay, [string]$Path)
    if ($Base -is [Collections.IDictionary] -and $Overlay -is [Collections.IDictionary]) {
        $out = [System.Management.Automation.OrderedHashtable]::new()
        foreach ($k in $Base.Keys) { $out[$k] = $Base[$k] }
        foreach ($k in $Overlay.Keys) {
            $childPath = if ($Path) { "$Path/$k" } else { [string]$k }
            # Plain if/else statements, not an if-expression, so one-element arrays are not unrolled.
            if ($out.Contains($k)) { $out[$k] = Merge-SettingsValue $out[$k] $Overlay[$k] $childPath }
            else { $out[$k] = $Overlay[$k] }
        }
        return $out
    }
    if ($Path -cin 'permissions/allow', 'permissions/deny', 'permissions/ask' -and
        $Base -is [Collections.IList] -and $Overlay -is [Collections.IList]) {
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $union = [Collections.Generic.List[object]]::new()
        foreach ($rule in @($Base) + @($Overlay)) {
            if ($seen.Add([string]$rule)) { $union.Add($rule) }
        }
        return , $union.ToArray()
    }
    , $Overlay
}

function Get-DesiredSettings {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Profile
    )
    $core = Read-SettingsJsonFile -Path (Join-Path $Repo 'core' 'settings.json')
    $profilePath = Join-Path $Repo 'profiles' $Profile 'settings.json'
    $overlay = if (Test-Path -LiteralPath $profilePath -PathType Leaf) {
        Read-SettingsJsonFile -Path $profilePath
    }
    else {
        [System.Management.Automation.OrderedHashtable]::new()
    }
    Merge-SettingsValue $core $overlay ''
}

# Flattens a settings object into managed path -> value, per the Settings path definition.
function Get-SettingsPathMap {
    param([Parameter(Mandatory)][Collections.IDictionary]$Settings)
    # Ordinal so permission rules differing only in case stay distinct.
    $map = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
    foreach ($top in @($Settings.Keys)) {
        $value = $Settings[$top]
        if ($top -cin $script:SettingsOneLevelKeys -and $value -is [Collections.IDictionary]) {
            foreach ($sub in @($value.Keys)) {
                $subValue = $value[$sub]
                if ($top -ceq 'permissions' -and $sub -cin $script:SettingsRuleKeys -and $subValue -is [Collections.IList]) {
                    foreach ($rule in $subValue) { $map["permissions/$sub[]$rule"] = $rule }
                }
                else {
                    $map["$top/$sub"] = $subValue
                }
            }
        }
        else {
            $map[[string]$top] = $value
        }
    }
    , $map
}

function Split-SettingsPath {
    param([Parameter(Mandatory)][string]$Path)
    if ($Path -cmatch '(?s)^permissions/(allow|deny|ask)\[\](.*)$') {
        return @{ Shape = 'rule'; Top = 'permissions'; Sub = $Matches[1]; Rule = $Matches[2] }
    }
    $slash = $Path.IndexOf('/')
    if ($slash -gt 0 -and $Path.Substring(0, $slash) -cin $script:SettingsOneLevelKeys) {
        return @{ Shape = 'sub'; Top = $Path.Substring(0, $slash); Sub = $Path.Substring($slash + 1) }
    }
    @{ Shape = 'top'; Top = $Path }
}

function Get-SettingsContainer {
    param([Collections.IDictionary]$Settings, [string]$Key, [string]$Kind, [bool]$Create)
    if ($Settings.Contains($Key)) {
        $existing = $Settings[$Key]
        $ok = if ($Kind -eq 'object') { $existing -is [Collections.IDictionary] } else { $existing -is [Collections.IList] }
        if (-not $ok) { throw "settings.json key '$Key' is not an $Kind; cannot apply managed settings under it" }
        return , $existing
    }
    if (-not $Create) { return $null }
    if ($Kind -eq 'object') { $Settings[$Key] = [System.Management.Automation.OrderedHashtable]::new() }
    else { $Settings[$Key] = @() }
    , $Settings[$Key]
}

function Set-SettingsPathValue {
    param([Collections.IDictionary]$Settings, [string]$Path, $Value)
    $p = Split-SettingsPath -Path $Path
    switch ($p.Shape) {
        'top' { $Settings[$p.Top] = $Value }
        'sub' {
            $parent = Get-SettingsContainer $Settings $p.Top 'object' $true
            $parent[$p.Sub] = $Value
        }
        'rule' {
            $perms = Get-SettingsContainer $Settings 'permissions' 'object' $true
            $rules = Get-SettingsContainer $perms $p.Sub 'array' $true
            if (-not ($rules | Where-Object { [string]$_ -ceq $p.Rule })) { $rules += $p.Rule }
            $perms[$p.Sub] = $rules
        }
    }
}

function Remove-SettingsPathValue {
    param([Collections.IDictionary]$Settings, [string]$Path)
    $p = Split-SettingsPath -Path $Path
    switch ($p.Shape) {
        'top' { $Settings.Remove($p.Top) }
        'sub' {
            $parent = Get-SettingsContainer $Settings $p.Top 'object' $false
            if ($null -eq $parent) { return }
            $parent.Remove($p.Sub)
            if ($parent.Count -eq 0) { $Settings.Remove($p.Top) }
        }
        'rule' {
            $perms = Get-SettingsContainer $Settings 'permissions' 'object' $false
            if ($null -eq $perms) { return }
            $rules = Get-SettingsContainer $perms $p.Sub 'array' $false
            if ($null -eq $rules) { return }
            $kept = @($rules | Where-Object { [string]$_ -cne $p.Rule })
            if ($kept.Count -eq 0) { $perms.Remove($p.Sub) } else { $perms[$p.Sub] = $kept }
            if ($perms.Count -eq 0) { $Settings.Remove('permissions') }
        }
    }
}

function Read-CurrentSettings {
    param([Parameter(Mandatory)][string]$ClaudeHome)
    $path = Join-Path $ClaudeHome 'settings.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [System.Management.Automation.OrderedHashtable]::new()
    }
    Read-SettingsJsonFile -Path $path
}

function Get-SettingsPlan {
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Desired,
        [Parameter(Mandatory)][string]$ClaudeHome,
        [Parameter(Mandatory)][hashtable]$Manifest,
        [Parameter(Mandatory)][version]$Version,
        [Parameter(Mandatory)][hashtable]$Requirements
    )
    $desiredMap = Get-SettingsPathMap -Settings $Desired
    $currentMap = Get-SettingsPathMap -Settings (Read-CurrentSettings -ClaudeHome $ClaudeHome)
    $last = if ($Manifest.ContainsKey('settings') -and $Manifest['settings']) { $Manifest['settings'] } else { New-ManifestSection }

    $paths = [Collections.Generic.List[string]]::new()
    $paths.AddRange([string[]]@($desiredMap.Keys))
    foreach ($k in $last.Keys) { if (-not $desiredMap.Contains([string]$k)) { $paths.Add([string]$k) } }

    foreach ($path in $paths) {
        $dPresent = $desiredMap.Contains($path)
        $lPresent = $last.ContainsKey($path)
        $cPresent = $currentMap.Contains($path)
        $d = $null; $l = $null; $c = $null
        if ($dPresent) { $d = $desiredMap[$path] }
        if ($lPresent) { $l = $last[$path] }
        if ($cPresent) { $c = $currentMap[$path] }
        $detail = $null

        $gated = $false
        if ($dPresent) {
            $min = Get-SettingMinVersion -SettingsPath $path -Value $d -Requirements $Requirements
            if (-not (Test-Fits -Min $min -Current $Version)) {
                $gated = $true
                $detail = "needs $min"
            }
        }

        if ($gated -and -not $lPresent) {
            $action = 'skip-version'
        }
        elseif ($gated) {
            # A gated value counts as absent from the repo; a local edit to it still needs a decision.
            $action = Resolve-ThreeWay -Desired $null -Last $l -Current $c -DesiredPresent $false -LastPresent $true -CurrentPresent $cPresent
            if ($action -ne 'conflict') { $action = 'remove-version' }
            $d = $null
        }
        else {
            $action = Resolve-ThreeWay -Desired $d -Last $l -Current $c -DesiredPresent $dPresent -LastPresent $lPresent -CurrentPresent $cPresent
        }

        [pscustomobject]@{
            Kind   = 'setting'
            Id     = $path
            Action = $action
            Source = $null
            Target = $path
            Detail = $detail
            Value  = $d
            # A noop with D absent (removed from the repo and already gone locally) must drop L, not record null.
            DesiredPresent = ($dPresent -and -not $gated)
        }
    }
}

function Invoke-SettingsApply {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][string]$ClaudeHome,
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)][hashtable]$Manifest
    )
    $settingItems = @($Items | Where-Object { $_.Kind -eq 'setting' })
    $writes = @($settingItems | Where-Object { $_.Action -in 'create', 'update', 'remove', 'remove-version' })
    $path = Join-Path $ClaudeHome 'settings.json'

    if ($writes.Count -gt 0) {
        $settings = Read-CurrentSettings -ClaudeHome $ClaudeHome
        foreach ($item in $writes) {
            if ($item.Action -in 'create', 'update') { Set-SettingsPathValue $settings $item.Id $item.Value }
            else { Remove-SettingsPathValue $settings $item.Id }
        }

        $json = (ConvertTo-Json -InputObject $settings -Depth 100).Replace("`r`n", "`n") + "`n"
        $tmp = "$path.tmp"
        [IO.File]::WriteAllText($tmp, $json, [Text.UTF8Encoding]::new($false))
        try {
            $null = Get-Content -Raw -LiteralPath $tmp | ConvertFrom-Json -AsHashtable -Depth 100 -ErrorAction Stop
        }
        catch {
            Remove-Item -LiteralPath $tmp -Force
            throw "Generated settings.json did not parse back; nothing written: $($_.Exception.Message)"
        }
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
            Copy-Item -LiteralPath $path -Destination (Join-Path $BackupDir 'settings.json') -Force
        }
        [IO.File]::Move($tmp, $path, $true)
    }

    if (-not $Manifest.ContainsKey('settings') -or $null -eq $Manifest['settings']) { $Manifest['settings'] = New-ManifestSection }
    foreach ($item in $settingItems) {
        switch ($item.Action) {
            'noop' {
                if ($item.DesiredPresent) { $Manifest['settings'][$item.Id] = $item.Value }
                else { $Manifest['settings'].Remove($item.Id) }
            }
            { $_ -in 'create', 'update' } { $Manifest['settings'][$item.Id] = $item.Value }
            { $_ -in 'remove', 'remove-version' } { $Manifest['settings'].Remove($item.Id) }
        }
    }
}
