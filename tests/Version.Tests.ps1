BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Version.ps1')
    $script:Fixtures = Join-Path $PSScriptRoot 'fixtures' 'version'
    $script:Req = Get-Content -Raw (Join-Path $script:Fixtures 'requirements.json') | ConvertFrom-Json -AsHashtable
}

Describe 'Get-ClaudeVersion' {
    It 'parses the version from claude --version output' {
        Mock Read-ClaudeVersionOutput { '2.1.346 (Claude Code)' }
        Get-ClaudeVersion | Should -Be ([version]'2.1.346')
    }

    It 'takes the first dotted triple when output has several lines' {
        Mock Read-ClaudeVersionOutput { @('Claude Code', '2.0.74 (Claude Code) build 1.2.3') }
        Get-ClaudeVersion | Should -Be ([version]'2.0.74')
    }

    It 'throws on unparsable output' {
        Mock Read-ClaudeVersionOutput { 'garbage' }
        { Get-ClaudeVersion } | Should -Throw 'Cannot read Claude Code version*'
    }

    It 'throws when claude is missing' {
        Mock Read-ClaudeVersionOutput { throw 'The term claude is not recognized' }
        { Get-ClaudeVersion } | Should -Throw 'Cannot read Claude Code version*'
    }

    It 'throws on empty output' {
        Mock Read-ClaudeVersionOutput { $null }
        { Get-ClaudeVersion } | Should -Throw 'Cannot read Claude Code version*'
    }
}

Describe 'Get-ItemMinVersion' {
    It 'yields 2.1.152 for the grade-change fixture' {
        $path = Join-Path $script:Fixtures 'grade-change' 'SKILL.md'
        Get-ItemMinVersion -Kind skill -Id grade-change -Path $path -Requirements $script:Req |
            Should -Be ([version]'2.1.152')
    }

    It 'ignores key-like lines in the body' {
        $req = Get-Content -Raw (Join-Path $script:Fixtures 'requirements.json') | ConvertFrom-Json -AsHashtable
        $req.items.Remove('skill:grade-change')
        $path = Join-Path $script:Fixtures 'grade-change' 'SKILL.md'
        Get-ItemMinVersion -Kind skill -Id grade-change -Path $path -Requirements $req |
            Should -Be ([version]'2.1.152')
    }

    It 'returns the kind default when every key is older' {
        $path = Join-Path $script:Fixtures 'plain' 'SKILL.md'
        Get-ItemMinVersion -Kind skill -Id plain -Path $path -Requirements $script:Req |
            Should -Be ([version]'2.0.20')
    }

    It 'applies an item override above every key' {
        $path = Join-Path $script:Fixtures 'pinned' 'SKILL.md'
        Get-ItemMinVersion -Kind skill -Id pinned -Path $path -Requirements $script:Req |
            Should -Be ([version]'2.1.300')
    }

    It 'returns the default for a skill file without frontmatter' {
        $path = Join-Path $script:Fixtures 'nofrontmatter' 'SKILL.md'
        Get-ItemMinVersion -Kind skill -Id nofrontmatter -Path $path -Requirements $script:Req |
            Should -Be ([version]'2.0.20')
    }

    It 'throws naming the key and file for an undeclared frontmatter key' {
        $path = Join-Path $script:Fixtures 'undeclared' 'SKILL.md'
        { Get-ItemMinVersion -Kind skill -Id undeclared -Path $path -Requirements $script:Req } |
            Should -Throw "*frobnicate*$path*"
    }

    It 'reads agent keys from the agent table and skips nested lines' {
        $path = Join-Path $script:Fixtures 'agents' 'reviewer.md'
        Get-ItemMinVersion -Kind agent -Id reviewer -Path $path -Requirements $script:Req |
            Should -Be ([version]'2.1.33')
    }

    It 'checks skill keys against the skill table, not the agent table' {
        $path = Join-Path $script:Fixtures 'agents' 'reviewer.md'
        { Get-ItemMinVersion -Kind skill -Id reviewer -Path $path -Requirements $script:Req } |
            Should -Throw '*tools*'
    }

    It 'uses the default and item override for kinds without frontmatter' {
        Get-ItemMinVersion -Kind hook -Id statusline.cjs -Path 'unused' -Requirements $script:Req |
            Should -Be ([version]'1.0.0')
        $req = Get-Content -Raw (Join-Path $script:Fixtures 'requirements.json') | ConvertFrom-Json -AsHashtable
        $req.items['mcp:github'] = '2.0.5'
        Get-ItemMinVersion -Kind mcp -Id github -Path $null -Requirements $req |
            Should -Be ([version]'2.0.5')
    }

    It 'throws when the frontmatter file is missing' {
        $path = Join-Path $script:Fixtures 'absent' 'SKILL.md'
        { Get-ItemMinVersion -Kind skill -Id absent -Path $path -Requirements $script:Req } |
            Should -Throw "*$path*"
    }
}

