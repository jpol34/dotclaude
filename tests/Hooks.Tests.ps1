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

Describe 'mcp-browser-reaper hook' {
    BeforeAll {
        $script:Reaper = Join-Path $script:RepoRoot 'core' 'hooks' 'mcp-browser-reaper.ps1'
        $script:T0 = [datetime]'2026-12-18T09:00:00'
        $script:Udd = '--user-data-dir=C:\Users\x\AppData\Local\ms-playwright-mcp\mcp-chrome-abc'
        # Ids far above any real Windows pid, so nothing here can name a live process.
        function New-Proc {
            param([int]$Id, [int]$Parent, [string]$Name, [string]$Cmd = '', [int]$Minute = 0)
            [pscustomobject]@{ ProcessId = $Id; ParentProcessId = $Parent; Name = $Name; CommandLine = $Cmd; CreationDate = $script:T0.AddMinutes($Minute) }
        }
        function Get-Chain {
            param([switch]$NoClaude, [switch]$NoOwner)
            $list = @()
            if (-not $NoClaude) { $list += New-Proc 90000001 1 'claude.exe' 'claude' 0 }
            if (-not $NoOwner) {
                $list += New-Proc 90000002 90000001 'cmd.exe' 'cmd /c npx @playwright/mcp' 1
                $list += New-Proc 90000003 90000002 'node.exe' 'node npx-cli.js @playwright/mcp@latest' 1
                $list += New-Proc 90000004 90000003 'cmd.exe' 'cmd /c playwright-mcp' 1
                $list += New-Proc 90000005 90000004 'node.exe' 'node C:\npm-cache\_npx\x\node_modules\@playwright\mcp\cli.js' 2
            }
            $list += New-Proc 90000010 90000005 'chrome.exe' "chrome.exe $script:Udd --remote-debugging-pipe" 3
            $list += New-Proc 90000011 90000010 'chrome.exe' "chrome.exe --type=renderer $script:Udd" 3
            $list += New-Proc 90000012 90000010 'chrome.exe' "chrome.exe --type=gpu-process $script:Udd" 3
            $list
        }
        function Invoke-Reaper {
            param($Processes, [switch]$DryRun)
            $log = Join-Path $TestDrive ('reaper-' + [guid]::NewGuid().ToString('N') + '.log')
            $out = & $script:Reaper -Processes $Processes -LogPath $log -DryRun:$DryRun
            $lines = @(if (Test-Path $log) { Get-Content $log })
            [pscustomobject]@{ Out = @($out); Log = $lines }
        }
    }
    BeforeEach { Mock Stop-Process {} }

    It 'leaves a live session''s browser alone and logs nothing' {
        $r = Invoke-Reaper (Get-Chain)
        Should -Invoke Stop-Process -Times 0 -Exactly
        $r.Out | Should -BeNullOrEmpty
        $r.Log | Should -BeNullOrEmpty
    }

    It 'logs one case-B line for a live owner whose claude ancestor is gone, and stops nothing' {
        $r = Invoke-Reaper (Get-Chain -NoClaude)
        Should -Invoke Stop-Process -Times 0 -Exactly
        $r.Log.Count | Should -Be 1
        $r.Log[0] | Should -Match 'case-B'
        $r.Log[0] | Should -Match '\b90000005\b'
    }

    It 'never matches a test-suite browser, with or without a live parent' {
        $suite = 'chrome.exe --user-data-dir=C:\Users\x\AppData\Local\Temp\pw-1 C:\Users\x\AppData\Local\ms-playwright\chromium-1200\chrome.exe'
        $procs = @((New-Proc 90000020 90000099 'chrome.exe' $suite 5), (New-Proc 90000021 1 'node.exe' 'node vitest' 0), (New-Proc 90000022 90000021 'chrome.exe' $suite 5))
        $r = Invoke-Reaper $procs
        Should -Invoke Stop-Process -Times 0 -Exactly
        $r.Log | Should -BeNullOrEmpty
    }

    It 'stops an orphan root and its children by id, one log line each' {
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        foreach ($want in 90000010, 90000011, 90000012) {
            Should -Invoke Stop-Process -Times 1 -Exactly -ParameterFilter { $Id -eq $want }
            @($r.Log | Where-Object { $_ -match "\b$want\b" }).Count | Should -Be 1
            @($r.Out | Where-Object { $_ -match "\b$want\b" }).Count | Should -Be 1
        }
        Should -Invoke Stop-Process -Times 3 -Exactly
        $r.Log[0] | Should -Match 'ms-playwright-mcp\\mcp-chrome-abc'
    }

    It 'with -DryRun lists the orphan and stops nothing' {
        $r = Invoke-Reaper (Get-Chain -NoOwner) -DryRun
        Should -Invoke Stop-Process -Times 0 -Exactly
        @($r.Out | Where-Object { $_ -match '\b90000010\b' }).Count | Should -Be 1
    }

    It 'does not take a reused owner pid for the owner, and leaves the reusing process alone' {
        $procs = @(Get-Chain -NoOwner) + @(New-Proc 90000005 1 'node.exe' 'node C:\x\node_modules\@playwright\mcp\cli.js' 30)
        $r = Invoke-Reaper $procs
        Should -Invoke Stop-Process -Times 3 -Exactly
        Should -Invoke Stop-Process -Times 0 -Exactly -ParameterFilter { $Id -eq 90000005 }
    }

    It 'skips a process that exited before the stop' {
        Mock Stop-Process { throw 'gone' } -ParameterFilter { $Id -eq 90000011 }
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        @($r.Log | Where-Object { $_ -match '\b90000011\b' }).Count | Should -Be 0
        @($r.Log | Where-Object { $_ -match '\b90000012\b' }).Count | Should -Be 1
    }

    It 'exits 0 with no output when the process query throws' {
        $log = Join-Path $TestDrive 'throw.log'
        Mock Get-CimInstance { throw 'cim down' }
        $out = & $script:Reaper -LogPath $log
        $out | Should -BeNullOrEmpty
        Test-Path $log | Should -BeFalse
        $child = pwsh -NoProfile -Command "function Get-CimInstance { throw 'x' }; & '$script:Reaper' -LogPath '$log'; exit `$LASTEXITCODE"
        $LASTEXITCODE | Should -Be 0
        $child | Should -BeNullOrEmpty
    }

    It 'stops only by id, never by image name' {
        $text = Get-Content -Raw $script:Reaper
        $text | Should -Not -Match '-Name\b'
        $text | Should -Not -Match 'taskkill\s+/im'
    }

    It 'is registered on SessionStart for startup only, with a timeout' {
        $s = Get-Content -Raw (Join-Path $script:RepoRoot 'core' 'settings.json') | ConvertFrom-Json
        $entry = @($s.hooks.SessionStart | Where-Object { $_.hooks.command -match 'mcp-browser-reaper' })
        $entry.Count | Should -Be 1
        $entry[0].matcher | Should -Be 'startup'
        $entry[0].hooks[0].timeout | Should -BeGreaterThan 0
    }
}
