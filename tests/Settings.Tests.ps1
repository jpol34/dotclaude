BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    . (Join-Path $RepoRoot 'scripts' 'lib' 'Version.ps1')
    . (Join-Path $RepoRoot 'scripts' 'lib' 'Manifest.ps1')
    . (Join-Path $RepoRoot 'scripts' 'lib' 'Settings.ps1')

    $script:Requirements = Get-Content -Raw (Join-Path $RepoRoot 'requirements.json') | ConvertFrom-Json -AsHashtable
    $script:Current = [version]'2.1.346'

    function Write-JsonFile {
        param([string]$Path, [string]$Json)
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        [IO.File]::WriteAllText($Path, $Json, [Text.UTF8Encoding]::new($false))
    }

    function New-TestRepo {
        param([string]$Core, [string]$HomeProfile)
        $repo = Join-Path $TestDrive ("repo-" + [guid]::NewGuid().ToString('N'))
        Write-JsonFile (Join-Path $repo 'core' 'settings.json') $Core
        if ($null -ne $HomeProfile) { Write-JsonFile (Join-Path $repo 'profiles' 'home' 'settings.json') $HomeProfile }
        $repo
    }

    function New-ClaudeHome {
        param([string]$SettingsJson)
        $dir = Join-Path $TestDrive ("home-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        if ($null -ne $SettingsJson) { Write-JsonFile (Join-Path $dir 'settings.json') $SettingsJson }
        $dir
    }

    function Read-Settings {
        param([string]$ClaudeHome)
        Get-Content -Raw (Join-Path $ClaudeHome 'settings.json') | ConvertFrom-Json -AsHashtable
    }

    function Get-Plan {
        param($Desired, [string]$ClaudeHome, [hashtable]$Manifest, [version]$Version = $script:Current)
        @(Get-SettingsPlan -Desired $Desired -ClaudeHome $ClaudeHome -Manifest $Manifest -Version $Version -Requirements $script:Requirements)
    }

    function Invoke-Apply {
        param($Items, [string]$ClaudeHome, [hashtable]$Manifest)
        Invoke-SettingsApply -Items $Items -ClaudeHome $ClaudeHome -BackupDir (Join-Path $TestDrive 'backup') -Manifest $Manifest
    }

    function Find-Item {
        param($Items, [string]$Id)
        $Items | Where-Object { $_.Id -ceq $Id } | Select-Object -First 1
    }

    # Written independently of Settings.ps1 so the snapshot test does not grade the merge against itself.
    function Merge-Reference {
        param($A, $B, [string]$At)
        if ($A -is [Collections.IDictionary] -and $B -is [Collections.IDictionary]) {
            $r = [ordered]@{}
            foreach ($k in $A.Keys) { $r[$k] = $A[$k] }
            foreach ($k in $B.Keys) {
                if ($r.Contains($k)) { $r[$k] = Merge-Reference $r[$k] $B[$k] "$At/$k" } else { $r[$k] = $B[$k] }
            }
            return $r
        }
        if ($At -in '/permissions/allow', '/permissions/deny', '/permissions/ask') {
            return , @(@($A) + @($B) | Select-Object -Unique)
        }
        return , $B
    }
}

