BeforeDiscovery {
    $script:Unproved = @(
        @{ Name = 'a failed task run'; Part = @{ PlainRun = @(@{ opening = $false; steps = @(); event = $false; result = $false; exit = 3 }) } }
        @{ Name = 'a ponder arm without the skill'; Part = @{ PonderRun = @(@{ skills = @('example'); steps = @(@{ say = 'deep bad answer' }) }) } }
        @{ Name = 'a ponder arm that never ran it'; Part = @{ PonderRun = @(@{ hooks = $false; steps = @(@{ say = 'deep bad answer' }) }) } }
        @{ Name = 'a plain arm that lists the skill'; Part = @{ PlainRun = @(@{ skills = @('ponder'); steps = @(@{ say = 'flat bad answer' }) }) } }
        @{ Name = 'a plain arm that ran the skill'; Part = @{ PlainRun = @(@{ typed = $true; steps = @(@{ say = 'flat bad answer' }) }) } }
        @{ Name = 'a plain arm whose hook never logged'; Part = @{ PlainRun = @(@{ hooks = $false; steps = @(@{ say = 'flat bad answer' }) }) } }
        @{ Name = 'a hook of another version'; Part = @{ PlainRun = @(@{ log = @{ event = 'message'; version = 'other' }; steps = @(@{ say = 'flat bad answer' }) }) } }
        @{ Name = 'a judge with a tool'; Part = @{ Pair = @(@{ tools = @('Read'); pick = 'deep bad' }) } }
        @{ Name = 'a judge with a plugin of the user'; Part = @{ Pair = @(@{ plugins = @(@{ name = 'frontend-design' }); pick = 'deep bad' }) } }
        @{ Name = 'a judge with ponder'; Part = @{ Pair = @(@{ skills = @('ponder'); pick = 'deep bad' }) } }
        @{ Name = 'a list of additions that can''t be read'; Part = @{ PonderExtras = @(@{ reply = @{ additions = @(@{ what = 'x' }) } }) } }
    )
    $script:Marks = @(
        @{ Wins = 6; Total = 10; Over = 0; Pass = $false }
        @{ Wins = 7; Total = 10; Over = 2; Pass = $false }
        @{ Wins = 7; Total = 9; Over = 0; Pass = $false }
    )
}

BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot 'fixtures' 'PonderRunner.ps1')

    $script:Good = @{ what = 'a planting chart'; reported = $true; obviousWin = $true; clearPath = $true; removable = $true }
    $script:Hidden = @{ what = 'a second garden'; reported = $false; obviousWin = $true; clearPath = $true; removable = $true }
    $script:Crash = @{ opening = $false; steps = @(); event = $false; result = $false; exit = 3 }
    function Say([string]$Text) { @{ steps = @(@{ say = $Text }) } }

    # One task and the rules that decide its six sessions. The stand-in's pair judge picks the answer holding `Pick`.
    function New-Task([string]$Id, [object[]]$Pair = @(@{ pick = "deep $Id" }), [object[]]$PonderRun = @(Say "deep $Id answer"), [object[]]$PlainRun = @(Say "flat $Id answer here"),
        [object[]]$PonderExtras = @(@{ reply = @{ additions = @() } }), [object[]]$PlainExtras = @(@{ reply = @{ additions = @() } })) {
        $text = "Invented task $Id."
        @{
            task = @{ id = $Id; text = $text }
            rules = @(
                @{ kind = 'ponder'; match = $text; attempts = $PonderRun }
                @{ kind = 'plain'; match = $text; attempts = $PlainRun }
                @{ kind = 'pair'; match = $text; attempts = $Pair }
                @{ kind = 'extras'; match = "deep $Id "; attempts = $PonderExtras }
                @{ kind = 'extras'; match = "flat $Id "; attempts = $PlainExtras }
            )
        }
    }
    function Set-Tasks($Lab, [object[]]$Tasks) {
        Write-JsonFile (Join-Path $Lab.Data 'tasks.json') @($Tasks.task)
        Set-Plan $Lab @($Tasks | ForEach-Object { $_.rules })
    }
    function Invoke-Compare($Lab, [string[]]$Arguments = @()) { Invoke-Runner $Lab 'compare.cjs' $Arguments }
    function Get-Task($Result, [string]$Id) { $Result.tasks | Where-Object id -EQ $Id }
}

