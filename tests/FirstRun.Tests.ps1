BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'FirstRun.ps1')

    $script:PolicyKeys = @(
        'strictPluginOnlyCustomization', 'strictKnownMarketplaces', 'blockedMarketplaces',
        'enabledPlugins', 'allowManagedHooksOnly', 'disableAllHooks',
        'allowManagedPermissionRulesOnly', 'allowedMcpServers', 'deniedMcpServers',
        'allowManagedMcpServersOnly', 'disableSkillShellExecution', 'requiredMinimumVersion',
        'requiredMaximumVersion', 'disableSideloadFlags')

    function New-ClaudeHomeFixture {
        param([string]$Root)
        New-Item -ItemType Directory -Path (Join-Path $Root 'skills' 'x') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $Root 'dotclaude-local') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $Root 'settings.json') -Value '{"model":"opus"}'
        Set-Content -LiteralPath (Join-Path $Root 'CLAUDE.md') -Value '# hi'
        Set-Content -LiteralPath (Join-Path $Root 'skills' 'x' 'SKILL.md') -Value 'skill'
        Set-Content -LiteralPath (Join-Path $Root 'dotclaude-local' 'config.json') -Value '{"profile":"home"}'
        $Root
    }

    function Get-TreeSnapshot {
        param([string]$Root)
        Get-ChildItem -LiteralPath $Root -Recurse -Force | Sort-Object FullName | ForEach-Object {
            # NTFS updates directory timestamps lazily, so only file timestamps are compared.
            if ($_.PSIsContainer) { '{0}|dir' -f $_.FullName }
            else { '{0}|{1}|{2}' -f $_.FullName, (Get-FileHash -LiteralPath $_.FullName).Hash, $_.LastWriteTimeUtc.Ticks }
        }
    }

    function Get-ProbeLeftovers {
        @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Filter 'dotclaude-linkprobe-*' -Force -ErrorAction SilentlyContinue | ForEach-Object FullName)
    }

    function Set-AllProbesStubbed {
        Mock Read-FirstRunClaudeVersion { '2.1.346 (Claude Code)' }
        Mock Test-FirstRunCommand { $true }
        Mock Read-FirstRunGhAuthStatus { "github.com`n  ✓ Logged in to github.com account octo-user (keyring)`n  - Token: gho_************" }
        Mock Test-FirstRunStrongboxModule { $true }
        Mock Invoke-FirstRunStrongboxTest { }
    }
}

Describe 'Get-FirstRunReport shape' {
    BeforeEach {
        Set-AllProbesStubbed
        $script:Home1 = New-ClaudeHomeFixture (Join-Path $TestDrive "home-$([guid]::NewGuid())")
    }

    It 'returns every field from the contract' {
        $r = Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()
        foreach ($k in 'ClaudeVersion', 'Os', 'Pwsh', 'Node', 'Git', 'GhAccount', 'Strongbox', 'CanLink',
            'ManagedSettings', 'ServerManagedNote', 'LocalConfig') {
            $r.ContainsKey($k) | Should -BeTrue -Because "field $k"
        }
    }

    It 'reports the parsed Claude version, pwsh and os' {
        $r = Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()
        $r.ClaudeVersion | Should -Be '2.1.346'
        $r.Pwsh | Should -Be $PSVersionTable.PSVersion.ToString()
        $r.Os | Should -Not -BeNullOrEmpty
    }

    It 'reports node and git present or absent' {
        Mock Test-FirstRunCommand { $Name -eq 'git' }
        $r = Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()
        $r.Node | Should -Be 'absent'
        $r.Git | Should -Be 'present'
    }

    It 'extracts only the login name from gh auth status' {
        $r = Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()
        $r.GhAccount | Should -Be 'octo-user'
        ($r | ConvertTo-Json -Depth 6) | Should -Not -Match 'gho_'
    }

    It 'understands the older "Logged in ... as" wording' {
        Mock Read-FirstRunGhAuthStatus { 'Logged in to github.com as old-user (oauth_token)' }
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).GhAccount | Should -Be 'old-user'
    }

    It 'reports none when gh is not logged in' {
        Mock Read-FirstRunGhAuthStatus { 'You are not logged into any GitHub hosts. To log in, run: gh auth login' }
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).GhAccount | Should -Be 'none'
    }

    It 'reports gh absent without calling it when gh is not installed' {
        Mock Test-FirstRunCommand { $Name -ne 'gh' }
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).GhAccount | Should -Be 'absent'
        Should -Invoke Read-FirstRunGhAuthStatus -Times 0
    }

    It 'reports Strongbox module and a passing Test-Strongbox' {
        $r = Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()
        $r.Strongbox.ModulePresent | Should -BeTrue
        $r.Strongbox.Test | Should -Be 'ok'
    }

    It 'records a failing Test-Strongbox as an error' {
        Mock Invoke-FirstRunStrongboxTest { throw 'Test-Strongbox found 2 drift issue(s).' }
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).Strongbox.Test |
            Should -Be 'error: Test-Strongbox found 2 drift issue(s).'
    }

    It 'skips Test-Strongbox when the module is absent' {
        Mock Test-FirstRunStrongboxModule { $false }
        $r = Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()
        $r.Strongbox.ModulePresent | Should -BeFalse
        $r.Strongbox.Test | Should -Be 'skipped: module absent'
        Should -Invoke Invoke-FirstRunStrongboxTest -Times 0
    }

    It 'reports the fixed server-managed note' {
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).ServerManagedNote |
            Should -Match 'admin console.*not visible'
    }

    It 'reports LocalConfig present or absent' {
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).LocalConfig | Should -Be 'present'
        $bare = Join-Path $TestDrive "bare-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $bare | Out-Null
        (Get-FirstRunReport -ClaudeHome $bare -ManagedPaths @()).LocalConfig | Should -Be 'absent'
    }

    It 'reports CanLink true on this machine' {
        (Get-FirstRunReport -ClaudeHome $script:Home1 -ManagedPaths @()).CanLink | Should -BeTrue
    }
}

