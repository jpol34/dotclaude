BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:RepoRoot 'scripts' 'Dotclaude.psm1') -Force

    $script:Version = [version]'2.1.346'
    $script:OldVersion = [version]'2.1.100'
    $script:Requirements = Get-Content -Raw -LiteralPath (Join-Path $script:RepoRoot 'requirements.json') | ConvertFrom-Json -AsHashtable

    # Built at runtime so no file in the repo holds a secret-shaped literal.
    $script:SecretPrefix = 'dummy' + 'val' + ([guid]::NewGuid().ToString('N'))
    $script:Resolver = { param($n) "$($script:SecretPrefix)-$n" }

    $script:CliCalls = [Collections.Generic.List[string]]::new()
    # Fake `claude mcp` that edits the temp .claude.json like the real CLI (add on an existing name fails).
    $script:FakeCli = {
        param([string[]]$Arguments)
        $script:CliCalls.Add("$($Arguments[1]) $($Arguments[4])")
        $path = $script:ClaudeJson
        $doc = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable -Depth 100
        if (-not $doc.Contains('mcpServers')) { $doc['mcpServers'] = [ordered]@{} }
        $name = $Arguments[4]
        switch ($Arguments[1]) {
            'add-json' {
                if ($doc.mcpServers.Contains($name)) { return 1 }
                $doc.mcpServers[$name] = $Arguments[5] | ConvertFrom-Json -AsHashtable -Depth 100
            }
            'remove' {
                if (-not $doc.mcpServers.Contains($name)) { return 1 }
                $doc.mcpServers.Remove($name)
            }
        }
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $doc -Depth 100), [Text.UTF8Encoding]::new($false))
        0
    }

    function Write-TextFile([string]$Path, [string]$Text) {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($Path, $Text.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($false))
    }

    function Write-JsonFile([string]$Path, $Value) {
        Write-TextFile $Path (ConvertTo-Json -InputObject $Value -Depth 100)
    }

    function Get-Sha256([byte[]]$Bytes) {
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
    }

    function Get-TreeSnapshot([string]$Root) {
        $lines = [Collections.Generic.List[string]]::new()
        $walk = {
            param($dir)
            foreach ($item in Get-ChildItem -LiteralPath $dir -Force | Sort-Object Name) {
                $rel = [IO.Path]::GetRelativePath($Root, $item.FullName)
                if ($item.LinkType) { $lines.Add("$rel -> $(@($item.Target)[0])") }
                elseif ($item.PSIsContainer) { $lines.Add("$rel/"); & $walk $item.FullName }
                else { $lines.Add("$rel $((Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash)") }
            }
        }
        & $walk $Root
        $lines -join "`n"
    }

    # Hashes only, so a failure message never shows file contents or MCP definitions.
    function Get-RealManagedSnapshot {
        $real = Join-Path $HOME '.claude'
        $lines = [Collections.Generic.List[string]]::new()
        $skills = Join-Path $real 'skills'
        if (Test-Path -LiteralPath $skills) {
            foreach ($item in Get-ChildItem -LiteralPath $skills -Force | Sort-Object Name) {
                if ($item.LinkType) { $lines.Add("skills/$($item.Name) -> $(@($item.Target)[0])") }
                else { $lines.Add("skills/$($item.Name) $(if ($item.PSIsContainer) { 'dir' } else { 'file' })") }
            }
        }
        foreach ($sub in 'agents', 'hooks') {
            $dir = Join-Path $real $sub
            if (-not (Test-Path -LiteralPath $dir)) { continue }
            foreach ($f in Get-ChildItem -LiteralPath $dir -Force -File | Sort-Object Name) {
                $lines.Add("$sub/$($f.Name) $(Get-Sha256 ([IO.File]::ReadAllBytes($f.FullName)))")
            }
        }
        foreach ($name in 'settings.json', 'CLAUDE.md') {
            $p = Join-Path $real $name
            $h = if (Test-Path -LiteralPath $p -PathType Leaf) { Get-Sha256 ([IO.File]::ReadAllBytes($p)) } else { 'absent' }
            $lines.Add("$name $h")
        }
        $json = Join-Path $HOME '.claude.json'
        $mcpHash = 'absent'
        if (Test-Path -LiteralPath $json -PathType Leaf) {
            # Claude Code rewrites this file constantly; retry a read that lands mid-write.
            for ($i = 0; $i -lt 5; $i++) {
                try {
                    $doc = [Text.Json.JsonDocument]::Parse([IO.File]::ReadAllText($json))
                    try {
                        $el = [Text.Json.JsonElement]::new()
                        $mcpHash = if ($doc.RootElement.TryGetProperty('mcpServers', [ref]$el)) {
                            Get-Sha256 ([Text.Encoding]::UTF8.GetBytes($el.GetRawText()))
                        } else { 'no-mcpServers' }
                    }
                    finally { $doc.Dispose() }
                    break
                }
                catch { $mcpHash = 'unreadable'; Start-Sleep -Milliseconds 200 }
            }
        }
        $lines.Add(".claude.json#mcpServers $mcpHash")
        $hooksRel = & git -C $script:RepoRoot rev-parse --git-path hooks 2>$null
        if ($hooksRel) {
            $hooksDir = if ([IO.Path]::IsPathRooted($hooksRel)) { $hooksRel } else { Join-Path $script:RepoRoot $hooksRel }
            $prePush = Join-Path $hooksDir 'pre-push'
            $h = if (Test-Path -LiteralPath $prePush -PathType Leaf) { Get-Sha256 ([IO.File]::ReadAllBytes($prePush)) } else { 'absent' }
            $lines.Add("repo pre-push $h")
        }
        $lines -join "`n"
    }

    function ConvertTo-DummyValue($Value) {
        if ($Value -is [Collections.IDictionary]) {
            $out = [ordered]@{}
            foreach ($k in @($Value.Keys)) { $out[$k] = ConvertTo-DummyValue $Value[$k] }
            return $out
        }
        if ($Value -is [string]) { return 'dummy-value' }
        if ($Value -is [bool]) { return (-not $Value) }
        if ($Value -is [Collections.IList]) {
            $list = [Collections.Generic.List[object]]::new()
            foreach ($v in $Value) { $list.Add((ConvertTo-DummyValue $v)) }
            return , $list.ToArray()
        }
        if ($null -eq $Value) { return 'dummy-value' }
        -1
    }

    function Invoke-Cli {
        param([string]$Verb, [hashtable]$Extra = @{})
        $params = @{
            Verb = $Verb; ClaudeHome = $script:HomeDir; ClaudeJsonPath = $script:ClaudeJson; LocalDir = $script:LocalDir
            Version = $script:Version; Resolver = $script:Resolver; McpCli = $script:FakeCli; Repo = $script:RepoRoot
        }
        foreach ($k in $Extra.Keys) { $params[$k] = $Extra[$k] }
        $output = @(Invoke-Dotclaude @params 6>&1)
        $code = @($output | Where-Object { $_ -is [int] })[-1]
        $text = (@($output | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n")
        $text | Should -Not -Match ([regex]::Escape($script:SecretPrefix))
        @{ Code = $code; Text = $text }
    }

    function Get-PlanItems([version]$Version = $script:Version) {
        $r = Invoke-Cli plan @{ Json = $true; Version = $Version }
        $r.Code | Should -Be 0 -Because $r.Text
        @($r.Text | ConvertFrom-Json)
    }

    function Get-SortedRulesSettings($Settings) {
        $copy = $Settings | ConvertTo-Json -Depth 100 | ConvertFrom-Json -AsHashtable -Depth 100
        if ($copy.Contains('permissions')) {
            foreach ($k in 'allow', 'deny', 'ask') {
                if ($copy.permissions.Contains($k)) { $copy.permissions[$k] = @($copy.permissions[$k] | Sort-Object -CaseSensitive) }
            }
        }
        ConvertTo-CanonicalJson -InputObject $copy
    }

    # Real-machine guard baseline, taken before anything else runs.
    $script:RealBefore = Get-RealManagedSnapshot
    $script:RepoStatusBefore = (& git -C $script:RepoRoot status --porcelain --ignored 2>$null) -join "`n"

    # Temp copy of claude-skills; the source is only read.
    $script:SkillsCopy = Join-Path $TestDrive 'claude-skills' 'skills'
    New-Item -ItemType Directory -Path (Split-Path -Parent $script:SkillsCopy) -Force | Out-Null
    Copy-Item -LiteralPath 'C:\Users\jorda\projects\claude-skills\skills' -Destination $script:SkillsCopy -Recurse
    $script:CopiedSkillNames = @(Get-ChildItem -LiteralPath $script:SkillsCopy -Directory | ForEach-Object Name)

    $script:HomeDir = Join-Path $TestDrive 'home' '.claude'
    $script:ClaudeJson = Join-Path $TestDrive 'home' '.claude.json'
    $script:LocalDir = Join-Path $script:HomeDir 'dotclaude-local'
    $skillsDir = Join-Path $script:HomeDir 'skills'
    New-Item -ItemType Directory -Path $skillsDir -Force | Out-Null

    foreach ($name in $script:CopiedSkillNames) {
        New-Item -ItemType Junction -Path (Join-Path $skillsDir $name) -Target (Join-Path $script:SkillsCopy $name) | Out-Null
    }
    Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'profiles' 'home' 'skills' 'pi5') -Destination (Join-Path $skillsDir 'pi5') -Recurse
    Write-TextFile (Join-Path $skillsDir 'pi5' 'original-marker.txt') "pi5 original`n"
    Write-TextFile (Join-Path $skillsDir 'synced' 'notes.md') "synced content`n"
    Write-TextFile (Join-Path $skillsDir 'my-unmanaged-skill' 'SKILL.md') "---`nname: my-unmanaged-skill`ndescription: local only`n---`nBody`n"
    $script:UntouchedBefore = (Get-TreeSnapshot (Join-Path $skillsDir 'synced')) + "`n" + (Get-TreeSnapshot (Join-Path $skillsDir 'my-unmanaged-skill'))

    New-Item -ItemType Directory -Path (Join-Path $script:HomeDir 'agents') -Force | Out-Null
    Copy-Item -Path (Join-Path $script:RepoRoot 'core' 'agents' '*.md') -Destination (Join-Path $script:HomeDir 'agents')
    Copy-Item -Path (Join-Path $script:RepoRoot 'profiles' 'home' 'agents' '*.md') -Destination (Join-Path $script:HomeDir 'agents')
    Write-TextFile (Join-Path $script:HomeDir 'CLAUDE.md') "# Old instructions`n`nDummy text.`n"

    # Today's settings structure (core + home merge) with dummy values, half the allow rules, and unmanaged extras.
    $script:Desired = Get-DesiredSettings -Repo $script:RepoRoot -Profile home
    $script:LocalRule = 'Bash(echo local-only-rule)'
    $current = [ordered]@{}
    foreach ($top in @($script:Desired.Keys)) {
        if ($top -ceq 'permissions') {
            $perms = [ordered]@{}
            foreach ($sub in @($script:Desired.permissions.Keys)) {
                if ($sub -cin 'allow', 'deny', 'ask') {
                    $rules = @($script:Desired.permissions[$sub])
                    $perms[$sub] = @(for ($i = 0; $i -lt $rules.Count; $i += 2) { $rules[$i] })
                }
                else { $perms[$sub] = ConvertTo-DummyValue $script:Desired.permissions[$sub] }
            }
            $current[$top] = $perms
        }
        else { $current[$top] = ConvertTo-DummyValue $script:Desired[$top] }
    }
    if (-not $current.Contains('permissions')) { $current['permissions'] = [ordered]@{} }
    if (-not $current.permissions.Contains('allow')) { $current.permissions['allow'] = @() }
    $current.permissions['allow'] = @($current.permissions['allow']) + $script:LocalRule
    if (-not $current.Contains('env')) { $current['env'] = [ordered]@{} }
    $current.env['LOCAL_ONLY_VAR'] = 'local'
    $current['unmanagedLocalKey'] = 'keep-me'
    Write-JsonFile (Join-Path $script:HomeDir 'settings.json') $current

    # Fake ~/.claude.json: every repo server rendered with dummy secrets, plus unrelated top-level keys.
    $servers = [ordered]@{}
    foreach ($entry in (Get-McpTemplates -Repo $script:RepoRoot -Profile home).GetEnumerator()) {
        $servers[$entry.Key] = (Resolve-McpTemplate -Definition $entry.Value.Definition -Resolver $script:Resolver).Definition
    }
    $script:ServerNames = @($servers.Keys)
    Write-JsonFile $script:ClaudeJson ([ordered]@{ userID = 'test-user'; projects = [ordered]@{ 'C:/x' = [ordered]@{ allowedTools = @() } }; mcpServers = $servers })
    $script:ClaudeJsonBefore = Get-Sha256 ([IO.File]::ReadAllBytes($script:ClaudeJson))

    # Desired skills, counted from the repo (profile wins on a name clash).
    $script:DesiredSkills = @{}
    foreach ($root in 'core', 'profiles/home') {
        foreach ($d in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot $root 'skills') -Directory) {
            $script:DesiredSkills[$d.Name] = $d.FullName
        }
    }
}

