BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Manifest.ps1')
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'ClaudeMd.ps1')

    function Set-Lf {
        param([string]$Path, [string]$Text)
        $dir = Split-Path $Path
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($Path, $Text, [Text.UTF8Encoding]::new($false))
    }
    function New-Env {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $e = @{
            Repo = Join-Path $root 'repo'; Local = Join-Path $root 'local'
            Home = Join-Path $root 'home'; Backup = Join-Path $root 'backup'
        }
        foreach ($d in $e.Repo, $e.Local, $e.Home) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        Set-Lf (Join-Path $e.Repo 'core/CLAUDE.md') "core text`n"
        Set-Lf (Join-Path $e.Repo 'profiles/home/CLAUDE.md') "home text`n"
        $e
    }
    function Get-Plan($e, $m) {
        Get-ClaudeMdPlan -Repo $e.Repo -Profile 'home' -LocalDir $e.Local -ClaudeHome $e.Home -Manifest $m
    }
    function Invoke-Apply($e, $item, $m) {
        Invoke-ClaudeMdApply -Item $item -ClaudeHome $e.Home -BackupDir $e.Backup -Manifest $m
    }
}

Describe 'Get-ClaudeMdText' {
    It 'joins core, profile and local with single blank lines' {
        $e = New-Env
        Set-Lf (Join-Path $e.Local 'CLAUDE.md') "local text`n"
        Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local |
            Should -BeExactly "core text`n`nhome text`n`nlocal text`n"
    }

    It 'omits a missing local part cleanly' {
        $e = New-Env
        Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local | Should -BeExactly "core text`n`nhome text`n"
    }

    It 'treats a missing profile file as empty' {
        $e = New-Env
        Remove-Item (Join-Path $e.Repo 'profiles/home/CLAUDE.md')
        Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local | Should -BeExactly "core text`n"
    }

    It 'normalizes CRLF sources to LF' {
        $e = New-Env
        Set-Lf (Join-Path $e.Repo 'core/CLAUDE.md') "a`r`nb`r`n"
        Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local | Should -BeExactly "a`nb`n`nhome text`n"
    }

    It 'throws when core/CLAUDE.md is missing' {
        $e = New-Env
        Remove-Item (Join-Path $e.Repo 'core/CLAUDE.md')
        { Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local } | Should -Throw
    }
}

Describe 'Get-ClaudeMdPlan' {
    It 'returns one create item when CLAUDE.md is absent and unmanaged' {
        $e = New-Env
        $p = @(Get-Plan $e (New-EmptyManifest))
        $p.Count | Should -Be 1
        $p[0].Kind | Should -Be 'claudemd'
        $p[0].Id | Should -Be 'CLAUDE.md'
        $p[0].Action | Should -Be 'create'
        $p[0].Source | Should -Be 'core/CLAUDE.md'
        $p[0].Target | Should -Be (Join-Path $e.Home 'CLAUDE.md')
    }

    It 'reports conflict on first run when a different CLAUDE.md exists' {
        $e = New-Env
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') "mine`n"
        (Get-Plan $e (New-EmptyManifest)).Action | Should -Be 'conflict'
    }

    It 'reports noop on first run when the file already equals desired' {
        $e = New-Env
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') (Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local)
        (Get-Plan $e (New-EmptyManifest)).Action | Should -Be 'noop'
    }

    It 'reports update when the repo changed and the file is untouched' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        Set-Lf (Join-Path $e.Repo 'core/CLAUDE.md') "core v2`n"
        (Get-Plan $e $m).Action | Should -Be 'update'
    }

    It 'reports local-edit with the repo source in Detail when only the file changed' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') "edited`n"
        $p = Get-Plan $e $m
        $p.Action | Should -Be 'local-edit'
        $p.Detail | Should -Match 'CLAUDE\.md'
    }

    It 'reports conflict when repo and file both changed' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') "edited`n"
        Set-Lf (Join-Path $e.Repo 'core/CLAUDE.md') "core v2`n"
        (Get-Plan $e $m).Action | Should -Be 'conflict'
    }

    It 'ignores CRLF-only differences in the file' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        [IO.File]::WriteAllText((Join-Path $e.Home 'CLAUDE.md'), "core text`r`n`r`nhome text`r`n")
        (Get-Plan $e $m).Action | Should -Be 'noop'
    }

    It 'does not write anything' {
        $e = New-Env
        Get-Plan $e (New-EmptyManifest) | Out-Null
        Test-Path (Join-Path $e.Home 'CLAUDE.md') | Should -BeFalse
    }
}

Describe 'Invoke-ClaudeMdApply' {
    It 'creates the file with LF text and records L' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        $text = Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local
        [IO.File]::ReadAllText((Join-Path $e.Home 'CLAUDE.md')) | Should -BeExactly $text
        $m.files['CLAUDE.md'].sha256 | Should -Be (Get-ContentHash -Text $text)
        $m.files['CLAUDE.md'].source | Should -Be 'core/CLAUDE.md'
        Test-Path $e.Backup | Should -BeFalse
    }

    It 'backs up the old file before an update' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        Set-Lf (Join-Path $e.Repo 'core/CLAUDE.md') "core v2`n"
        Invoke-Apply $e (Get-Plan $e $m) $m
        [IO.File]::ReadAllText((Join-Path $e.Backup 'CLAUDE.md')) | Should -BeExactly "core text`n`nhome text`n"
        [IO.File]::ReadAllText((Join-Path $e.Home 'CLAUDE.md')) | Should -BeExactly "core v2`n`nhome text`n"
        (Get-Plan $e $m).Action | Should -Be 'noop'
    }

    It 'records L on a first-run noop without writing' {
        $e = New-Env
        $text = Get-ClaudeMdText -Repo $e.Repo -Profile 'home' -LocalDir $e.Local
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') $text
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        $m.files['CLAUDE.md'].sha256 | Should -Be (Get-ContentHash -Text $text)
        Test-Path $e.Backup | Should -BeFalse
    }

    It 'leaves file and manifest alone for local-edit' {
        $e = New-Env
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        $before = $m.files['CLAUDE.md'].sha256
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') "edited`n"
        Invoke-Apply $e (Get-Plan $e $m) $m
        [IO.File]::ReadAllText((Join-Path $e.Home 'CLAUDE.md')) | Should -BeExactly "edited`n"
        $m.files['CLAUDE.md'].sha256 | Should -Be $before
    }

    It 'leaves file and manifest alone for conflict' {
        $e = New-Env
        Set-Lf (Join-Path $e.Home 'CLAUDE.md') "mine`n"
        $m = New-EmptyManifest
        Invoke-Apply $e (Get-Plan $e $m) $m
        [IO.File]::ReadAllText((Join-Path $e.Home 'CLAUDE.md')) | Should -BeExactly "mine`n"
        $m.files.ContainsKey('CLAUDE.md') | Should -BeFalse
    }
}
