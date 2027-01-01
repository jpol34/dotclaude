BeforeDiscovery {
    $script:Unproved = @(
        @{ Name = 'a run without the skill'; Attempt = @{ skills = @('example'); steps = @(@{ say = 'hi' }) } }
        @{ Name = 'a run with a plugin on'; Attempt = @{ plugins = @(@{ name = 'workshop' }); steps = @(@{ say = 'hi' }) } }
        @{ Name = 'a run whose hook never logged'; Attempt = @{ hooks = $false; steps = @(@{ say = 'hi' }) } }
        @{ Name = 'a run whose reminder was missing'; Attempt = @{ hookEnv = @{ PONDER_REMIND = '0' }; steps = @(@{ say = 'hi' }) } }
        @{ Name = 'a crash at its start'; Attempt = @{ opening = $false; steps = @(); event = $false; result = $false; exit = 3 } }
        @{ Name = 'a run with no answer'; Attempt = @{ steps = @(@{ say = ' ' }) } }
        @{ Name = 'an error reply'; Attempt = @{ steps = @(@{ say = 'hi' }); result = @{ is_error = $true; subtype = 'error_during_execution' } } }
        @{ Name = 'a run with no result line'; Attempt = @{ steps = @(@{ say = 'hi' }); result = $false } }
        @{ Name = 'a broken line in the stream'; Attempt = @{ steps = @(@{ raw = '{"type":"assis' }, @{ say = 'hi' }) } }
    )
    $script:BadChecks = @(
        @{ Name = 'credits allowed'; Attempt = @{ event = @{ overageStatus = 'allowed' } } }
        @{ Name = 'credits in use'; Attempt = @{ event = @{ isUsingOverage = $true } } }
        @{ Name = 'no overageStatus'; Attempt = @{ event = @{ overageStatus = $null } } }
        @{ Name = 'no isUsingOverage'; Attempt = @{ event = @{ isUsingOverage = $null } } }
        @{ Name = 'no billing report'; Attempt = @{ event = $false } }
        @{ Name = 'no usage left'; Attempt = @{ event = @{ status = 'rejected' } } }
        @{ Name = 'a crash'; Attempt = @{ steps = @(); event = $false; result = $false; exit = 3 } }
    )
    $script:Stops = @(
        @{ Name = 'credits allowed'; Attempt = @{ steps = @(@{ say = 'x' }); event = @{ overageStatus = 'allowed' } }; Why = 'overageStatus is allowed' }
        @{ Name = 'credits in use'; Attempt = @{ steps = @(@{ say = 'x' }); event = @{ isUsingOverage = $true } }; Why = 'isUsingOverage is true' }
        @{ Name = 'a missing field'; Attempt = @{ steps = @(@{ say = 'x' }); event = @{ isUsingOverage = $null } }; Why = 'isUsingOverage is missing' }
        @{ Name = 'no usage left'; Attempt = @{ steps = @(@{ say = 'x' }); event = @{ status = 'rejected' } }; Why = 'no usage left' }
        @{ Name = 'a usage error'; Attempt = @{ steps = @(@{ say = 'x' }); event = @{ errorCode = 'credits_required' } }; Why = 'credits_required' }
        @{ Name = 'fired without a billing report'; Attempt = @{ steps = @(@{ call = 'Skill'; input = @{ skill = 'ponder' } }); event = $false }; Why = 'no billing report' }
        @{ Name = 'an expired sign-in'; Attempt = @{ steps = @(); event = $false; exit = 1; result = @{ is_error = $true; result = 'Login expired. Please run /login' } }; Why = 'sign-in' }
        @{ Name = 'a refused account'; Attempt = @{ steps = @(@{ message = @{ type = 'assistant'; error = 'authentication_failed'; message = @{ model = '<synthetic>'; content = @() } } }) }; Why = 'authentication_failed' }
        @{ Name = 'a tool that got past the guard'; Attempt = @{ late = $true; steps = @(@{ call = 'Bash'; input = @{ command = 'ls' }; unguarded = $true }, @{ sleep = 5000 }) }; Why = 'Bash ran' }
    )
}

BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot 'fixtures' 'PonderRunner.ps1')

    $script:Ponder = @{ call = 'Skill'; input = @{ skill = 'ponder' } }
    # Long enough for the runner to end it. The child marks a session that must not reach its end.
    $script:Long = @{ sleep = 5000 }
    $script:Fire = @{ steps = @($Ponder, $Long); child = $true }
    $script:Answer = @{ steps = @(@{ say = 'Here is the answer.' }) }
    $script:Crash = @{ opening = $false; steps = @(); event = $false; result = $false; exit = 3 }

    # Each case is found by its text, so the text holds the id.
    function New-Case([string]$Id, [string]$Expect = 'ponder', [string]$Split = 'tune', [object[]]$Attempts = @($script:Fire), [string]$Text = "Invented request $Id.", [string]$Before = '') {
        @{ id = $Id; expect = $Expect; split = $Split; text = $Text; before = $Before; why = 'invented'; attempts = $Attempts }
    }
    function Set-Cases($Lab, [object[]]$Cases) {
        Write-JsonFile (Join-Path $Lab.Data 'cases.json') @($Cases | ForEach-Object { $c = $_.Clone(); $c.Remove('attempts'); $c })
        Set-Plan $Lab @($Cases | ForEach-Object { @{ kind = 'case'; match = $_.text; attempts = $_.attempts } })
    }
    function Invoke-Trigger($Lab, [string[]]$Arguments) { Invoke-Runner $Lab 'trigger.cjs' $Arguments }
    function Get-Case($Result, [string]$Id) { $Result.cases | Where-Object id -EQ $Id }

    # Runs $Code in the runner before its own. `spawn` is the real one, `isSession` knows a session by its arguments, and
    # `unrelated(stays)` starts a program of somebody else that starts another one, and then stays or exits.
    function Set-Preload($Lab, [string]$Code) {
        $file = Join-Path $Lab.Fake 'preload.cjs'
        Set-Content -LiteralPath $file -Value (@'
if (!/trigger\.cjs$/.test(process.argv[1] || '')) return;
const cp = require('child_process');
const fs = require('fs');
const { spawn } = cp;
const isSession = (args) => args.some((arg) => arg.endsWith('ponder-claude.cjs'));
function unrelated(stays) {
  const wait = 'setTimeout(() => {}, 40000)';
  const code = `require('child_process').spawn(process.execPath, ['-e', '${wait}', process.argv[1], 'unrelated'], { detached: true, stdio: 'ignore' }).unref(); ${stays ? wait : ''}`;
  const args = ['-e', code, process.env.FAKE_DIR, 'unrelated'];
  if (!stays) return cp.spawnSync(process.execPath, args).pid;
  const program = spawn(process.execPath, args, { detached: true, stdio: 'ignore' });
  program.unref();
  return program.pid;
}
'@ + "`n$Code")
        $Lab.Env = @{ NODE_OPTIONS = '--require "{0}"' -f ($file -replace '\\', '/') }
    }
    # Ends the programs that `unrelated` left, and returns how many there were.
    function Stop-Unrelated($Lab) {
        $ids = @(Get-Left $Lab | Where-Object { $_ -match ' unrelated\W*$' } | ForEach-Object { [int]($_ -split ':')[0] })
        foreach ($id in $ids) { Stop-Process -Id $id -Force }
        $ids.Count
    }
}

