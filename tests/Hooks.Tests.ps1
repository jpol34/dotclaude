BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:Hook = Join-Path $RepoRoot 'core' 'hooks' 'context-compact-check.cjs'

    # Runs the hook with HOME and USERPROFILE pointed at a temp folder holding the given status reading, if any.
    function Invoke-ContextHook {
        param([Nullable[double]]$Percent, [int]$AgeMinutes = 0)
        $homeDir = Join-Path $TestDrive ('home-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path (Join-Path $homeDir '.claude') | Out-Null
        if ($null -ne $Percent) {
            $updated = [DateTimeOffset]::UtcNow.AddMinutes(-$AgeMinutes).ToUnixTimeMilliseconds()
            $json = '{"usedPercentage":' + $Percent + ',"updatedAt":' + $updated + '}'
            [IO.File]::WriteAllText((Join-Path $homeDir '.claude' 'context-status.json'), $json)
        }
        $oldHome = $env:HOME; $oldProfile = $env:USERPROFILE
        try {
            $env:HOME = $homeDir; $env:USERPROFILE = $homeDir
            $out = '' | & node $script:Hook 2>&1
            [pscustomobject]@{ Code = $LASTEXITCODE; Out = ($out -join "`n") }
        } finally {
            $env:HOME = $oldHome; $env:USERPROFILE = $oldProfile
        }
    }
}

Describe 'context-compact-check hook' {
    It 'is silent below the threshold, with no reading, and with a stale reading' {
        foreach ($r in @((Invoke-ContextHook 50), (Invoke-ContextHook $null), (Invoke-ContextHook 90 -AgeMinutes 20))) {
            $r.Code | Should -Be 0
            $r.Out | Should -BeNullOrEmpty
        }
    }

    It 'at <Percent>% adds context that points at the Canvas and asks for no /compact' -ForEach @(@{ Percent = 70 }, @{ Percent = 90 }) {
        $r = Invoke-ContextHook $Percent
        $r.Code | Should -Be 0
        $o = $r.Out | ConvertFrom-Json
        $o.hookSpecificOutput.hookEventName | Should -Be 'UserPromptSubmit'
        $o.hookSpecificOutput.additionalContext | Should -BeLike "*$Percent% used*"
        $o.hookSpecificOutput.additionalContext | Should -BeLike '*Canvas*'
        $o.hookSpecificOutput.additionalContext | Should -BeLike '*autoCompactWindow*'
        $o.hookSpecificOutput.additionalContext | Should -Not -BeLike '*/compact*'
        $o.hookSpecificOutput.additionalContext | Should -Not -Match 'order'
    }
}

Describe 'piped-git-guard hook' {
    BeforeAll {
        $script:GitGuard = Join-Path $RepoRoot 'core' 'hooks' 'piped-git-guard.cjs'
        function Invoke-GitGuard([string]$Command) {
            $payload = @{ tool_name = 'Bash'; tool_input = @{ command = $Command } } | ConvertTo-Json -Compress
            $err = $payload | & node $script:GitGuard 2>&1
            [pscustomobject]@{ Code = $LASTEXITCODE; Err = ($err -join "`n") }
        }
    }

    It 'refuses <Command>' -ForEach @(
        @{ Command = 'git merge feature | tail -5' }
        @{ Command = 'git rebase main 2>&1 | head' }
        @{ Command = 'cd repo && git push origin main | cat' }
        @{ Command = 'git -C ../x pull --ff-only | Select-Object -Last 3' }
        @{ Command = 'git worktree remove ../wt 2>&1 | Out-Null' }
    ) {
        $r = Invoke-GitGuard $Command
        $r.Code | Should -Be 2
        $r.Err | Should -BeLike '*piped-git-guard*'
        @($r.Err -split "`n").Count | Should -Be 1
    }

    It 'allows <Command>' -ForEach @(
        @{ Command = 'git merge feature; echo $?' }
        @{ Command = 'git merge feature 2>&1' }
        @{ Command = 'git log --oneline | head' }
        @{ Command = 'git push origin main || echo failed' }
        @{ Command = 'git status --short && git diff | cat' }
        @{ Command = 'echo merge | grep push' }
    ) {
        $r = Invoke-GitGuard $Command
        $r.Code | Should -Be 0
        $r.Err | Should -BeNullOrEmpty
    }
}

Describe 'stop-guard hook' {
    BeforeAll {
        $script:StopGuard = Join-Path $RepoRoot 'core' 'hooks' 'stop-guard.cjs'
        function Invoke-StopGuard([string]$Raw) {
            $out = $Raw | & node $script:StopGuard 2>&1
            [pscustomobject]@{ Code = $LASTEXITCODE; Out = ($out -join "`n") }
        }
        function Test-Halt([string]$Prompt) {
            $r = Invoke-StopGuard (@{ prompt = $Prompt } | ConvertTo-Json -Compress)
            $r.Code | Should -Be 0
            -not [string]::IsNullOrEmpty($r.Out)
        }
        $script:Replay = Join-Path $HOME '.claude' 'rules' 'house' 'replay' 'halts.json'
    }

    It 'halts on "<P>"' -ForEach @(
        'Stop', 'Stop working', 'Stop working on this', 'But no stop', 'Stop. Ask me that again', 'halt', 'pause',
        'What are you doing? Stop', 'Why are you still going, stop', 'Stop using the browser and wait for me',
        "Stop checking, I'm done for tonight", 'Pause for now'
    ).ForEach({ @{ P = $_ } }) {
        Test-Halt $P | Should -BeTrue
    }

    It 'leaves "<P>" alone' -ForEach @(
        "Don't stop", 'Keep going, no need to stop', 'Work through the night until I say stop',
        "You can keep going, I'll say when to stop", 'stop asking me about tests', 'the stop hook is broken',
        'Why does stop say that?',
        'stop. Now please rework the parser so the tests cover every branch and the docs match'
    ).ForEach({ @{ P = $_ } }) {
        Test-Halt $P | Should -BeFalse
    }

    It 'the halt context is a halt instruction' {
        $o = (Invoke-StopGuard (@{ prompt = 'Stop' } | ConvertTo-Json -Compress)).Out | ConvertFrom-Json
        $o.hookSpecificOutput.hookEventName | Should -Be 'UserPromptSubmit'
        $o.hookSpecificOutput.additionalContext | Should -BeLike '*halt*'
    }

    It 'exits 0 silently on bad input' -ForEach @(@{ Raw = 'not json' }, @{ Raw = '' }, @{ Raw = '{"prompt":null}' }) {
        $r = Invoke-StopGuard $Raw
        $r.Code | Should -Be 0
        $r.Out | Should -BeNullOrEmpty
    }

    It 'agrees with every line of the private halts.json replay' {
        if (-not (Test-Path $script:Replay)) { Set-ItResult -Skipped -Because 'the private replay file halts.json is absent'; return }
        $rows = Get-Content -Raw $script:Replay | ConvertFrom-Json
        $wrong = 0
        foreach ($row in $rows) { if ((Test-Halt ([string]$row.text)) -ne [bool]$row.halt) { $wrong++ } }
        $rows.Count | Should -BeGreaterThan 0
        $wrong | Should -Be 0 -Because 'mismatched lines are counted, not printed, since the file holds private messages'
    }
}
