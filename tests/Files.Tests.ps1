BeforeAll {
    Set-StrictMode -Version Latest
    $lib = Join-Path $PSScriptRoot '..' 'scripts' 'lib'
    . (Join-Path $lib 'Version.ps1')
    . (Join-Path $lib 'Manifest.ps1')
    . (Join-Path $lib 'Files.ps1')
    $script:Req = Get-Content -Raw (Join-Path $PSScriptRoot '..' 'requirements.json') | ConvertFrom-Json -AsHashtable
    $script:V = [version]'2.1.346'

    function Write-TestFile {
        param([string]$Path, [string]$Text)
        $parent = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
    }

    function New-TestRepo {
        param([string]$Root)
        $skill = "---`nname: {0}`ndescription: test`n---`nbody`n"
        Write-TestFile (Join-Path $Root 'core/skills/alpha/SKILL.md') ($skill -f 'alpha')
        Write-TestFile (Join-Path $Root 'core/skills/shared/SKILL.md') ($skill -f 'shared')
        Write-TestFile (Join-Path $Root 'core/skills/grade-change/SKILL.md') "---`nname: grade-change`ndescription: x`ncontext: fork`nagent: change-grader`ndisallowed-tools: Edit`nbackground: true`n---`nbody`n"
        Write-TestFile (Join-Path $Root 'profiles/home/skills/shared/SKILL.md') ($skill -f 'shared')
        Write-TestFile (Join-Path $Root 'profiles/home/skills/pi5/SKILL.md') ($skill -f 'pi5')
        Write-TestFile (Join-Path $Root 'profiles/work/skills/workonly/SKILL.md') ($skill -f 'workonly')
        Write-TestFile (Join-Path $Root 'core/agents/qa.md') "---`nname: qa`ndescription: d`ntools: Bash`n---`nqa agent`n"
        Write-TestFile (Join-Path $Root 'core/agents/old.md') "---`nname: old`ndescription: d`n---`nold agent`n"
        Write-TestFile (Join-Path $Root 'core/commands/.gitkeep') ''
        Write-TestFile (Join-Path $Root 'core/commands/go.md') "go`n"
        Write-TestFile (Join-Path $Root 'core/hooks/status.cjs') "console.log(1)`r`n"
        Write-TestFile (Join-Path $Root 'profiles/home/agents/.gitkeep') ''
    }

    function Get-Plan {
        param([version]$Version = $script:V)
        Get-FilesPlan -Repo $script:Repo -Profile home -ClaudeHome $script:CH -Manifest $script:M -Version $Version -Requirements $script:Req
    }

    function Invoke-Apply {
        param($Items)
        Invoke-FilesApply -Items @($Items) -ClaudeHome $script:CH -BackupDir $script:Backup -Manifest $script:M
    }

    function Find-Item {
        param($Items, [string]$Kind, [string]$Id)
        @($Items | Where-Object { $_.Kind -eq $Kind -and $_.Id -eq $Id })
    }
}