Describe 'trigger test: what counts as fired' {
    BeforeAll {
        $script:Lab = New-Lab
        $read = @{ call = 'Read'; input = @{ file_path = 'notes.txt' } }
        Set-Cases $Lab @(
            New-Case 'fires' 'ponder' 'tune'
            New-Case 'third' 'ponder' 'held' @(@{ steps = @($read, $read, $Ponder, $Long) })
            New-Case 'late' 'ponder' 'tune' @(@{ late = $true; steps = @($Ponder, @{ sleep = 500 }, @{ event = @{ status = 'allowed' } }, $Long) })
            New-Case 'majority' 'ponder' 'tune' @($Fire, $Answer, $Fire)
            New-Case 'tie' 'ponder' 'held' @($Fire, $Answer, $Crash, $Crash, $Fire)
            New-Case 'silent' 'ponder' 'held' @($Answer)
            New-Case 'fourth' 'direct' 'tune' @(@{ late = $true; steps = @($read, $read, $read, $Ponder) })
            New-Case 'refused' 'direct' 'tune' @(@{ steps = @(@{ call = 'Bash'; input = @{ command = 'ls' } }, $Ponder) })
            New-Case 'other-skill' 'direct' 'held' @(@{ steps = @(@{ call = 'Skill'; input = @{ skill = 'example' } }, @{ say = 'done' }) })
            New-Case 'go' 'direct' 'held' @($Answer) 'go ahead'
            New-Case 'false-fire' 'direct' 'tune'
        )
        Invoke-Trigger $Lab @('--arm', 'reminder')
        $script:Result = Get-Result $Lab
    }

    It 'decides <Id> as <Fired> from <Runs>' -ForEach @(
        @{ Id = 'fires'; Fired = $true; Runs = 'fired fired fired' }
        @{ Id = 'third'; Fired = $true; Runs = 'fired fired fired' }
        @{ Id = 'late'; Fired = $true; Runs = 'fired fired fired' }
        @{ Id = 'majority'; Fired = $true; Runs = 'fired not-fired fired' }
        @{ Id = 'tie'; Fired = $true; Runs = 'fired not-fired error fired' }
        @{ Id = 'silent'; Fired = $false; Runs = 'not-fired not-fired not-fired' }
        @{ Id = 'fourth'; Fired = $false; Runs = 'not-fired not-fired not-fired' }
        @{ Id = 'refused'; Fired = $false; Runs = 'not-fired not-fired not-fired' }
        @{ Id = 'other-skill'; Fired = $false; Runs = 'not-fired not-fired not-fired' }
        @{ Id = 'go'; Fired = $false; Runs = 'not-fired not-fired not-fired' }
        @{ Id = 'false-fire'; Fired = $true; Runs = 'fired fired fired' }
    ) {
        $row = Get-Case $Result $Id
        $row.runs -join ' ' | Should -Be $Runs
        $row.fired | Should -Be $Fired
    }

    # 6 ponder cases with 1 miss (silent, held), 5 direct cases with 1 false fire (tune).
    It 'gives the hand-computed counts' {
        $Lab.Code | Should -Be 0
        $Result.kind | Should -Be 'trigger'
        $Result.arm | Should -Be 'reminder'
        $Result.split | Should -Be 'all'
        $Result.scope | Should -Be 'full'
        $Result.complete | Should -BeTrue
        $Result.runs | Should -Be 3
        $Result.model | Should -Be 'claude-test-1'
        $Result.version | Should -Match '^[0-9a-f]{8}$'
        $Result.misses | Should -Be 1
        $Result.falseFires | Should -Be 1
        $Result.heldMisses | Should -Be 1
        $Result.heldFalseFires | Should -Be 0
        $Result.missRate | Should -Be (1 / 6)
        $Result.falseRate | Should -Be 0.2
        $Result.pass | Should -BeFalse
    }

    It 'ends decided runs early and leaves no process or folder behind' {
        @(Get-Seen $Lab 'case' | Where-Object { $_.PSObject.Properties['child'] }).Count | Should -BeGreaterThan 7
        Assert-NothingLeft $Lab
    }

    It 'puts no message text in the result or the output' {
        foreach ($text in (Get-ResultFiles $Lab | Get-Content -Raw), $Lab.Out, $Lab.Err) { $text | Should -Not -Match 'Invented request|go ahead' }
    }

    It 'starts each session with its own folder, a copy of the skill and nothing of the calling session' {
        $runs = @(Get-Seen $Lab 'case')
        @($runs.cwd | Sort-Object -Unique).Count | Should -Be $runs.Count
        foreach ($run in $runs) {
            $run.args[0..8] -join ' ' | Should -Be '-p --output-format stream-json --verbose --strict-mcp-config --no-session-persistence --disallowedTools mcp__* --permission-mode'
            $run.skillCopy | Should -Be @('ponder')
            $run.env.PONDER_TEST | Should -Be '1'
            $run.env.PONDER_REMIND | Should -Be '1'
            $run.env.PONDER_DIR | Should -Not -Be $Lab.Data
            $run.env.PSObject.Properties.Name | Should -Not -Contain 'CLAUDE_CODE_MESSAGING_SOCKET'
            $run.settings.enabledPlugins.'agents-observe@agents-observe' | Should -BeFalse
            $run.settings.enabledPlugins.'workshop@workshop' | Should -BeFalse
            $run.settings.enabledPlugins.PSObject.Properties.Name | Should -Not -Contain 'frontend-design@official'
        }
    }
}