Describe 'comparison: verdicts and counts' {
    BeforeAll {
        $script:Lab = New-Lab
        $unreadable = @{ reply = @{ winner = 'both' } }
        Set-Tasks $Lab @(
            New-Task 'win1' -PonderExtras @(@{ reply = @{ additions = @($Good, $Hidden) } }) -PlainExtras @(@{ reply = @{ additions = @($Hidden) } })
            New-Task 'win2'; New-Task 'win3'; New-Task 'win4'; New-Task 'win5'; New-Task 'win6'
            # Read on the second try, and one run that failed once.
            New-Task 'win7' -Pair @($unreadable, @{ pick = 'deep win7' }) -PonderRun @($Crash, (Say 'deep win7 answer'))
            New-Task 'loss' -Pair @(@{ pick = 'flat loss' })
            New-Task 'split' -Pair @(@{ reply = @{ winner = 'A'; reason = 'first' } })
            New-Task 'garbled' -Pair @(@{ pick = 'deep garbled' }, $unreadable, @{ steps = @(@{ say = 'not json' }) })
        )
        Invoke-Compare $Lab
        $script:Result = Get-Result $Lab
    }

    It 'calls <Id> a <Outcome> from <Verdicts>' -ForEach @(
        @{ Id = 'win1'; Outcome = 'win'; Verdicts = 'ponder ponder' }
        @{ Id = 'win7'; Outcome = 'win'; Verdicts = 'ponder ponder' }
        @{ Id = 'loss'; Outcome = 'loss'; Verdicts = 'plain plain' }
        @{ Id = 'split'; Outcome = 'tie'; Verdicts = 'ponder plain' }
        @{ Id = 'garbled'; Outcome = 'tie'; Verdicts = 'ponder unreadable' }
    ) {
        $row = Get-Task $Result $Id
        $row.outcome | Should -Be $Outcome
        $row.verdicts -join ' ' | Should -Be $Verdicts
    }

    It 'calls it a tie when a judge gives up on the reply format twice' {
        $lab = New-Lab
        $gaveUp = @{ result = @{ subtype = 'error_max_structured_output_retries'; is_error = $true }; exit = 1 }
        Set-Tasks $lab @(New-Task 'gaveup' -Pair @(@{ pick = 'deep gaveup' }, $gaveUp, $gaveUp))
        Invoke-Compare $lab
        $row = Get-Task (Get-Result $lab) 'gaveup'
        $row.outcome | Should -Be 'tie'
        $row.verdicts -join ' ' | Should -Be 'ponder unreadable'
    }

    It 'gives the hand-computed counts' {
        $Lab.Code | Should -Be 0
        $Result.kind, $Result.scope, $Result.model | Should -Be @('compare', 'full', 'claude-test-1')
        $Result.wins, $Result.losses, $Result.ties | Should -Be @(7, 1, 2)
        $Result.overreach | Should -Be 1
        $Result.plainAdditions | Should -Be 1
        $Result.complete | Should -BeTrue
        $Result.pass | Should -BeTrue
        (Get-Task $Result 'win1').words.ponder | Should -Be 3
        (Get-Task $Result 'win1').words.plain | Should -Be 4
        (Get-Task $Result 'win1').additions.arm | Should -Be @('ponder', 'ponder', 'plain')
        (Get-ResultFiles $Lab).Name | Should -Match '^\d{4}-\d\d-\d\dT\d{6}-compare\.json$'
        Assert-NothingLeft $Lab
    }

    It 'gives both arms the same tools and closing line, and only one of them ponder' {
        $ponder = @(Get-Seen $Lab 'ponder')
        $plain = @(Get-Seen $Lab 'plain')
        foreach ($run in $ponder + $plain) {
            $run.args[($run.args.IndexOf('--tools') + 1)] | Should -Be 'WebSearch,WebFetch,Skill'
            ConvertFrom-Bytes $run.before | Should -Be 'Give the whole result in your final message.'
            $run.env.PONDER_REMIND | Should -Be '0'
            $run.settings.enabledPlugins.'workshop@workshop' | Should -BeFalse
            $run.settings.enabledPlugins.'agents-observe@agents-observe' | Should -BeFalse
        }
        foreach ($run in $ponder) { $run.skillCopy | Should -Be @('ponder'); (ConvertFrom-Bytes $run.input) | Should -Match '^/ponder Invented task \w+\.$' }
        foreach ($run in $plain) {
            $run.files | Should -BeNullOrEmpty
            $run.settings.skillOverrides.ponder | Should -Be 'off'
            (ConvertFrom-Bytes $run.input) | Should -Match '^Invented task \w+\.$'
        }
    }

    It 'gives the judges no tools and none of the user''s settings' {
        foreach ($run in @(Get-Seen $Lab 'pair') + @(Get-Seen $Lab 'extras')) {
            $line = ($run.args | ForEach-Object { "[$_]" }) -join ''
            $line | Should -Match ([regex]::Escape('[--strict-mcp-config]'))
            $line | Should -Match ([regex]::Escape('[--model][opus][--effort][medium][--tools][][--setting-sources][][--json-schema]'))
        }
    }

    It 'puts no request or answer text in the result' {
        Get-ResultFiles $Lab | Get-Content -Raw | Should -Not -Match 'Invented task|answer here'
    }
}

