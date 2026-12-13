Set-StrictMode -Version Latest

function Get-ContentHash {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text
    )
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text.Replace("`r`n", "`n"))
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function ConvertTo-CanonicalJson {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowNull()][AllowEmptyString()][AllowEmptyCollection()][object]$InputObject
    )
    $value = $InputObject
    if ($value -is [psobject]) { $value = $value.PSObject.BaseObject }

    if ($null -eq $value -or $value -is [System.DBNull]) { return 'null' }
    if ($value -is [string]) { return (ConvertTo-Json -InputObject $value -Compress) }

    if ($value -is [Collections.IDictionary]) {
        $keys = [string[]]@($value.Keys | ForEach-Object { [string]$_ })
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        $parts = foreach ($k in $keys) {
            (ConvertTo-Json -InputObject $k -Compress) + ':' + (ConvertTo-CanonicalJson -InputObject $value[$k])
        }
        return '{' + (@($parts) -join ',') + '}'
    }

    if ($value -is [System.Management.Automation.PSCustomObject]) {
        $keys = [string[]]@($InputObject.PSObject.Properties | ForEach-Object Name)
        [Array]::Sort($keys, [StringComparer]::Ordinal)
        $parts = foreach ($k in $keys) {
            (ConvertTo-Json -InputObject $k -Compress) + ':' + (ConvertTo-CanonicalJson -InputObject $InputObject.$k)
        }
        return '{' + (@($parts) -join ',') + '}'
    }

    if ($value -is [Collections.IEnumerable]) {
        $parts = foreach ($item in $value) { ConvertTo-CanonicalJson -InputObject $item }
        return '[' + (@($parts) -join ',') + ']'
    }

    ConvertTo-Json -InputObject $value -Compress
}

# Manifest keys are case-sensitive (permission rules can differ only in case), matching what
# ConvertFrom-Json -AsHashtable returns on read-back.
function New-ManifestSection {
    [OutputType([hashtable])]
    param()
    [hashtable]::new([StringComparer]::Ordinal)
}

function New-EmptyManifest {
    @{
        schema        = 1
        repo          = $null
        profile       = $null
        claudeVersion = $null
        appliedAt     = $null
        links         = (New-ManifestSection)
        files         = (New-ManifestSection)
        settings      = (New-ManifestSection)
        mcp           = (New-ManifestSection)
    }
}

function Read-Manifest {
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$LocalDir
    )
    $dir = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($LocalDir)
    $path = Join-Path $dir 'manifest.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return New-EmptyManifest }

    try {
        # DateKind String keeps appliedAt and any date-like settings values byte-identical.
        $manifest = Get-Content -Raw -LiteralPath $path |
            ConvertFrom-Json -AsHashtable -DateKind String -Depth 100 -ErrorAction Stop
    }
    catch {
        throw "Invalid manifest JSON in ${path}: $($_.Exception.Message)"
    }
    if ($manifest -isnot [hashtable]) { throw "Invalid manifest in ${path}: top level is not an object" }
    if (-not $manifest.ContainsKey('schema') -or $manifest.schema -ne 1) {
        $found = if ($manifest.ContainsKey('schema')) { $manifest.schema } else { 'missing' }
        throw "Unsupported manifest schema '$found' in $path (expected 1)"
    }
    foreach ($section in 'links', 'files', 'settings', 'mcp') {
        if (-not $manifest.ContainsKey($section) -or $null -eq $manifest[$section]) { $manifest[$section] = New-ManifestSection }
    }
    $manifest
}

function Write-Manifest {
    param(
        [Parameter(Mandatory)][string]$LocalDir,
        [Parameter(Mandatory)][hashtable]$Manifest
    )
    if (-not $Manifest.ContainsKey('schema') -or $Manifest.schema -ne 1) {
        throw "Refusing to write manifest with schema '$($Manifest['schema'])' (expected 1)"
    }
    $dir = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($LocalDir)
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $path = Join-Path $dir 'manifest.json'
    $tmp = "$path.tmp"

    $json = (ConvertTo-Json -InputObject $Manifest -Depth 100).Replace("`r`n", "`n") + "`n"
    [IO.File]::WriteAllText($tmp, $json, [Text.UTF8Encoding]::new($false))
    # Rename over the target so a crash mid-write never leaves a truncated manifest.json.
    [IO.File]::Move($tmp, $path, $true)
}

function Test-SameValue {
    param($A, [bool]$APresent, $B, [bool]$BPresent)
    if ($APresent -ne $BPresent) { return $false }
    if (-not $APresent) { return $true }
    (ConvertTo-CanonicalJson -InputObject $A) -ceq (ConvertTo-CanonicalJson -InputObject $B)
}

function Resolve-ThreeWay {
    [OutputType([string])]
    param(
        [AllowNull()][object]$Desired,
        [AllowNull()][object]$Last,
        [AllowNull()][object]$Current,
        [Parameter(Mandatory)][bool]$DesiredPresent,
        [Parameter(Mandatory)][bool]$LastPresent,
        [Parameter(Mandatory)][bool]$CurrentPresent
    )
    if (Test-SameValue $Current $CurrentPresent $Desired $DesiredPresent) { return 'noop' }

    if (-not $LastPresent) {
        if (-not $CurrentPresent) { return 'create' }
        return 'conflict'
    }

    if (Test-SameValue $Current $CurrentPresent $Last $true) {
        if ($DesiredPresent) { return 'update' }
        return 'remove'
    }

    if (Test-SameValue $Desired $DesiredPresent $Last $true) { return 'local-edit' }
    'conflict'
}