AfterAll {
    # Unlink junctions first so TestDrive cleanup never walks into the repo through them.
    if ($TestDrive -and (Test-Path -LiteralPath $TestDrive)) {
        Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Delete() }
    }
}

Describe 'dotclaude end to end in a temp ClaudeHome' {
    # Pester clears the TestDrive at the end of this block, before the file's AfterAll, and enumerates it through
    # junctions: a file reached through apply's junction into the repo is not in its snapshot, so it would be deleted
    # from the repo. Unlinking every reparse point here, while the block is still open, keeps the repo out of reach.
    AfterAll {
        Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { $_.Delete() }
    }

    It 'seeds the 15 MCP servers and the repo desires 25 core + 1 home skills' {
        $script:ServerNames.Count | Should -Be 15
        @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'core' 'skills') -Directory).Count | Should -Be 25
        @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'profiles' 'home' 'skills') -Directory).Count | Should -Be 1
    }

    It 'init -Profile home -SkipHook writes config.json only' {
        $r = Invoke-Cli init @{ Profile = 'home'; SkipHook = $true }
        $r.Code | Should -Be 0 -Because $r.Text
        $config = Get-Content -Raw (Join-Path $script:LocalDir 'config.json') | ConvertFrom-Json
        $config.profile | Should -Be 'home'
        $config.repo | Should -Be ($script:RepoRoot -replace '\\', '/')
    }

    It 'plan writes nothing and reports the expected first-run actions' {
        $before = Get-TreeSnapshot (Split-Path -Parent $script:HomeDir)
        $items = Get-PlanItems
        (Get-TreeSnapshot (Split-Path -Parent $script:HomeDir)) | Should -Be $before

        $skills = @($items | Where-Object Kind -eq 'skill')
        $skills.Count | Should -Be $script:DesiredSkills.Count
        ($skills | Where-Object Id -eq 'pi5').Action | Should -Be 'update'
        ($skills | Where-Object Id -eq 'dotclaude').Action | Should -Be 'create'
        @($skills | Where-Object { $_.Id -in $script:CopiedSkillNames -and $_.Action -ne 'update' }) | Should -BeNullOrEmpty
        @($items | Where-Object { $_.Id -in 'synced', 'my-unmanaged-skill' }) | Should -BeNullOrEmpty
        @($items | Where-Object Kind -eq 'agent' | Where-Object Action -ne 'noop') | Should -BeNullOrEmpty
        @($items | Where-Object Kind -eq 'mcp' | Where-Object Action -ne 'noop') | Should -BeNullOrEmpty
        @($items | Where-Object Kind -eq 'mcp').Count | Should -Be 15

        $conflicts = @($items | Where-Object Action -eq 'conflict')
        @($conflicts | Where-Object { $_.Kind -notin 'setting', 'claudemd' }) | Should -BeNullOrEmpty
        $conflicts.Count | Should -BeGreaterThan 1
        @($items | Where-Object { $_.Id -ceq "permissions/allow[]$($script:LocalRule)" -or $_.Id -match 'LOCAL_ONLY_VAR|unmanagedLocalKey' }) | Should -BeNullOrEmpty
        $script:FirstConflicts = $conflicts
    }

    It 'apply with unresolved conflicts exits 2 and writes nothing' {
        $before = Get-TreeSnapshot (Split-Path -Parent $script:HomeDir)
        $r = Invoke-Cli apply
        $r.Code | Should -Be 2 -Because $r.Text
        (Get-TreeSnapshot (Split-Path -Parent $script:HomeDir)) | Should -Be $before
        $script:CliCalls.Count | Should -Be 0
    }

    It 'apply with every conflict resolved to repo succeeds' {
        $choices = [ordered]@{}
        foreach ($c in $script:FirstConflicts) { $choices["$($c.Kind):$($c.Id)"] = 'repo' }
        $r = Invoke-Cli apply @{ Resolve = (ConvertTo-Json -InputObject $choices -Compress) }
        $r.Code | Should -Be 0 -Because $r.Text
        $script:CliCalls.Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:LocalDir 'manifest.json') | Should -BeTrue
    }

    It 'links every desired skill into the repo and leaves synced and the unmanaged skill alone' {
        $skillsDir = Join-Path $script:HomeDir 'skills'
        $script:DesiredSkills.Count | Should -Be 26
        foreach ($name in $script:DesiredSkills.Keys) {
            $item = Get-Item -LiteralPath (Join-Path $skillsDir $name) -Force
            $item.LinkType | Should -Be 'Junction' -Because $name
            $target = ([string]@($item.Target)[0]) -replace '^\\\?\?\\', ''
            [IO.Path]::GetFullPath($target).TrimEnd('\') | Should -Be $script:DesiredSkills[$name] -Because $name
        }
        $after = (Get-TreeSnapshot (Join-Path $skillsDir 'synced')) + "`n" + (Get-TreeSnapshot (Join-Path $skillsDir 'my-unmanaged-skill'))
        $after | Should -Be $script:UntouchedBefore
        # The old claude-skills targets survive re-linking.
        foreach ($name in $script:CopiedSkillNames) {
            Test-Path -LiteralPath (Join-Path $script:SkillsCopy $name 'SKILL.md') | Should -BeTrue -Because $name
        }
    }

    It 'moves the original pi5 folder into the backup and takes the first-apply whole-file backups' {
        $backups = @(Get-ChildItem -LiteralPath (Join-Path $script:HomeDir 'backups') -Directory -Filter 'dotclaude-*')
        $backups.Count | Should -Be 1
        $b = $backups[0].FullName
        Test-Path -LiteralPath (Join-Path $b 'skills' 'pi5' 'original-marker.txt') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $b 'skills' 'pi5' 'SKILL.md') -PathType Leaf | Should -BeTrue
        foreach ($f in 'settings.json', 'CLAUDE.md', '.claude.json') {
            Test-Path -LiteralPath (Join-Path $b $f) -PathType Leaf | Should -BeTrue -Because $f
        }
    }

    It 'leaves settings equal to the core + home merge plus the unmanaged keys' {
        $actual = Get-Content -Raw -LiteralPath (Join-Path $script:HomeDir 'settings.json') | ConvertFrom-Json -AsHashtable -Depth 100
        $expected = $script:Desired | ConvertTo-Json -Depth 100 | ConvertFrom-Json -AsHashtable -Depth 100
        $expected.permissions['allow'] = @($expected.permissions['allow']) + $script:LocalRule
        $expected.env['LOCAL_ONLY_VAR'] = 'local'
        $expected['unmanagedLocalKey'] = 'keep-me'
        (Get-SortedRulesSettings $actual) | Should -Be (Get-SortedRulesSettings $expected)
    }

    It 'installs CLAUDE.md, agents and hooks from the repo and leaves the MCP file unchanged' {
        $claudeMd = [IO.File]::ReadAllText((Join-Path $script:HomeDir 'CLAUDE.md'))
        (Get-ContentHash -Text $claudeMd) | Should -Be (Get-ContentHash -Text (Get-ClaudeMdText -Repo $script:RepoRoot -Profile home -LocalDir $script:LocalDir))
        foreach ($sub in 'agents', 'hooks') {
            foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'core' $sub) -File) {
                $installed = Join-Path $script:HomeDir $sub $f.Name
                (Get-FileHash -LiteralPath $installed).Hash | Should -Be (Get-FileHash -LiteralPath $f.FullName).Hash -Because $f.Name
            }
        }
        (Get-Sha256 ([IO.File]::ReadAllBytes($script:ClaudeJson))) | Should -Be $script:ClaudeJsonBefore
    }

    It 'second plan is all noop' {
        $items = Get-PlanItems
        @($items | Where-Object Action -ne 'noop' | ForEach-Object { "$($_.Kind):$($_.Id)=$($_.Action)" }) | Should -BeNullOrEmpty
    }

    It 're-plan at 2.1.100 lists exactly the expected remove-version items and writes nothing' {
        $expected = [Collections.Generic.List[string]]::new()
        foreach ($name in $script:DesiredSkills.Keys) {
            $min = Get-ItemMinVersion -Kind skill -Id $name -Path (Join-Path $script:DesiredSkills[$name] 'SKILL.md') -Requirements $script:Requirements
            if (-not (Test-Fits -Min $min -Current $script:OldVersion)) { $expected.Add("skill:$name") }
        }
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'core' 'agents') -Filter '*.md' -File) {
            $min = Get-ItemMinVersion -Kind agent -Id $f.Name -Path $f.FullName -Requirements $script:Requirements
            if (-not (Test-Fits -Min $min -Current $script:OldVersion)) { $expected.Add("agent:$($f.Name)") }
        }
        $map = Get-SettingsPathMap -Settings $script:Desired
        foreach ($path in @($map.Keys)) {
            $min = Get-SettingMinVersion -SettingsPath $path -Value $map[$path] -Requirements $script:Requirements
            if (-not (Test-Fits -Min $min -Current $script:OldVersion)) { $expected.Add("setting:$path") }
        }
        foreach ($known in 'skill:grade-change', 'setting:tui', 'setting:autoMode', 'setting:permissions/defaultMode') {
            $expected | Should -Contain $known
        }

        $before = Get-TreeSnapshot (Split-Path -Parent $script:HomeDir)
        $items = Get-PlanItems -Version $script:OldVersion
        (Get-TreeSnapshot (Split-Path -Parent $script:HomeDir)) | Should -Be $before

        $removed = @($items | Where-Object Action -eq 'remove-version' | ForEach-Object { "$($_.Kind):$($_.Id)" } | Sort-Object)
        $removed | Should -Be @($expected | Sort-Object)
        @($items | Where-Object { $_.Action -notin 'noop', 'remove-version' } | ForEach-Object { "$($_.Kind):$($_.Id)=$($_.Action)" }) | Should -BeNullOrEmpty
        foreach ($i in $items | Where-Object Action -eq 'remove-version') { $i.Detail | Should -Match '^needs \d' }
    }

    It 'never changed a real managed path or the repo working tree' {
        $script:CliCalls.Count | Should -Be 0
        (Get-RealManagedSnapshot) -eq $script:RealBefore | Should -BeTrue -Because 'real ~/.claude managed paths and ~/.claude.json mcpServers must not change'
        ((& git -C $script:RepoRoot status --porcelain --ignored 2>$null) -join "`n") | Should -Be $script:RepoStatusBefore
    }
}

Describe 'after the end-to-end run' {
    It 'left the repo working tree as it was, through TestDrive cleanup' {
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'core' 'skills' 'writing-contracts' 'scripts') | Should -BeTrue
        ((& git -C $script:RepoRoot status --porcelain --ignored 2>$null) -join "`n") | Should -Be $script:RepoStatusBefore
    }
}