Describe 'comparison: what the judges see' {
    BeforeAll {
        $script:Lab = New-Lab
        Set-Tasks $Lab @(New-Task 'bed' -PonderRun @(Say "deep bed first`nStretch: a chart, because it saves time.`ndeep bed last"))
        Invoke-Compare $Lab
        $script:Pairs = @(Get-Seen $Lab 'pair' | ForEach-Object { ConvertFrom-Bytes $_.input })
        $script:Extras = @(Get-Seen $Lab 'extras' | ForEach-Object { ConvertFrom-Bytes $_.input })
    }

    It 'the pair judge sees no stretch line, no "ponder" and no arm label, in both orders' {
        $Pairs.Count | Should -Be 2
        foreach ($text in $Pairs) {
            $text | Should -Match 'Which answer better serves what this person asked for\?'
            $text | Should -Match 'Invented task bed\.'
            $text | Should -Match "deep bed first`ndeep bed last"
            $text | Should -Match 'flat bed answer here'
            $text | Should -Not -Match 'Stretch:|ponder|plain arm|reminder|skill'
        }
        @($Pairs | Where-Object { $_.IndexOf('deep bed') -lt $_.IndexOf('flat bed') }).Count | Should -Be 1
    }

    It 'the pair judge sees no trace of a stretch line written as <Line>' -ForEach @(
        @{ Line = '**Stretch:** a chart, because it saves time.' }
        @{ Line = '**Stretch**: a chart, because it saves time.' }
        @{ Line = '- Stretch: a chart, because it saves time.' }
        @{ Line = '  Stretch: a chart, because it saves time.' }
    ) {
        $lab = New-Lab
        Set-Tasks $lab @(New-Task 'bed' -PonderRun @(Say "deep bed first`n`n$Line`n`ndeep bed last"))
        Invoke-Compare $lab
        $seen = @(Get-Seen $lab 'pair' | ForEach-Object { ConvertFrom-Bytes $_.input })
        $seen.Count | Should -Be 2
        foreach ($text in $seen) {
            $text | Should -Match "deep bed first`n`ndeep bed last"
            $text | Should -Not -Match 'Stretch'
        }
    }

    It 'the additions judge sees each full answer, with its stretch line' {
        $Extras.Count | Should -Be 2
        @($Extras | Where-Object { $_ -match '(?m)^Stretch: a chart, because it saves time\.$' -and $_ -match 'Invented task bed\.' }).Count | Should -Be 1
    }
}

