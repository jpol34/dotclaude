BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:RepoRoot 'scripts' 'Dotclaude.psm1') -Force

    # Built at runtime so no file in the repo holds a secret-shaped literal.
    $script:Secret = 'fake' + 'val' + ([guid]::NewGuid().ToString('N'))
    $script:Placeholder = '{{' + 'strongbox:' + 'svc-token' + '}}'
    $script:Version = [version]'2.1.346'
    $script:Resolver = { param($n) if ($n -eq 'svc-token') { $script:Secret } else { $null } }

    # Fake `claude mcp` that edits the temp .claude.json like the real CLI (add on an existing name fails).
    $script:FakeCli = {
        param([string[]]$Arguments)
        $path = $script:ClaudeJson
        $doc = if (Test-Path -LiteralPath $path) { Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable -Depth 100 } else { [ordered]@{} }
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

    function New-FixtureRepo([string]$Path) {
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'requirements.json') -Destination (New-Item -ItemType Directory -Path $Path -Force).FullName
        Write-TextFile (Join-Path $Path 'core/CLAUDE.md') "# Core`n`nCore rules.`n"
        Write-TextFile (Join-Path $Path 'profiles/home/CLAUDE.md') "# Home`n"
        Write-TextFile (Join-Path $Path 'core/skills/alpha/SKILL.md') "---`nname: alpha`ndescription: test skill`n---`nBody`n"
        Write-TextFile (Join-Path $Path 'profiles/home/skills/beta/SKILL.md') "---`nname: beta`ndescription: home skill`n---`nBody`n"
        Write-TextFile (Join-Path $Path 'core/agents/helper.md') "---`nname: helper`ndescription: test agent`n---`nAgent body`n"
        Write-TextFile (Join-Path $Path 'core/hooks/statusline.cjs') "console.log('x');`n"
        Write-JsonFile (Join-Path $Path 'core/settings.json') ([ordered]@{
                model       = 'opus'
                permissions = [ordered]@{ allow = @('Bash(git status)') }
                env         = [ordered]@{ FOO = '1' }
            })
        Write-JsonFile (Join-Path $Path 'profiles/home/settings.json') ([ordered]@{ effortLevel = 'high' })
        Write-JsonFile (Join-Path $Path 'core/mcp.json') ([ordered]@{
                svc = [ordered]@{ type = 'http'; url = 'https://example.test/mcp'; headers = [ordered]@{ Authorization = 'Bearer ' + $script:Placeholder } }
            })
        Write-JsonFile (Join-Path $Path 'profiles/home/mcp.json') ([ordered]@{})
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

    function Invoke-Cli {
        param([string]$Verb, [hashtable]$Extra = @{})
        $params = @{
            Verb = $Verb; ClaudeHome = $script:HomeDir; ClaudeJsonPath = $script:ClaudeJson; LocalDir = $script:LocalDir
            Version = $script:Version; Resolver = $script:Resolver; McpCli = $script:FakeCli
        }
        foreach ($k in $Extra.Keys) { $params[$k] = $Extra[$k] }
        $output = @(Invoke-Dotclaude @params 6>&1)
        $code = @($output | Where-Object { $_ -is [int] })[-1]
        $text = (@($output | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n")
        @{ Code = $code; Text = $text }
    }

    function Write-Config([string]$Profile = 'home') {
        Write-JsonFile (Join-Path $script:LocalDir 'config.json') ([ordered]@{ profile = $Profile; repo = $script:Repo })
    }

    function Get-PlanItems {
        $r = Invoke-Cli plan @{ Json = $true }
        $r.Code | Should -Be 0
        @($r.Text | ConvertFrom-Json)
    }
}

Describe 'Invoke-Dotclaude' {
BeforeEach {
    $script:Root = Join-Path ([IO.Path]::GetTempPath()) ('dotclaude-cli-' + [guid]::NewGuid().ToString('N'))
    $script:Repo = Join-Path $script:Root 'repo'
    $script:HomeDir = Join-Path $script:Root 'home' '.claude'
    $script:ClaudeJson = Join-Path $script:Root 'home' '.claude.json'
    $script:LocalDir = Join-Path $script:HomeDir 'dotclaude-local'
    New-FixtureRepo $script:Repo
    New-Item -ItemType Directory -Path $script:HomeDir -Force | Out-Null
    Write-JsonFile $script:ClaudeJson ([ordered]@{ userID = 'u'; mcpServers = [ordered]@{ other = [ordered]@{ command = 'x' } } })
}

AfterEach {
    if (Test-Path -LiteralPath $script:Root) {
        # Unlink junctions first so the recursive delete never walks into the fixture repo through them.
        Get-ChildItem -LiteralPath $script:Root -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Delete() }
        Remove-Item -LiteralPath $script:Root -Recurse -Force
    }
}

Describe 'config handling' {
    It 'exits 3 with a next step when config.json is missing' {
        foreach ($verb in 'plan', 'apply', 'status') {
            $r = Invoke-Cli $verb
            $r.Code | Should -Be 3
            $r.Text | Should -Match 'run first-run, then init'
        }
    }

    It 'init writes config.json and refuses to switch profile' {
        $r = Invoke-Cli init @{ Profile = 'home'; SkipHook = $true; Repo = $script:Repo }
        $r.Code | Should -Be 0
        $config = Get-Content -Raw (Join-Path $script:LocalDir 'config.json') | ConvertFrom-Json
        $config.profile | Should -Be 'home'
        $config.repo | Should -Be ($script:Repo -replace '\\', '/')

        $again = Invoke-Cli init @{ Profile = 'home'; SkipHook = $true; Repo = $script:Repo }
        $again.Code | Should -Be 0
        $switch = Invoke-Cli init @{ Profile = 'work'; SkipHook = $true; Repo = $script:Repo }
        $switch.Code | Should -Be 1
        (Get-Content -Raw (Join-Path $script:LocalDir 'config.json') | ConvertFrom-Json).profile | Should -Be 'home'
    }

    It 'init installs the pre-push hook into a git clone' {
        & git init -q $script:Repo 2>$null
        $r = Invoke-Cli init @{ Profile = 'home'; Repo = $script:Repo }
        $r.Code | Should -Be 0
        $hook = Join-Path $script:Repo '.git' 'hooks' 'pre-push'
        [IO.File]::ReadAllText($hook) | Should -BeExactly (Get-PrePushHookText)
    }
}

Describe 'plan' {
    It 'leaves the tree byte-identical and prints the report' {
        Write-Config
        Write-JsonFile (Join-Path $script:HomeDir 'settings.json') ([ordered]@{ theme = 'dark' })
        Write-TextFile (Join-Path $script:HomeDir 'CLAUDE.md') "local text`n"
        $before = Get-TreeSnapshot $script:Root
        $r = Invoke-Cli plan
        $r.Code | Should -Be 0
        $r.Text | Should -Match 'Plan for Claude 2\.1\.346'
        (Get-TreeSnapshot $script:Root) | Should -BeExactly $before
    }

    It 'emits only the six plan fields as JSON and never the secret' {
        Write-Config
        $r = Invoke-Cli plan @{ Json = $true }
        $r.Code | Should -Be 0
        $r.Text | Should -Not -Match ([regex]::Escape($script:Secret))
        $items = @($r.Text | ConvertFrom-Json)
        $items.Count | Should -BeGreaterThan 0
        foreach ($i in $items) {
            @($i.PSObject.Properties.Name) | Should -Be @('Kind', 'Id', 'Action', 'Source', 'Target', 'Detail')
        }
        ($items | Where-Object Kind -eq 'mcp' | Where-Object Id -eq 'svc').Action | Should -Be 'create'
    }
}

Describe 'apply' {
    It 'exits 2 and writes nothing while a conflict is unresolved, then proceeds with -Resolve' {
        Write-Config
        Write-TextFile (Join-Path $script:HomeDir 'CLAUDE.md') "edited here`n"
        $before = Get-TreeSnapshot $script:Root
        $r = Invoke-Cli apply
        $r.Code | Should -Be 2
        $r.Text | Should -Match 'claudemd:CLAUDE\.md'
        (Get-TreeSnapshot $script:Root) | Should -BeExactly $before

        $ok = Invoke-Cli apply @{ Resolve = '{"claudemd:CLAUDE.md":"repo"}' }
        $ok.Code | Should -Be 0
        [IO.File]::ReadAllText((Join-Path $script:HomeDir 'CLAUDE.md')) | Should -BeExactly "# Core`n`nCore rules.`n`n# Home`n"
        $ok.Text | Should -Not -Match ([regex]::Escape($script:Secret))
    }

    It 'keeps C and leaves the manifest entry absent when a conflict is resolved to local' {
        Write-Config
        Write-TextFile (Join-Path $script:HomeDir 'CLAUDE.md') "edited here`n"
        $r = Invoke-Cli apply @{ Resolve = '{"claudemd:CLAUDE.md":"local"}' }
        $r.Code | Should -Be 0
        [IO.File]::ReadAllText((Join-Path $script:HomeDir 'CLAUDE.md')) | Should -BeExactly "edited here`n"
        $manifest = Read-Manifest -LocalDir $script:LocalDir
        $manifest.files.ContainsKey('CLAUDE.md') | Should -BeFalse
        $manifest.files.ContainsKey('agents/helper.md') | Should -BeTrue
    }

    It 'makes the three whole-file backups on first apply and none when the second apply is all noop' {
        Write-Config
        Write-JsonFile (Join-Path $script:HomeDir 'settings.json') ([ordered]@{ theme = 'dark' })
        Write-TextFile (Join-Path $script:HomeDir 'CLAUDE.md') "edited here`n"
        $r = Invoke-Cli apply @{ Resolve = '{"claudemd:CLAUDE.md":"repo"}' }
        $r.Code | Should -Be 0
        $backups = @(Get-ChildItem -LiteralPath (Join-Path $script:HomeDir 'backups') -Directory)
        $backups.Count | Should -Be 1
        foreach ($name in 'settings.json', 'CLAUDE.md', '.claude.json') {
            Test-Path -LiteralPath (Join-Path $backups[0].FullName $name) | Should -BeTrue
        }
        [IO.File]::ReadAllText((Join-Path $backups[0].FullName 'CLAUDE.md')) | Should -BeExactly "edited here`n"

        $settings = Get-Content -Raw (Join-Path $script:HomeDir 'settings.json') | ConvertFrom-Json
        $settings.theme | Should -Be 'dark'
        $settings.model | Should -Be 'opus'

        $snapshot = Get-TreeSnapshot (Join-Path $script:HomeDir 'backups')
        Start-Sleep -Milliseconds 1100
        $second = Invoke-Cli apply
        $second.Code | Should -Be 0
        (Get-TreeSnapshot (Join-Path $script:HomeDir 'backups')) | Should -BeExactly $snapshot
        @(Get-PlanItems | Where-Object Action -ne 'noop') | Should -BeNullOrEmpty
    }

    It 'records earlier phases in the manifest when the settings phase fails' {
        Write-Config
        Mock -ModuleName Dotclaude Invoke-SettingsApply { throw 'injected settings failure' }
        $r = Invoke-Cli apply
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'injected settings failure'
        $manifest = Read-Manifest -LocalDir $script:LocalDir
        $manifest.links.ContainsKey('alpha') | Should -BeTrue
        $manifest.links.ContainsKey('beta') | Should -BeTrue
        $manifest.files.ContainsKey('agents/helper.md') | Should -BeTrue
        $manifest.files.ContainsKey('hooks/statusline.cjs') | Should -BeTrue
        $manifest.files.ContainsKey('CLAUDE.md') | Should -BeTrue
        $manifest.settings.Count | Should -Be 0
        $manifest.mcp.Count | Should -Be 0
    }

    It 'records first-run noop items so a later repo change plans as update' {
        Write-Config
        (Invoke-Cli apply).Code | Should -Be 0
        Remove-Item -LiteralPath (Join-Path $script:LocalDir 'manifest.json')
        @(Get-PlanItems | Where-Object Action -ne 'noop') | Should -BeNullOrEmpty
        (Invoke-Cli apply).Code | Should -Be 0

        $core = Get-Content -Raw (Join-Path $script:Repo 'core/settings.json') | ConvertFrom-Json -AsHashtable
        $core.model = 'sonnet'
        Write-JsonFile (Join-Path $script:Repo 'core/settings.json') $core
        $changed = @(Get-PlanItems | Where-Object Action -ne 'noop')
        $changed.Count | Should -Be 1
        $changed[0].Id | Should -Be 'model'
        $changed[0].Action | Should -Be 'update'
    }

    It 'parses -Resolve JSON whose id contains = and :' {
        Write-Config
        $odd = 'odd=key:x'
        $core = Get-Content -Raw (Join-Path $script:Repo 'core/settings.json') | ConvertFrom-Json -AsHashtable
        $core[$odd] = 1
        Write-JsonFile (Join-Path $script:Repo 'core/settings.json') $core
        Write-JsonFile (Join-Path $script:HomeDir 'settings.json') ([ordered]@{ $odd = 2 })

        $blocked = Invoke-Cli apply
        $blocked.Code | Should -Be 2
        $blocked.Text | Should -Match ([regex]::Escape("setting:$odd"))

        $resolve = ConvertTo-Json -Compress -InputObject @{ "setting:$odd" = 'repo' }
        (Invoke-Cli apply @{ Resolve = $resolve }).Code | Should -Be 0
        (Get-Content -Raw (Join-Path $script:HomeDir 'settings.json') | ConvertFrom-Json -AsHashtable)[$odd] | Should -Be 1
    }
}

Describe 'scrub' {
    BeforeEach {
        & git init -q $script:Repo 2>$null
        & git -C $script:Repo -c user.name=t -c user.email=t@example.test add -A 2>$null
        & git -C $script:Repo -c user.name=t -c user.email=t@example.test commit -q -m 'fixture' 2>$null
        # The home profile needs a House Rules list beside the LocalDir.
        Write-TextFile (Join-Path (Split-Path -Parent $script:LocalDir) 'rules/house/rules.md') ("- [made-up-rule] (jordan) A made-up rule.`n" + '<!-- {"source":{"words":"unrelated made-up words"}} -->' + "`n")
    }

    It 'runs without config given -Profile and passes a clean history' {
        $r = Invoke-Cli scrub @{ Profile = 'home'; Repo = $script:Repo }
        $r.Code | Should -Be 0
    }

    It 'exits 1 on a finding without printing the matched text' {
        $token = 'AK' + 'IA' + ('Q' * 16)
        Write-TextFile (Join-Path $script:Repo 'leak.txt') "key $token`n"
        & git -C $script:Repo add -A 2>$null
        $r = Invoke-Cli scrub @{ Profile = 'home'; Repo = $script:Repo; Staged = $true; Message = 'add file' }
        $r.Code | Should -Be 1
        $r.Text | Should -Match 'leak\.txt:1 aws-access-key'
        $r.Text | Should -Not -Match $token
    }

    It 'scans the checkout of the working directory, taking only the profile from config' {
        Write-Config
        $other = Join-Path $script:Root 'other'
        & git init -q $other 2>$null
        Write-TextFile (Join-Path $other 'leak.txt') ('key ' + 'AK' + 'IA' + ('Q' * 16) + "`n")
        & git -C $other add -A 2>$null
        & git -C $other -c user.name=t -c user.email=t@example.test commit -q -m 'leak' 2>$null
        $params = @{ Verb = 'scrub'; LocalDir = $script:LocalDir }
        Push-Location -LiteralPath $other
        try { $code = @(Invoke-Dotclaude @params 6>$null)[-1] } finally { Pop-Location }
        $code | Should -Be 1
    }

    It 'falls back to the config repo outside any git checkout' {
        Write-Config
        $plain = Join-Path $script:Root 'plain'
        New-Item -ItemType Directory -Path $plain | Out-Null
        $params = @{ Verb = 'scrub'; LocalDir = $script:LocalDir }
        Push-Location -LiteralPath $plain
        try { $code = @(Invoke-Dotclaude @params 6>$null)[-1] } finally { Pop-Location }
        $code | Should -Be 0
    }

    It 'exits 3 with no config and no -Profile' {
        (Invoke-Cli scrub @{ Repo = $script:Repo }).Code | Should -Be 3
    }
}

Describe 'dotclaude.ps1 wrapper' {
    It 'passes parameters through and exits with the returned code' {
        $wrapper = Join-Path $script:RepoRoot 'scripts' 'dotclaude.ps1'
        $null = & pwsh -NoProfile -File $wrapper plan -ClaudeHome $script:HomeDir -ClaudeJsonPath $script:ClaudeJson
        $LASTEXITCODE | Should -Be 3
    }
}
}
