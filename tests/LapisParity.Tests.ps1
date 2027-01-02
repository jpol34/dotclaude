BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $RepoRoot 'scripts' 'Dotclaude.psm1') -Force
    $script:Kinds = 'servers', 'plugins', 'skills', 'hooks', 'agents', 'commands', 'settings'

    # What a machine with this profile gets, core included: one line for each thing, with its kind and its name.
    function Get-Installed([string]$Repo, [string]$Profile) {
        $thing = { param($Kind, $Name, $Value) [pscustomobject]@{ Kind = $Kind; Name = $Name; Line = "$Kind $Name $Value" } }
        # Servers go by name, because a program stands elsewhere on each machine.
        foreach ($name in (Get-McpTemplates -Repo $Repo -Profile $Profile).Keys) { & $thing servers $name }

        $requirements = Get-Content -Raw (Join-Path $Repo 'requirements.json') | ConvertFrom-Json -AsHashtable
        $plan = Get-FilesPlan -Repo $Repo -Profile $Profile -ClaudeHome (Join-Path $TestDrive 'none') -Manifest (New-EmptyManifest) -Version '999.0' -Requirements $requirements
        foreach ($item in $plan) { & $thing "$($item.Kind)s" $item.Id $item.Source }

        $settings = Get-DesiredSettings -Repo $Repo -Profile $Profile
        foreach ($event in $settings.hooks.Keys) {
            foreach ($group in $settings.hooks[$event]) {
                $rest = [ordered]@{}
                foreach ($key in $group.Keys) { if ($key -cne 'hooks') { $rest[$key] = $group[$key] } }
                foreach ($hook in $group.hooks) {
                    $script = [regex]::Match([string]$hook['command'], '\.claude/hooks/([\w.-]+)')
                    $name = if ($script.Success) { $script.Groups[1].Value } else { ConvertTo-CanonicalJson $hook }
                    & $thing hooks $name "$event $(ConvertTo-CanonicalJson $rest) $(ConvertTo-CanonicalJson $hook)"
                }
            }
        }
        $map = Get-SettingsPathMap -Settings $settings
        foreach ($path in $map.Keys) {
            $top, $name = $path -split '/', 2
            switch ($top) {
                'hooks' { }
                'enabledPlugins' { & $thing plugins $name (ConvertTo-CanonicalJson $map[$path]) }
                'permissions' { & $thing settings permissions "$name $(ConvertTo-CanonicalJson $map[$path])" }
                default { & $thing settings ($path -replace '^([^/]+)/', '$1.') (ConvertTo-CanonicalJson $map[$path]) }
            }
        }
    }

    # A line for each difference without a reason in the list, and for each reason without a difference.
    function Get-Unexplained([string]$Repo) {
        $list = Get-Content -Raw (Join-Path $Repo 'profiles/lapis/differences.json') | ConvertFrom-Json -AsHashtable
        $pc = @(Get-Installed $Repo home)
        $lapis = @(Get-Installed $Repo lapis)
        $differ = @(Compare-Object $pc $lapis -Property Line, Kind, Name -CaseSensitive)
        foreach ($group in $differ | Group-Object Kind, Name -CaseSensitive) {
            $one = $group.Group[0]
            if (-not $list[$one.Kind].Contains($one.Name)) { "$($one.Kind): $($one.Name) differs and is not in differences.json" }
        }
        foreach ($kind in $list.Keys) {
            foreach ($name in $list[$kind].Keys) {
                if (-not ($differ | Where-Object { $_.Kind -ceq $kind -and $_.Name -ceq $name })) { "${kind}: $name is in differences.json and does not differ" }
            }
        }
    }
}