Describe 'Get-SettingMinVersion' {
    It 'yields 1.0.54 for hooks/UserPromptSubmit' {
        Get-SettingMinVersion -SettingsPath 'hooks/UserPromptSubmit' -Value @() -Requirements $script:Req |
            Should -Be ([version]'1.0.54')
    }

    It 'throws naming an undeclared hook event' {
        { Get-SettingMinVersion -SettingsPath 'hooks/NewEvent' -Value @() -Requirements $script:Req } |
            Should -Throw '*NewEvent*'
    }

    It 'yields 2.1.111 for permissions/defaultMode' {
        Get-SettingMinVersion -SettingsPath 'permissions/defaultMode' -Value 'auto' -Requirements $script:Req |
            Should -Be ([version]'2.1.111')
    }

    It 'matches a parent key for a one-level-deep path' {
        Get-SettingMinVersion -SettingsPath 'enabledPlugins/foo@bar' -Value $true -Requirements $script:Req |
            Should -Be ([version]'2.0.12')
    }

    It 'does not treat a key as a prefix of a longer sibling name' {
        $req = Get-Content -Raw (Join-Path $script:Fixtures 'requirements.json') | ConvertFrom-Json -AsHashtable
        $req.settings['tuiExtra'] = '2.1.200'
        Get-SettingMinVersion -SettingsPath 'tui' -Value 'x' -Requirements $req |
            Should -Be ([version]'2.1.110')
        Get-SettingMinVersion -SettingsPath 'tuiOther' -Value 'x' -Requirements $req |
            Should -Be ([version]'1.0.0')
    }

    It 'falls back to the setting default for undated paths' {
        Get-SettingMinVersion -SettingsPath 'permissions/allow[]Bash(git status)' -Value 'Bash(git status)' -Requirements $script:Req |
            Should -Be ([version]'1.0.0')
        Get-SettingMinVersion -SettingsPath 'model' -Value 'opus' -Requirements $script:Req |
            Should -Be ([version]'1.0.0')
    }

    It 'matches an element path against its array key' {
        $req = Get-Content -Raw (Join-Path $script:Fixtures 'requirements.json') | ConvertFrom-Json -AsHashtable
        $req.settings['permissions/ask'] = '2.0.1'
        Get-SettingMinVersion -SettingsPath 'permissions/ask[]Bash(rm:*)' -Value 'Bash(rm:*)' -Requirements $req |
            Should -Be ([version]'2.0.1')
    }

    It 'applies an item override keyed by setting path' {
        $req = Get-Content -Raw (Join-Path $script:Fixtures 'requirements.json') | ConvertFrom-Json -AsHashtable
        $req.items['setting:statusLine'] = '2.1.5'
        Get-SettingMinVersion -SettingsPath 'statusLine' -Value @{} -Requirements $req |
            Should -Be ([version]'2.1.5')
    }
}

Describe 'Test-Fits' {
    It 'fits when current equals or exceeds the minimum' {
        Test-Fits -Min ([version]'2.1.152') -Current ([version]'2.1.152') | Should -BeTrue
        Test-Fits -Min ([version]'2.1.152') -Current ([version]'2.1.346') | Should -BeTrue
    }

    It 'does not fit when current is lower' {
        Test-Fits -Min ([version]'2.1.152') -Current ([version]'2.1.99') | Should -BeFalse
    }
}

Describe 'Dotclaude module loader' {
    It 'exports the version functions' {
        $mod = Import-Module (Join-Path $PSScriptRoot '..' 'scripts' 'Dotclaude.psm1') -Force -PassThru
        try {
            foreach ($name in 'Get-ClaudeVersion', 'Get-ItemMinVersion', 'Get-SettingMinVersion', 'Test-Fits') {
                $mod.ExportedFunctions.Keys | Should -Contain $name
            }
        }
        finally {
            Remove-Module $mod -Force
        }
    }
}
