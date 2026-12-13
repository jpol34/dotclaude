Set-StrictMode -Version Latest

$script:McpPlaceholder = [regex]'\{\{strongbox:([^}]+)\}\}'
$script:McpDefaultResolver = { param($n) Get-StrongboxSecret -Name $n -Optional }
$script:McpDefaultCli = {
    param([string[]]$Arguments)
    & claude @Arguments *> $null
    $LASTEXITCODE
}

function Get-McpPlaceholderNames {
    param($Value)
    if ($Value -is [string]) {
        foreach ($m in $script:McpPlaceholder.Matches($Value)) { $m.Groups[1].Value }
    }
    elseif ($Value -is [Collections.IDictionary]) {
        foreach ($k in @($Value.Keys)) { Get-McpPlaceholderNames $Value[$k] }
    }
    elseif ($Value -is [Collections.IEnumerable]) {
        foreach ($v in $Value) { Get-McpPlaceholderNames $v }
    }
}

function Copy-McpValue {
    param($Value, [hashtable]$Secrets)
    if ($Value -is [string]) {
        return $script:McpPlaceholder.Replace($Value, { param($m) $Secrets[$m.Groups[1].Value] })
    }
    if ($Value -is [Collections.IDictionary]) {
        $copy = [ordered]@{}
        foreach ($k in @($Value.Keys)) { $copy[$k] = Copy-McpValue $Value[$k] $Secrets }
        return $copy
    }
    if ($Value -is [Collections.IEnumerable]) {
        $list = [Collections.Generic.List[object]]::new()
        foreach ($v in $Value) { $list.Add((Copy-McpValue $v $Secrets)) }
        return , $list.ToArray()
    }
    $Value
}

function Resolve-McpTemplate {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][Collections.IDictionary]$Definition,
        [scriptblock]$Resolver = $script:McpDefaultResolver
    )
    $names = @(Get-McpPlaceholderNames $Definition | Select-Object -Unique)
    $secrets = @{}
    $missing = [Collections.Generic.List[string]]::new()
    $unavailable = $false
    foreach ($n in $names) {
        try { $value = & $Resolver $n }
        catch { $unavailable = $true; break }
        if ($null -eq $value) { $missing.Add($n) } else { $secrets[$n] = [string]$value }
    }
    if ($unavailable -or $missing.Count) {
        return @{ Definition = $null; Missing = [string[]]$missing.ToArray(); Unavailable = $unavailable; Templated = $true }
    }
    @{ Definition = (Copy-McpValue $Definition $secrets); Missing = [string[]]@(); Unavailable = $false; Templated = ($names.Count -gt 0) }
}

function Read-McpJsonFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return [ordered]@{} }
    $parsed = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json -AsHashtable -DateKind String -Depth 100
    if ($null -eq $parsed) { return [ordered]@{} }
    $parsed
}

# Only the mcpServers subtree is converted: other keys of ~/.claude.json (project paths) can differ
# only in case, which ConvertFrom-Json -AsHashtable rejects.
function Read-McpServers {
    param([Parameter(Mandatory)][string]$ClaudeJsonPath)
    if (-not (Test-Path -LiteralPath $ClaudeJsonPath -PathType Leaf)) { return @{} }
    $doc = [Text.Json.JsonDocument]::Parse([IO.File]::ReadAllText($ClaudeJsonPath))
    try {
        $el = [Text.Json.JsonElement]::new()
        if (-not $doc.RootElement.TryGetProperty('mcpServers', [ref]$el) -or
            $el.ValueKind -ne [Text.Json.JsonValueKind]::Object) { return @{} }
        $raw = $el.GetRawText()
    }
    finally { $doc.Dispose() }
    $servers = $raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 100
    if ($null -eq $servers) { @{} } else { $servers }
}

function Get-McpHash {
    param($Definition)
    Get-ContentHash -Text (ConvertTo-CanonicalJson -InputObject $Definition)
}

function Test-McpContains {
    param($Desired, $Current)
    if ($Desired -is [Collections.IDictionary]) {
        if ($Current -isnot [Collections.IDictionary]) { return $false }
        foreach ($k in @($Desired.Keys)) {
            if (-not $Current.Contains($k)) { return $false }
            if ((ConvertTo-CanonicalJson -InputObject $Desired[$k]) -cne (ConvertTo-CanonicalJson -InputObject $Current[$k])) { return $false }
        }
        return $true
    }
    (ConvertTo-CanonicalJson -InputObject $Desired) -ceq (ConvertTo-CanonicalJson -InputObject $Current)
}

