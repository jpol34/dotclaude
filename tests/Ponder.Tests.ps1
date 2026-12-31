BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:HomeProfile = Join-Path $RepoRoot 'profiles' 'home'
    $script:Hook = Join-Path $HomeProfile 'hooks' 'ponder.cjs'

    function New-PonderDir { Join-Path $TestDrive ('ponder-' + [guid]::NewGuid().ToString('N')) }

    # Runs a block with these variables set ($null removes one), then puts the old values back.
    function Invoke-WithEnv([hashtable]$Env, [scriptblock]$Block) {
        $old = @{}
        foreach ($name in $Env.Keys) { $old[$name] = [Environment]::GetEnvironmentVariable($name) }
        try {
            foreach ($name in $Env.Keys) { [Environment]::SetEnvironmentVariable($name, $Env[$name]) }
            & $Block
        } finally {
            foreach ($name in $old.Keys) { [Environment]::SetEnvironmentVariable($name, $old[$name]) }
        }
    }

    function Get-HookEnv([string]$Dir, [hashtable]$Extra = @{}) {
        $vars = @{ PONDER_DIR = $Dir; PONDER_TEST = $null; PONDER_REMIND = '1'; CLAUDE_CODE_ENTRYPOINT = 'cli' }
        foreach ($k in $Extra.Keys) { $vars[$k] = $Extra[$k] }
        $vars
    }

    function Invoke-Raw([string]$Dir, [string]$Raw, [hashtable]$Env = @{}) {
        $errFile = Join-Path $TestDrive ('err-' + [guid]::NewGuid().ToString('N'))
        Invoke-WithEnv (Get-HookEnv $Dir $Env) {
            $out = $Raw | & node $script:Hook 2>$errFile
            [pscustomobject]@{ Code = $LASTEXITCODE; Out = (@($out) -join "`n"); Err = [string](Get-Content -Raw -LiteralPath $errFile) }
        }
    }

    function Send-Event([string]$Dir, [hashtable]$Payload, [hashtable]$Env = @{}) {
        $r = Invoke-Raw $Dir ($Payload | ConvertTo-Json -Compress -Depth 10) $Env
        $r.Code | Should -Be 0
        $r.Err | Should -BeNullOrEmpty
        $r
    }

    function Send-Message([string]$Dir, [string]$Text, [string]$Prompt = 'p1', [string]$Session = 's1', [hashtable]$Env = @{}, [hashtable]$Extra = @{}) {
        Send-Event $Dir (@{ hook_event_name = 'UserPromptSubmit'; session_id = $Session; prompt_id = $Prompt; prompt = $Text } + $Extra) $Env
    }

    function Send-Skill([string]$Dir, [string]$Skill = 'ponder', [string]$Prompt = 'p1', [string]$Session = 's1', [hashtable]$Env = @{}, [hashtable]$Extra = @{}) {
        Send-Event $Dir (@{ hook_event_name = 'PostToolUse'; session_id = $Session; prompt_id = $Prompt; tool_name = 'Skill'; tool_input = @{ skill = $Skill } } + $Extra) $Env
    }

    function Send-Stop([string]$Dir, [string]$Answer, [string]$Prompt = 'p1', [string]$Session = 's1') {
        Send-Event $Dir @{ hook_event_name = 'Stop'; session_id = $Session; prompt_id = $Prompt; stop_hook_active = $false; last_assistant_message = $Answer }
    }

    function Get-Rows([string]$Dir, [string]$Event) {
        $file = Join-Path $Dir 'log.jsonl'
        if (-not (Test-Path -LiteralPath $file)) { return }
        Get-Content -LiteralPath $file | ForEach-Object { $_ | ConvertFrom-Json -AsHashtable -DateKind String } |
            Where-Object { -not $Event -or $_.event -eq $Event }
    }

    # Calls one exported function and returns what it gives, as JSON.
    function Invoke-Export([string]$Call, [string[]]$Arguments = @()) {
        $js = "const p = require(process.argv[1]); const a = process.argv.slice(2); process.stdout.write(JSON.stringify($Call))"
        & node -e $js $script:Hook @Arguments
    }
}

