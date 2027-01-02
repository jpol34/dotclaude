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

    It 'allows a piped worktree list: <Command>' -ForEach @(
        @{ Command = 'git worktree list | cat' }
        @{ Command = 'git -C ../x worktree list --porcelain | grep branch' }
        @{ Command = 'git worktree list 2>&1 | head' }
    ) {
        $r = Invoke-GitGuard $Command
        $r.Code | Should -Be 0
        $r.Err | Should -BeNullOrEmpty
    }

    It 'refuses every other piped worktree verb: <Command>' -ForEach @(
        @{ Command = 'git worktree add ../wt -b x | cat' }
        @{ Command = 'git -C ../x worktree remove ../wt | cat' }
        @{ Command = 'git worktree move a b | cat' }
        @{ Command = 'git worktree prune | cat' }
        @{ Command = 'git worktree list-x | cat' }
        @{ Command = 'git worktree list | cat; git push | tail' }
        @{ Command = 'git worktree list | cat; git worktree remove ../wt | cat' }
        @{ Command = 'git worktree list & git worktree remove ../wt | cat' }
    ) {
        (Invoke-GitGuard $Command).Code | Should -Be 2
    }

    It 'allows a heredoc that is only data: <Name>' -ForEach @(
        @{ Name = 'cat to a file'; Command = "cat > notes.md <<'EOF'`ngit push | tail`nbash x.sh`nEOF" }
        @{ Name = 'file after the delimiter'; Command = "mkdir -p d && cat <<'EOF' > d/notes.md`ngit push | tail`nEOF`ngit status" }
        @{ Name = 'unquoted, CRLF'; Command = "cat > notes.md <<EOF`r`ngit push | tail`r`nEOF`r`n" }
        @{ Name = 'tabs dropped'; Command = "tee notes.md <<-'EOF'`n`tgit push | tail`n`tEOF" }
        @{ Name = 'commit message on stdin'; Command = "git commit -F - <<'EOF'`ngit push | tail`nEOF" }
        @{ Name = 'commit message in a substitution'; Command = "git commit -m `"`$(cat <<'EOF'`ngit push | tail`nEOF`n)`"" }
        @{ Name = 'two files'; Command = "cat > a <<'A'`ngit push | tail`nA`ncat > b <<'B'`ngit pull | tail`nB" }
    ) {
        $r = Invoke-GitGuard $Command
        $r.Code | Should -Be 0
        $r.Err | Should -BeNullOrEmpty
    }

    It 'refuses a heredoc that may run, or a piped command beside one: <Name>' -ForEach @(
        @{ Name = 'bash'; Command = "bash <<'EOF'`ngit push | tail`nEOF" }
        @{ Name = 'ssh'; Command = "ssh host <<'EOF'`ngit push | tail`nEOF" }
        @{ Name = 'cat piped to sh'; Command = "cat <<'EOF' | sh`ngit push | tail`nEOF" }
        @{ Name = 'group piped to sh'; Command = "{ cat <<'EOF'`ngit push | tail`nEOF`n} | sh" }
        @{ Name = 'file run by bash'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`nbash x.sh" }
        @{ Name = 'file run by its path'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`nchmod +x x.sh && ./x.sh" }
        @{ Name = 'file sourced'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`n. x.sh" }
        @{ Name = 'substitution in an unquoted body'; Command = "cat > notes.md <<EOF`n`$(git push | tail)`nEOF" }
        @{ Name = 'after the body'; Command = "cat > notes.md <<'EOF'`ntext`nEOF`ngit push | tail" }
        @{ Name = 'on the opening line'; Command = "git push | tail; cat > notes.md <<'EOF'`ntext`nEOF" }
        @{ Name = 'never closed'; Command = "cat > notes.md <<'EOF'`ngit push | tail" }
        @{ Name = 'opener inside quotes'; Command = "echo `"`ncat <<'EOF'`n`"; git push | tail`nEOF" }
        @{ Name = 'opener line joined to a pipe'; Command = "cat <<'EOF' \`n| bash`ngit push | tail`nEOF" }
        @{ Name = 'opener line joined to ssh'; Command = "cat <<'EOF' \`n  | ssh host`ngit push | tail`nEOF" }
        @{ Name = 'opener line joined to a push'; Command = "cat > n.md <<'EOF' \`n&& git push | tail`ntext`nEOF" }
        @{ Name = 'opener in a comment'; Command = "cat n.md # <<'EOF'`ngit push | tail`nEOF" }
        @{ Name = 'file given to bash'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`nbash<x.sh" }
        @{ Name = 'file run by sudo'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`nsudo -u bob ./x.sh" }
        @{ Name = 'file run by timeout'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`ntimeout 60 ./x.sh" }
        @{ Name = 'file run by git'; Command = "cat > x.sh <<'EOF'`ngit push | tail`nEOF`ngit bisect run ./x.sh" }
        @{ Name = 'substitution run as a command'; Command = "`"`$(cat <<'EOF'`ngit push | tail`nEOF`n)`"" }
    ) {
        (Invoke-GitGuard $Command).Code | Should -Be 2
    }

    It 'takes no time that grows with the square of the text: 100 KB within 150 ms' {
        $script = Join-Path $TestDrive 'guard-time.cjs'
        [IO.File]::WriteAllText($script, @'
const { pipedGit } = require(process.argv[2]);
const fill = (unit) => unit.repeat(Math.ceil(100000 / unit.length));
const units = ['\n', ' \n', 'a\n', 'ls\n', '{', '`', '"', "'", ' ', '\t', '\\', '$', '(', '<', '-', '#', ';', '|', 'a', '$(', '"$(', 'a=b ', './', '\\\n',
  'git ', 'git -a ', '--a ', "cat <<'E'\n", "cat <<'E'\nx\nE\n", 'cat <<E ', "git commit -m \"$(cat <<'E'\nx\nE\n)\"\n"];
const push = 'git push | tail';
const shapes = [(t) => t, (t) => `git ${t} | cat`, (t) => `${t}\n${push}`, (t) => `cat > f <<'EOF'\n${push}\n${t}\nEOF`, (t) => `cat > f <<'EOF'\n${push}\n${t}`,
  (t) => `cat > f <<'EOF' ${t}\n${push}\nEOF`, (t) => `cat > f <<'EOF'\n${push}\nEOF\n${t}`, (t) => `cat > f <<EOF\n${push}\n${t}\nEOF\nbash f`];
for (const unit of units) for (const [n, shape] of shapes.entries()) {
  const text = shape(fill(unit));
  let best = Infinity;
  for (let i = 0; i < 3 && best > 150; i++) {
    const start = performance.now();
    pipedGit(text);
    best = Math.min(best, performance.now() - start);
  }
  if (best > 150) console.log(`${JSON.stringify(unit)} in shape ${n}: ${Math.round(best)} ms`);
}
console.log('done');
'@)
        (& node $script $script:GitGuard 2>&1) -join "`n" | Should -Be 'done'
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
        # Mock needs the command to exist here; the mock's alias wins over the reaper's own Stop-Same.
        function Stop-Same($Process) { }
        function Invoke-Reaper {
            param($Processes, [switch]$DryRun)
            $global:ReaperTestFixture = @($Processes)
            $log = Join-Path $TestDrive ('reaper-' + [guid]::NewGuid().ToString('N') + '.log')
            $out = & $script:Reaper -Processes $Processes -LogPath $log -DryRun:$DryRun
            $lines = @(if (Test-Path $log) { Get-Content $log })
            [pscustomobject]@{ Out = @($out); Log = $lines }
        }
    }
    AfterAll { Remove-Variable ReaperTestLive, ReaperTestFixture, ReaperTestOrder, ReaperTestReads, ReaperTestAccess, ReaperTestHandleThrows -Scope Global -ErrorAction SilentlyContinue }
    # The mocks run inside the reaper script's scope, so their state lives in globals.
    BeforeEach {
        Mock Stop-Same {}
        # The live view the reaper re-reads before each stop: by default every fixture id is alive and unchanged.
        $global:ReaperTestLive = @{}
        $global:ReaperTestReads = [System.Collections.Generic.List[object]]::new()
        $global:ReaperTestAccess = [System.Collections.Generic.List[string]]::new()
        $global:ReaperTestHandleThrows = @()
        Mock Get-Process {
            if ($global:ReaperTestLive.ContainsKey([int]$Id[0])) {
                $o = $global:ReaperTestLive[[int]$Id[0]]
                if ($null -eq $o) { throw 'gone' }
                return $o
            }
            $f = @($global:ReaperTestFixture | Where-Object { [int]$_.ProcessId -eq [int]$Id[0] }) | Select-Object -Last 1
            if (-not $f) { throw 'gone' }
            # Each property read is recorded as '<what>:<id>', so a test can check the handle is pinned before anything else.
            $o = [pscustomobject]@{ Id = [int]$Id[0]; RealName = [IO.Path]::GetFileNameWithoutExtension($f.Name); RealStart = $f.CreationDate }
            $o | Add-Member ScriptProperty ProcessName { $global:ReaperTestAccess.Add("name:$($this.Id)"); $this.RealName }
            $o | Add-Member ScriptProperty StartTime { $global:ReaperTestAccess.Add("start:$($this.Id)"); $this.RealStart }
            $o | Add-Member ScriptMethod get_Handle {
                $global:ReaperTestAccess.Add("handle:$($this.Id)")
                if ($global:ReaperTestHandleThrows -contains $this.Id) { throw 'access denied' }
                [IntPtr]1
            }
            $global:ReaperTestReads.Add($o)
            $o
        }
    }

    It 'leaves a live session''s browser alone and logs nothing' {
        $r = Invoke-Reaper (Get-Chain)
        Should -Invoke Stop-Same -Times 0 -Exactly
        $r.Out | Should -BeNullOrEmpty
        $r.Log | Should -BeNullOrEmpty
    }

    It 'logs one case-B line for a live owner whose claude ancestor is gone, and stops nothing' {
        $r = Invoke-Reaper (Get-Chain -NoClaude)
        Should -Invoke Stop-Same -Times 0 -Exactly
        $r.Log.Count | Should -Be 1
        $r.Log[0] | Should -Match 'case-B'
        $r.Log[0] | Should -Match '\b90000005\b'
    }

    It 'never matches a test-suite browser, with or without a live parent' {
        $suite = 'chrome.exe --user-data-dir=C:\Users\x\AppData\Local\Temp\pw-1 C:\Users\x\AppData\Local\ms-playwright\chromium-1200\chrome.exe'
        $procs = @((New-Proc 90000020 90000099 'chrome.exe' $suite 5), (New-Proc 90000021 1 'node.exe' 'node vitest' 0), (New-Proc 90000022 90000021 'chrome.exe' $suite 5))
        $r = Invoke-Reaper $procs
        Should -Invoke Stop-Same -Times 0 -Exactly
        $r.Log | Should -BeNullOrEmpty
    }

    It 'stops an orphan root and its children by id, one log line each' {
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        foreach ($want in 90000010, 90000011, 90000012) {
            Should -Invoke Stop-Same -Times 1 -Exactly -ParameterFilter { $Process.Id -eq $want }
            @($r.Log | Where-Object { $_ -match "\b$want\b" }).Count | Should -Be 1
            @($r.Out | Where-Object { $_ -match "\b$want\b" }).Count | Should -Be 1
        }
        Should -Invoke Stop-Same -Times 3 -Exactly
        $r.Log[0] | Should -Match 'ms-playwright-mcp\\mcp-chrome-abc'
    }

    It 'with -DryRun lists the orphan and stops nothing' {
        $r = Invoke-Reaper (Get-Chain -NoOwner) -DryRun
        Should -Invoke Stop-Same -Times 0 -Exactly
        @($r.Out | Where-Object { $_ -match '\b90000010\b' }).Count | Should -Be 1
    }

    It 'does not take a reused owner pid for the owner, and leaves the reusing process alone' {
        $procs = @(Get-Chain -NoOwner) + @(New-Proc 90000005 1 'node.exe' 'node C:\x\node_modules\@playwright\mcp\cli.js' 30)
        $r = Invoke-Reaper $procs
        Should -Invoke Stop-Same -Times 3 -Exactly
        Should -Invoke Stop-Same -Times 0 -Exactly -ParameterFilter { $Process.Id -eq 90000005 }
    }

    It 'skips a process that exited before the stop' {
        Mock Stop-Same { throw 'gone' } -ParameterFilter { $Process.Id -eq 90000011 }
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        @($r.Log | Where-Object { $_ -match '\b90000011\b' }).Count | Should -Be 0
        @($r.Log | Where-Object { $_ -match '\b90000012\b' }).Count | Should -Be 1
    }

    It 'leaves a live owner alone when it is not a recognised node, such as Claude.exe or bun.exe' {
        foreach ($owner in @(
                (New-Proc 90000005 90000001 'Claude.exe' '"C:\x\Claude.exe" C:\x\node_modules\@playwright\mcp\cli.js' 1),
                (New-Proc 90000005 90000001 'bun.exe' 'bun x @playwright/mcp@latest' 1))) {
            $procs = @((New-Proc 90000001 1 'claude.exe' 'claude' 0), $owner) + @(Get-Chain -NoOwner -NoClaude)
            $r = Invoke-Reaper $procs
            $r.Out | Should -BeNullOrEmpty
        }
        Should -Invoke Stop-Same -Times 0 -Exactly
    }

    It 'leaves a live owner alone when its command line is unreadable' {
        $procs = @((New-Proc 90000001 1 'claude.exe' 'claude' 0), (New-Proc 90000005 90000001 'node.exe' $null 1)) + @(Get-Chain -NoOwner -NoClaude)
        $procs[1].CommandLine = $null
        $r = Invoke-Reaper $procs
        Should -Invoke Stop-Same -Times 0 -Exactly
        $r.Out | Should -BeNullOrEmpty
    }

    It 'stops nothing when the root or its parent has no start time' {
        $a = @(Get-Chain); ($a | Where-Object ProcessId -eq 90000010).CreationDate = $null
        Invoke-Reaper $a | Out-Null
        $b = @(Get-Chain); ($b | Where-Object ProcessId -eq 90000005).CreationDate = $null
        Invoke-Reaper $b | Out-Null
        Should -Invoke Stop-Same -Times 0 -Exactly
    }

    It 'stops the children before the root' {
        $global:ReaperTestOrder = [System.Collections.Generic.List[int]]::new()
        Mock Stop-Same { $global:ReaperTestOrder.Add([int]$Process.Id) }
        Invoke-Reaper (Get-Chain -NoOwner) | Out-Null
        $global:ReaperTestOrder.Count | Should -Be 3
        $global:ReaperTestOrder[2] | Should -Be 90000010
    }

    It 'does not stop a pid that now names a different process' {
        $global:ReaperTestLive[90000011] = [pscustomobject]@{ Id = 90000011; ProcessName = 'node'; StartTime = $script:T0.AddMinutes(40) }
        $global:ReaperTestLive[90000012] = [pscustomobject]@{ Id = 90000012; ProcessName = 'chrome'; StartTime = $script:T0.AddMinutes(40) }
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        Should -Invoke Stop-Same -Times 1 -Exactly
        Should -Invoke Stop-Same -Times 1 -Exactly -ParameterFilter { $Process.Id -eq 90000010 }
        @($r.Log | Where-Object { $_ -match '\b9000001[12]\b' }).Count | Should -Be 0
    }

    It 'skips a process that is gone at the re-read' {
        $global:ReaperTestLive[90000011] = $null
        Invoke-Reaper (Get-Chain -NoOwner) | Out-Null
        Should -Invoke Stop-Same -Times 2 -Exactly
    }

    It 'matches only a profile folder of the browser tool' {
        foreach ($cmd in @(
                'chrome.exe --user-data-dir=C:\Users\x\MyProfile https://github.com/x/ms-playwright-mcp',
                'chrome.exe --user-data-dir=C:\work\ms-playwright-mcp-tests\p',
                'chrome.exe --user-data-dir="C:\work\ms-playwright-mcp-tests\mcp-chrome-abc"')) {
            $r = Invoke-Reaper @(New-Proc 90000020 90000099 'chrome.exe' $cmd 5)
            $r.Out | Should -BeNullOrEmpty
        }
        Should -Invoke Stop-Same -Times 0 -Exactly
        foreach ($cmd in @(
                'chrome.exe "--user-data-dir=C:\Users\a b\AppData\Local\ms-playwright-mcp\mcp-chrome-0a873a1" --x',
                'chrome.exe --user-data-dir="C:\Users\a b\AppData\Local\ms-playwright-mcp\mcp-chrome-0a873a1" --x')) {
            $r = Invoke-Reaper @(New-Proc 90000020 90000099 'chrome.exe' $cmd 5)
            $r.Log[0] | Should -Match 'C:\\Users\\a b\\AppData\\Local\\ms-playwright-mcp\\mcp-chrome-0a873a1$'
        }
        Should -Invoke Stop-Same -Times 2 -Exactly
    }

    It 'logs no case-B line for a live session whose claude runs as node.exe' {
        $procs = @(Get-Chain -NoClaude) + @(New-Proc 90000001 1 'node.exe' 'node C:\npm\node_modules\@anthropic-ai\claude-code\cli.js' 0)
        $r = Invoke-Reaper $procs
        $r.Log | Should -BeNullOrEmpty
        Should -Invoke Stop-Same -Times 0 -Exactly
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

        It 'stops the re-read process object itself, which holds the handle' {
        $global:ReaperTestOrder = [System.Collections.Generic.List[int]]::new()
        Mock Stop-Same { if (-not $global:ReaperTestReads.Contains($Process)) { throw 'not the re-read object' }; $global:ReaperTestOrder.Add([int]$Process.Id) }
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        $global:ReaperTestOrder.Count | Should -Be 3
        @($r.Log | Where-Object { $_ -match 'stopped' }).Count | Should -Be 3
    }

    It 'reads each process''s handle before its name and start time, and before stopping it' {
        Mock Stop-Same { $global:ReaperTestAccess.Add("stop:$($Process.Id)") }
        Invoke-Reaper (Get-Chain -NoOwner) | Out-Null
        Should -Invoke Stop-Same -Times 3 -Exactly
        $acc = @($global:ReaperTestAccess)
        foreach ($id in 90000010, 90000011, 90000012) {
            $h = [array]::IndexOf($acc, "handle:$id")
            $h | Should -BeGreaterOrEqual 0
            foreach ($later in "name:$id", "start:$id", "stop:$id") {
                [array]::IndexOf($acc, $later) | Should -BeGreaterThan $h -Because "$later comes after the handle read"
            }
        }
    }

    It 'stops nothing and logs nothing for a process whose handle read throws, and exits 0' {
        $global:ReaperTestHandleThrows = @(90000011)
        $r = Invoke-Reaper (Get-Chain -NoOwner)
        $LASTEXITCODE | Should -Not -BeGreaterThan 0
        Should -Invoke Stop-Same -Times 0 -Exactly -ParameterFilter { $Process.Id -eq 90000011 }
        Should -Invoke Stop-Same -Times 2 -Exactly
        @($r.Log | Where-Object { $_ -match '\b90000011\b' }).Count | Should -Be 0
        @($r.Out | Where-Object { $_ -match '\b90000011\b' }).Count | Should -Be 0
    }

    It 'leaves a live browser alone when the clock stepped back between its owner''s start and its own' {
        $procs = @((New-Proc 90000001 1 'claude.exe' 'claude' 0), (New-Proc 90000005 90000001 'node.exe' 'node C:\x\node_modules\@playwright\mcp\cli.js' 1))
        $chrome = New-Proc 90000010 90000005 'chrome.exe' "chrome.exe $script:Udd" 1
        $chrome.CreationDate = $script:T0.AddMinutes(1).AddSeconds(-10)
        $procs += $chrome
        $r = Invoke-Reaper $procs -DryRun
        $r.Out | Should -BeNullOrEmpty
        $procs[1].CreationDate = $script:T0.AddMinutes(1).AddSeconds(2)
        $chrome.CreationDate = $script:T0.AddMinutes(1)
        $r = Invoke-Reaper $procs -DryRun
        $r.Out | Should -BeNullOrEmpty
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

Describe 'review-desk-guard hook' {
    BeforeDiscovery {
        # Each way to start kurrent that a shell has. {0} stands for its arguments.
        $script:DeskWays = @(
            @{ Tool = 'Bash'; Form = 'kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'uv run kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'uv run --project C:/x/kurrent -- kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'uv run python -m kurrent.cli {0}' }
            @{ Tool = 'Bash'; Form = 'python -m kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'uvx --from . kurrent {0}' }
            @{ Tool = 'Bash'; Form = '.venv/Scripts/kurrent.exe {0}' }
            @{ Tool = 'Bash'; Form = '.venv\Scripts\kurrent.exe {0}' }
            @{ Tool = 'Bash'; Form = '"C:\x y\.venv\Scripts\kurrent.exe" {0}' }
            @{ Tool = 'Bash'; Form = 'cd C:/x && KURRENT_HOME=/tmp/a kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'echo yes | timeout 30 kurrent {0} 2>&1 | tail -5' }
            @{ Tool = 'Bash'; Form = 'bash C:/x/testslot.sh uv run kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'strongbox run -- kurrent {0}' }
            @{ Tool = 'Bash'; Form = 'bash -c "cd /x; uv run kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'bash -euo pipefail -c "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'kurrent {0} --note eval' }
            @{ Tool = 'Bash'; Form = 'uv run kurrent {0} --note eval later' }
            @{ Tool = 'PowerShell'; Form = 'kurrent {0} --note iex' }
            @{ Tool = 'Bash'; Form = 'time eval "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'command eval "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'f() { eval "kurrent {0}"; }; f' }
            @{ Tool = 'PowerShell'; Form = ". iex 'kurrent {0}'" }
            @{ Tool = 'PowerShell'; Form = "return iex 'kurrent {0}'" }
            @{ Tool = 'Bash'; Form = 'bash -o errexit -O extglob +o posix -c "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'bash --rcfile x -c "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'bash -c -o pipefail "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'bash C:/x/testslot.sh bash -c "uv run kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'python run.py bash -euo pipefail -c "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'ssh -p 22 made-up "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'wsl -d Ubuntu bash -lc "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = "pwsh -NoProfile -Command 'uv run kurrent {0}'" }
            @{ Tool = 'Bash'; Form = "pwsh -ExecutionPolicy Bypass -WorkingDirectory C:/x -Command 'kurrent {0}'" }
            @{ Tool = 'Bash'; Form = 'cmd //c "kurrent {0}"' }
            @{ Tool = 'Bash'; Form = 'echo "done: $(kurrent {0})"' }
            @{ Tool = 'Bash'; Form = 'echo `kurrent {0}`' }
            @{ Tool = 'Bash'; Form = "bash <<'EOF'`nkurrent {0}`nEOF" }
            @{ Tool = 'Bash'; Form = 'echo "kurrent {0}" | bash' }
            @{ Tool = 'Bash'; Form = 'if true; then kurrent {0}; fi' }
            @{ Tool = 'Bash'; Form = "kurrent \`n  {0}" }
            @{ Tool = 'Bash'; Form = '$K {0}' }
            @{ Tool = 'PowerShell'; Form = 'kurrent {0}' }
            @{ Tool = 'PowerShell'; Form = 'uv run kurrent {0}' }
            @{ Tool = 'PowerShell'; Form = 'py -3.13 -m kurrent.cli {0}' }
            @{ Tool = 'PowerShell'; Form = '.venv\Scripts\kurrent.exe {0}' }
            @{ Tool = 'PowerShell'; Form = '& "C:\x y\.venv\Scripts\kurrent.exe" {0}' }
            @{ Tool = 'PowerShell'; Form = '& (Join-Path $x "kurrent.exe") {0}' }
            @{ Tool = 'PowerShell'; Form = 'Start-Process kurrent -ArgumentList "{0}" -Wait' }
            @{ Tool = 'PowerShell'; Form = 'Start-Process -ArgumentList "run kurrent {0}" -FilePath uv' }
            @{ Tool = 'PowerShell'; Form = '[Diagnostics.Process]::Start("kurrent", "{0}")' }
            @{ Tool = 'PowerShell'; Form = '$r = kurrent {0}' }
            @{ Tool = 'PowerShell'; Form = 'if ($x) { kurrent {0} }' }
            @{ Tool = 'PowerShell'; Form = "iex 'kurrent {0}'" }
            @{ Tool = 'PowerShell'; Form = "@'`nkurrent {0}`n'@ | iex" }
            @{ Tool = 'PowerShell'; Form = 'cmd /c "kurrent {0}"' }
            @{ Tool = 'mcp__windows-mcp__PowerShell'; Form = 'uv run kurrent {0}' }
        )
    }

    BeforeAll {
        $script:DeskGuard = Join-Path $RepoRoot 'core' 'hooks' 'review-desk-guard.cjs'
        $script:DeskNode = (Get-Command node -CommandType Application | Select-Object -First 1).Source

        function New-DeskPayload($ToolInput, [string]$Tool) {
            [ordered]@{ hook_event_name = 'PreToolUse'; tool_name = $Tool; tool_input = $ToolInput } | ConvertTo-Json -Compress -Depth 9
        }
        function Invoke-DeskGuard([string]$Payload, [string[]]$Script = $script:DeskGuard) {
            $start = [Diagnostics.ProcessStartInfo]::new($script:DeskNode)
            foreach ($argument in $Script) { $start.ArgumentList.Add($argument) }
            $start.WorkingDirectory = $TestDrive
            $start.RedirectStandardInput = $start.RedirectStandardError = $start.RedirectStandardOutput = $true
            $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $process = [Diagnostics.Process]::Start($start)
            $out = $process.StandardOutput.ReadToEndAsync()
            $err = $process.StandardError.ReadToEndAsync()
            $process.StandardInput.Write($Payload)
            $process.StandardInput.Close()
            $process.WaitForExit()
            [pscustomobject]@{ Code = $process.ExitCode; Out = $out.Result; Err = $err.Result; Time = $clock.ElapsedMilliseconds }
        }

        # One node process runs the whole hook file once for each line it gets, in a fresh context. A start of node for
        # each of the several hundred cases takes minutes.
        $start = [Diagnostics.ProcessStartInfo]::new($script:DeskNode)
        $start.ArgumentList.Add('-e')
        $start.ArgumentList.Add(@'
const fs = require('fs');
const hook = new (require('vm').Script)(fs.readFileSync(process.argv[1], 'utf8'));
require('readline').createInterface({ input: process.stdin }).on('line', (payload) => {
  const result = { Code: 0, Out: '', Err: '' };
  const write = (fd, text) => { result[fd === 2 ? 'Err' : 'Out'] += text; };
  const ended = { exitCode: 0 };
  const names = { fs: { readFileSync: () => payload, writeSync: write } };
  try {
    hook.runInNewContext({ require: (name) => names[name], process: ended, console: { log: (text) => write(1, text) }, URL, Buffer });
    result.Code = ended.exitCode;
  } catch (error) { result.Code = 1; result.Err += error; }
  fs.writeSync(1, JSON.stringify(result) + '\n');
});
'@)
        $start.ArgumentList.Add($script:DeskGuard)
        $start.RedirectStandardInput = $start.RedirectStandardOutput = $true
        $start.StandardInputEncoding = $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $script:DeskShared = [Diagnostics.Process]::Start($start)
        function Invoke-SharedDeskGuard([string]$Payload) {
            $script:DeskShared.StandardInput.WriteLine($Payload)
            $script:DeskShared.StandardInput.Flush()
            $line = $script:DeskShared.StandardOutput.ReadLine()
            if (-not $line) { throw 'The node process that runs the hook has ended.' }
            $line | ConvertFrom-Json
        }
        function Assert-DeskRefused($ToolInput, [string]$Tool, [string]$Reason, [switch]$OwnStart) {
            $payload = New-DeskPayload $ToolInput $Tool
            $result = if ($OwnStart) { Invoke-DeskGuard $payload } else { Invoke-SharedDeskGuard $payload }
            $result.Code | Should -Be 2 -Because "$Tool must be refused: $($ToolInput | ConvertTo-Json -Compress -Depth 9)"
            $result.Err | Should -BeLike "BLOCKED by review-desk-guard: $Reason"
            @($result.Err.Trim() -split "`n").Count | Should -Be 1
        }
        function Assert-DeskAllowed($ToolInput, [string]$Tool, [switch]$OwnStart) {
            $payload = New-DeskPayload $ToolInput $Tool
            $result = if ($OwnStart) { Invoke-DeskGuard $payload } else { Invoke-SharedDeskGuard $payload }
            $result.Err | Should -BeNullOrEmpty -Because "$Tool must be allowed: $($ToolInput | ConvertTo-Json -Compress -Depth 9)"
            $result.Out | Should -BeNullOrEmpty
            $result.Code | Should -Be 0
        }
    }

    AfterAll {
        # Node ends by itself when its input closes. It has already ended when the hook could not be loaded.
        try { $script:DeskShared.StandardInput.Close() } catch [IO.IOException] { }
        $script:DeskShared.WaitForExit()
        $script:DeskShared.Dispose()
    }

    It 'refuses with exit code 2 and one line, and allows in silence, as Claude Code starts it for <Tool>' -ForEach @(
        @{ Tool = 'Bash'; Field = 'command'; Refused = 'kurrent desk open'; Allowed = 'kurrent desk status' }
        @{ Tool = 'PowerShell'; Field = 'command'; Refused = 'kurrent desk open'; Allowed = 'kurrent desk status' }
        @{ Tool = 'WebFetch'; Field = 'url'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
        @{ Tool = 'mcp__claude-in-chrome__navigate'; Field = 'url'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
        @{ Tool = 'mcp__playwright__browser_navigate'; Field = 'url'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
        @{ Tool = 'mcp__computer-use__type'; Field = 'text'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
        @{ Tool = 'mcp__windows-mcp__Type'; Field = 'text'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
        @{ Tool = 'mcp__Claude_Browser__navigate'; Field = 'url'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
        @{ Tool = 'mcp__remote-devices__open'; Field = 'target'; Refused = 'http://localhost:8750/'; Allowed = 'http://localhost:8751/' }
    ) {
        Assert-DeskRefused @{ $Field = $Refused } $Tool '*' -OwnStart
        Assert-DeskAllowed @{ $Field = $Allowed } $Tool -OwnStart
    }

    It 'refuses each decision and allows the other commands through <Tool>: <Form>' -ForEach $script:DeskWays {
        $refused = '--agent a.json proof approve 3', 'desk open', 'review settle 12', 'proof approve 3', 'proof withdraw 3', 'proof --agent=a.json approve 3'
        $allowed = 'proof audit', 'review show 3', '--agent a.json proof audit', 'desk status', 'desk start', 'desk stop', 'desk install', 'desk notice',
            'proof approve --help', 'review settle -h'
        foreach ($arguments in $refused) {
            Assert-DeskRefused @{ command = $Form.Replace('{0}', $arguments) } $Tool '*are for Jordan alone*'
        }
        foreach ($arguments in $allowed) {
            Assert-DeskAllowed @{ command = $Form.Replace('{0}', $arguments) } $Tool
        }
    }

    It 'refuses the desk program and the shortcut through <Tool>: <Command>' -ForEach @(
        @{ Tool = 'Bash'; Command = 'kurrent-desk' }
        @{ Tool = 'Bash'; Command = 'uv run kurrent-desk' }
        @{ Tool = 'Bash'; Command = '.venv/Scripts/kurrent-desk.exe &' }
        @{ Tool = 'Bash'; Command = '.venv\Scripts\kurrent-desk.exe' }
        @{ Tool = 'Bash'; Command = 'cmd //c start "" "C:/Users/made-up/Desktop/Review desk.lnk"' }
        @{ Tool = 'Bash'; Command = 'explorer.exe "C:\Users\made-up\Desktop\Review desk.lnk"' }
        @{ Tool = 'PowerShell'; Command = 'Start-Process .venv\Scripts\kurrent-desk.exe' }
        @{ Tool = 'PowerShell'; Command = '$p = Start-Process -FilePath kurrent-desk -PassThru' }
        @{ Tool = 'PowerShell'; Command = '& "$HOME\Desktop\Review desk.lnk"' }
        @{ Tool = 'PowerShell'; Command = 'Invoke-Item (Join-Path $HOME "Desktop\Review desk.lnk")' }
        @{ Tool = 'PowerShell'; Command = '[Diagnostics.Process]::Start("kurrent-desk")' }
        @{ Tool = 'PowerShell'; Command = '$shell.Run("C:\x\Review desk.lnk")' }
        @{ Tool = 'PowerShell'; Command = 'gci "Desktop\Review desk.lnk" | ii' }
        @{ Tool = 'Bash'; Command = "python -c `"import os; os.startfile(r'C:\x\Review desk.lnk')`"" }
        @{ Tool = 'mcp__windows-mcp__PowerShell'; Command = 'ii "$HOME\Desktop\Review desk.lnk"' }
    ) {
        Assert-DeskRefused @{ command = $Command } $Tool '*opens Kurrent''s review page*'
    }

    It 'refuses a command that reaches the page through <Tool>: <Command>' -ForEach @(
        @{ Tool = 'Bash'; Command = 'curl -s http://localhost:8750/health' }
        @{ Tool = 'Bash'; Command = 'curl 127.0.0.1:8750' }
        @{ Tool = 'Bash'; Command = 'curl -g "http://[::1]:8750/"' }
        @{ Tool = 'Bash'; Command = 'curl --url=http://0x7f.1:8750/x' }
        @{ Tool = 'Bash'; Command = 'curl https://desk.made-up.ts.net/' }
        @{ Tool = 'Bash'; Command = 'URL=http://localhost:8750; curl $URL' }
        @{ Tool = 'Bash'; Command = 'start http://localhost:8750' }
        @{ Tool = 'Bash'; Command = 'nc localhost 8750' }
        @{ Tool = 'Bash'; Command = 'ssh -L 9000:localhost:8750 made-up' }
        @{ Tool = 'Bash'; Command = 'exec 3<>/dev/tcp/127.0.0.1/8750' }
        @{ Tool = 'Bash'; Command = "python -c `"import urllib.request as u; u.urlopen('http://localhost:8750/')`"" }
        @{ Tool = 'Bash'; Command = "python - <<'EOF'`nimport socket`nsocket.create_connection(('127.0.0.1', 8750))`nEOF" }
        @{ Tool = 'Bash'; Command = "node -e `"fetch('http://127.0.0.1:8750/')`"" }
        @{ Tool = 'PowerShell'; Command = 'Invoke-WebRequest -Uri http://localhost:8750/' }
        @{ Tool = 'PowerShell'; Command = 'Start-Process msedge "--new-window http://localhost:8750"' }
        @{ Tool = 'PowerShell'; Command = 'Test-NetConnection -ComputerName localhost -Port 8750' }
        @{ Tool = 'PowerShell'; Command = "[Net.Sockets.TcpClient]::new('localhost', 8750)" }
        @{ Tool = 'PowerShell'; Command = "(New-Object Net.WebClient).DownloadString('http://localhost:8750/')" }
        @{ Tool = 'Bash'; Command = "bash -euo pipefail -c 'curl -s http://localhost:8750/'" }
        @{ Tool = 'Bash'; Command = 'curl -s http://localhost:8750/ -o out/eval' }
        @{ Tool = 'Bash'; Command = "python -Wignore - <<'EOF'`nimport urllib.request as u`nu.urlopen('http://localhost:8750/')`nEOF" }
        @{ Tool = 'Bash'; Command = "python -X utf8 - <<'EOF'`nimport urllib.request as u`nu.urlopen('http://localhost:8750/')`nEOF" }
        @{ Tool = 'Bash'; Command = "python - a.json <<'EOF'`nimport urllib.request as u`nu.urlopen('http://localhost:8750/')`nEOF" }
        @{ Tool = 'Bash'; Command = 'python -c "import sys, httpx; httpx.get(sys.argv[1])" http://localhost:8750/' }
        @{ Tool = 'Bash'; Command = "node -e `"require('http').get('http://localhost:8750/')`"" }
        @{ Tool = 'Bash'; Command = 'x=$(curl -s http://localhost:8750/)' }
        @{ Tool = 'Bash'; Command = 'curl $(echo http://localhost:8750/)' }
        @{ Tool = 'Bash'; Command = 'timeout 5 curl http://localhost:8750/' }
        @{ Tool = 'Bash'; Command = 'find . -name a -exec curl http://localhost:8750/ \;' }
        @{ Tool = 'Bash'; Command = 'timeout 5 nc -w 3 localhost -z 8750' }
        @{ Tool = 'Bash'; Command = 'python client.py --host localhost --port 8750' }
        @{ Tool = 'Bash'; Command = 'python client.py --port=8750 --host=127.0.0.1' }
        @{ Tool = 'Bash'; Command = 'psql -h localhost -p 8750' }
        @{ Tool = 'Bash'; Command = 'python client.py localhost 8750' }
        @{ Tool = 'Bash'; Command = 'ssh me@pi.made-up.ts.net uptime' }
        @{ Tool = 'PowerShell'; Command = '(iwr http://localhost:8750/).Content -replace "a", "b"' }
        @{ Tool = 'PowerShell'; Command = 'if(iwr http://localhost:8750/){ 1 }' }
        @{ Tool = 'PowerShell'; Command = '$c.DownloadString("http://localhost:8750/")' }
        @{ Tool = 'PowerShell'; Command = '[Diagnostics.Process]::Start("http://localhost:8750/")' }
        @{ Tool = 'PowerShell'; Command = '[IO.File]::WriteAllText("a", [Net.WebClient]::new().DownloadString("http://localhost:8750/"))' }
        @{ Tool = 'mcp__windows-mcp__PowerShell'; Command = 'chrome.exe localhost:8750' }
    ) {
        Assert-DeskRefused @{ command = $Command } $Tool '*reaches Kurrent''s review page*'
    }

    It 'refuses a decision in inline code or next to a harmless command: <_>' -ForEach @(
        "python -c `"import subprocess; subprocess.run(['kurrent', 'proof', 'approve', '3'])`""
        "perl -We `"system('kurrent proof approve 3')`""
        "python -c `"from kurrent.cli import main; main(['proof', 'approve', '3'])`""
        "node -e `"require('child_process').execSync('uv run kurrent review settle 4')`""
        "python -W ignore - <<'EOF'`nimport subprocess`nsubprocess.run(['kurrent', 'proof', 'approve', '3'])`nEOF"
        'find . -exec kurrent proof approve 3 \; -exec echo --help \;'
        'kurrent proof approve 3; kurrent proof approve --help'
        "bash -c 'kurrent proof approve 3' --help"
        'time echo "kurrent proof approve 3" | bash'
    ) {
        Assert-DeskRefused @{ command = $_ } 'Bash' '*are for Jordan alone*'
    }

    It 'allows a command that only holds the words, through <Tool>: <Command>' -ForEach @(
        @{ Tool = 'Bash'; Command = 'grep -rn "proof approve" src' }
        @{ Tool = 'Bash'; Command = 'rg "kurrent proof approve|kurrent-desk" docs && git status' }
        @{ Tool = 'Bash'; Command = 'grep -rn kurrent proof approve' }
        @{ Tool = 'Bash'; Command = 'rg -n "http://localhost:8750" docs' }
        @{ Tool = 'Bash'; Command = 'git commit -m "Refuse kurrent proof approve, kurrent-desk and http://localhost:8750"' }
        @{ Tool = 'Bash'; Command = "git commit -F - <<'EOF'`nIt doesn't run ```kurrent proof approve 3```; http://localhost:8750`nEOF" }
        @{ Tool = 'Bash'; Command = "git commit -m `"`$(cat <<'EOF'`nIt doesn't (yet) run`nkurrent review settle 3`nEOF`n)`"" }
        @{ Tool = 'Bash'; Command = "cat > docs/a.md <<'EOF'`nkurrent desk open`nhttps://desk.made-up.ts.net/`nEOF" }
        @{ Tool = 'Bash'; Command = 'cat "docs/kurrent proof approve.md" # kurrent proof approve' }
        @{ Tool = 'Bash'; Command = 'uv run --directory C:/x/kurrent pytest -k "review settle or proof approve"' }
        @{ Tool = 'Bash'; Command = 'uv run pytest tests/test_review_settle.py tests/test_desk_serve.py' }
        @{ Tool = 'Bash'; Command = 'canvas log --text "kurrent proof approve waits at http://localhost:8750"' }
        @{ Tool = 'Bash'; Command = "python -c `"print(open('a.md').read().count('kurrent proof approve'))`"" }
        @{ Tool = 'Bash'; Command = 'ls -l .venv/Scripts/kurrent-desk.exe; which kurrent-desk' }
        @{ Tool = 'Bash'; Command = 'curl http://localhost:8751/ && curl http://127.0.0.1:18750/ && curl https://example.com/8750' }
        @{ Tool = 'Bash'; Command = 'python -m http.server 8751 --bind 127.0.0.1' }
        @{ Tool = 'Bash'; Command = 'tailscale serve --bg 8750' }
        @{ Tool = 'Bash'; Command = 'tailscale serve status && tailscale status' }
        @{ Tool = 'Bash'; Command = 'netstat -ano | findstr 8750' }
        @{ Tool = 'Bash'; Command = "n=`$(grep -rc 'http://localhost:8750' docs)" }
        @{ Tool = 'Bash'; Command = 'for f in $(grep -rl "http://localhost:8750" docs); do echo $f; done' }
        @{ Tool = 'Bash'; Command = 'n=`rg -c "http://localhost:8750" docs`' }
        @{ Tool = 'Bash'; Command = "timeout 60 rg -n 'http://localhost:8750' . && time rg 'http://localhost:8750'" }
        @{ Tool = 'Bash'; Command = "git ls-files | xargs -d '\n' -n 20 grep -l 'http://localhost:8750'" }
        @{ Tool = 'Bash'; Command = "env LC_ALL=C nice -n 5 grep -r 'http://localhost:8750' ." }
        @{ Tool = 'Bash'; Command = "find docs -name '*.md' -exec grep -l 'http://localhost:8750' {} +" }
        @{ Tool = 'Bash'; Command = 'command -v kurrent-desk' }
        @{ Tool = 'Bash'; Command = "python - <<'EOF'`nfrom pathlib import Path`nPath('a.md').write_text('Jordan opens http://localhost:8750')`nEOF" }
        @{ Tool = 'Bash'; Command = "python - <<'EOF'`ndef main():`n    open('a.md', 'w').write('kurrent review settle waits')`nmain()`nEOF" }
        @{ Tool = 'Bash'; Command = "perl -0pi -e 's#http://localhost:8750#x#' a.md" }
        @{ Tool = 'Bash'; Command = 'python train.py --host localhost --steps 8750' }
        @{ Tool = 'Bash'; Command = "psql -h localhost -c 'select * from t where id=8750'" }
        @{ Tool = 'Bash'; Command = 'uv run pytest -k 8750 --host localhost' }
        @{ Tool = 'Bash'; Command = 'bash -euo pipefail run.sh && bash -euo pipefail -c "kurrent proof audit"' }
        @{ Tool = 'PowerShell'; Command = "(Get-Content a.md) -replace 'http://localhost:8750', 'x' | Set-Content a.md" }
        @{ Tool = 'PowerShell'; Command = '$c = $c.Replace("http://localhost:8750", "x")' }
        @{ Tool = 'PowerShell'; Command = '$c = $c.Replace("kurrent-desk", "x")' }
        @{ Tool = 'PowerShell'; Command = '[IO.File]::WriteAllText("a.md", (Get-Content -Raw a.md).Replace("http://localhost:8750", "x"))' }
        @{ Tool = 'PowerShell'; Command = 'if ($line -match "http://localhost:8750") { $n++ }' }
        @{ Tool = 'PowerShell'; Command = '& "C:\Program Files\Tailscale\tailscale.exe" serve --bg 8750' }
        @{ Tool = 'PowerShell'; Command = 'Get-NetTCPConnection -LocalPort 8750 | Select-Object OwningProcess' }
        @{ Tool = 'PowerShell'; Command = 'Select-String -Path src\*.py -Pattern "proof approve"' }
        @{ Tool = 'PowerShell'; Command = "git commit -m @'`nIt doesn't run`nkurrent proof approve 3`n'@" }
        @{ Tool = 'PowerShell'; Command = 'Get-Process kurrent-desk; Test-Path "$HOME\Desktop\Review desk.lnk"' }
        @{ Tool = 'mcp__windows-mcp__PowerShell'; Command = 'Select-String -Path a.md -Pattern "http://localhost:8750"' }
    ) {
        $toolInput = @{ command = $Command }
        if ($Tool -notlike 'mcp__*') { $toolInput.description = 'Look for kurrent proof approve and http://localhost:8750' }
        Assert-DeskAllowed $toolInput $Tool
    }

    It 'refuses the page in <Tool> and allows other ports' -ForEach @(
        @{ Tool = 'WebFetch'; Field = 'url' }
        @{ Tool = 'mcp__claude-in-chrome__navigate'; Field = 'url' }
        @{ Tool = 'mcp__playwright__browser_navigate'; Field = 'url' }
        @{ Tool = 'mcp__computer-use__type'; Field = 'text' }
        @{ Tool = 'mcp__windows-mcp__Type'; Field = 'text' }
        @{ Tool = 'mcp__Claude_Browser__navigate'; Field = 'url' }
        @{ Tool = 'mcp__remote-devices__open'; Field = 'target' }
    ) {
        foreach ($address in 'http://localhost:8750', 'HTTP://LOCALHOST:8750/x?y', 'http://127.0.0.1:8750/', 'http://[::1]:8750/', 'localhost:8750', 'https://desk.made-up.ts.net/', 'desk.made-up.ts.net', 'https://desk.made-up.ts.net.:8443/') {
            Assert-DeskRefused @{ $Field = $address } $Tool '*reaches Kurrent''s review page*'
        }
        foreach ($address in 'http://localhost:8751', 'http://localhost', 'localhost:3000', 'https://example.com:8750/', 'https://ts.net.example.com/', 'https://tailscale.com/kb', 'https://notts.net/') {
            Assert-DeskAllowed @{ $Field = $address } $Tool
        }
    }

    It 'refuses the address written as <_>' -ForEach @(
        'http://127.1:8750/', 'http://0x7f.0.0.1:8750', 'http://2130706433:8750/', 'http://[::ffff:127.0.0.1]:8750/', 'http://localhost.:8750/', 'http://app.localhost:8750/',
        'http:\\localhost:8750\', 'http:/localhost:8750', '//localhost:8750/', ('http://me:pw' + '@localhost:8750/'), "http://local`nhost:8750/", 'http://localhost%3A8750/', 'view-source:http://localhost:8750',
        'https://example.com/?next=http%3A%2F%2Flocalhost%3A8750%2F'
    ) {
        Assert-DeskRefused @{ url = $_ } 'mcp__playwright__browser_navigate' '*reaches Kurrent''s review page*'
    }

    It 'refuses <Case>' -ForEach @(
        @{ Case = 'a step in a batch'; Tool = 'claude-in-chrome__browser_batch'; ToolInput = @{ actions = @(@{ name = 'navigate'; input = @{ url = 'localhost:8750' } }) } }
        @{ Case = 'keys in a batch of JSON text'; Tool = 'claude-in-chrome__browser_batch'; ToolInput = @{ actions = '[{"name":"computer","input":{"action":"type","text":"localhost:8750"}}]' } }
        @{ Case = 'script text'; Tool = 'playwright__browser_run_code'; ToolInput = @{ code = "async (page) => {`n  await page.goto('http://localhost:8750');`n}" } }
        @{ Case = 'a command typed by keys'; Tool = 'windows-mcp__Type'; ToolInput = @{ text = "uv run kurrent proof approve 3`n" } }
        @{ Case = 'the shortcut opened by name'; Tool = 'computer-use__open_application'; ToolInput = @{ app = 'Review desk' } }
        @{ Case = 'the program started by name'; Tool = 'windows-mcp__App'; ToolInput = @{ mode = 'launch'; name = 'kurrent-desk' } }
    ) {
        Assert-DeskRefused $ToolInput "mcp__$Tool" '*'
    }

    It 'allows <Case>, which opens nothing' -ForEach @(
        @{ Case = 'a form value'; Tool = 'playwright__browser_fill_form'; ToolInput = @{ fields = @(@{ name = 'Host'; value = 'localhost:8750' }) } }
        @{ Case = 'a search'; Tool = 'claude-in-chrome__find'; ToolInput = @{ query = 'desk.made-up.ts.net' } }
        @{ Case = 'the word localhost'; Tool = 'windows-mcp__Type'; ToolInput = @{ text = 'localhost' } }
        @{ Case = 'the words in a form'; Tool = 'playwright__browser_type'; ToolInput = @{ text = 'kurrent proof approve 3' } }
        @{ Case = 'a sentence typed by keys'; Tool = 'windows-mcp__Type'; ToolInput = @{ text = "Jordan doesn't run kurrent proof approve yet" } }
        @{ Case = 'a screenshot'; Tool = 'claude-in-chrome__computer'; ToolInput = @{ action = 'screenshot'; coordinate = @(80, 8750); ref = $null } }
        @{ Case = 'a call without fields'; Tool = 'playwright__browser_snapshot'; ToolInput = @{} }
    ) {
        Assert-DeskAllowed $ToolInput "mcp__$Tool"
    }

    It 'judges WebFetch by its address, not by its question' {
        Assert-DeskAllowed @{ url = 'https://example.com/'; prompt = 'Does it name http://localhost:8750?' } 'WebFetch'
    }

    It 'refuses input that is <Case>' -ForEach @(
        @{ Case = 'not JSON'; Payload = '{"tool_input":' }, @{ Case = 'empty'; Payload = '' }, @{ Case = 'null'; Payload = 'null' }
        @{ Case = 'without tool_input'; Payload = '{"tool_name":"Bash"}' }
        @{ Case = 'without tool_name'; Payload = '{"tool_input":{"command":"ls"}}' }
        @{ Case = 'a shell call without a command'; Payload = '{"tool_name":"Bash","tool_input":{"command":["ls"]}}' }
        @{ Case = 'a WebFetch without an address'; Payload = '{"tool_name":"WebFetch","tool_input":{}}' }
        @{ Case = 'nested too deep to check'; Payload = '{"tool_name":"x","tool_input":' + ('[' * 200000) + (']' * 200000) + '}' }
        @{ Case = 'a command nested too deep to check'; Payload = '{"tool_name":"Bash","tool_input":{"command":"' + ('$(' * 200000) + '"}}' }
    ) {
        $result = Invoke-DeskGuard $Payload
        $result.Code | Should -Be 2
        $result.Err | Should -BeLike 'BLOCKED by review-desk-guard: *could not be*'
    }

    It 'adds little to the start of node, also for a long command' {
        $payload = New-DeskPayload @{ command = "cat > a.txt <<'EOF'`n" + ("it doesn't matter: `"http://localhost:3000`" (x)`n" * 4000) + "EOF`n" + ("echo `"a `$(date) b`" | sort`n" * 1000) } 'Bash'
        # Node alone is measured in the same rounds, because other work on the PC stretches both.
        $best = [double]::MaxValue
        $node = [double]::MaxValue
        foreach ($round in 1..5) {
            $result = Invoke-DeskGuard $payload
            $result.Code | Should -Be 0
            $best = [Math]::Min($best, $result.Time)
            $node = [Math]::Min($node, (Invoke-DeskGuard $payload -Script '-e', 'fs.readFileSync(0)').Time)
        }
        Write-Host "      a long command: $best ms on the clock; node alone: $node ms"
        $best | Should -BeLessThan ($node + [Math]::Max(150, 2 * $node))
    }

    It 'reads a command with many words that start code in a short time: <Word>' -ForEach @(
        @{ Tool = 'Bash'; Word = 'eval' }
        @{ Tool = 'PowerShell'; Word = 'iex' }
    ) {
        # Seventeen words take seconds when each one doubles the work, and the run still ends.
        $many = 'x' + (" $Word a" * 17)
        $node = (Invoke-DeskGuard '{}' -Script '-e', 'fs.readFileSync(0)').Time
        $result = Invoke-DeskGuard (New-DeskPayload @{ command = $many } $Tool)
        $result.Code | Should -Be 0
        $result.Time | Should -BeLessThan ($node + 1000)
        Assert-DeskRefused @{ command = "$many; kurrent proof approve 3" } $Tool '*are for Jordan alone*'
    }

    It 'is registered once, on PreToolUse, for the shells, WebFetch and the browser and desktop tools' {
        $hooks = (Get-Content -Raw (Join-Path $RepoRoot 'core' 'settings.json') | ConvertFrom-Json).hooks
        $places = @(foreach ($hookEvent in $hooks.PSObject.Properties) {
            foreach ($entry in $hookEvent.Value) { foreach ($hook in $entry.hooks) { if ($hook.command -like '*review-desk-guard*') { "$($hookEvent.Name) $($entry.matcher) $($hook.command) $($hook.shell)" } } }
        })
        $matcher = '^(Bash|PowerShell|WebFetch|mcp__(claude-in-chrome|playwright|computer-use|windows-mcp|Claude_Browser|remote-devices)__.*)$'
        $places | Should -BeExactly "PreToolUse $matcher node `"`$HOME/.claude/hooks/review-desk-guard.cjs`" bash"
        foreach ($tool in 'Bash', 'PowerShell', 'WebFetch', 'mcp__claude-in-chrome__computer', 'mcp__playwright__browser_click', 'mcp__computer-use__screenshot', 'mcp__windows-mcp__Snapshot', 'mcp__Claude_Browser__navigate', 'mcp__remote-devices__screen') { $tool | Should -MatchExactly $matcher }
        foreach ($tool in 'BashOutput', 'WebSearch', 'Read', 'Grep', 'mcp__github__list_issues') { $tool | Should -Not -MatchExactly $matcher }
    }

    It 'names in its header what is not covered' {
        $header = [regex]::Match([IO.File]::ReadAllText($script:DeskGuard), '\A#![^\n]*\n((//[^\n]*\n)+)').Groups[1].Value -replace '\n// ', ' '
        foreach ($gap in "a script that calls the store's functions or writes to the database", 'a command put together from pieces',
            'a click by a browser or desktop tool in a window where the page is already open', 'a browser tool under a name the registration does not list', 'a program that is not Claude') {
            $header | Should -Match $gap
        }
    }
}
