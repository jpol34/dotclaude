BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Scrub.ps1')
    $script:RealRepo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

    # Fixtures are assembled at runtime so this file never matches a rule itself.
    $script:Fixtures = [ordered]@{
        'github-token'       = 'gh' + 'p_' + ('a1B2' * 9)
        'github-pat'         = 'github' + '_pat_' + '11ABCDEFG0'
        'anthropic-key'      = 'sk' + '-ant-' + 'api03-xyz'
        'generic-sk'         = 'sk' + '-' + ('Ab1' * 8)
        'aws-access-key'     = 'AKIA' + ('Q' * 16)
        'slack-token'        = 'xo' + 'xb-' + '1234-abcd'
        'google-api-key'     = 'AI' + 'za' + ('Bc_9-' * 7)
        'twilio-sid'         = 'A' + 'C' + ('0f' * 16)
        'private-key'        = ('-' * 5) + 'BEGIN RSA ' + 'PRIVATE' + ' KEY' + ('-' * 5)
        'url-credentials'    = 'https:' + '//' + 'alice' + ':' + 'hunter2' + '@' + 'example.com/x'
        'bearer-token'       = 'Authorization: ' + 'Bear' + 'er ' + ('abc.DEF_12-' * 2)
        'keyword-assignment' = 'pass' + 'word' + ' = ' + "'" + ('Zq9_' * 4) + "'"
    }

    function New-TestRepo {
        param([string]$Name = ('repo' + [guid]::NewGuid().ToString('N').Substring(0, 8)))
        $path = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path $path | Out-Null
        git -C $path init -q -b main 2>&1 | Out-Null
        git -C $path config user.email 'test@example.invalid'
        git -C $path config user.name 'Test'
        git -C $path config commit.gpgsign false
        git -C $path config core.autocrlf false
        $path
    }

    function Add-TestCommit {
        param([string]$Repo, [hashtable]$Files, [string]$Message = 'test commit')
        foreach ($rel in $Files.Keys) {
            $full = Join-Path $Repo $rel
            New-Item -ItemType Directory -Force -Path (Split-Path $full) | Out-Null
            [IO.File]::WriteAllText($full, $Files[$rel])
            git -C $Repo add -- $rel
        }
        $msgFile = Join-Path $TestDrive ('msg-' + [guid]::NewGuid().ToString('N') + '.txt')
        [IO.File]::WriteAllText($msgFile, $Message)
        git -C $Repo commit -q --allow-empty -F $msgFile 2>&1 | Out-Null
    }

    function New-LocalDir {
        param([string[]]$Lines)
        $dir = Join-Path $TestDrive ('local' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $dir | Out-Null
        if ($null -ne $Lines) {
            [IO.File]::WriteAllText((Join-Path $dir 'scrub.txt'), ($Lines -join "`n"))
        }
        $dir
    }

    function Get-FindingsText {
        param($Result)
        ($Result.Findings | ForEach-Object { $_.Values -join '|' }) -join "`n"
    }
}

Describe 'Get-ScrubLineRules' {
    It 'flags <_> with its rule' -ForEach @(
        'github-token', 'github-pat', 'anthropic-key', 'generic-sk', 'aws-access-key', 'slack-token',
        'google-api-key', 'twilio-sid', 'private-key', 'url-credentials', 'bearer-token', 'keyword-assignment'
    ) {
        $line = 'prefix ' + $Fixtures[$_] + ' suffix'
        Get-ScrubLineRules -Line $line -Rules (Get-ScrubRules) | Should -Contain $_
    }

    It 'flags a keyword assignment in a JSON-quoted key' {
        $line = '    "MY_API' + '_KEY": "' + 'key_' + ('a1B2' * 6) + '",'
        Get-ScrubLineRules -Line $line -Rules (Get-ScrubRules) | Should -Contain 'keyword-assignment'
    }

    It 'covers every generic rule with a fixture' {
        (Get-ScrubRules).Name | Sort-Object | Should -Be ($Fixtures.Keys | Sort-Object)
    }

    It 'does not flag a strongbox placeholder' {
        $line = '"value": "{{strong' + 'box:' + $Fixtures['generic-sk'] + '}}"'
        Get-ScrubLineRules -Line $line -Rules (Get-ScrubRules) | Should -BeNullOrEmpty
    }

    It 'does not flag an environment reference' {
        $line = 'url = $' + '{' + $Fixtures['github-token'] + '}'
        Get-ScrubLineRules -Line $line -Rules (Get-ScrubRules) | Should -BeNullOrEmpty
    }

    It 'still flags a secret next to a placeholder' {
        $line = '{{strong' + 'box:name}} ' + $Fixtures['aws-access-key']
        Get-ScrubLineRules -Line $line -Rules (Get-ScrubRules) | Should -Contain 'aws-access-key'
    }

    It 'does not flag ordinary prose' {
        $line = 'Ask the user for a task-oriented summary of the github pull request.'
        Get-ScrubLineRules -Line $line -Rules (Get-ScrubRules) | Should -BeNullOrEmpty
    }
}

