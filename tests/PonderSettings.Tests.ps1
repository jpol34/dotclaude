BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    . (Join-Path $RepoRoot 'scripts' 'lib' 'Settings.ps1')
    $script:Ponder = 'node "$HOME/.claude/hooks/ponder.cjs"'

    # One line per hook command: event, matcher, timeout, shell and command.
    function Get-HookLines([Collections.IDictionary]$Settings) {
        if (-not $Settings.Contains('hooks')) { return }
        foreach ($event in $Settings.hooks.Keys) {
            foreach ($group in $Settings.hooks[$event]) {
                foreach ($hook in $group.hooks) {
                    '{0} [{1}] timeout={2} shell={3} {4}: {5}' -f $event, $group['matcher'], $hook['timeout'], $hook['shell'], $hook['type'], $hook['command']
                }
            }
        }
    }

    function Get-MissingCoreHook([string]$Repo, [string]$Profile) {
        $core = Get-HookLines (Read-SettingsJsonFile -Path (Join-Path $Repo 'core' 'settings.json'))
        $merged = @(Get-HookLines (Get-DesiredSettings -Repo $Repo -Profile $Profile))
        $core | Where-Object { $_ -cnotin $merged }
    }
}

Describe 'the ponder hook in the settings of a profile' {
    It 'leaves every core hook in place in the home profile, with its matcher and timeout' {
        @(Get-HookLines (Read-SettingsJsonFile -Path (Join-Path $RepoRoot 'core' 'settings.json'))).Count | Should -BeGreaterThan 5
        Get-MissingCoreHook $RepoRoot 'home' | Should -BeNullOrEmpty
    }

    It 'runs ponder on <Event> in the <Profile> profile' -ForEach @(
        foreach ($name in 'home', 'lapis') {
            @{ Profile = $name; Event = 'UserPromptSubmit'; Matcher = '' }
            @{ Profile = $name; Event = 'SessionStart'; Matcher = 'startup' }
            @{ Profile = $name; Event = 'PostToolUse'; Matcher = 'Skill' }
            @{ Profile = $name; Event = 'Stop'; Matcher = '' }
        }
    ) {
        $lines = @(Get-HookLines (Get-DesiredSettings -Repo $RepoRoot -Profile $Profile) | Where-Object { $_ -like "$Event *ponder.cjs*" })
        $lines | Should -Be @("$Event [$Matcher] timeout= shell=bash command: $Ponder")
    }

    It 'the check names each core command a profile drops' {
        $repo = Join-Path $TestDrive 'repo'
        New-Item -ItemType Directory -Force -Path (Join-Path $repo 'core'), (Join-Path $repo 'profiles' 'home') | Out-Null
        Copy-Item (Join-Path $RepoRoot 'core' 'settings.json') (Join-Path $repo 'core')
        $only = @{ hooks = @{ UserPromptSubmit = @(@{ hooks = @(@{ type = 'command'; command = $Ponder; shell = 'bash' }) }) } }
        [IO.File]::WriteAllText((Join-Path $repo 'profiles' 'home' 'settings.json'), ($only | ConvertTo-Json -Depth 10))
        $missing = @(Get-MissingCoreHook $repo 'home')
        $missing.Count | Should -Be 2
        $missing[0] | Should -BeLike '*context-compact-check.cjs*'
        $missing[1] | Should -BeLike '*stop-guard.cjs*'
    }

    It 'leaves ponder out of the work profile' {
        Get-HookLines (Get-DesiredSettings -Repo $RepoRoot -Profile 'work') | Where-Object { $_ -like '*ponder*' } | Should -BeNullOrEmpty
    }
}