Describe 'Get-FirstRunReport probe failures' {
    BeforeEach {
        Set-AllProbesStubbed
        $script:Home2 = New-ClaudeHomeFixture (Join-Path $TestDrive "home-$([guid]::NewGuid())")
    }

    It 'records each failing probe as an error message and still returns' {
        Mock Read-FirstRunClaudeVersion { throw 'claude not found' }
        Mock Read-FirstRunGhAuthStatus { throw 'gh exploded' }
        Mock Test-FirstRunStrongboxModule { throw 'module lookup failed' }
        Mock Test-FirstRunCommand { throw 'lookup failed' }
        $r = Get-FirstRunReport -ClaudeHome $script:Home2 -ManagedPaths @()
        $r.ClaudeVersion | Should -Be 'error: claude not found'
        $r.GhAccount | Should -Be 'error: lookup failed'
        $r.Node | Should -Be 'error: lookup failed'
        $r.Git | Should -Be 'error: lookup failed'
        $r.Strongbox | Should -Be 'error: module lookup failed'
    }

    It 'records unparsable claude --version output as an error' {
        Mock Read-FirstRunClaudeVersion { 'garbage' }
        (Get-FirstRunReport -ClaudeHome $script:Home2 -ManagedPaths @()).ClaudeVersion | Should -Match '^error: '
    }

    It 'records a failed link probe as an error and removes the probe dir' {
        Mock New-FirstRunLink { throw 'privilege not held' }
        $before = Get-ProbeLeftovers
        (Get-FirstRunReport -ClaudeHome $script:Home2 -ManagedPaths @()).CanLink | Should -Be 'error: privilege not held'
        Get-ProbeLeftovers | Should -Be $before
    }

    It 'records an unreadable managed-settings file as an error on that file' {
        $dir = Join-Path $TestDrive "badmanaged-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Path $dir | Out-Null
        $bad = Join-Path $dir 'managed-settings.json'
        Set-Content -LiteralPath $bad -Value '{ not json'
        $r = Get-FirstRunReport -ClaudeHome $script:Home2 -ManagedPaths @($bad)
        $r.ManagedSettings.Files[0].Path | Should -Be $bad
        $r.ManagedSettings.Files[0].Error | Should -Match '^error: '
    }
}