Describe 'Get-EmployerRules' {
    It 'matches literals case-insensitively and re: entries as regex' {
        $dir = New-LocalDir -Lines @(('Acme' + 'corp'), '', ('re:wid' + 'get-\d+'))
        $rules = Get-EmployerRules -LocalDir $dir
        $rules.Count | Should -Be 2
        Get-ScrubLineRules -Line ('at ACME' + 'CORP today') -Rules $rules | Should -Be 'employer-1'
        Get-ScrubLineRules -Line ('id wid' + 'get-42') -Rules $rules | Should -Be 'employer-3'
    }

    It 'returns nothing when scrub.txt is missing' {
        Get-EmployerRules -LocalDir (New-LocalDir) | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-Scrub over a commit range' {
    It 'passes a clean repo' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "hello`nworld`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home
        $r.Ok | Should -BeTrue
        $r.Findings.Count | Should -Be 0
    }

    It 'finds each generic rule in added file content with file and line' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'clean.txt' = "nothing`n" }
        $body = (@('line one') + @($Fixtures.Values)) -join "`n"
        Add-TestCommit -Repo $repo -Files @{ 'conf/leak.txt' = $body + "`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home
        $r.Ok | Should -BeFalse
        $i = 2
        foreach ($name in $Fixtures.Keys) {
            $hit = @($r.Findings | Where-Object { $_.Line -eq $i -and $_.Rule -eq $name })
            $hit.Count | Should -Be 1 -Because "rule $name on line $i"
            $hit[0].File | Should -Be 'conf/leak.txt'
            $i++
        }
    }

    It 'reports new-file line numbers for lines added to an existing file' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'f.txt' = "a`nb`nc`n" }
        Add-TestCommit -Repo $repo -Files @{ 'f.txt' = "a`nb`n" + $Fixtures['aws-access-key'] + "`nc`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home
        @($r.Findings).Count | Should -Be 1
        $r.Findings[0].File | Should -Be 'f.txt'
        $r.Findings[0].Line | Should -Be 3
        $r.Findings[0].Rule | Should -Be 'aws-access-key'
    }

    It 'ignores removed lines' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'f.txt' = $Fixtures['aws-access-key'] + "`nkeep`n" }
        Add-TestCommit -Repo $repo -Files @{ 'f.txt' = "keep`n" }
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home -Range 'HEAD~1..HEAD').Ok | Should -BeTrue
    }

    It 'scans only the outgoing range when an upstream exists' {
        $upstream = New-TestRepo
        Add-TestCommit -Repo $upstream -Files @{ 'old.txt' = $Fixtures['slack-token'] + "`n" }
        $clone = Join-Path $TestDrive ('clone' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        git clone -q $upstream $clone 2>&1 | Out-Null
        git -C $clone config user.email 'test@example.invalid'
        git -C $clone config user.name 'Test'
        git -C $clone config commit.gpgsign false
        git -C $clone config core.autocrlf false
        Add-TestCommit -Repo $clone -Files @{ 'new.txt' = "fine`n" }
        (Invoke-Scrub -Repo $clone -LocalDir (New-LocalDir) -Profile home).Ok | Should -BeTrue
        Add-TestCommit -Repo $clone -Files @{ 'new2.txt' = $Fixtures['google-api-key'] + "`n" }
        $r = Invoke-Scrub -Repo $clone -LocalDir (New-LocalDir) -Profile home
        @($r.Findings).Rule | Should -Be @('google-api-key')
        $r.Findings[0].File | Should -Be 'new2.txt'
    }

    It 'honours an explicit range' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = $Fixtures['generic-sk'] + "`n" }
        Add-TestCommit -Repo $repo -Files @{ 'b.txt' = "fine`n" }
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home -Range 'HEAD~1..HEAD').Ok | Should -BeTrue
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home).Ok | Should -BeFalse
    }

    It 'passes an empty repo with no commits' {
        $repo = New-TestRepo
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home).Ok | Should -BeTrue
    }

    It 'does not flag placeholders in committed files' {
        $repo = New-TestRepo
        $json = '{ "env": { "KEY": "{{strong' + 'box:' + $Fixtures['generic-sk'] + '}}", "B": "$' + '{' + $Fixtures['github-token'] + '}" } }'
        Add-TestCommit -Repo $repo -Files @{ 'mcp.json' = $json + "`n" }
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home).Ok | Should -BeTrue
    }
}