Describe 'ponder hook: which messages get the reminder' {
    BeforeEach { $script:Dir = New-PonderDir }

    It 'gives an 8-word open-ended message the reminder' {
        $r = Send-Message $Dir 'Plan a small herb garden for my balcony'
        $o = ($r.Out | ConvertFrom-Json).hookSpecificOutput
        $o.hookEventName | Should -Be 'UserPromptSubmit'
        $o.additionalContext | Should -BeExactly 'Open-ended requests in this setup (research, design, planning, a non-trivial build, choosing an approach) go through the `ponder` skill before other work. Replies, answers, status questions and direct instructions are handled directly.'
        $row = @(Get-Rows $Dir)
        $row.Count | Should -Be 1
        $row[0].event | Should -Be 'message'
        $row[0].session | Should -Be 's1'
        $row[0].prompt | Should -Be 'p1'
        $row[0].reminded | Should -BeTrue
        $row[0].version | Should -Match '^[0-9a-f]{8}$'
        $row[0].Contains('skip') | Should -BeFalse
        [DateTimeOffset]::Parse($row[0].at) | Should -BeGreaterThan ([DateTimeOffset]::UtcNow.AddMinutes(-5))
    }

    It 'gives <Name> the reminder' -ForEach @(
        @{ Name = 'a long message'; Text = ('Compare three ways to heat a greenhouse through the winter. ' * 60) }
        @{ Name = 'a reply word with more behind it'; Text = 'yes, and design the kitchen layout too' }
        @{ Name = 'a message that only mentions a notice'; Text = 'Explain what a <task-notification> is' }
        @{ Name = 'hook feedback named below the first line'; Text = "Study this output`nStop hook feedback:" }
    ) {
        (Send-Message $Dir $Text).Out | Should -Match 'additionalContext'
        (Get-Rows $Dir).reminded | Should -BeTrue
    }

    It 'skips <Name> as <Reason>' -ForEach @(
        @{ Name = 'an empty message'; Reason = 'empty'; Text = '' }
        @{ Name = 'blank space'; Reason = 'empty'; Text = " `n " }
        @{ Name = 'a slash command'; Reason = 'command'; Text = '/compact' }
        @{ Name = 'a memory line'; Reason = 'command'; Text = '# keep the shed key on the hook' }
        @{ Name = 'a shell line'; Reason = 'command'; Text = '!ls' }
        @{ Name = 'a task notice'; Reason = 'notice'; Text = '<task-notification><task-id>1</task-id></task-notification>' }
        @{ Name = 'an agent message'; Reason = 'notice'; Text = '<agent-message from="gardener">done</agent-message>' }
        @{ Name = 'a system notice'; Reason = 'notice'; Text = '[SYSTEM NOTIFICATION - NOT USER INPUT] ready' }
        @{ Name = 'a hand-back'; Reason = 'notice'; Text = '[Subagent hand-back] finished' }
        @{ Name = 'a message from another session'; Reason = 'notice'; Text = 'Another Claude session sent a message: hello' }
        @{ Name = 'a continued session'; Reason = 'notice'; Text = 'This session is being continued from a previous conversation that ran out of room.' }
        @{ Name = 'hook feedback'; Reason = 'notice'; Text = "Stop hook feedback:`r`nPlan the next greenhouse" }
    ) {
        (Send-Message $Dir $Text).Out | Should -BeNullOrEmpty
        $row = @(Get-Rows $Dir)
        $row.Count | Should -Be 1
        $row[0].skip | Should -Be $Reason
        $row[0].reminded | Should -BeFalse
    }

    It 'treats every plain reply as a reply, whatever its case and end punctuation' {
        $replies = 'yes', 'yep', 'yeah', 'y', 'no', 'nope', 'n', 'ok', 'okay', 'k', 'sure', 'go', 'go ahead', 'continue',
            'proceed', 'do it', 'done', 'correct', 'right', 'thanks', 'thank you', 'great', 'good', 'perfect', 'got it',
            'never mind', 'stop', 'pause', 'halt', 'wait'
        $texts = $replies + @($replies | ForEach-Object { ' ' + $_.ToUpperInvariant() + '!. ' })
        $found = Invoke-Export 'a.map((prompt) => p.skipReason({ prompt }, {}))' $texts | ConvertFrom-Json
        $found.Count | Should -Be 60
        @($found | Where-Object { $_ -ne 'reply' }) | Should -BeNullOrEmpty
    }

    It 'PONDER_REMIND=<Value> decides over the constant, and the row says what happened' -ForEach @(
        @{ Value = '0'; Reminded = $false }
        @{ Value = '1'; Reminded = $true }
    ) {
        $r = Send-Message $Dir 'Design a reading corner for a hallway' -Env @{ PONDER_REMIND = $Value }
        [bool]$r.Out | Should -Be $Reminded
        $row = Get-Rows $Dir
        $row.reminded | Should -Be $Reminded
        $row.Contains('skip') | Should -BeFalse
    }

    It 'reminds when PONDER_REMIND is not set' {
        (Send-Message $Dir 'Design a reading corner for a hallway' -Env @{ PONDER_REMIND = $null }).Out | Should -Match 'additionalContext'
    }

    It 'does nothing in a headless run (<Entry>) unless PONDER_TEST=1' -ForEach @(@{ Entry = 'sdk-cli' }, @{ Entry = 'sdk-py' }) {
        $text = 'Design a reading corner for a hallway'
        (Send-Message $Dir $text -Env @{ CLAUDE_CODE_ENTRYPOINT = $Entry }).Out | Should -BeNullOrEmpty
        (Send-Skill $Dir -Env @{ CLAUDE_CODE_ENTRYPOINT = $Entry }).Out | Should -BeNullOrEmpty
        Test-Path -LiteralPath $Dir | Should -BeFalse
        (Send-Message $Dir $text -Env @{ CLAUDE_CODE_ENTRYPOINT = $Entry; PONDER_TEST = '1' }).Out | Should -Match 'additionalContext'
        @(Get-Rows $Dir message).Count | Should -Be 1
    }
}