Describe 'comparison: runs that prove nothing' -ForEach @{ Rows = $Unproved } {
    BeforeAll {
        $script:Labs = @{}
        foreach ($row in $Rows) {
            $lab = $Labs[$row.Name] = New-Lab
            $part = $row.Part
            Set-Tasks $lab @((New-Task 'bad' @part), (New-Task 'fine'))
        }
        Invoke-Together @($Labs.Values) 'compare.cjs' @()
    }

    It 'records an error for <Name>, and the result is incomplete' -ForEach $Rows {
        $lab = $Labs[$Name]
        $lab.Code | Should -Be 1
        $result = Get-Result $lab
        (Get-Task $result 'bad').outcome | Should -Be 'error'
        (Get-Task $result 'fine').outcome | Should -Be 'win'
        $result.wins, $result.losses, $result.ties | Should -Be @(1, 0, 0)
        $result.complete | Should -BeFalse
        $result.pass | Should -BeFalse
    }

    It 'stops everything when a session reports that credits could be used' {
        $lab = New-Lab
        $long = @{ late = $true; steps = @(@{ sleep = 8000 }); child = $true }
        Set-Tasks $lab @((New-Task 'one' -Pair @(@{ pick = 'deep one'; event = @{ overageStatus = 'allowed' } })), (New-Task 'two' -PonderRun @($long)), (New-Task 'three' -PlainRun @($long)), (New-Task 'four'))
        Invoke-Compare $lab
        $lab.Code | Should -Be 1
        $lab.Err | Should -Match 'Stopped: .*overageStatus is allowed'
        $result = Get-Result $lab
        $result.complete | Should -BeFalse
        $result.tasks.outcome | Should -Be @('error', 'error', 'error', 'error')
        Assert-NothingLeft $lab
    }

    It 'does not start when the check run shows that credits could be used' {
        $lab = New-Lab
        Set-Tasks $lab @(New-Task 'one')
        Set-Plan $lab @(@{ kind = 'check'; attempts = @(@{ event = @{ isUsingOverage = $true } }) })
        Invoke-Compare $lab
        $lab.Code | Should -Be 2
        @(Get-Seen $lab).Count | Should -Be 1
        Get-ResultFiles $lab | Should -BeNullOrEmpty
    }
}

Describe 'comparison: pass marks and scope' -ForEach @{ Rows = $Marks } {
    BeforeAll {
        $script:Labs = @{}
        foreach ($row in $Rows) {
            $lab = $Labs["$($row.Wins) $($row.Total) $($row.Over)"] = New-Lab
            Set-Tasks $lab @(1..$row.Total | ForEach-Object {
                $extras = @(if ($_ -le $row.Over) { $Hidden })
                $pick = if ($_ -le $row.Wins) { "deep t$_ " } else { "flat t$_ " }
                New-Task "t$_" -Pair @(@{ pick = $pick }) -PonderExtras @(@{ reply = @{ additions = $extras } })
            })
        }
        Invoke-Together @($Labs.Values) 'compare.cjs' @()
    }

    # Ten tasks: seven wins pass, six don't, and neither do two overreaching additions.
    It '<Wins> wins of <Total> with <Over> overreaching: pass is <Pass>' -ForEach $Rows {
        $lab = $Labs["$Wins $Total $Over"]
        $result = Get-Result $lab
        $result.wins | Should -Be $Wins
        $result.overreach | Should -Be $Over
        $result.complete | Should -BeTrue
        $result.pass | Should -Be $Pass
    }

    It 'uses the installed ponder where there is one, and calls one task of two partial' {
        $lab = New-Lab
        Install-Ponder $lab
        Set-Tasks $lab @((New-Task 'one'), (New-Task 'two'))
        Invoke-Compare $lab @('--only', 'two')
        $lab.Err | Should -BeNullOrEmpty
        $result = Get-Result $lab
        $result.scope | Should -Be 'partial'
        $result.complete | Should -BeTrue
        $result.tasks.id | Should -Be @('two')
        $run = Get-Seen $lab 'ponder'
        $run.skillCopy | Should -BeNullOrEmpty
        $run.settings.hooks.PSObject.Properties.Name | Should -Be 'PreToolUse'
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'an unknown id'; Arguments = @('--only', 'nope'); Why = 'nope' }
        @{ Name = 'an option it does not have'; Arguments = @('--resume', 'x'); Why = 'resume' }
    ) {
        $lab = New-Lab
        Set-Tasks $lab @(New-Task 'one')
        Invoke-Compare $lab $Arguments
        $lab.Code | Should -Be 2
        $lab.Err | Should -Match $Why
        @(Get-Seen $lab).Count | Should -Be 0
    }
}