Describe 'Files plan and apply' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:Repo = Join-Path $script:Root 'repo'
        $script:CH = Join-Path $script:Root 'home'
        $script:Backup = Join-Path $script:Root 'backup'
        New-TestRepo -Root $script:Repo
        New-Item -ItemType Directory -Path $script:CH | Out-Null
        $script:M = Read-Manifest -LocalDir (Join-Path $script:CH 'dotclaude-local')
    }

    Context 'fresh install' {
        It 'plans creates for every desired item with profile winning and other profiles excluded' {
            $plan = @(Get-Plan)
            $plan.Action | Sort-Object -Unique | Should -Be @('create')
            ($plan | Where-Object Kind -eq 'skill').Id | Should -Be @('alpha', 'grade-change', 'pi5', 'shared')
            (Find-Item $plan skill shared).Source | Should -Be 'profiles/home/skills/shared'
            (Find-Item $plan agent qa.md).Target | Should -Be (Join-Path $script:CH 'agents' 'qa.md')
            (Find-Item $plan hook status.cjs).Source | Should -Be 'core/hooks/status.cjs'
            @($plan | Where-Object Id -eq '.gitkeep').Count | Should -Be 0
            ($plan | ForEach-Object Kind) | Should -Be @('skill', 'skill', 'skill', 'skill', 'agent', 'agent', 'command', 'hook')
        }

        It 'creates links and copies, records the manifest, and the second plan is all noop' {
            $plan = @(Get-Plan)
            Invoke-Apply $plan | Should -BeNullOrEmpty

            $link = Get-Item -LiteralPath (Join-Path $script:CH 'skills' 'alpha') -Force
            $link.LinkType | Should -BeIn 'Junction', 'SymbolicLink'
            Get-Content -Raw (Join-Path $script:CH 'agents' 'qa.md') | Should -Be "---`nname: qa`ndescription: d`ntools: Bash`n---`nqa agent`n"
            Test-Path (Join-Path $script:CH 'commands' 'go.md') | Should -BeTrue
            Test-Path (Join-Path $script:CH 'hooks' 'status.cjs') | Should -BeTrue

            $script:M.links['shared'] | Should -Be (ConvertTo-FilesFullPath (Join-Path $script:Repo 'profiles' 'home' 'skills' 'shared'))
            $script:M.files['agents/qa.md'].source | Should -Be 'core/agents/qa.md'
            $script:M.files['hooks/status.cjs'].sha256 | Should -Be (Get-ContentHash -Text "console.log(1)`n")

            $again = @(Get-Plan)
            $again.Action | Sort-Object -Unique | Should -Be @('noop')
            $again.Count | Should -Be $plan.Count
            Test-Path $script:Backup | Should -BeFalse
        }

        It 'records L for a first-run noop where the manifest had nothing' {
            New-Item -ItemType Junction -Path (Join-Path $script:CH 'skills' 'alpha') -Target (Join-Path $script:Repo 'core' 'skills' 'alpha') -Force | Out-Null
            Write-TestFile (Join-Path $script:CH 'commands' 'go.md') "go`r`n"
            $plan = @(Get-Plan)
            (Find-Item $plan skill alpha).Action | Should -Be 'noop'
            (Find-Item $plan command go.md).Action | Should -Be 'noop'
            Invoke-Apply $plan
            $script:M.links.ContainsKey('alpha') | Should -BeTrue
            $script:M.files['commands/go.md'].sha256 | Should -Be (Get-ContentHash -Text "go`n")
        }

        It 'writes nothing during plan' {
            Get-Plan | Out-Null
            @(Get-ChildItem -LiteralPath $script:CH -Force -Recurse).Count | Should -Be 0
        }
    }

    Context 'existing skill folders' {
        It 'turns a link to another folder into update and relinks it' {
            $other = Join-Path $script:Root 'claude-skills' 'alpha'
            Write-TestFile (Join-Path $other 'SKILL.md') 'other'
            New-Item -ItemType Junction -Path (Join-Path $script:CH 'skills' 'alpha') -Target $other -Force | Out-Null

            $item = Find-Item (Get-Plan) skill alpha
            $item.Action | Should -Be 'update'
            $item.Detail | Should -BeLike "replaces a link to *claude-skills*alpha"

            Invoke-Apply $item
            (Get-FilesPathState (Join-Path $script:CH 'skills' 'alpha')).Target |
                Should -Be (ConvertTo-FilesFullPath (Join-Path $script:Repo 'core' 'skills' 'alpha'))
            Test-Path (Join-Path $other 'SKILL.md') | Should -BeTrue
        }

        It 'moves a real folder to the backup dir before linking' {
            $real = Join-Path $script:CH 'skills' 'alpha'
            Write-TestFile (Join-Path $real 'SKILL.md') 'mine'

            $item = Find-Item (Get-Plan) skill alpha
            $item.Action | Should -Be 'update'
            $item.Detail | Should -BeLike '*real folder*'

            Invoke-Apply $item
            Get-Content -Raw (Join-Path $script:Backup 'skills' 'alpha' 'SKILL.md') | Should -Be 'mine'
            (Get-FilesPathState $real).State | Should -Be 'link'
        }

        It 'matches link targets case-insensitively and ignoring trailing separators on Windows' -Skip:(-not $IsWindows) {
            $target = (Join-Path $script:Repo 'core' 'skills' 'alpha').ToUpperInvariant() + '\'
            New-Item -ItemType Junction -Path (Join-Path $script:CH 'skills' 'alpha') -Target $target -Force | Out-Null
            (Find-Item (Get-Plan) skill alpha).Action | Should -Be 'noop'
        }
    }

    Context 'copies after an apply' {
        BeforeEach {
            Invoke-Apply (Get-Plan)
        }

        It 'reports an edited agent as local-edit with the repo source path' {
            Write-TestFile (Join-Path $script:CH 'agents' 'qa.md') 'edited'
            $item = Find-Item (Get-Plan) agent qa.md
            $item.Action | Should -Be 'local-edit'
            $item.Detail | Should -BeLike "*$(Join-Path $script:Repo 'core' 'agents' 'qa.md')*"
            Invoke-Apply $item
            Get-Content -Raw (Join-Path $script:CH 'agents' 'qa.md') | Should -Be 'edited'
        }

        It 'reports repo and local changes together as conflict' {
            Write-TestFile (Join-Path $script:CH 'agents' 'qa.md') 'edited'
            Write-TestFile (Join-Path $script:Repo 'core' 'agents' 'qa.md') 'repo change'
            (Find-Item (Get-Plan) agent qa.md).Action | Should -Be 'conflict'
        }

        It 'updates a repo-changed agent and backs up the old copy' {
            Write-TestFile (Join-Path $script:Repo 'core' 'agents' 'qa.md') 'repo change'
            $item = Find-Item (Get-Plan) agent qa.md
            $item.Action | Should -Be 'update'
            Invoke-Apply $item
            Get-Content -Raw (Join-Path $script:CH 'agents' 'qa.md') | Should -Be 'repo change'
            Test-Path (Join-Path $script:Backup 'agents' 'qa.md') | Should -BeTrue
            $script:M.files['agents/qa.md'].sha256 | Should -Be (Get-ContentHash -Text 'repo change')
        }

        It 'removes a repo-removed agent, backs it up and drops it from the manifest' {
            Remove-Item (Join-Path $script:Repo 'core' 'agents' 'old.md')
            $item = Find-Item (Get-Plan) agent old.md
            $item.Action | Should -Be 'remove'
            $item.Source | Should -BeNullOrEmpty
            Invoke-Apply $item
            Test-Path (Join-Path $script:CH 'agents' 'old.md') | Should -BeFalse
            Test-Path (Join-Path $script:Backup 'agents' 'old.md') | Should -BeTrue
            $script:M.files.ContainsKey('agents/old.md') | Should -BeFalse
        }

        It 'leaves an unmanaged agent out of the plan and untouched' {
            Write-TestFile (Join-Path $script:CH 'agents' 'mine.md') 'mine'
            $plan = @(Get-Plan)
            @(Find-Item $plan agent mine.md).Count | Should -Be 0
            Invoke-Apply $plan
            Get-Content -Raw (Join-Path $script:CH 'agents' 'mine.md') | Should -Be 'mine'
        }

        It 'removes a repo-removed skill link and leaves the repo folder intact' {
            # A pull that deletes the skill folder leaves a dangling link into the repo.
            Remove-Item -Recurse (Join-Path $script:Repo 'core' 'skills' 'alpha')
            $link = Join-Path $script:CH 'skills' 'alpha'

            $item = Find-Item (Get-Plan) skill alpha
            $item.Action | Should -Be 'remove'
            $item.Source | Should -BeNullOrEmpty
            Invoke-Apply $item
            (Get-FilesPathState $link).State | Should -Be 'absent'
            Test-Path (Join-Path $script:Repo 'core' 'skills' 'shared' 'SKILL.md') | Should -BeTrue
            $script:M.links.ContainsKey('alpha') | Should -BeFalse
        }

        It 'leaves a repo-removed skill in place when its link points outside the repo' {
            $outside = Join-Path $script:Root 'outside'
            Write-TestFile (Join-Path $outside 'SKILL.md') 'x'
            $link = Join-Path $script:CH 'skills' 'alpha'
            (Get-Item $link -Force).Delete()
            New-Item -ItemType Junction -Path $link -Target $outside | Out-Null
            Remove-Item -Recurse (Join-Path $script:Repo 'core' 'skills' 'alpha')

            $item = Find-Item (Get-Plan) skill alpha
            $item.Action | Should -Be 'local-edit'
            $item.Detail | Should -BeLike '*left in place*'

            # A forced remove (for example a stale plan) is skipped and reported at apply time.
            $item.Action = 'remove'
            $notes = @(Invoke-Apply $item)
            $notes.Count | Should -Be 1
            $notes[0] | Should -BeLike "Skipped removing skill 'alpha'*"
            (Get-FilesPathState $link).State | Should -Be 'link'
        }
    }

    Context 'version gating' {
        It 'skips grade-change on 2.1.100 when it was never installed' {
            $item = Find-Item (Get-Plan -Version '2.1.100') skill grade-change
            $item.Action | Should -Be 'skip-version'
            $item.Detail | Should -Be 'needs 2.1.152'
            Invoke-Apply $item
            Test-Path (Join-Path $script:CH 'skills' 'grade-change') | Should -BeFalse
        }

        It 'removes grade-change on 2.1.100 when it is in the manifest and leaves the repo folder intact' {
            Invoke-Apply (Get-Plan)
            $item = Find-Item (Get-Plan -Version '2.1.100') skill grade-change
            $item.Action | Should -Be 'remove-version'
            $item.Detail | Should -Be 'needs 2.1.152'

            Invoke-Apply $item
            Test-Path -LiteralPath (Join-Path $script:CH 'skills' 'grade-change') | Should -BeFalse
            Test-Path (Join-Path $script:Repo 'core' 'skills' 'grade-change' 'SKILL.md') | Should -BeTrue
            $script:M.links.ContainsKey('grade-change') | Should -BeFalse

            (Find-Item (Get-Plan -Version '2.1.100') skill grade-change).Action | Should -Be 'skip-version'
            (Find-Item (Get-Plan) skill grade-change).Action | Should -Be 'create'
        }

        It 'gates copies: skip-version when absent, remove-version when installed unchanged' {
            $script:Req.items['agent:qa.md'] = '9.0.0'
            try {
                (Find-Item (Get-Plan) agent qa.md).Action | Should -Be 'skip-version'
                $script:Req.items.Remove('agent:qa.md')
                Invoke-Apply (Get-Plan)
                $script:Req.items['agent:qa.md'] = '9.0.0'
                $item = Find-Item (Get-Plan) agent qa.md
                $item.Action | Should -Be 'remove-version'
                $item.Detail | Should -Be 'needs 9.0.0'
                Invoke-Apply $item
                Test-Path (Join-Path $script:CH 'agents' 'qa.md') | Should -BeFalse
                $script:M.files.ContainsKey('agents/qa.md') | Should -BeFalse
            }
            finally {
                $script:Req.items.Remove('agent:qa.md')
                $script:Req.items.Remove('agent:qa.md')
            }
        }
    }

    Context 'errors' {
        It 'throws when the skills folder is itself a link' {
            $elsewhere = Join-Path $script:Root 'elsewhere'
            New-Item -ItemType Directory -Path $elsewhere | Out-Null
            New-Item -ItemType Junction -Path (Join-Path $script:CH 'skills') -Target $elsewhere | Out-Null
            { Get-Plan } | Should -Throw '*is itself a link*'
            { Invoke-Apply @() } | Should -Throw '*is itself a link*'
        }

        It 'throws when a desired skill is named synced' {
            Write-TestFile (Join-Path $script:Repo 'core' 'skills' 'synced' 'SKILL.md') "---`nname: synced`n---`n"
            { Get-Plan } | Should -Throw "*named 'synced'*"
        }
    }
}