Describe 'ponder hook: the log' {
    BeforeEach { $script:Dir = New-PonderDir }

    It 'holds no part of a message' {
        $words = 'Marmalade', 'zeppelin', 'quokka', 'trellis'
        $text = "Design a $($words -join ' ') for the attic"
        Send-Message $Dir $text | Out-Null
        Send-Message $Dir "/ponder $text" | Out-Null
        Send-Skill $Dir -Extra @{ tool_response = @{ note = $text } } | Out-Null
        Send-Stop $Dir "Here is the $text" | Out-Null
        $log = Get-Content -Raw (Join-Path $Dir 'log.jsonl')
        @(Get-Rows $Dir).Count | Should -Be 4
        foreach ($word in $words + 'attic') { $log | Should -Not -Match $word }
    }

    It 'counts a run Claude started, and no other skill' {
        Send-Skill $Dir 'zebra' | Out-Null
        (Send-Skill $Dir).Out | Should -BeNullOrEmpty
        $rows = @(Get-Rows $Dir)
        $rows.Count | Should -Be 1
        $rows[0].event | Should -Be 'ran'
        $rows[0].via | Should -Be 'claude'
        $rows[0].Contains('agent') | Should -BeFalse
    }

    It 'counts typed <Text> as a run: <Counts>' -ForEach @(
        @{ Text = '/ponder'; Counts = $true }
        @{ Text = '/ponder plan a picnic'; Counts = $true }
        @{ Text = "/ponder`nplan a picnic"; Counts = $true }
        @{ Text = '/ponderous plan'; Counts = $false }
        @{ Text = 'try /ponder on this'; Counts = $false }
    ) {
        Send-Message $Dir $Text | Out-Null
        @(Get-Rows $Dir message).Count | Should -Be 1
        $ran = @(Get-Rows $Dir ran)
        $ran.Count | Should -Be ([int]$Counts)
        if ($Counts) { $ran[0].via | Should -Be 'typed' }
    }

    It 'marks a run inside an agent, and logs and prints nothing else there' {
        $agent = @{ agent_id = 'a1'; agent_type = 'general-purpose' }
        (Send-Message $Dir 'Design a reading corner for a hallway' -Extra $agent).Out | Should -BeNullOrEmpty
        (Send-Message $Dir '/ponder plan a picnic' -Extra $agent).Out | Should -BeNullOrEmpty
        @(Get-Rows $Dir message).Count | Should -Be 0
        (Send-Skill $Dir -Extra $agent).Out | Should -BeNullOrEmpty
        $claude = @(Get-Rows $Dir ran | Where-Object { $_.via -eq 'claude' })
        $claude.Count | Should -Be 1
        $claude[0].agent | Should -BeTrue
        @(Get-Rows $Dir ran | Where-Object { -not $_.Contains('agent') }).Count | Should -Be 0
    }
}