Describe 'Get-DesiredSettings' {
    It 'merges objects, replaces scalars and plain arrays, and unions permission rules' {
        $repo = New-TestRepo -Core '{"model":"opus","env":{"A":"1","B":"2"},"list":[1,2],"permissions":{"allow":["x","y"],"defaultMode":"ask"}}' `
            -HomeProfile '{"model":"sonnet","env":{"B":"3","C":"4"},"list":[9],"permissions":{"allow":["y","z"],"defaultMode":"auto"}}'
        $d = Get-DesiredSettings -Repo $repo -Profile home
        $d.model | Should -Be 'sonnet'
        ConvertTo-CanonicalJson $d.env | Should -Be '{"A":"1","B":"3","C":"4"}'
        ConvertTo-CanonicalJson $d.list | Should -Be '[9]'
        ConvertTo-CanonicalJson $d.permissions.allow | Should -Be '["x","y","z"]'
        $d.permissions.defaultMode | Should -Be 'auto'
    }

    It 'treats a missing profile file as empty' {
        $repo = New-TestRepo -Core '{"model":"opus"}'
        $d = Get-DesiredSettings -Repo $repo -Profile work
        ConvertTo-CanonicalJson $d | Should -Be '{"model":"opus"}'
    }

    It 'throws naming the file when a repo settings file is invalid JSON' {
        $repo = New-TestRepo -Core '{"model":' -HomeProfile '{}'
        { Get-DesiredSettings -Repo $repo -Profile home } | Should -Throw '*core*settings.json*'
    }

    It 'core + home from the repo equals an independent deep merge of the T4 source files' {
        $core = Get-Content -Raw (Join-Path $RepoRoot 'core' 'settings.json') | ConvertFrom-Json -AsHashtable
        $homeProfile = Get-Content -Raw (Join-Path $RepoRoot 'profiles' 'home' 'settings.json') | ConvertFrom-Json -AsHashtable
        $expected = Merge-Reference $core $homeProfile ''
        $d = Get-DesiredSettings -Repo $RepoRoot -Profile home
        ConvertTo-CanonicalJson $d | Should -Be (ConvertTo-CanonicalJson $expected)
        @($d.Keys).Count | Should -Be 18
        @($d.permissions.allow).Count | Should -Be 41
        ($d.hooks.UserPromptSubmit -is [Collections.IList]) | Should -BeTrue -Because 'one-element arrays must stay arrays'
    }

    It 'core turns idle compaction off and sets the auto-compact window' {
        $core = Get-Content -Raw (Join-Path $RepoRoot 'core' 'settings.json') | ConvertFrom-Json -AsHashtable
        $core.idleCompaction | Should -BeFalse
        $core.ContainsKey('idleCompaction') | Should -BeTrue
        $core.autoCompactWindow | Should -Be 400000
    }

    It 'home enables the Workshop plugin from the local workshop-live marketplace' {
        $d = Get-DesiredSettings -Repo $RepoRoot -Profile home
        $d.enabledPlugins['workshop@workshop'] | Should -BeTrue
        $d.extraKnownMarketplaces.workshop.source.source | Should -Be 'directory'
        $d.extraKnownMarketplaces.workshop.source.path | Should -Be 'C:\Users\jorda\projects\workshop-live'
    }

    It 'home limits a session to 6 agents at once and work keeps the default' {
        $homeSettings = Get-DesiredSettings -Repo $RepoRoot -Profile home
        $homeSettings.env['CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS'] | Should -BeExactly '6'
        $homeSettings.env['CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS'] | Should -BeOfType [string]
        # Workshop's cap is floor((WORKSHOP_RAM_GB - 4) / 4).
        [math]::Floor(([int]$homeSettings.env['WORKSHOP_RAM_GB'] - 4) / 4) | Should -Be 6
        $homeSettings.env.Keys | Should -Contain 'CLAUDE_CODE_MAX_WEB_SEARCHES_PER_SESSION'

        $workSettings = Get-DesiredSettings -Repo $RepoRoot -Profile work
        $workSettings.env.Keys | Should -Contain 'CLAUDE_CODE_MAX_WEB_SEARCHES_PER_SESSION'
        $workSettings.env.Keys | Should -Not -Contain 'CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS'
    }
}

Describe 'Get-SettingsPlan' {
    It 'tracks managed paths at the defined granularity on a fresh machine' {
        $repo = New-TestRepo -Core '{"model":"opus","hooks":{"Stop":[{"hooks":[]}]},"env":{"A":"1"},"statusLine":{"type":"command"}}' `
            -HomeProfile '{"permissions":{"allow":["Bash(FOO=1 npx tsx src/a.ts:*)"],"defaultMode":"auto"}}'
        $claudeHome = New-ClaudeHome
        $items = Get-Plan (Get-DesiredSettings -Repo $repo -Profile home) $claudeHome (New-EmptyManifest)
        ($items.Id | Sort-Object) | Should -Be (@('env/A', 'hooks/Stop', 'model', 'permissions/allow[]Bash(FOO=1 npx tsx src/a.ts:*)', 'permissions/defaultMode', 'statusLine') | Sort-Object)
        $items | ForEach-Object {
            $_.Kind | Should -Be 'setting'
            $_.Action | Should -Be 'create'
            $_.Target | Should -BeExactly $_.Id
        }
    }

    It 'gives conflict when an unmanaged current value differs from desired' {
        $claudeHome = New-ClaudeHome '{"model":"haiku"}'
        $items = Get-Plan @{ model = 'opus' } $claudeHome (New-EmptyManifest)
        (Find-Item $items 'model').Action | Should -Be 'conflict'
    }

    It 'throws when a desired hook uses an event missing from requirements' {
        $claudeHome = New-ClaudeHome
        $desired = @{ hooks = @{ NewEvent = @(@{ hooks = @() }) } }
        { Get-Plan $desired $claudeHome (New-EmptyManifest) } | Should -Throw '*NewEvent*'
    }

    It 'throws when current settings.json is invalid JSON' {
        $claudeHome = New-ClaudeHome '{"model":'
        { Get-Plan @{ model = 'opus' } $claudeHome (New-EmptyManifest) } | Should -Throw '*settings.json*'
    }

    It 'on 2.1.100 skips tui, modelSettings, autoMode and permissions/defaultMode from the real repo' {
        $claudeHome = New-ClaudeHome
        $items = Get-Plan (Get-DesiredSettings -Repo $RepoRoot -Profile home) $claudeHome (New-EmptyManifest) ([version]'2.1.100')
        $skipped = @($items | Where-Object Action -EQ 'skip-version')
        ($skipped.Id | Sort-Object) | Should -Be (@('autoMode', 'modelSettings/claude-fable-5', 'modelSettings/claude-opus-5-5',
                'modelSettings/claude-sonnet-5', 'permissions/defaultMode', 'tui') | Sort-Object)
        (Find-Item $items 'tui').Detail | Should -Be 'needs 2.1.110'
        (Find-Item $items 'modelSettings/claude-fable-5').Detail | Should -Be 'needs 2.1.251'
        @($items | Where-Object Action -EQ 'create').Count | Should -Be ($items.Count - 6)
    }

    It 'on 2.1.100 makes a stale installed tui remove-version' {
        $claudeHome = New-ClaudeHome '{"tui":"fullscreen","other":1}'
        $manifest = New-EmptyManifest
        $manifest.settings['tui'] = 'fullscreen'
        $items = Get-Plan @{ tui = 'fullscreen' } $claudeHome $manifest ([version]'2.1.100')
        $tui = Find-Item $items 'tui'
        $tui.Action | Should -Be 'remove-version'
        $tui.Detail | Should -Be 'needs 2.1.110'

        Invoke-Apply $items $claudeHome $manifest
        $after = Read-Settings $claudeHome
        $after.Contains('tui') | Should -BeFalse
        $after.other | Should -Be 1
        $manifest.settings.ContainsKey('tui') | Should -BeFalse
    }
}