Describe 'the setup of the Lapis beside the one of the PC' {
    It 'differs only in what differences.json gives a reason for' {
        foreach ($profile in 'home', 'lapis') {
            $kinds = @(Get-Installed $RepoRoot $profile | ForEach-Object Kind | Select-Object -Unique)
            # No profile has a command of its own today.
            foreach ($kind in $Kinds | Where-Object { $_ -ne 'commands' }) { $kinds | Should -Contain $kind }
        }
        Get-Unexplained $RepoRoot | Should -BeNullOrEmpty
    }

    Context 'with a made-up difference' {
        BeforeEach {
            $script:Repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory $Repo | Out-Null
            foreach ($part in 'core', 'profiles', 'requirements.json') { Copy-Item (Join-Path $RepoRoot $part) $Repo -Recurse }
            $script:Edit = {
                param([string]$File, [scriptblock]$Change)
                $path = Join-Path $Repo $File
                $json = Get-Content -Raw $path | ConvertFrom-Json -AsHashtable -Depth 100
                & $Change $json
                [IO.File]::WriteAllText($path, (ConvertTo-Json $json -Depth 100))
            }
            $script:Add = { param([string]$File) New-Item -ItemType File -Path (Join-Path $Repo $File) -Value "made up`n" -Force | Out-Null }
        }

        It 'names <Name>' -ForEach @(
            @{ Name = 'a server of the PC'; Change = { & $Edit 'profiles/home/mcp.json' { param($j) $j['owl'] = @{ type = 'http' } } }; Says = 'servers: owl differs' }
            @{ Name = 'a server of the Lapis'; Change = { & $Edit 'profiles/lapis/mcp.json' { param($j) $j['owl'] = @{ type = 'http' } } }; Says = 'servers: owl differs' }
            @{ Name = 'a plugin'; Change = { & $Edit 'profiles/home/settings.json' { param($j) $j.enabledPlugins['owl@nest'] = $true } }; Says = 'plugins: owl@nest differs' }
            @{ Name = 'a plugin that is off on one side'; Change = { & $Edit 'profiles/lapis/settings.json' { param($j) $j.enabledPlugins['workshop@workshop'] = $false } }; Says = 'plugins: workshop@workshop differs' }
            @{ Name = 'a hook script'; Change = { & $Add 'profiles/home/hooks/owl.cjs' }; Says = 'hooks: owl.cjs differs' }
            @{ Name = 'a hook registered in a group that both have'; Change = { & $Edit 'profiles/home/settings.json' { param($j) $j.hooks.UserPromptSubmit[0].hooks += @{ type = 'command'; command = 'node "$HOME/.claude/hooks/owl.cjs"' } } }; Says = 'hooks: owl.cjs differs' }
            @{ Name = 'a hook with another matcher'; Change = { & $Edit 'profiles/lapis/settings.json' { param($j) $j.hooks.PostToolUse[0].matcher = 'Edit' } }; Says = 'hooks: claim-check.ps1 differs' }
            @{ Name = 'a hook with another time limit'; Change = { & $Edit 'profiles/home/settings.json' { param($j) $j.hooks.Stop[0].hooks[0]['timeout'] = 5 } }; Says = 'hooks: ponder.cjs differs' }
            @{ Name = 'a hook without a script'; Change = { & $Edit 'profiles/home/settings.json' { param($j) $j.hooks.Stop += @{ hooks = @(@{ type = 'command'; command = 'owl' }) } } }; Says = 'hooks: {"command":"owl","type":"command"} differs' }
            @{ Name = 'a setting'; Change = { & $Edit 'profiles/home/settings.json' { param($j) $j['owl'] = 1 } }; Says = 'settings: owl differs' }
            @{ Name = 'a setting inside another'; Change = { & $Edit 'profiles/home/settings.json' { param($j) $j.env['OWL'] = '1' } }; Says = 'settings: env.OWL differs' }
            @{ Name = 'a setting with another value'; Change = { & $Edit 'profiles/lapis/settings.json' { param($j) $j['effortLevel'] = 'low' } }; Says = 'settings: effortLevel differs' }
            @{ Name = 'a skill'; Change = { & $Add 'profiles/home/skills/owl/SKILL.md' }; Says = 'skills: owl differs' }
            @{ Name = 'an agent that the Lapis has in its own form'; Change = { & $Add 'profiles/lapis/agents/qa-runner.md' }; Says = 'agents: qa-runner.md differs' }
            @{ Name = 'a command'; Change = { & $Add 'profiles/home/commands/owl.md' }; Says = 'commands: owl.md differs' }
        ) {
            & $Change
            Get-Unexplained $Repo | Should -Be "$Says and is not in differences.json"
        }

        It 'accepts one that the list gives a reason for' {
            & $Edit 'profiles/home/mcp.json' { param($j) $j['owl'] = @{ type = 'http' } }
            & $Edit 'profiles/lapis/differences.json' { param($j) $j.servers['owl'] = 'Made up.' }
            Get-Unexplained $Repo | Should -BeNullOrEmpty
        }

        It 'names an entry of <_> that does not differ' -ForEach 'servers', 'plugins', 'skills', 'hooks', 'agents', 'commands', 'settings' {
            $kind = $_
            & $Edit 'profiles/lapis/differences.json' { param($j) $j[$kind]['teal'] = 'Made up.' }
            Get-Unexplained $Repo | Should -Be "${kind}: teal is in differences.json and does not differ"
        }

        It 'names an entry whose difference has gone' {
            & $Edit 'profiles/lapis/settings.json' { param($j) $j['remoteControlAtStartup'] = $true }
            Get-Unexplained $Repo | Should -Be 'settings: remoteControlAtStartup is in differences.json and does not differ'
        }
    }
}
