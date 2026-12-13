Set-StrictMode -Version Latest

function Read-ClaudeMdPart {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    ([IO.File]::ReadAllText($Path)).Replace("`r`n", "`n").TrimEnd("`n")
}

function Get-ClaudeMdText {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Profile,
        [Parameter(Mandatory)][string]$LocalDir
    )
    $corePath = Join-Path $Repo 'core' 'CLAUDE.md'
    if (-not (Test-Path -LiteralPath $corePath -PathType Leaf)) { throw "Missing $corePath" }

    $parts = @(
        Read-ClaudeMdPart $corePath
        Read-ClaudeMdPart (Join-Path $Repo 'profiles' $Profile 'CLAUDE.md')
        Read-ClaudeMdPart (Join-Path $LocalDir 'CLAUDE.md')
    ) | Where-Object { $_ -ne '' }
    (@($parts) -join "`n`n") + "`n"
}

function Get-ClaudeMdPlan {
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Profile,
        [Parameter(Mandatory)][string]$LocalDir,
        [Parameter(Mandatory)][string]$ClaudeHome,
        [Parameter(Mandatory)][hashtable]$Manifest
    )
    $text = Get-ClaudeMdText -Repo $Repo -Profile $Profile -LocalDir $LocalDir
    $target = Join-Path $ClaudeHome 'CLAUDE.md'
    $desiredHash = Get-ContentHash -Text $text

    $currentPresent = Test-Path -LiteralPath $target -PathType Leaf
    $currentHash = if ($currentPresent) { Get-ContentHash -Text ([IO.File]::ReadAllText($target)) } else { $null }

    $entry = if ($Manifest.files.ContainsKey('CLAUDE.md')) { $Manifest.files['CLAUDE.md'] } else { $null }
    $lastPresent = $null -ne $entry
    $lastHash = if ($lastPresent) { $entry.sha256 } else { $null }

    $action = Resolve-ThreeWay -Desired $desiredHash -Last $lastHash -Current $currentHash `
        -DesiredPresent $true -LastPresent $lastPresent -CurrentPresent $currentPresent

    $detail = switch ($action) {
        'local-edit' { "keep local edit; promote into core/CLAUDE.md or profiles/$Profile/CLAUDE.md" }
        'conflict'   { 'CLAUDE.md changed locally and in the repo or local part' }
        default      { '' }
    }

    $item = [pscustomobject]@{
        Kind   = 'claudemd'
        Id     = 'CLAUDE.md'
        Action = $action
        Source = 'core/CLAUDE.md'
        Target = $target
        Detail = $detail
    }
    # Carries the assembled text to Invoke-ClaudeMdApply; callers serializing items should drop it.
    $item | Add-Member -NotePropertyName Text -NotePropertyValue $text -Force
    $item
}

function Invoke-ClaudeMdApply {
    param(
        [Parameter(Mandatory)][pscustomobject]$Item,
        [Parameter(Mandatory)][string]$ClaudeHome,
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)][hashtable]$Manifest
    )
    if ($Item.Action -notin 'create', 'update', 'noop') { return }
    $text = $Item.Text
    $target = Join-Path $ClaudeHome 'CLAUDE.md'

    if ($Item.Action -ne 'noop') {
        if (Test-Path -LiteralPath $target -PathType Leaf) {
            if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
            Copy-Item -LiteralPath $target -Destination (Join-Path $BackupDir 'CLAUDE.md') -Force
        }
        if (-not (Test-Path -LiteralPath $ClaudeHome)) { New-Item -ItemType Directory -Path $ClaudeHome -Force | Out-Null }
        [IO.File]::WriteAllText($target, $text, [Text.UTF8Encoding]::new($false))
    }
    $Manifest.files['CLAUDE.md'] = @{ sha256 = Get-ContentHash -Text $text; source = $Item.Source }
}