Describe 'ponder hook: stretches' {
    BeforeEach {
        $script:Dir = New-PonderDir
        $script:Line = 'Stretch: added a frost chart, because the beds must survive April.'
    }

    It 'logs one under the run''s prompt when a notice came between, and once only' {
        Send-Message $Dir 'Plan the vegetable beds' 'A' | Out-Null
        Send-Skill $Dir -Prompt 'A' | Out-Null
        Send-Message $Dir '<task-notification>done</task-notification>' 'B' | Out-Null
        1..2 | ForEach-Object { (Send-Stop $Dir "The plan.`r`n`r`n$Line`r`n" 'B').Out | Should -BeNullOrEmpty }
        $rows = @(Get-Rows $Dir stretch)
        $rows.Count | Should -Be 1
        $rows[0].prompt | Should -Be 'A'
        $rows[0].text | Should -BeExactly $Line
    }

    It 'logs one after a typed /ponder' {
        Send-Message $Dir '/ponder plan the vegetable beds' 'A' | Out-Null
        Send-Stop $Dir "The plan.`n$Line" 'A' | Out-Null
        (Get-Rows $Dir stretch).prompt | Should -Be 'A'
    }

    It 'logs each different line' {
        Send-Skill $Dir -Prompt 'A' | Out-Null
        Send-Stop $Dir "$Line`nStretch: tested the soil, because it was free.`nA Stretch: in a sentence" 'A' | Out-Null
        @(Get-Rows $Dir stretch).Count | Should -Be 2
    }

    It 'logs none when a new typed message came between' {
        Send-Skill $Dir -Prompt 'A' | Out-Null
        Send-Message $Dir 'Now choose a paint colour' 'B' | Out-Null
        Send-Stop $Dir $Line 'B' | Out-Null
        @(Get-Rows $Dir stretch).Count | Should -Be 0
    }

    It 'logs none for <Name>' -ForEach @(
        @{ Name = 'a session without a run'; Session = 's2'; Extra = @{} }
        @{ Name = 'a run inside an agent'; Session = 's1'; Extra = @{ agent_id = 'a1' } }
    ) {
        Send-Skill $Dir -Session $Session -Prompt 'A' -Extra $Extra | Out-Null
        Send-Stop $Dir $Line 'A' | Out-Null
        @(Get-Rows $Dir ran).Count | Should -Be 1
        @(Get-Rows $Dir stretch).Count | Should -Be 0
    }

    It 'reads past a broken line in the log' {
        Send-Skill $Dir -Prompt 'A' | Out-Null
        [IO.File]::AppendAllText((Join-Path $Dir 'log.jsonl'), "{broken`nnull`n")
        Send-Stop $Dir $Line 'A' | Out-Null
        Get-Content -Raw (Join-Path $Dir 'log.jsonl') | Should -Match '"event":"stretch"'
    }
}