function Get-McpTemplates {
    param([string]$Repo, [string]$Profile)
    $templates = [ordered]@{}
    foreach ($rel in 'core/mcp.json', "profiles/$Profile/mcp.json") {
        $defs = Read-McpJsonFile (Join-Path $Repo $rel)
        foreach ($name in @($defs.Keys)) { $templates[$name] = @{ Source = $rel; Definition = $defs[$name] } }
    }
    $templates
}

function New-McpItem {
    param([string]$Id, [string]$Action, $Source, $Detail = $null)
    [pscustomobject]@{ Kind = 'mcp'; Id = $Id; Action = $Action; Source = $Source; Target = $Id; Detail = $Detail }
}

function Get-McpPlan {
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Profile,
        [Parameter(Mandatory)][string]$ClaudeJsonPath,
        [Parameter(Mandatory)][hashtable]$Manifest,
        [Parameter(Mandatory)][version]$Version,
        [Parameter(Mandatory)][hashtable]$Requirements,
        [scriptblock]$Resolver = $script:McpDefaultResolver
    )
    $templates = Get-McpTemplates $Repo $Profile
    $current = Read-McpServers -ClaudeJsonPath $ClaudeJsonPath
    $recorded = if ($Manifest.ContainsKey('mcp') -and $Manifest.mcp) { $Manifest.mcp } else { New-ManifestSection }
    $vaultDown = $false

    $names = [Collections.Generic.List[string]]::new()
    foreach ($n in @($templates.Keys) + @($recorded.Keys)) { if (-not $names.Contains($n)) { $names.Add($n) } }

    foreach ($name in $names) {
        $source = $null
        $dPresent = $false
        $desired = $null
        $detail = $null
        $gated = $false
        if ($templates.Contains($name)) {
            $source = $templates[$name].Source
            $min = Get-ItemMinVersion -Kind mcp -Id $name -Requirements $Requirements
            if (-not (Test-Fits -Min $min -Current $Version)) {
                $gated = $true
                $detail = "needs $min"
                if (-not $recorded.Contains($name)) {
                    New-McpItem $name 'skip-version' $source $detail
                    continue
                }
            }
        }
        if ($templates.Contains($name) -and -not $gated) {
            $tmpl = $templates[$name].Definition
            # One throw means the vault is down; later servers skip the resolver.
            $r = if ($vaultDown -and @(Get-McpPlaceholderNames $tmpl).Count) {
                @{ Unavailable = $true; Missing = @() }
            } else { Resolve-McpTemplate -Definition $tmpl -Resolver $Resolver }
            if ($r.Unavailable) {
                $vaultDown = $true
                New-McpItem $name 'skip-missing-secret' $source 'Strongbox vault unavailable'
                continue
            }
            if ($r.Missing.Count) {
                New-McpItem $name 'skip-missing-secret' $source ("secret $($r.Missing -join ', ') missing")
                continue
            }
            $dPresent = $true
            $desired = $r.Definition
        }

        $cPresent = $current.Contains($name)
        $lPresent = $recorded.Contains($name)
        $hashD = if ($dPresent) { Get-McpHash $desired } else { $null }
        $hashC = if ($cPresent) { Get-McpHash $current[$name] } else { $null }
        $last = if ($lPresent) { $recorded[$name] } else { $null }

        $action = if (-not $lPresent) {
            if ($dPresent -and $cPresent -and (Test-McpContains $desired $current[$name])) { 'noop' }
            elseif (-not $cPresent) { 'create' }
            else { 'conflict' }
        }
        else {
            $cEqualsL = $cPresent -and $hashC -ceq $last.storedSha256
            $dEqualsL = $dPresent -and $hashD -ceq $last.desiredSha256
            if ((-not $dPresent -and -not $cPresent) -or ($dEqualsL -and $cEqualsL) -or ($dPresent -and $hashC -ceq $hashD)) { 'noop' }
            elseif ($cEqualsL) { if ($dPresent) { 'update' } else { 'remove' } }
            elseif ($dEqualsL) { 'local-edit' }
            else { 'conflict' }
        }
        # A gated server counts as absent from the repo; a local edit to it still needs a decision.
        if ($gated -and $action -ne 'conflict') { $action = 'remove-version' }
        New-McpItem $name $action $source $detail
    }
}