Describe 'Invoke-Scrub employer rules' {
    BeforeAll {
        $script:Employer = 'Initech' + 'Labs'
    }

    It 'catches an employer literal in a commit message without printing it' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" } -Message ("Fix thing`n`nfor the " + $Employer.ToLower() + ' team')
        $dir = New-LocalDir -Lines @($Employer)
        $r = Invoke-Scrub -Repo $repo -LocalDir $dir -Profile work
        $r.Ok | Should -BeFalse
        @($r.Findings).Count | Should -Be 1
        $f = $r.Findings[0]
        $f.Keys | Sort-Object | Should -Be @('File', 'Line', 'Rule')
        $f.File | Should -BeLike 'commit message *'
        $f.Line | Should -Be 3
        $f.Rule | Should -Be 'employer-1'
        Get-FindingsText $r | Should -Not -Match $Employer
    }

    It 'catches an employer regex in file content' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'n.md' = "x`nticket " + 'IT' + 'K-1234' + "`n" }
        $dir = New-LocalDir -Lines @('# note', ('re:I' + 'TK-\d{4}'))
        $r = Invoke-Scrub -Repo $repo -LocalDir $dir -Profile work
        @($r.Findings).Count | Should -Be 1
        $r.Findings[0].File | Should -Be 'n.md'
        $r.Findings[0].Line | Should -Be 2
        $r.Findings[0].Rule | Should -Be 'employer-2'
    }

    It 'refuses on work when scrub.txt is missing' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile work
        $r.Ok | Should -BeFalse
        @($r.Findings).Rule | Should -Contain 'employer-list-missing'
    }

    It 'refuses on work when scrub.txt has no entries' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir -Lines @('', '   ')) -Profile work
        $r.Ok | Should -BeFalse
        @($r.Findings).Rule | Should -Contain 'employer-list-missing'
    }

    It 'passes on home with no list and still applies generic rules' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "about $Employer`n" }
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home).Ok | Should -BeTrue
        Add-TestCommit -Repo $repo -Files @{ 'b.txt' = $Fixtures['twilio-sid'] + "`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home
        @($r.Findings).Rule | Should -Be @('twilio-sid')
    }
}