Describe 'Managed settings detection' {
    BeforeAll {
        Set-AllProbesStubbed
        $script:Home3 = New-ClaudeHomeFixture (Join-Path $TestDrive 'home-managed')
        $script:ManagedRoot = Join-Path $TestDrive 'ClaudeCode'
        New-Item -ItemType Directory -Path (Join-Path $script:ManagedRoot 'managed-settings.d') -Force | Out-Null
    }

    It 'detects <Key> in a managed-settings file' -ForEach @(
        'strictPluginOnlyCustomization', 'strictKnownMarketplaces', 'blockedMarketplaces',
        'enabledPlugins', 'allowManagedHooksOnly', 'disableAllHooks',
        'allowManagedPermissionRulesOnly', 'allowedMcpServers', 'deniedMcpServers',
        'allowManagedMcpServersOnly', 'disableSkillShellExecution', 'requiredMinimumVersion',
        'requiredMaximumVersion', 'disableSideloadFlags' | ForEach-Object { @{ Key = $_ } }
    ) {
        $file = Join-Path $TestDrive "single-$Key.json"
        @{ $Key = 'sensitive-value-xyz'; unrelatedKey = 1 } | ConvertTo-Json | Set-Content -LiteralPath $file
        $r = Get-FirstRunReport -ClaudeHome $script:Home3 -ManagedPaths @($file)
        $r.ManagedSettings.Files.Count | Should -Be 1
        $r.ManagedSettings.Files[0].Keys | Should -Be @($Key)
        $r.ManagedSettings.Keys | Should -Be @($Key)
    }

    It 'reports values only for the two version keys' {
        $file = Join-Path $script:ManagedRoot 'managed-settings.json'
        $all = [ordered]@{}
        foreach ($k in $script:PolicyKeys) { $all[$k] = "value-of-$k" }
        $all['requiredMinimumVersion'] = '2.1.0'
        $all['requiredMaximumVersion'] = '2.9.0'
        $all | ConvertTo-Json | Set-Content -LiteralPath $file
        $r = Get-FirstRunReport -ClaudeHome $script:Home3 -ManagedPaths @($file)
        @($r.ManagedSettings.Keys | Sort-Object) | Should -Be @($script:PolicyKeys | Sort-Object)
        $r.ManagedSettings.Files[0].Values.Keys | Sort-Object | Should -Be @('requiredMaximumVersion', 'requiredMinimumVersion')
        $r.ManagedSettings.Files[0].Values['requiredMinimumVersion'] | Should -Be '2.1.0'
        $r.ManagedSettings.RequiredMinimumVersion | Should -Be '2.1.0'
        $r.ManagedSettings.RequiredMaximumVersion | Should -Be '2.9.0'
        $json = $r | ConvertTo-Json -Depth 8
        $json | Should -Not -Match 'value-of-'
    }

    It 'expands a wildcard path to the drop-in files and merges their keys' {
        Set-Content -LiteralPath (Join-Path $script:ManagedRoot 'managed-settings.d' '10-a.json') -Value '{"disableAllHooks":true}'
        Set-Content -LiteralPath (Join-Path $script:ManagedRoot 'managed-settings.d' '20-b.json') -Value '{"deniedMcpServers":[{"serverName":"x"}]}'
        $glob = Join-Path $script:ManagedRoot 'managed-settings.d' '*.json'
        $r = Get-FirstRunReport -ClaudeHome $script:Home3 -ManagedPaths @($glob)
        $r.ManagedSettings.Files.Count | Should -Be 2
        @($r.ManagedSettings.Keys | Sort-Object) | Should -Be @('deniedMcpServers', 'disableAllHooks')
    }

    It 'reads managed-settings.json and managed-settings.d from a directory path' {
        $r = Get-FirstRunReport -ClaudeHome $script:Home3 -ManagedPaths @($script:ManagedRoot)
        $r.ManagedSettings.Files.Count | Should -Be 3
    }

    It 'reports no files when nothing exists at the managed paths' {
        $r = Get-FirstRunReport -ClaudeHome $script:Home3 -ManagedPaths @((Join-Path $TestDrive 'nope.json'), (Join-Path $TestDrive 'nodir' '*.json'))
        $r.ManagedSettings.Files.Count | Should -Be 0
        $r.ManagedSettings.Keys.Count | Should -Be 0
        $r.ManagedSettings.RequiredMinimumVersion | Should -BeNullOrEmpty
    }
}

Describe 'Default managed paths' {
    It 'uses the platform default locations' {
        $paths = Get-FirstRunDefaultManagedPaths
        if ($IsWindows) {
            $paths | Should -Contain 'C:\Program Files\ClaudeCode\managed-settings.json'
            $paths | Should -Contain 'C:\Program Files\ClaudeCode\managed-settings.d\*.json'
        }
        elseif ($IsMacOS) { $paths | Should -Be @('/Library/Application Support/ClaudeCode/') }
        else { $paths | Should -Be @('/etc/claude-code/') }
    }

    It 'falls back to the defaults when ManagedPaths is omitted' {
        Set-AllProbesStubbed
        Mock Get-FirstRunDefaultManagedPaths { @() }
        $h = New-ClaudeHomeFixture (Join-Path $TestDrive 'home-default')
        Get-FirstRunReport -ClaudeHome $h | Out-Null
        Should -Invoke Get-FirstRunDefaultManagedPaths -Times 1
    }
}

Describe 'Read-only contract' {
    It 'leaves ClaudeHome identical and the temp probe dir gone' {
        Set-AllProbesStubbed
        $h = New-ClaudeHomeFixture (Join-Path $TestDrive 'home-snapshot')
        $managed = Join-Path $TestDrive 'snap-managed.json'
        Set-Content -LiteralPath $managed -Value '{"disableAllHooks":true}'
        $probesBefore = Get-ProbeLeftovers
        $before = Get-TreeSnapshot $h
        $managedHash = (Get-FileHash -LiteralPath $managed).Hash

        $r = Get-FirstRunReport -ClaudeHome $h -ManagedPaths @($managed)

        $r.CanLink | Should -BeTrue
        Get-TreeSnapshot $h | Should -Be $before
        (Get-FileHash -LiteralPath $managed).Hash | Should -Be $managedHash
        Get-ProbeLeftovers | Should -Be $probesBefore
    }
}