Describe 'ponder hook: faults' {
    BeforeEach { $script:Dir = New-PonderDir }

    It 'is silent on <Name>' -ForEach @(
        @{ Name = 'no input'; Raw = '' }
        @{ Name = 'bad JSON'; Raw = '{"hook_event_name":' }
        @{ Name = 'null'; Raw = 'null' }
        @{ Name = 'an unknown event'; Raw = '{"hook_event_name":"Other","session_id":"s","prompt_id":"p"}' }
        @{ Name = 'a message event with no message'; Raw = '{"hook_event_name":"UserPromptSubmit","session_id":"s","prompt_id":"p"}' }
        @{ Name = 'a message event with no session'; Raw = '{"hook_event_name":"UserPromptSubmit","prompt_id":"p","prompt":"Plan a picnic"}' }
        @{ Name = 'a message event with no prompt id'; Raw = '{"hook_event_name":"UserPromptSubmit","session_id":"s","prompt":"Plan a picnic"}' }
        @{ Name = 'a tool event with no input'; Raw = '{"hook_event_name":"PostToolUse","session_id":"s","prompt_id":"p","tool_name":"Skill"}' }
        @{ Name = 'a stop event with no answer'; Raw = '{"hook_event_name":"Stop","session_id":"s","prompt_id":"p"}' }
    ) {
        $r = Invoke-Raw $Dir $Raw
        $r.Code | Should -Be 0
        $r.Out | Should -BeNullOrEmpty
        $r.Err | Should -BeNullOrEmpty
        Test-Path -LiteralPath $Dir | Should -BeFalse
    }

    It 'still reminds, and stays quiet otherwise, when the data folder cannot be written' {
        [IO.File]::WriteAllText($Dir, 'a file where the folder should be')
        (Send-Message $Dir 'Plan a small herb garden').Out | Should -Match 'additionalContext'
        (Send-Skill $Dir).Out | Should -BeNullOrEmpty
        (Send-Stop $Dir 'Stretch: a, because b.').Out | Should -BeNullOrEmpty
    }
}

Describe 'ponder.cjs as a module' {
    It 'exports its functions and does nothing else when loaded' {
        Invoke-Export 'Object.keys(p).sort()' | Should -Be '["dataDir","ponderVersion","remindersOn","skipReason"]'
    }

    It 'keeps its data in PONDER_DIR, else under the home folder' {
        Invoke-WithEnv @{ PONDER_DIR = 'C:/elsewhere' } { Invoke-Export 'p.dataDir()' } | Should -Be '"C:/elsewhere"'
        $default = Invoke-WithEnv @{ PONDER_DIR = $null } { Invoke-Export 'p.dataDir()' } | ConvertFrom-Json
        $default | Should -Be (Join-Path $HOME '.claude' 'ponder')
    }

    It 'gives a version that follows the skill and the hook, and nothing else in the tree' {
        $tree = Join-Path $TestDrive 'tree'
        New-Item -ItemType Directory -Force -Path (Join-Path $tree 'skills' 'ponder'), (Join-Path $tree 'hooks') | Out-Null
        $skill = Join-Path $tree 'skills' 'ponder' 'SKILL.md'
        Copy-Item (Join-Path $HomeProfile 'skills' 'ponder' 'SKILL.md') $skill
        Copy-Item $Hook (Join-Path $tree 'hooks' 'ponder.cjs')
        $version = { Invoke-Export 'p.ponderVersion(a[0])' @($tree) | ConvertFrom-Json }
        $first = & $version
        $first | Should -Match '^[0-9a-f]{8}$'
        $first | Should -Be (Invoke-Export 'p.ponderVersion(a[0])' @($HomeProfile) | ConvertFrom-Json)
        [IO.File]::WriteAllText((Join-Path $tree 'skills' 'ponder' 'reference.md'), 'x')
        & $version | Should -Be $first
        [IO.File]::AppendAllText($skill, 'x')
        $second = & $version
        $second | Should -Not -Be $first
        [IO.File]::AppendAllText((Join-Path $tree 'hooks' 'ponder.cjs'), '// x')
        & $version | Should -Not -Be $second
    }
}