Describe 'Invoke-Scrub file paths' {
    BeforeAll {
        $script:PathEmployer = 'Initech' + 'Labs'
    }

    It 'flags an employer literal in an added path on work, naming the file at line 0' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" }
        $rel = 'profiles/work/skills/' + $PathEmployer.ToLower() + '-deploy/SKILL.md'
        Add-TestCommit -Repo $repo -Files @{ $rel = "neutral`n" }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir -Lines @($PathEmployer)) -Profile work
        @($r.Findings | ForEach-Object { '{0}:{1}:{2}' -f $_.File, $_.Line, $_.Rule }) | Should -Be @("${rel}:0:employer-1")
    }

    It 'flags a renamed path and an empty new file' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'notes/plain.md' = "neutral text`n" }
        $renamed = 'notes/' + $PathEmployer + '.md'
        git -C $repo mv notes/plain.md $renamed
        git -C $repo commit -q -m 'rename' 2>&1 | Out-Null
        $empty = 'x/' + $PathEmployer + '-empty.txt'
        Add-TestCommit -Repo $repo -Files @{ $empty = '' }
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir -Lines @($PathEmployer)) -Profile work -Range 'HEAD~2..HEAD'
        $files = @($r.Findings | Where-Object Line -EQ 0 | ForEach-Object File | Sort-Object)
        $files | Should -Be (@($renamed, $empty) | Sort-Object)
    }

    It 'does not flag a deleted path' {
        $repo = New-TestRepo
        $rel = 'old/' + $PathEmployer + '.md'
        Add-TestCommit -Repo $repo -Files @{ $rel = "x`n" }
        git -C $repo rm -q -- $rel
        git -C $repo commit -q -m 'drop' 2>&1 | Out-Null
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir -Lines @($PathEmployer)) -Profile work -Range 'HEAD~1..HEAD').Ok | Should -BeTrue
    }

    It 'flags a staged path' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" }
        $rel = 'skills/' + $PathEmployer + '/SKILL.md'
        New-Item -ItemType Directory -Force -Path (Split-Path (Join-Path $repo $rel)) | Out-Null
        [IO.File]::WriteAllText((Join-Path $repo $rel), "neutral`n")
        git -C $repo add -- $rel
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir -Lines @($PathEmployer)) -Profile work -Staged
        @($r.Findings | ForEach-Object { '{0}:{1}:{2}' -f $_.File, $_.Line, $_.Rule }) | Should -Be @("${rel}:0:employer-1")
    }
}

Describe 'Invoke-Scrub -Range forms' {
    It 'accepts a commit followed by --not --remotes and scans only commits on no remote' {
        $upstream = New-TestRepo
        Add-TestCommit -Repo $upstream -Files @{ 'old.txt' = $Fixtures['slack-token'] + "`n" }
        $clone = Join-Path $TestDrive ('clone' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        git clone -q $upstream $clone 2>&1 | Out-Null
        git -C $clone config user.email 'test@example.invalid'
        git -C $clone config user.name 'Test'
        git -C $clone config commit.gpgsign false
        Add-TestCommit -Repo $clone -Files @{ 'new.txt' = "fine`n" }
        $sha = (git -C $clone rev-parse HEAD).Trim()
        (Invoke-Scrub -Repo $clone -LocalDir (New-LocalDir) -Profile home -Range "$sha --not --remotes").Ok | Should -BeTrue
        Add-TestCommit -Repo $clone -Files @{ 'new2.txt' = $Fixtures['aws-access-key'] + "`n" }
        $sha = (git -C $clone rev-parse HEAD).Trim()
        @((Invoke-Scrub -Repo $clone -LocalDir (New-LocalDir) -Profile home -Range "$sha --not --remotes").Findings).Rule | Should -Be @('aws-access-key')
    }
}

Describe 'Invoke-Scrub -Staged' {
    It 'scans staged added lines and the draft message' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" }
        [IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "ok`n" + $Fixtures['bearer-token'] + "`n")
        git -C $repo add a.txt
        $employer = 'Glo' + 'bex'
        $msg = "Update`n`nmentions $employer"
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir -Lines @($employer)) -Profile work -Staged -Message $msg
        $r.Ok | Should -BeFalse
        $rules = @($r.Findings | ForEach-Object { '{0}:{1}:{2}' -f $_.File, $_.Line, $_.Rule })
        $rules | Should -Contain 'a.txt:2:bearer-token'
        $rules | Should -Contain 'commit message:3:employer-1'
        Get-FindingsText $r | Should -Not -Match $employer
    }

    It 'ignores unstaged changes' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'a.txt' = "ok`n" }
        [IO.File]::WriteAllText((Join-Path $repo 'a.txt'), $Fixtures['aws-access-key'] + "`n")
        (Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home -Staged).Ok | Should -BeTrue
    }
}