function Invoke-McpCli {
    param([scriptblock]$Cli, [string[]]$Arguments)
    $out = @(& $Cli $Arguments *>&1)
    $codes = @($out | Where-Object { $_ -is [int] })
    if ($codes.Count) { $codes[-1] } else { 1 }
}

function Invoke-McpApply {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][hashtable]$Manifest,
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)][string]$Repo,
        [string]$ClaudeJsonPath = (Join-Path $HOME '.claude.json'),
        [scriptblock]$Resolver = $script:McpDefaultResolver,
        [scriptblock]$Cli = $script:McpDefaultCli
    )
    if (-not $Manifest.ContainsKey('mcp') -or $null -eq $Manifest.mcp) { $Manifest.mcp = New-ManifestSection }

    foreach ($item in $Items) {
        if ($item.Kind -ne 'mcp' -or $item.Action -notin 'noop', 'create', 'update', 'remove', 'remove-version') { continue }
        $name = [string]$item.Id
        $removing = $item.Action -in 'remove', 'remove-version'

        $desired = $null
        if ($item.Source -and -not $removing) {
            $tmpl = (Read-McpJsonFile (Join-Path $Repo $item.Source))[$name]
            if ($null -eq $tmpl) { throw "MCP server '$name' is not in $($item.Source)" }
            $r = Resolve-McpTemplate -Definition $tmpl -Resolver $Resolver
            if ($null -eq $r.Definition) { throw "MCP server '$name': secrets became unavailable after planning" }
            $desired = $r.Definition
        }

        if ($item.Action -eq 'noop') {
            if ($null -eq $desired) { $Manifest.mcp.Remove($name); continue }
            $stored = (Read-McpServers -ClaudeJsonPath $ClaudeJsonPath)[$name]
            if ($null -ne $stored) {
                $Manifest.mcp[$name] = @{ desiredSha256 = (Get-McpHash $desired); storedSha256 = (Get-McpHash $stored) }
            }
            continue
        }

        $saved = $null
        if ($item.Action -eq 'update' -or $removing) {
            $saved = (Read-McpServers -ClaudeJsonPath $ClaudeJsonPath)[$name]
            if ($null -ne $saved) {
                $dir = Join-Path $BackupDir 'mcp'
                if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                [IO.File]::WriteAllText((Join-Path $dir "$name.json"),
                    (ConvertTo-Json -InputObject $saved -Depth 100).Replace("`r`n", "`n") + "`n",
                    [Text.UTF8Encoding]::new($false))
                $code = Invoke-McpCli $Cli @('mcp', 'remove', '--scope', 'user', $name)
                if ($code -ne 0) { throw "MCP remove failed for server '$name' (claude exit $code)" }
            }
        }

        if ($removing) {
            $Manifest.mcp.Remove($name)
            continue
        }

        $json = ConvertTo-Json -InputObject $desired -Depth 100 -Compress
        $code = Invoke-McpCli $Cli @('mcp', 'add-json', '--scope', 'user', $name, $json)
        if ($code -ne 0) {
            $restored = ''
            if ($null -ne $saved) {
                $back = ConvertTo-Json -InputObject $saved -Depth 100 -Compress
                $restoreCode = Invoke-McpCli $Cli @('mcp', 'add-json', '--scope', 'user', $name, $back)
                $restored = if ($restoreCode -eq 0) { '; previous definition restored' } else { "; restoring the previous definition also failed (exit $restoreCode)" }
            }
            throw "MCP add failed for server '$name' (claude exit $code)$restored"
        }

        $stored = (Read-McpServers -ClaudeJsonPath $ClaudeJsonPath)[$name]
        if ($null -eq $stored) { throw "MCP server '$name' is missing from $ClaudeJsonPath after add" }
        $Manifest.mcp[$name] = @{ desiredSha256 = (Get-McpHash $desired); storedSha256 = (Get-McpHash $stored) }
    }
}