Describe 'Invoke-SettingsApply' {
    It 'creates settings, records the manifest, and a second plan is all noop' {
        $claudeHome = New-ClaudeHome
        $manifest = New-EmptyManifest
        $desired = Get-DesiredSettings -Repo $RepoRoot -Profile home
        Invoke-Apply (Get-Plan $desired $claudeHome $manifest) $claudeHome $manifest

        ConvertTo-CanonicalJson (Read-Settings $claudeHome) | Should -Be (ConvertTo-CanonicalJson $desired)
        $manifest.settings['permissions/allow[]Bash(*DATABASE_URL=*)'] | Should -Be 'Bash(*DATABASE_URL=*)'
        ConvertTo-CanonicalJson $manifest.settings['hooks/UserPromptSubmit'] | Should -Be (ConvertTo-CanonicalJson $desired.hooks.UserPromptSubmit)
        $again = Get-Plan $desired $claudeHome $manifest
        @($again | Where-Object Action -NE 'noop').Count | Should -Be 0
    }

    It 'keeps unmanaged keys in order and a locally added allow rule; writes 2-space LF JSON' {
        $claudeHome = New-ClaudeHome "{`r`n`"zLocal`": true, `"model`": `"haiku`", `"permissions`": {`"allow`": [`"Local(rule)`"]}, `"aLocal`": {`"k`": `"v`"}}"
        $manifest = New-EmptyManifest
        $manifest.settings['model'] = 'haiku'
        $desired = @{ model = 'opus'; permissions = @{ allow = @('Repo(rule with = and : and *)') } }
        $items = Get-Plan $desired $claudeHome $manifest
        Find-Item $items 'permissions/allow[]Local(rule)' | Should -BeNullOrEmpty
        Invoke-Apply $items $claudeHome $manifest

        $raw = Get-Content -Raw (Join-Path $claudeHome 'settings.json')
        $raw | Should -Not -Match "`r"
        $raw | Should -Match "^\{`n  `"zLocal`": true,`n"
        $after = Read-Settings $claudeHome
        @($after.Keys) | Should -Be @('zLocal', 'model', 'permissions', 'aLocal')
        $after.model | Should -Be 'opus'
        @($after.permissions.allow) | Should -Be @('Local(rule)', 'Repo(rule with = and : and *)')
        $after.aLocal.k | Should -Be 'v'
    }

    It 'removes a repo-removed allow rule only when the manifest recorded it' {
        $claudeHome = New-ClaudeHome '{"permissions":{"allow":["Managed(a b)","Never(managed)","Keep"]}}'
        $manifest = New-EmptyManifest
        $manifest.settings['permissions/allow[]Managed(a b)'] = 'Managed(a b)'
        $manifest.settings['permissions/allow[]Keep'] = 'Keep'
        $items = Get-Plan @{ permissions = @{ allow = @('Keep') } } $claudeHome $manifest
        (Find-Item $items 'permissions/allow[]Managed(a b)').Action | Should -Be 'remove'
        Find-Item $items 'permissions/allow[]Never(managed)' | Should -BeNullOrEmpty
        Invoke-Apply $items $claudeHome $manifest

        @((Read-Settings $claudeHome).permissions.allow) | Should -Be @('Never(managed)', 'Keep')
        $manifest.settings.ContainsKey('permissions/allow[]Managed(a b)') | Should -BeFalse
    }

    It 'reports a local edit and leaves it and its manifest entry alone' {
        $claudeHome = New-ClaudeHome '{"model":"haiku"}'
        $manifest = New-EmptyManifest
        $manifest.settings['model'] = 'opus'
        $items = Get-Plan @{ model = 'opus' } $claudeHome $manifest
        (Find-Item $items 'model').Action | Should -Be 'local-edit'
        Invoke-Apply $items $claudeHome $manifest
        (Read-Settings $claudeHome).model | Should -Be 'haiku'
        $manifest.settings['model'] | Should -Be 'opus'
    }

    It 'records L for a first-run noop' {
        $claudeHome = New-ClaudeHome '{"model":"opus"}'
        $manifest = New-EmptyManifest
        $items = Get-Plan @{ model = 'opus' } $claudeHome $manifest
        (Find-Item $items 'model').Action | Should -Be 'noop'
        Invoke-Apply $items $claudeHome $manifest
        $manifest.settings['model'] | Should -Be 'opus'
    }

    It 'drops L for a repo-removed key that is already gone, so a later local key stays unmanaged' {
        $claudeHome = New-ClaudeHome '{"model":"opus"}'
        $manifest = New-EmptyManifest
        $manifest.settings['model'] = 'opus'
        $manifest.settings['removedKey'] = 'old'
        $items = Get-Plan @{ model = 'opus' } $claudeHome $manifest
        (Find-Item $items 'removedKey').Action | Should -Be 'noop'
        Invoke-Apply $items $claudeHome $manifest
        $manifest.settings.ContainsKey('removedKey') | Should -BeFalse

        Write-JsonFile (Join-Path $claudeHome 'settings.json') '{"model":"opus","removedKey":"mine"}'
        Find-Item (Get-Plan @{ model = 'opus' } $claudeHome $manifest) 'removedKey' | Should -BeNullOrEmpty
    }

    It 'keeps L entries for permission rules that differ only in case on a first apply' {
        $claudeHome = New-ClaudeHome
        $manifest = New-EmptyManifest
        $items = Get-Plan @{ permissions = @{ allow = @('Bash(x)', 'bash(x)') } } $claudeHome $manifest
        Invoke-Apply $items $claudeHome $manifest
        $manifest.settings.Count | Should -Be 2
        @((Read-Settings $claudeHome).permissions.allow) | Should -Be @('Bash(x)', 'bash(x)')
    }

    It 'removes an emptied one-level parent object after its last managed child goes' {
        $claudeHome = New-ClaudeHome '{"env":{"A":"1"},"x":1}'
        $manifest = New-EmptyManifest
        $manifest.settings['env/A'] = '1'
        Invoke-Apply (Get-Plan @{} $claudeHome $manifest) $claudeHome $manifest
        ConvertTo-CanonicalJson (Read-Settings $claudeHome) | Should -Be '{"x":1}'
    }

    It 'starts from {} when settings.json is missing' {
        $claudeHome = New-ClaudeHome
        $manifest = New-EmptyManifest
        Invoke-Apply (Get-Plan @{ model = 'opus' } $claudeHome $manifest) $claudeHome $manifest
        ConvertTo-CanonicalJson (Read-Settings $claudeHome) | Should -Be '{"model":"opus"}'
    }

    It 'backs up settings.json before overwriting it' {
        $claudeHome = New-ClaudeHome '{"model":"haiku"}'
        $manifest = New-EmptyManifest
        $manifest.settings['model'] = 'haiku'
        $backup = Join-Path $TestDrive ('bk-' + [guid]::NewGuid().ToString('N'))
        $items = Get-Plan @{ model = 'opus' } $claudeHome $manifest
        Invoke-SettingsApply -Items $items -ClaudeHome $claudeHome -BackupDir $backup -Manifest $manifest
        Get-Content -Raw (Join-Path $backup 'settings.json') | Should -Be '{"model":"haiku"}'
    }

    It 'leaves the file untouched and writes no backup when nothing changes' {
        $claudeHome = New-ClaudeHome '{"model":"opus"}'
        $manifest = New-EmptyManifest
        $backup = Join-Path $TestDrive ('bk-' + [guid]::NewGuid().ToString('N'))
        Invoke-SettingsApply -Items (Get-Plan @{ model = 'opus' } $claudeHome $manifest) -ClaudeHome $claudeHome -BackupDir $backup -Manifest $manifest
        Get-Content -Raw (Join-Path $claudeHome 'settings.json') | Should -Be '{"model":"opus"}'
        Test-Path $backup | Should -BeFalse
    }

    It 'throws before writing when current settings.json is invalid JSON' {
        $claudeHome = New-ClaudeHome '{"model":"opus"}'
        $manifest = New-EmptyManifest
        $items = Get-Plan @{ model = 'sonnet'; tui = 'x' } $claudeHome $manifest
        Write-JsonFile (Join-Path $claudeHome 'settings.json') '{"model":'
        { Invoke-Apply $items $claudeHome $manifest } | Should -Throw '*settings.json*'
        Get-Content -Raw (Join-Path $claudeHome 'settings.json') | Should -Be '{"model":'
        Test-Path (Join-Path $claudeHome 'settings.json.tmp') | Should -BeFalse
        $manifest.settings.Count | Should -Be 0
    }

    It 'ignores items of other kinds and leaves conflict items alone' {
        $claudeHome = New-ClaudeHome '{"model":"haiku"}'
        $manifest = New-EmptyManifest
        $items = @(Get-Plan @{ model = 'opus' } $claudeHome $manifest) +
            [pscustomobject]@{ Kind = 'agent'; Id = 'x.md'; Action = 'create'; Source = 'core/agents/x.md'; Target = 'C:/x'; Detail = $null }
        Invoke-Apply $items $claudeHome $manifest
        (Read-Settings $claudeHome).model | Should -Be 'haiku'
        $manifest.settings.Count | Should -Be 0
    }
}