Describe 'Findings never carry matched text' {
    It 'no finding value contains any fixture' {
        $repo = New-TestRepo
        Add-TestCommit -Repo $repo -Files @{ 'x.txt' = (@($Fixtures.Values) -join "`n") + "`n" } -Message ($Fixtures.Values -join ' ')
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home
        $text = Get-FindingsText $r
        foreach ($v in $Fixtures.Values) {
            $text.Contains($v) | Should -BeFalse
        }
        @($r.Findings | Where-Object { $_.File -like 'commit message *' }).Count | Should -BeGreaterThan 0
    }
}

Describe 'Scrub sources are clean' {
    It 'Scrub.ps1 and Scrub.Tests.ps1 match no rule' {
        $repo = New-TestRepo
        $files = @{
            'Scrub.ps1'       = Get-Content -Raw (Join-Path $RealRepo 'scripts' 'lib' 'Scrub.ps1')
            'Scrub.Tests.ps1' = Get-Content -Raw $PSCommandPath
        }
        Add-TestCommit -Repo $repo -Files $files
        $r = Invoke-Scrub -Repo $repo -LocalDir (New-LocalDir) -Profile home
        Get-FindingsText $r | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-Scrub over the real repo history' {
    It 'returns Ok on the home profile' {
        $r = Invoke-Scrub -Repo $RealRepo -LocalDir (New-LocalDir) -Profile home -Range 'HEAD'
        Get-FindingsText $r | Should -BeNullOrEmpty
        $r.Ok | Should -BeTrue
    }
}

Describe 'Get-PrePushHookText' {
    It 'is an LF sh script that scrubs each pushed ref from the pushing worktree' {
        $text = Get-PrePushHookText
        $text | Should -BeLike '#!/bin/sh*'
        $text | Should -Not -Match "`r"
        $text | Should -Not -Match '(?m)^\s*cd '
        $text | Should -Match ([regex]::Escape('pwsh -NoProfile -File "$top/scripts/dotclaude.ps1" scrub -Range "$range"'))
        $text | Should -Match ([regex]::Escape('git rev-parse --show-toplevel'))
    }
}

Describe 'pre-push hook end to end' {
    BeforeAll {
        $script:HookRoot = Join-Path $TestDrive ('hook' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $HookRoot | Out-Null
        $script:Remote = Join-Path $HookRoot 'remote.git'
        git init -q --bare -b main $Remote 2>&1 | Out-Null
        $script:Clone = Join-Path $HookRoot 'clone'
        git clone -q $Remote $Clone 2>&1 | Out-Null
        foreach ($kv in @{ 'user.email' = 'test@example.invalid'; 'user.name' = 'Test'; 'commit.gpgsign' = 'false'; 'core.autocrlf' = 'false' }.GetEnumerator()) {
            git -C $Clone config $kv.Key $kv.Value
        }
        git -C $Clone checkout -q -b main 2>&1 | Out-Null

        # Stands in for scripts/dotclaude.ps1: logs what the hook passed, then runs the real scrub
        # with a throwaway LocalDir so nothing under the user's home is read.
        $script:HookLog = Join-Path $HookRoot 'calls.log'
        $script:HookLocal = New-LocalDir
        $psm1 = (Join-Path $RealRepo 'scripts' 'Dotclaude.psm1') -replace "'", "''"
        $log = $HookLog -replace "'", "''"
        $local = $HookLocal -replace "'", "''"
        $stub = @(
            'param([string]$Verb, [string]$Range)'
            "Add-Content -LiteralPath '$log' -Value (`$Verb + '|' + `$Range + '|' + (Get-Location).ProviderPath)"
            "Import-Module '$psm1' -Force"
            "exit (Invoke-Dotclaude `$Verb -Range `$Range -LocalDir '$local' -Profile home)"
        ) -join "`n"
        # A secret already on the remote must not block later pushes of clean work.
        Add-TestCommit -Repo $Clone -Files @{ 'scripts/dotclaude.ps1' = $stub + "`n"; 'old.txt' = $Fixtures['slack-token'] + "`n" }
        git -C $Clone push -q origin main 2>&1 | Out-Null

        $hooksRel = (git -C $Clone rev-parse --git-path hooks).Trim()
        $hooksDir = if ([IO.Path]::IsPathRooted($hooksRel)) { $hooksRel } else { Join-Path $Clone $hooksRel }
        New-Item -ItemType Directory -Force -Path $hooksDir | Out-Null
        $hook = Join-Path $hooksDir 'pre-push'
        [IO.File]::WriteAllText($hook, (Get-PrePushHookText), [Text.UTF8Encoding]::new($false))
        if (-not $IsWindows) { chmod +x $hook }

        $script:Worktree = Join-Path $HookRoot 'wt'
        git -C $Clone worktree add -q -b feature $Worktree 2>&1 | Out-Null

        function Invoke-Push([string]$Repo, [string[]]$PushArgs) {
            $out = & git -C $Repo push origin @PushArgs 2>&1
            @{ Code = $LASTEXITCODE; Text = ($out | Out-String) }
        }
        function Test-RemoteRef([string]$Ref) {
            & git -C $Remote rev-parse --verify -q "refs/heads/$Ref" 2>$null | Out-Null
            $LASTEXITCODE -eq 0
        }
    }

    BeforeEach {
        if (Test-Path -LiteralPath $HookLog) { Remove-Item -LiteralPath $HookLog }
    }

    It 'passes a clean new branch from a worktree, scanning only commits on no remote' {
        Add-TestCommit -Repo $Worktree -Files @{ 'clean.txt' = "fine`n" }
        $sha = (git -C $Worktree rev-parse HEAD).Trim()
        $r = Invoke-Push $Worktree @('feature')
        $r.Code | Should -Be 0 -Because $r.Text
        Test-RemoteRef 'feature' | Should -BeTrue
        $call = @(Get-Content -LiteralPath $HookLog)
        $call.Count | Should -Be 1
        $parts = $call[0] -split '\|'
        $parts[0] | Should -Be 'scrub'
        $parts[1] | Should -Be "$sha --not --remotes"
        (Resolve-Path $parts[2]).Path | Should -Be (Resolve-Path $Worktree).Path
    }

    It 'blocks an update push from a worktree that adds a secret, scanning remote..local' {
        $before = (git -C $Remote rev-parse refs/heads/feature).Trim()
        Add-TestCommit -Repo $Worktree -Files @{ 'leak.txt' = $Fixtures['aws-access-key'] + "`n" }
        $sha = (git -C $Worktree rev-parse HEAD).Trim()
        $r = Invoke-Push $Worktree @('feature')
        $r.Code | Should -Not -Be 0
        $r.Text | Should -Match 'leak\.txt:1 aws-access-key'
        $r.Text | Should -Not -Match ([regex]::Escape($Fixtures['aws-access-key']))
        (git -C $Remote rev-parse refs/heads/feature).Trim() | Should -Be $before
        (@(Get-Content -LiteralPath $HookLog)[0] -split '\|')[1] | Should -Be "$before..$sha"
        git -C $Worktree reset -q --hard HEAD~1
    }

    It 'blocks a new branch with a secret pushed from the main clone while main is level with origin' {
        git -C $Clone checkout -q -b other 2>&1 | Out-Null
        Add-TestCommit -Repo $Clone -Files @{ 'k.txt' = $Fixtures['generic-sk'] + "`n" }
        git -C $Clone checkout -q main 2>&1 | Out-Null
        $r = Invoke-Push $Clone @('other')
        $r.Code | Should -Not -Be 0
        Test-RemoteRef 'other' | Should -BeFalse
    }

    It 'lets a branch delete through without scanning' {
        $r = Invoke-Push $Worktree @(':feature')
        $r.Code | Should -Be 0 -Because $r.Text
        Test-RemoteRef 'feature' | Should -BeFalse
        Test-Path -LiteralPath $HookLog | Should -BeFalse
    }
}