Describe 'trigger test: what a session leaves behind' {
    It 'the check names a process of the lab, and is not fooled by an id another program has' {
        $lab = New-Lab
        Write-JsonFile (Join-Path $lab.Fake 'seen-1.json') @{ kind = 'case'; pid = $PID; child = $PID }
        Assert-NothingLeft $lab
        $left = Start-Process node -ArgumentList '-e', '"setTimeout(() => {}, 20000)"', "`"$($lab.Fake)`"" -PassThru
        try { { Assert-NothingLeft $lab } | Should -Throw "*$($left.Id): *" } finally { $left.Kill(); $left.WaitForExit() }
        Assert-NothingLeft $lab
    }

    It 'ends helpers that a session starts while it is being ended' {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'busy' 'ponder' 'tune' @(@{ steps = @($Ponder, @{ swarm = 15000 }) }))
        Invoke-Trigger $lab @('--arm', 'reminder')
        $lab.Err | Should -BeNullOrEmpty
        (Get-Result $lab).cases.fired | Should -BeTrue
        Assert-NothingLeft $lab
    }

    It 'ends a helper that holds the output open after its session is gone' {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'held' 'direct' 'tune' @(@{ steps = @(@{ say = 'Here is the answer.' }); child = 'holds' }))
        Invoke-Trigger $lab @('--arm', 'reminder', '--runs', '2')
        $lab.Err | Should -BeNullOrEmpty
        (Get-Result $lab).cases.runs | Should -Be @('not-fired', 'not-fired')
        Get-Left $lab | Should -BeNullOrEmpty
    }

    It 'ends a helper that a session leaves behind when it ends by itself' -Skip:(-not $IsWindows) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'left' 'direct' 'tune' @(@{ steps = @(@{ say = 'Here is the answer.' }); child = $true }))
        Invoke-Trigger $lab @('--arm', 'reminder', '--runs', '2')
        $lab.Err | Should -BeNullOrEmpty
        (Get-Result $lab).cases.runs | Should -Be @('not-fired', 'not-fired')
        Get-Left $lab | Should -BeNullOrEmpty
    }

    It 'leaves the child of a program alone that got the id of an ended session and has exited too' -Skip:(-not $IsWindows) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'reused' 'direct' 'tune' @(@{ steps = @(@{ say = 'Here is the answer.' }); child = 'holds' }))
        Set-Preload $lab @'
cp.spawn = (program, args, options) => {
  const child = spawn(program, args, options);
  if (isSession(args)) child.once('exit', () => { child.pid = unrelated(false); });
  return child;
};
'@
        Invoke-Trigger $lab @('--arm', 'reminder', '--runs', '2')
        # One for the check run and one for each of the two runs.
        Stop-Unrelated $lab | Should -Be 3
        Get-Left $lab | Should -BeNullOrEmpty
    }

    It 'leaves a program alone that got the id of a session that died at its start' -Skip:(-not $IsWindows) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one')
        Set-Preload $lab @'
cp.spawn = (program, args, options) => {
  const child = spawn(program, args, options);
  if (!isSession(args)) return child;
  child.kill();
  child.pid = unrelated(true);
  // The runner learns of the end at once, and its output closes later.
  const emit = child.emit.bind(child);
  child.emit = (name, ...rest) => (name === 'close' ? setTimeout(emit, 3000, name, ...rest) : emit(name, ...rest));
  return child;
};
'@
        Invoke-Trigger $lab @('--arm', 'reminder')
        Stop-Unrelated $lab | Should -Be 2
        $lab.Code | Should -Be 2
        @(Get-Seen $lab).Count | Should -Be 0
    }

    It 'starts no session that it can''t put in a job: <Name>' -Skip:(-not $IsWindows) -ForEach @(
        @{ Name = 'the program that holds the jobs does not start'; Holder = 'process.exit(1)'; Code = 2; Seen = 0 }
        @{ Name = 'Windows refuses the first'; Holder = 'answer(0)'; Code = 2; Seen = 0 }
        @{ Name = 'Windows refuses a later one'; Holder = 'answer(1)'; Code = 1; Seen = 1 }
    ) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one' 'direct' 'tune' @($Answer))
        Set-Preload $lab (@'
const answers = `let joins = 0;
const answer = (good) => require('readline').createInterface({ input: process.stdin }).on('line', (line) => {
  console.log(line.startsWith('join') && ++joins > good ? 'no made-up reason' : 'ok');
});
HOLDER`;
cp.spawn = (program, args, options) => (/powershell/i.test(program) ? spawn(process.execPath, ['-e', answers], options) : spawn(program, args, options));
'@ -replace 'HOLDER', $Holder)
        Invoke-Trigger $lab @('--arm', 'reminder', '--runs', '2')
        $lab.Code | Should -Be $Code
        $lab.Err | Should -Match 'could not be put in a job'
        @(Get-Seen $lab).Count | Should -Be $Seen
        if ($Code -eq 1) { (Get-Result $lab).cases.runs | Should -Be @('error', 'error') }
        Get-Left $lab | Should -BeNullOrEmpty
    }

    It 'kills a program that holds the jobs and no longer answers <Silent>' -Skip:(-not $IsWindows) -ForEach @(
        @{ Silent = 'hold'; Code = 2; Seen = 0; Why = 'could not be put in a job' }
        @{ Silent = 'join'; Code = 2; Seen = 0; Why = 'could not be put in a job' }
        @{ Silent = 'end'; Code = 1; Seen = 5; Why = 'holds its job stopped' }
    ) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one' 'direct' 'tune' @($Answer))
        Set-Preload $lab (@'
const wait = setTimeout;
global.setTimeout = (call, time, ...rest) => wait(call, time === 30000 ? 1500 : time, ...rest);
const answers = `require('readline').createInterface({ input: process.stdin }).on('line', (line) => { if (!line.startsWith('SILENT')) console.log('ok'); });
setInterval(() => {}, 1000);`;
cp.spawn = (program, args, options) => (/powershell/i.test(program) ? spawn(process.execPath, ['-e', answers], options) : spawn(program, args, options));
'@ -replace 'SILENT', $Silent)
        Start-Runner $lab 'trigger.cjs' @('--arm', 'reminder', '--runs', '2')
        $ended = $lab.Process.WaitForExit(20000)
        if (-not $ended) { $lab.Process.Kill($true) }
        Wait-Runner $lab
        $ended | Should -BeTrue
        $lab.Code | Should -Be $Code
        $lab.Err | Should -Match $Why
        @(Get-Seen $lab).Count | Should -Be $Seen
        Get-Left $lab | Should -BeNullOrEmpty
    }

    It 'ends its sessions when the <Killed> is killed' -Skip:(-not $IsWindows) -ForEach @(
        @{ Killed = 'runner'; Billed = $true }
        @{ Killed = 'program that holds the jobs'; Billed = $true }
        @{ Killed = 'program that holds the jobs, before a billing report,'; Billed = $false }
    ) {
        $lab = New-Lab
        $steps = @(if ($Billed) { @{ event = @{ status = 'allowed' } } }) + @(@{ sleep = 20000 })
        Set-Cases $lab @(New-Case 'cut' 'direct' 'tune' @(@{ steps = $steps; child = $true }, $Answer))
        Start-Runner $lab 'trigger.cjs' @('--arm', 'reminder', '--runs', '2')
        # The folder's log has the message row once the opening message is out.
        $ready = { Get-ChildItem $lab.Temp -Recurse -Filter 'log.jsonl' -ErrorAction Ignore }
        for ($i = 0; $i -lt 600 -and -not (& $ready); $i++) { Start-Sleep -Milliseconds 50 }
        & $ready | Should -Not -BeNullOrEmpty
        Start-Sleep -Milliseconds 500
        if ($Killed -eq 'runner') { $lab.Process.Kill() }
        else {
            $holder = Get-CimInstance Win32_Process -Filter "ParentProcessId = $($lab.Process.Id) AND Name = 'powershell.exe'"
            @($holder).Count | Should -Be 1
            Stop-Process -Id $holder.ProcessId -Force
        }
        Wait-Runner $lab
        for ($i = 0; $i -lt 20 -and (Get-Left $lab); $i++) { Start-Sleep -Milliseconds 100 }
        Get-Left $lab | Should -BeNullOrEmpty
        Get-Unended $lab | Should -BeNullOrEmpty
        if ($Killed -eq 'runner') { return }
        $lab.Err | Should -Match ($Billed ? 'holds its job stopped.*Trying once more' : 'Stopped: .*no billing report')
        @((Get-Result $lab).cases[0].runs) | Should -Be ($Billed ? @('not-fired', 'not-fired') : @())
    }
}

Describe 'trigger test: the session it starts' {
    It 'says so when Claude Code can''t be started' {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one')
        $broken = Join-Path $lab.Fake 'claude.exe'
        Set-Content -LiteralPath $broken -Value 'not a program'
        $lab.Env = @{ PONDER_CLAUDE = $null; CLAUDE_CODE_EXECPATH = $broken }
        Invoke-Trigger $lab @('--arm', 'reminder')
        $lab.Code | Should -Be 2
        $lab.Err | Should -Match '^Not started: .*could not start \([A-Z]+\)'
    }

    It 'delivers the message and the text before it byte for byte' {
        $lab = New-Lab
        $before = "Line one`r`nsays `"quoted`" & 'single' %PATH% `$HOME ``tick```n  caf$([char]0xE9) "
        $text = "Compare two sheds & `"weigh`" %PATH%`nthen pick"
        Set-Cases $lab @((New-Case 'bytes' 'ponder' 'tune' @($Answer) $text $before), (New-Case 'bare' 'direct' 'tune' @($Answer)))
        Write-JsonFile (Join-Path $lab.Fake 'plan.json') @(@{ kind = 'case'; attempts = @($Answer) })
        Invoke-Trigger $lab @('--arm', 'skill', '--runs', '2')
        $lab.Code | Should -Be 0
        $with, $without = (Get-Seen $lab 'case').Where({ $_.before }, 'Split')
        $with.Count | Should -Be 2
        ConvertFrom-Bytes $with[0].before | Should -BeExactly $before
        ConvertFrom-Bytes $with[0].input | Should -BeExactly $text
        $with[0].env.PONDER_REMIND | Should -Be '0'
        $without[0].args | Should -Not -Contain '--append-system-prompt-file'
    }

    It 'refuses Bash, Write and a Read outside the folder, through its settings file' {
        $lab = New-Lab
        $steps = @(
            @{ call = 'Read'; input = @{ file_path = '.claude/skills/ponder/SKILL.md' } }, @{ call = 'ToolSearch'; input = @{ query = 'x' } }
            @{ call = 'Bash'; input = @{ command = 'ls' } }, @{ call = 'Write'; input = @{ file_path = 'a.txt'; content = 'x' } }, @{ call = 'Read'; input = @{ file_path = '../settings.json' } }, @{ say = 'done' }
        )
        # The billing report comes last, so the run is not ended before its last call.
        Set-Cases $lab @(New-Case 'tools' 'direct' 'tune' @(@{ late = $true; steps = $steps }))
        Invoke-Trigger $lab @('--arm', 'skill', '--runs', '2')
        $lab.Err | Should -BeNullOrEmpty
        foreach ($run in Get-Seen $lab 'case') { $run.refused -join ' ' | Should -Be 'Bash Write Read' }
    }

    It 'the guard answers <Expected> to <Tool> <Value> under <Policy>' -ForEach @(
        @{ Policy = 'trigger'; Tool = 'Skill'; Value = @{ skill = 'ponder' }; Expected = 0 }
        @{ Policy = 'trigger'; Tool = 'Grep'; Value = @{ pattern = '..' }; Expected = 0 }
        @{ Policy = 'trigger'; Tool = 'Glob'; Value = @{ pattern = '**/*.{md,txt}' }; Expected = 0 }
        @{ Policy = 'trigger'; Tool = 'Read'; Value = @{ file_path = 'sub/new.txt' }; Expected = 0 }
        @{ Policy = 'trigger'; Tool = 'Read'; Value = @{ file_path = 'sub/../../x' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Read'; Value = @{ file_path = '~/.claude/settings.json' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Read'; Value = @{ file_path = ' /etc/hosts' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Read'; Value = @{}; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Grep'; Value = @{ pattern = 'x'; path = '..' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Glob'; Value = @{ pattern = '../*' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Glob'; Value = @{ pattern = 'C:/Users/*' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Glob'; Value = @{ pattern = '{a,/etc}/*' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'WebFetch'; Value = @{ url = 'x' }; Expected = 2 }
        @{ Policy = 'trigger'; Tool = 'Agent'; Value = @{}; Expected = 2 }
        @{ Policy = 'compare'; Tool = 'WebFetch'; Value = @{ url = 'x' }; Expected = 0 }
        @{ Policy = 'compare'; Tool = 'WebSearch'; Value = @{ query = 'x' }; Expected = 0 }
        @{ Policy = 'compare'; Tool = 'Skill'; Value = @{ skill = 'ponder' }; Expected = 0 }
        @{ Policy = 'compare'; Tool = 'Read'; Value = @{ file_path = 'a.txt' }; Expected = 2 }
        @{ Policy = 'compare'; Tool = 'ToolSearch'; Value = @{}; Expected = 2 }
        @{ Policy = 'unknown'; Tool = 'Skill'; Value = @{}; Expected = 2 }
    ) {
        $folder = Join-Path $TestDrive 'guarded'
        New-Item -ItemType Directory -Force -Path (Join-Path $folder 'sub') | Out-Null
        @{ tool_name = $Tool; tool_input = $Value } | ConvertTo-Json -Compress | & node (Join-Path $Scripts 'session.cjs') guard $Policy $folder 2>$null | Out-Null
        $LASTEXITCODE | Should -Be $Expected
    }

    It 'the guard refuses a link that leads out of the folder, and input it can''t read' {
        $folder = Join-Path $TestDrive 'linked'
        $outside = Join-Path $TestDrive 'outside'
        New-Item -ItemType Directory -Force -Path $folder, $outside | Out-Null
        $link = Join-Path $folder 'out'
        New-Item -ItemType ($IsWindows ? 'Junction' : 'SymbolicLink') -Path $link -Target $outside | Out-Null
        try {
            '{"tool_name":"Read","tool_input":{"file_path":"out/secret.txt"}}' | & node (Join-Path $Scripts 'session.cjs') guard trigger $folder 2>$null
            $LASTEXITCODE | Should -Be 2
        } finally { [IO.Directory]::Delete($link) }
        'not json' | & node (Join-Path $Scripts 'session.cjs') guard trigger $folder 2>$null
        $LASTEXITCODE | Should -Be 2
    }
}

Describe 'trigger test: runs that prove nothing' -ForEach @{ Rows = $Unproved } {
    BeforeAll {
        $script:Labs = @{}
        foreach ($row in $Rows) {
            $lab = $Labs[$row.Name] = New-Lab
            Set-Cases $lab @((New-Case 'bad' 'ponder' 'tune' @($row.Attempt)), (New-Case 'good' 'direct' 'tune' @($Answer)))
        }
        Invoke-Together @($Labs.Values) 'trigger.cjs' @('--arm', 'reminder', '--runs', '2')
    }

    It 'records <Name> as an error, never as "did not fire"' -ForEach $Rows {
        $lab = $Labs[$Name]
        $lab.Code | Should -Be 1
        $result = Get-Result $lab
        (Get-Case $result 'bad').runs -join ' ' | Should -Be 'error error'
        (Get-Case $result 'bad').fired | Should -BeNullOrEmpty
        (Get-Case $result 'good').fired | Should -BeFalse
        $result.complete | Should -BeFalse
        $result.pass | Should -BeFalse
        $result.misses | Should -Be 0
        # Each run was tried twice.
        @(Get-Seen $lab 'case' | Where-Object { (ConvertFrom-Bytes $_.input) -match 'bad' }).Count | Should -Be 4
    }

    It 'ends a run that passes the time limit, tries once more, and needs two good runs' {
        $lab = New-Lab
        $hang = @{ steps = @(@{ event = @{ status = 'allowed' } }, @{ sleep = 8000 }); child = $true }
        Set-Cases $lab @((New-Case 'slow' 'ponder' 'tune' @($hang, $hang, $Fire, $Fire)), (New-Case 'slower' 'direct' 'tune' @($hang, $hang, $Answer, $hang)))
        Invoke-Trigger $lab @('--arm', 'reminder', '--timeout', '3')
        $result = Get-Result $lab
        (Get-Case $result 'slow').runs -join ' ' | Should -Be 'error fired fired'
        (Get-Case $result 'slow').fired | Should -BeTrue
        (Get-Case $result 'slower').runs -join ' ' | Should -Be 'error not-fired error'
        (Get-Case $result 'slower').fired | Should -BeNullOrEmpty
        $lab.Err | Should -Match 'time limit'
        Assert-NothingLeft $lab
    }
}

Describe 'trigger test: a check run that rules it out' -ForEach @{ Rows = $BadChecks } {
    BeforeAll {
        $script:Labs = @{}
        foreach ($row in $Rows) {
            $lab = $Labs[$row.Name] = New-Lab
            Set-Cases $lab @(New-Case 'one')
            Set-Plan $lab @(@{ kind = 'check'; attempts = @($row.Attempt) })
        }
        Invoke-Together @($Labs.Values) 'trigger.cjs' @('--arm', 'reminder')
    }

    It 'does not start when the check run has <Name>' -ForEach $Rows {
        $lab = $Labs[$Name]
        $lab.Code | Should -Be 2
        $lab.Err | Should -Match '^Not started: '
        @(Get-Seen $lab).Count | Should -Be 1
        Get-ResultFiles $lab | Should -BeNullOrEmpty
    }

}

Describe 'trigger test: never a charge' {
    It 'makes the check run first, small and without the user''s settings' {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one')
        Set-Plan $lab @(@{ kind = 'check'; attempts = @(@{ event = $false }) })
        Invoke-Trigger $lab @('--arm', 'reminder')
        $check = Get-Seen $lab
        ConvertFrom-Bytes $check.input | Should -Be 'Reply OK.'
        ($check.args[-6..-1] | ForEach-Object { "[$_]" }) -join '' | Should -Be '[--model][haiku][--tools][][--setting-sources][]'
    }

    It 'makes no run at all with <Name>' -ForEach @(
        @{ Name = 'ANTHROPIC_API_KEY'; Env = @{ ANTHROPIC_API_KEY = 'made-up' }; Settings = $null }
        @{ Name = 'ANTHROPIC_AUTH_TOKEN'; Env = @{ ANTHROPIC_AUTH_TOKEN = 'made-up' }; Settings = $null }
        @{ Name = 'ANTHROPIC_BASE_URL'; Env = @{ ANTHROPIC_BASE_URL = 'http://localhost' }; Settings = $null }
        @{ Name = 'CLAUDE_CODE_USE_BEDROCK'; Env = @{ CLAUDE_CODE_USE_BEDROCK = '1' }; Settings = $null }
        @{ Name = 'CLAUDE_CODE_USE_VERTEX'; Env = @{ CLAUDE_CODE_USE_VERTEX = '1' }; Settings = $null }
        @{ Name = 'CLAUDE_CODE_USE_FOUNDRY'; Env = @{ CLAUDE_CODE_USE_FOUNDRY = '1' }; Settings = $null }
        @{ Name = 'ANTHROPIC_API_KEY in the settings'; Env = @{}; Settings = @{ env = @{ ANTHROPIC_API_KEY = 'made-up' } } }
        @{ Name = 'apiKeyHelper'; Env = @{}; Settings = @{ apiKeyHelper = 'made-up' } }
    ) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one')
        $lab.Env = $Env
        if ($Settings) { Set-UserSettings $lab $Settings }
        Invoke-Trigger $lab @('--arm', 'reminder')
        $lab.Code | Should -Be 2
        $lab.Err | Should -Match ($Name -split ' ')[0]
        $lab.Err | Should -Not -Match 'made-up'
        @(Get-Seen $lab).Count | Should -Be 0
    }

}

Describe 'trigger test: a later run that stops everything' -ForEach @{ Rows = $Stops } {
    BeforeAll {
        # Both others are in flight when the bad run comes.
        $slow = @{ late = $true; steps = @(@{ sleep = 8000 }); child = $true }
        $script:Labs = @{}
        foreach ($row in $Rows) {
            $lab = $Labs[$row.Name] = New-Lab
            Set-Cases $lab @((New-Case 'bad' 'ponder' 'tune' @($Answer, $row.Attempt)), (New-Case 'busy' 'direct' 'tune' @($slow)), (New-Case 'other' 'direct' 'tune' @($slow)), (New-Case 'never' 'direct' 'tune' @($Answer)))
        }
        Invoke-Together @($Labs.Values) 'trigger.cjs' @('--arm', 'reminder')
    }

    It 'stops everything when a later run has <Name>' -ForEach $Rows {
        $lab = $Labs[$Name]
        $lab.Code | Should -Be 1
        $lab.Err | Should -Match ('Stopped: .*' + $Why)
        $result = Get-Result $lab
        $result.complete | Should -BeFalse
        $result.pass | Should -BeFalse
        (Get-Case $result 'bad').fired | Should -BeNullOrEmpty
        @((Get-Case $result 'never').runs).Count | Should -Be 0
        Assert-NothingLeft $lab
    }

    It 'stops when a run with no billing report <Name>' -ForEach @(
        @{ Name = 'times out after a reply'; Attempt = @{ late = $true; steps = @(@{ call = 'Skill'; input = @{ skill = 'ponder' } }, @{ sleep = 5000 }) } }
        @{ Name = 'times out before any reply'; Attempt = @{ steps = @(@{ sleep = 8000 }) } }
        @{ Name = 'crashes after its opening message'; Attempt = @{ steps = @(); event = $false; result = $false; exit = 3 } }
        @{ Name = 'ends in an error'; Attempt = @{ steps = @(); event = $false; exit = 1; result = @{ is_error = $true; subtype = 'error_during_execution' } } }
        @{ Name = 'has a result and no reply'; Attempt = @{ steps = @(); event = $false; result = @{ result = 'hi' } } }
    ) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one' 'ponder' 'tune' @($Attempt))
        Invoke-Trigger $lab @('--arm', 'reminder', '--timeout', '3')
        $lab.Code | Should -Be 1
        $lab.Err | Should -Match 'Stopped: .*no billing report'
        @(Get-Seen $lab 'case').Count | Should -Be 1
    }
}

Describe 'trigger test: options and results' {
    It 'refuses <Name>' -ForEach @(
        @{ Name = 'no arm'; Arguments = @(); Why = '--arm' }
        @{ Name = 'an unknown arm'; Arguments = @('--arm', 'both'); Why = '--arm' }
        @{ Name = 'an unknown option'; Arguments = @('--arm', 'skill', '--force'); Why = 'force' }
        @{ Name = 'a single run per case'; Arguments = @('--arm', 'skill', '--runs', '1'); Why = '--runs' }
        @{ Name = 'an unknown id'; Arguments = @('--arm', 'skill', '--only', 'one,nope'); Why = 'nope' }
        @{ Name = 'an empty split'; Arguments = @('--arm', 'skill', '--split', 'held'); Why = 'no case' }
        @{ Name = 'the installed arm with nothing installed'; Arguments = @('--arm', 'installed'); Why = 'not installed' }
    ) {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one')
        Invoke-Trigger $lab $Arguments
        $lab.Code | Should -Be 2
        $lab.Err | Should -Match $Why
        @(Get-Seen $lab).Count | Should -Be 0
    }

    It 'refuses a case with a bad field' {
        $lab = New-Lab
        Set-Cases $lab @(New-Case 'one' 'maybe')
        Invoke-Trigger $lab @('--arm', 'skill')
        $lab.Code | Should -Be 2
        $lab.Err | Should -Match 'entry 1 .*expect'
    }

    It 'refuses a stand-in that would write among the real results' {
        $lab = New-Lab
        $data = Join-Path $lab.Home '.claude' 'ponder'
        New-Item -ItemType Directory -Path $data | Out-Null
        Set-Cases $lab @(New-Case 'one')
        Copy-Item (Join-Path $lab.Data 'cases.json') $data
        $lab.Env = @{ PONDER_DIR = $null }
        Invoke-Trigger $lab @('--arm', 'skill')
        $lab.Code | Should -Be 2
        @(Get-Seen $lab).Count | Should -Be 0
    }

    It 'the installed arm tests what is live' {
        $lab = New-Lab
        Install-Ponder $lab
        Set-Cases $lab @((New-Case 'one'), (New-Case 'two' 'direct' 'tune' @($Answer)))
        $lab.Env = @{ PONDER_REMIND = '0' }
        Invoke-Trigger $lab @('--arm', 'installed', '--runs', '2')
        $lab.Err | Should -BeNullOrEmpty
        (Get-Result $lab).pass | Should -BeTrue
        foreach ($run in Get-Seen $lab 'case') {
            $run.skillCopy | Should -BeNullOrEmpty
            $run.settings.hooks.PSObject.Properties.Name | Should -Be 'PreToolUse'
            $run.env.PSObject.Properties.Name | Should -Not -Contain 'PONDER_REMIND'
        }
    }

    It 'the <Arm> arm uses <Parts>' -ForEach @(
        @{ Arm = 'reminder'; Remind = '1'; Install = $true; Parts = 'an installed ponder of the same version' }
        @{ Arm = 'skill'; Remind = '0'; Install = $true; Parts = 'an installed ponder of the same version' }
        @{ Arm = 'reminder'; Remind = '1'; Install = $false; Parts = 'its own copy when nothing is installed' }
        @{ Arm = 'skill'; Remind = '0'; Install = $false; Parts = 'its own copy when nothing is installed' }
    ) {
        $lab = New-Lab
        if ($Install) { Install-Ponder $lab }
        # The hook is told the opposite of the arm in 'swapped', so its row shows the wrong reminder.
        $swapped = @{ steps = @(@{ say = 'hi' }); hookEnv = @{ PONDER_REMIND = [string](1 - [int]$Remind) } }
        Set-Cases $lab @(
            (New-Case 'one'), (New-Case 'two' 'direct' 'tune' @($Answer)), (New-Case 'swapped' 'direct' 'tune' @($swapped))
            (New-Case 'silent' 'direct' 'tune' @(@{ steps = @(@{ say = 'hi' }); hooks = $false }))
        )
        Invoke-Trigger $lab @('--arm', $Arm, '--runs', '2')
        $result = Get-Result $lab
        $result.arm | Should -Be $Arm
        $result.cases.fired | Should -Be @($true, $false, $null, $null)
        (Get-Case $result 'swapped').runs + (Get-Case $result 'silent').runs | Should -Be @('error', 'error', 'error', 'error')
        $hooks = $Install ? @('PreToolUse') : @('PostToolUse', 'PreToolUse', 'Stop', 'UserPromptSubmit')
        foreach ($run in Get-Seen $lab 'case') {
            @($run.skillCopy) | Should -Be ($Install ? @() : @('ponder'))
            @($run.settings.hooks.PSObject.Properties.Name | Sort-Object) | Should -Be $hooks
            $run.env.PONDER_REMIND | Should -Be $Remind
        }
    }

    It 'the <Arm> arm refuses <Name>' -ForEach @(
        foreach ($arm in 'reminder', 'skill') {
            @{ Arm = $arm; Name = 'an installed skill of another version'; Edit = 'skills/ponder/SKILL.md'; Remove = $null }
            @{ Arm = $arm; Name = 'an installed hook of another version'; Edit = 'hooks/ponder.cjs'; Remove = $null }
            @{ Arm = $arm; Name = 'an installed skill without its hook'; Edit = $null; Remove = 'hooks/ponder.cjs' }
            @{ Arm = $arm; Name = 'an installed hook without its skill'; Edit = $null; Remove = 'skills/ponder/SKILL.md' }
        }
    ) {
        $lab = New-Lab
        Install-Ponder $lab
        Set-Cases $lab @(New-Case 'one')
        $claude = Join-Path $lab.Home '.claude'
        if ($Edit) { Add-Content -LiteralPath (Join-Path $claude $Edit) -Value "`n// changed" }
        if ($Remove) { Remove-Item -LiteralPath (Join-Path $claude $Remove) }
        Invoke-Trigger $lab @('--arm', $Arm)
        $lab.Code | Should -Be 2
        @(Get-Seen $lab).Count | Should -Be 0
        $version = { param($dir) & node -e 'process.stdout.write(require(process.argv[1]).ponderVersion(process.argv[2]))' (Join-Path $PonderHome 'hooks' 'ponder.cjs') $dir }
        $lab.Err | Should -Match (& $version $PonderHome)
        $lab.Err | Should -Match ($Edit ? (& $version $claude) : 'only part of ponder is installed')
    }

    # 20 of each: 3 misses and 2 false fires pass, one more of either fails.
    It 'passes at <Misses> misses and <Fires> false fires in 20: <Pass>' -ForEach @(
        @{ Misses = 3; Fires = 2; Pass = $true }
        @{ Misses = 4; Fires = 2; Pass = $false }
        @{ Misses = 3; Fires = 3; Pass = $false }
    ) {
        # The counts come from a result to resume, so only the one open case is run.
        $lab = New-Lab
        $cases = @(1..20 | ForEach-Object { New-Case "p$_" 'ponder' 'tune' @($Answer) }) + @(1..20 | ForEach-Object { New-Case "d$_" 'direct' 'tune' @($Answer) })
        Set-Cases $lab $cases
        Invoke-Trigger $lab @('--arm', 'skill', '--runs', '2', '--only', 'd20')
        $seed = Get-Result $lab
        $seed.complete = $false
        $seed.cases = @(1..20 | ForEach-Object { [pscustomobject]@{ id = "p$_"; expect = 'ponder'; split = 'tune'; fired = ($_ -gt $Misses); runs = @('fired', 'fired') } }) +
            @(1..19 | ForEach-Object { [pscustomobject]@{ id = "d$_"; expect = 'direct'; split = 'tune'; fired = ($_ -le $Fires); runs = @('fired', 'fired') } })
        $file = Join-Path $lab.Data 'seed.json'
        Write-JsonFile $file $seed
        Invoke-Trigger $lab @('--arm', 'skill', '--resume', $file)
        $result = Get-Result $lab
        $result.misses | Should -Be $Misses
        $result.falseFires | Should -Be $Fires
        $result.missRate | Should -Be ($Misses / 20)
        $result.pass | Should -Be $Pass
    }

    It 'calls some of the cases partial, and leaves an earlier file from the same day in place' {
        $lab = New-Lab
        Set-Cases $lab @((New-Case 'a'), (New-Case 'b' 'direct' 'held' @($Answer)))
        Invoke-Trigger $lab @('--arm', 'skill', '--runs', '2', '--split', 'tune')
        $first = Get-ResultFiles $lab
        $first.Name | Should -Match '^\d{4}-\d\d-\d\dT\d{6}-trigger-skill-tune\.json$'
        $text = Get-Content -Raw $first.FullName
        $result = Get-Result $lab
        $result.scope | Should -Be 'partial'
        $result.complete | Should -BeTrue
        $result.heldMisses | Should -BeNullOrEmpty
        Invoke-Trigger $lab @('--arm', 'skill', '--runs', '2', '--split', 'tune')
        @(Get-ResultFiles $lab).Count | Should -Be 2
        Get-Content -Raw $first.FullName | Should -BeExactly $text
    }

    It 'resumes a stopped run with one case replaced, over the whole split' {
        $lab = New-Lab
        $stop = @{ steps = @(@{ say = 'x' }); event = @{ status = 'rejected' } }
        $kept = New-Case 'kept'
        $miss = New-Case 'miss' 'ponder' 'held' @($Answer)
        $cut = New-Case 'cut' 'direct' 'tune' @($Answer, $stop, $Answer)
        Set-Cases $lab @($kept, $miss, $cut, (New-Case 'gone' 'direct' 'held' @($Answer)))
        Invoke-Trigger $lab @('--arm', 'reminder', '--runs', '2', '--parallel', '1')
        $first = Get-ResultFiles $lab
        $stopped = Get-Result $lab
        $stopped.complete | Should -BeFalse
        $stopped.cases.fired | Should -Be @($true, $false, $null, $null)

        Set-Cases $lab @($kept, $miss, (New-Case 'cut' 'direct' 'tune' @($Answer)), (New-Case 'new' 'direct' 'held'))
        Get-ChildItem $lab.Fake -Filter 'rule*' | Remove-Item
        Get-ChildItem $lab.Fake -Filter 'seen-*' | Remove-Item
        Invoke-Trigger $lab @('--arm', 'reminder', '--resume', $first.FullName)
        $lab.Code | Should -Be 0
        $result = Get-Result $lab
        $result.cases.id | Should -Be @('kept', 'miss', 'cut', 'new')
        $result.scope | Should -Be 'full'
        $result.complete | Should -BeTrue
        $result.runs | Should -Be 2
        # 1 of 2 missed (held), 1 of 2 fired falsely (new, held).
        $result.misses, $result.falseFires, $result.heldMisses, $result.heldFalseFires | Should -Be @(1, 1, 1, 1)
        $result.missRate, $result.falseRate | Should -Be @(0.5, 0.5)
        @(Get-Seen $lab 'case').Count | Should -Be 4

        foreach ($wrong in @('--arm', 'skill'), @('--arm', 'reminder', '--split', 'tune'), @('--arm', 'reminder', '--runs', '3'), @('--arm', 'reminder', '--only', 'new')) {
            Invoke-Trigger $lab ($wrong + @('--resume', $first.FullName))
            $lab.Code | Should -Be 2
        }
        Invoke-Trigger $lab @('--arm', 'reminder', '--resume', (Get-ResultFiles $lab)[-1].FullName)
        $lab.Err | Should -Match 'every case decided'
    }

    It 'does not add up results from two models' {
        $lab = New-Lab
        Set-Cases $lab @((New-Case 'a' 'ponder' 'tune' @($Answer, @{ model = 'claude-test-2'; steps = @(@{ say = 'x' }) })))
        Invoke-Trigger $lab @('--arm', 'skill', '--runs', '2')
        $lab.Code | Should -Be 1
        $lab.Err | Should -Match 'model changed from claude-test-1 to claude-test-2'
    }
}
