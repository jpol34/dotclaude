Set-StrictMode -Version Latest

$script:FilesCopyKinds = @(
    @{ Kind = 'agent'; Dir = 'agents'; Filter = '*.md' }
    @{ Kind = 'command'; Dir = 'commands'; Filter = '*.md' }
    @{ Kind = 'hook'; Dir = 'hooks'; Filter = '*' }
)

function ConvertTo-FilesFullPath {
    param([Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) { $full = $full.TrimEnd('\', '/') }
    $full
}

function Test-FilesSamePath {
    param([string]$A, [string]$B)
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    [string]::Equals((ConvertTo-FilesFullPath $A), (ConvertTo-FilesFullPath $B), $comparison)
}

function Test-FilesPathUnder {
    param([string]$Path, [string]$Root)
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $p = ConvertTo-FilesFullPath $Path
    $r = ConvertTo-FilesFullPath $Root
    $p.Equals($r, $comparison) -or $p.StartsWith($r + [IO.Path]::DirectorySeparatorChar, $comparison)
}

# State of a path without following links: absent, link (with resolved target), dir or file.
function Get-FilesPathState {
    param([Parameter(Mandatory)][string]$Path)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return @{ State = 'absent'; Target = $null } }
    if ($item.LinkType -in 'Junction', 'SymbolicLink') {
        $target = [string]@($item.Target)[0]
        if ($target.StartsWith('\??\')) { $target = $target.Substring(4) }
        if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path -Parent $Path) $target }
        return @{ State = 'link'; Target = (ConvertTo-FilesFullPath $target) }
    }
    if ($item.PSIsContainer) { return @{ State = 'dir'; Target = $null } }
    @{ State = 'file'; Target = $null }
}

function Assert-FilesSkillsDir {
    param([Parameter(Mandatory)][string]$ClaudeHome)
    $skillsDir = Join-Path $ClaudeHome 'skills'
    if ((Get-FilesPathState -Path $skillsDir).State -eq 'link') {
        throw "$skillsDir is itself a link; replace it with a real folder before installing skills"
    }
}

# profile.json, if the profile has one: core items it leaves out, and skills, agents, commands or hooks it takes from another profile.
function Read-FilesProfile {
    param([string]$Repo, [string]$Profile)
    $path = Join-Path $Repo 'profiles' $Profile 'profile.json'
    $config = @{}
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $config = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    }
    @{ LeaveOut = @($config['leaveOut'] | Where-Object { $_ }); Borrow = @($config['borrow'] | Where-Object { $_ }) }
}

function Get-FilesDesired {
    param([string]$Repo, [string]$Profile)
    $roots = @('core', "profiles/$Profile")
    $skills = @{}
    $copies = @{}
    # Later roots win, so a profile item replaces a core item of the same name.
    foreach ($root in $roots) {
        $skillsDir = Join-Path $Repo $root 'skills'
        if ([IO.Directory]::Exists($skillsDir)) {
            foreach ($dir in [IO.DirectoryInfo]::new($skillsDir).GetDirectories()) {
                $skills[$dir.Name] = @{ Source = "$root/skills/$($dir.Name)"; Full = (ConvertTo-FilesFullPath $dir.FullName) }
            }
        }
        foreach ($spec in $script:FilesCopyKinds) {
            $dir = Join-Path $Repo $root $spec.Dir
            if (-not [IO.Directory]::Exists($dir)) { continue }
            foreach ($file in [IO.DirectoryInfo]::new($dir).GetFiles($spec.Filter)) {
                if ($file.Name -eq '.gitkeep') { continue }
                $rel = "$($spec.Dir)/$($file.Name)"
                $copies[$rel] = @{
                    Kind   = $spec.Kind
                    Id     = $file.Name
                    Rel    = $rel
                    Source = "$root/$($spec.Dir)/$($file.Name)"
                    Full   = $file.FullName
                }
            }
        }
    }

    # A name that matches nothing stops the plan, so a renamed core item can't come back unnoticed.
    $config = Read-FilesProfile -Repo $Repo -Profile $Profile
    foreach ($rel in $config.LeaveOut) {
        $map, $key = if ($rel -like 'skills/*') { $skills, $rel.Substring(7) } else { $copies, $rel }
        if (-not $map.ContainsKey($key)) { throw "profiles/$Profile/profile.json leaves out '$rel', which is not in the repo" }
        $map.Remove($key)
    }
    foreach ($source in $config.Borrow) {
        $full = Join-Path $Repo $source
        $dir, $name = ($source -split '/')[-2, -1]
        if ($dir -eq 'skills' -and [IO.Directory]::Exists($full)) {
            $skills[$name] = @{ Source = $source; Full = (ConvertTo-FilesFullPath $full) }
            continue
        }
        $spec = $script:FilesCopyKinds | Where-Object { $_.Dir -eq $dir }
        if (-not $spec -or -not [IO.File]::Exists($full)) { throw "profiles/$Profile/profile.json borrows '$source', which is not a skill, agent, command or hook in the repo" }
        $copies["$dir/$name"] = @{ Kind = $spec.Kind; Id = $name; Rel = "$dir/$name"; Source = $source; Full = $full }
    }
    @{ Skills = $skills; Copies = $copies }
}

function New-FilesPlanItem {
    param($Kind, $Id, $Action, $Source, $Target, $Detail, $SourcePath, $RepoRoot)
    $item = [pscustomobject]@{
        Kind   = $Kind
        Id     = $Id
        Action = $Action
        Source = $Source
        Target = $Target
        Detail = $Detail
    }
    # Carried to Invoke-FilesApply; callers serializing items should drop them.
    $item.PSObject.Properties.Add([psnoteproperty]::new('SourcePath', $SourcePath))
    $item.PSObject.Properties.Add([psnoteproperty]::new('RepoRoot', $RepoRoot))
    $item
}

function Get-FilesSkillItem {
    param($Name, $Desired, $Manifest, $ClaudeHome, $Repo, $Version, $Requirements)
    $target = Join-Path $ClaudeHome 'skills' $Name
    $state = Get-FilesPathState -Path $target
    $inManifest = $Manifest.links.ContainsKey($Name)
    $linkIntoRepo = $state.State -eq 'link' -and (Test-FilesPathUnder $state.Target $Repo)

    if ($Desired) {
        $min = Get-ItemMinVersion -Kind skill -Id $Name -Path (Join-Path $Desired.Full 'SKILL.md') -Requirements $Requirements
        if (-not (Test-Fits -Min $min -Current $Version)) {
            $action = if ($inManifest -and $linkIntoRepo) { 'remove-version' } else { 'skip-version' }
            return New-FilesPlanItem skill $Name $action $Desired.Source $target "needs $min" $Desired.Full $Repo
        }
        $action, $detail = switch ($state.State) {
            'absent' { 'create', '' }
            'link' {
                if (Test-FilesSamePath $state.Target $Desired.Full) { 'noop', '' }
                else { 'update', "replaces a link to $($state.Target)" }
            }
            'dir' { 'update', 'replaces a real folder, which is moved to the backup' }
            'file' { 'update', 'replaces a file, which is moved to the backup' }
        }
        return New-FilesPlanItem skill $Name $action $Desired.Source $target $detail $Desired.Full $Repo
    }

    if (-not $inManifest) { return }
    if ($state.State -eq 'absent') {
        return New-FilesPlanItem skill $Name 'noop' $null $target 'already gone' $null $Repo
    }
    if ($linkIntoRepo) {
        return New-FilesPlanItem skill $Name 'remove' $null $target '' $null $Repo
    }
    $what = if ($state.State -eq 'link') { "a link to $($state.Target)" } else { "a real $($state.State)" }
    New-FilesPlanItem skill $Name 'local-edit' $null $target "no longer in the repo; left in place because it is $what" $null $Repo
}

function Get-FilesCopyItem {
    param($Rel, $Desired, $Manifest, $ClaudeHome, $Repo, $Version, $Requirements)
    $target = Join-Path $ClaudeHome $Rel
    $entry = if ($Manifest.files.ContainsKey($Rel)) { $Manifest.files[$Rel] } else { $null }
    $lastPresent = $null -ne $entry
    $lastHash = if ($lastPresent) { $entry.sha256 } else { $null }
    $currentPresent = Test-Path -LiteralPath $target -PathType Leaf
    $currentHash = if ($currentPresent) { Get-ContentHash -Text ([IO.File]::ReadAllText($target)) } else { $null }

    if ($Desired) {
        $kind = $Desired.Kind; $id = $Desired.Id; $source = $Desired.Source; $sourcePath = $Desired.Full
    }
    else {
        $kind = ($script:FilesCopyKinds | Where-Object { $_.Dir -eq ($Rel -split '/')[0] }).Kind
        $id = ($Rel -split '/')[-1]; $source = $entry.source; $sourcePath = $null
    }

    if ($Desired) {
        $min = Get-ItemMinVersion -Kind $kind -Id $id -Path $sourcePath -Requirements $Requirements
        if (-not (Test-Fits -Min $min -Current $Version)) {
            if (-not $lastPresent -or -not $currentPresent) {
                return New-FilesPlanItem $kind $id 'skip-version' $source $target "needs $min" $sourcePath $Repo
            }
            if ($currentHash -eq $lastHash) {
                return New-FilesPlanItem $kind $id 'remove-version' $source $target "needs $min" $sourcePath $Repo
            }
            return New-FilesPlanItem $kind $id 'local-edit' $source $target "edited here; repo version needs $min; promote into $sourcePath" $sourcePath $Repo
        }
        $desiredHash = Get-ContentHash -Text ([IO.File]::ReadAllText($sourcePath))
        $action = Resolve-ThreeWay -Desired $desiredHash -Last $lastHash -Current $currentHash `
            -DesiredPresent $true -LastPresent $lastPresent -CurrentPresent $currentPresent
    }
    else {
        $action = Resolve-ThreeWay -Desired $null -Last $lastHash -Current $currentHash `
            -DesiredPresent $false -LastPresent $lastPresent -CurrentPresent $currentPresent
        # Not in the repo any more, so it is reported under the manifest's source without a path to copy from.
        $source = $null
    }

    $detail = switch ($action) {
        'local-edit' { "promote into $sourcePath" }
        'conflict' {
            if ($Desired) { 'changed here and in the repo' } else { 'removed from the repo but edited here' }
        }
        'noop' { if ($Desired) { '' } else { 'already gone' } }
        default { '' }
    }
    New-FilesPlanItem $kind $id $action $source $target $detail $sourcePath $Repo
}

function Get-FilesPlan {
    param(
        [Parameter(Mandatory)][string]$Repo,
        [Parameter(Mandatory)][string]$Profile,
        [Parameter(Mandatory)][string]$ClaudeHome,
        [Parameter(Mandatory)][hashtable]$Manifest,
        [Parameter(Mandatory)][version]$Version,
        [Parameter(Mandatory)][hashtable]$Requirements
    )
    $Repo = ConvertTo-FilesFullPath $Repo
    $ClaudeHome = ConvertTo-FilesFullPath $ClaudeHome
    Assert-FilesSkillsDir -ClaudeHome $ClaudeHome
    $desired = Get-FilesDesired -Repo $Repo -Profile $Profile
    if ($desired.Skills.ContainsKey('synced')) {
        throw "A repo skill is named 'synced', which is reserved for the unmanaged synced folder"
    }

    $common = @{ Manifest = $Manifest; ClaudeHome = $ClaudeHome; Repo = $Repo; Version = $Version; Requirements = $Requirements }

    $skillNames = @($desired.Skills.Keys) + @($Manifest.links.Keys) | Sort-Object -Unique
    foreach ($name in $skillNames) {
        $d = if ($desired.Skills.ContainsKey($name)) { $desired.Skills[$name] } else { $null }
        Get-FilesSkillItem -Name $name -Desired $d @common
    }

    $copyPrefixes = $script:FilesCopyKinds | ForEach-Object { "$($_.Dir)/" }
    $managedCopies = @($Manifest.files.Keys | Where-Object {
            $key = $_
            @($copyPrefixes | Where-Object { $key.StartsWith($_, [StringComparison]::Ordinal) }).Count -gt 0
        })
    $kindOrder = @{ agents = 0; commands = 1; hooks = 2 }
    $rels = @($desired.Copies.Keys) + $managedCopies | Sort-Object -Unique |
        Sort-Object { $kindOrder[($_ -split '/')[0]] }, { $_ }
    foreach ($rel in $rels) {
        $d = if ($desired.Copies.ContainsKey($rel)) { $desired.Copies[$rel] } else { $null }
        Get-FilesCopyItem -Rel $rel -Desired $d @common
    }
}

function Backup-FilesPath {
    param([string]$Path, [string]$BackupDir, [string]$Rel, [switch]$Move)
    $dest = Join-Path $BackupDir $Rel
    $parent = Split-Path -Parent $dest
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    if ($Move) { Move-Item -LiteralPath $Path -Destination $dest -Force }
    else { Copy-Item -LiteralPath $Path -Destination $dest -Force }
}

function Remove-FilesLink {
    param([string]$Path)
    # Delete() on the link object removes only the link, never the folder it points at.
    (Get-Item -LiteralPath $Path -Force).Delete()
}

function New-FilesLink {
    param([string]$Path, [string]$Target)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
    New-Item -ItemType $type -Path $Path -Target $Target | Out-Null
}

function Invoke-FilesSkillApply {
    param($Item, $ClaudeHome, $BackupDir, $Manifest)
    $name = $Item.Id
    $target = Join-Path $ClaudeHome 'skills' $name
    $state = Get-FilesPathState -Path $target
    $removing = $Item.Action -in 'remove', 'remove-version' -or ($Item.Action -eq 'update' -and -not $Item.SourcePath)

    if ($removing) {
        if ($state.State -eq 'absent') { $Manifest.links.Remove($name); return }
        if ($state.State -ne 'link' -or -not (Test-FilesPathUnder $state.Target $Item.RepoRoot)) {
            return "Skipped removing skill '$name': $target does not link into the repo"
        }
        Remove-FilesLink -Path $target
        $Manifest.links.Remove($name)
        return
    }

    if ($Item.Action -eq 'noop') {
        if ($Item.SourcePath) { $Manifest.links[$name] = $Item.SourcePath } else { $Manifest.links.Remove($name) }
        return
    }

    switch ($state.State) {
        'link' { Remove-FilesLink -Path $target }
        { $_ -in 'dir', 'file' } { Backup-FilesPath -Path $target -BackupDir $BackupDir -Rel "skills/$name" -Move }
    }
    New-FilesLink -Path $target -Target $Item.SourcePath
    $Manifest.links[$name] = $Item.SourcePath
}

function Invoke-FilesCopyApply {
    param($Item, $ClaudeHome, $BackupDir, $Manifest)
    $rel = [IO.Path]::GetRelativePath($ClaudeHome, $Item.Target).Replace('\', '/')
    $target = $Item.Target
    $removing = $Item.Action -in 'remove', 'remove-version' -or ($Item.Action -eq 'update' -and -not $Item.SourcePath)

    if ($removing) {
        if (Test-Path -LiteralPath $target -PathType Leaf) {
            Backup-FilesPath -Path $target -BackupDir $BackupDir -Rel $rel
            Remove-Item -LiteralPath $target -Force
        }
        $Manifest.files.Remove($rel)
        return
    }

    if ($Item.Action -eq 'noop') {
        if ($Item.SourcePath) {
            $Manifest.files[$rel] = @{ sha256 = Get-ContentHash -Text ([IO.File]::ReadAllText($Item.SourcePath)); source = $Item.Source }
        }
        else { $Manifest.files.Remove($rel) }
        return
    }

    if (Test-Path -LiteralPath $target -PathType Leaf) {
        Backup-FilesPath -Path $target -BackupDir $BackupDir -Rel $rel
    }
    $parent = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    Copy-Item -LiteralPath $Item.SourcePath -Destination $target -Force
    $Manifest.files[$rel] = @{ sha256 = Get-ContentHash -Text ([IO.File]::ReadAllText($target)); source = $Item.Source }
}

function Invoke-FilesApply {
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][string]$ClaudeHome,
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)][hashtable]$Manifest
    )
    $ClaudeHome = ConvertTo-FilesFullPath $ClaudeHome
    Assert-FilesSkillsDir -ClaudeHome $ClaudeHome
    foreach ($item in $Items) {
        if ($item.Action -notin 'noop', 'create', 'update', 'remove', 'remove-version') { continue }
        $params = @{ Item = $item; ClaudeHome = $ClaudeHome; BackupDir = $BackupDir; Manifest = $Manifest }
        if ($item.Kind -eq 'skill') { Invoke-FilesSkillApply @params }
        elseif ($item.Kind -in 'agent', 'command', 'hook') { Invoke-FilesCopyApply @params }
    }
}
