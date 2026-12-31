Describe 'skill script references' {
    BeforeDiscovery {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:Refs = foreach ($doc in Get-ChildItem -Path (Join-Path $root 'core'), (Join-Path $root 'profiles') -Recurse -File -Include 'SKILL.md', 'reference.md' -ErrorAction SilentlyContinue) {
            # The lookbehind skips paths rooted elsewhere, such as <repo>/scripts/dotclaude.ps1.
            foreach ($m in [regex]::Matches((Get-Content -Raw $doc.FullName), '(?<![\w./<>-])scripts/[\w.-]+\.\w+')) {
                @{ Doc = $doc.FullName.Substring($root.Length + 1); Target = Join-Path $doc.DirectoryName $m.Value; Ref = $m.Value }
            }
        }
    }

    It 'finds at least one reference' -ForEach @{ Count = @($script:Refs).Count } {
        $Count | Should -BeGreaterThan 3
    }

    It '<Doc> references <Ref>, which exists' -ForEach $script:Refs {
        $Target | Should -Exist
    }
}

# A pointer names its section in quotes or backticks right after the file name: CLAUDE.md "Model choice".
Describe 'CLAUDE.md section pointers' {
    BeforeDiscovery {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        . (Join-Path $root 'scripts' 'lib' 'ClaudeMd.ps1')
        $pointer = '^CLAUDE\.md(?:`?(?:''s)?\s+(?:\(see\s+)?["`](?:#+ )?(?<name>[^"`\r\n]+)["`]|::(?<name>.+?) section exists)'
        # Mentions of the file itself, where no section is meant.
        $plain = @(
            'dotclaude-local/CLAUDE\.md'
            'dotclaude:core/CLAUDE\.md'
            'claudemd:CLAUDE\.md'
            'hooks, CLAUDE\.md, (memory|settings)'
            'machine-local `?CLAUDE\.md'
            'CLAUDE\.md/AGENTS\.md'
            'Read: .*CLAUDE\.md'
            'project-level `CLAUDE\.md'
            'a repo `CLAUDE\.md`'
            'a CLAUDE\.md is large'
            'instructions in `~/\.claude/CLAUDE\.md`'
            '^\s*\| `~/\.claude/CLAUDE\.md` or a repo'
            'do not fit CLAUDE\.md'
            'a repo check, `CLAUDE\.md`'
            'written into CLAUDE\.md'
            'the user''s CLAUDE\.md, but no org identity'
            '^`CLAUDE\.md` or contributing docs'
        )
        $profiles = 'home', 'work', 'lapis'
        $headings = @{}
        foreach ($p in $profiles) {
            $text = Get-ClaudeMdText -Repo $root -Profile $p -LocalDir (Join-Path $root 'no-local-part')
            $headings[$p] = @([regex]::Matches($text, '(?m)^#{1,6} (.+?)\s*$') | ForEach-Object { $_.Groups[1].Value })
        }
        $ids = @([regex]::Matches((Get-Content -Raw (Join-Path $root 'profiles/work/CLAUDE.md')), '(?m)^- \[([a-z0-9-]+)\]') | ForEach-Object { $_.Groups[1].Value })

        # Home and lapis read their rules from the list on the machine, so their ids are checked only where that list exists.
        $ruleIds = @{ work = $ids }
        $list = Join-Path ($env:CLAUDE_CONFIG_DIR ? $env:CLAUDE_CONFIG_DIR : (Join-Path $HOME '.claude')) 'rules' 'house' 'rules.md'
        if (Test-Path -LiteralPath $list -PathType Leaf) {
            $ruleIds.home = $ruleIds.lapis = @([regex]::Matches((Get-Content -Raw -LiteralPath $list), '(?m)^- \[([a-z0-9-]+)\]') | ForEach-Object { $_.Groups[1].Value })
        }

        $script:Pointers = [System.Collections.Generic.List[hashtable]]::new()
        $script:Unnamed = [System.Collections.Generic.List[hashtable]]::new()
        $script:RuleIds = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($file in Get-ChildItem -Path (Join-Path $root 'core'), (Join-Path $root 'profiles') -Recurse -File) {
            $doc = $file.FullName.Substring($root.Length + 1) -replace '\\', '/'
            $text = Get-Content -Raw -LiteralPath $file.FullName
            if (-not $text) { continue }
            $readers = if ($doc -match '^profiles/(\w+)/') { @($Matches[1]) } else { $profiles }
            $lineAt = { param($at) $text.Substring(0, $at).Split("`n").Count }
            $add = { param($name, $at, $for = $readers) foreach ($p in $for) { $script:Pointers.Add(@{ Doc = $doc; Line = (& $lineAt $at); Name = $name; Profile = $p; Headings = $headings[$p] }) } }

            foreach ($m in [regex]::Matches($text, 'CLAUDE\.md')) {
                $named = [regex]::Match($text.Substring($m.Index), $pointer)
                if ($named.Success) {
                    $owner = [regex]::Match($text.Substring(0, $m.Index), 'profiles/(\w+)/$')
                    if ($owner.Success) { & $add $named.Groups['name'].Value $m.Index @($owner.Groups[1].Value) }
                    else { & $add $named.Groups['name'].Value $m.Index }
                    continue
                }
                $start = $text.LastIndexOf("`n", $m.Index) + 1
                $end = $text.IndexOf("`n", $m.Index)
                $line = if ($end -lt 0) { $text.Substring($start) } else { $text.Substring($start, $end - $start) }
                if (-not ($plain | Where-Object { $line -match $_ })) { $script:Unnamed.Add(@{ Doc = $doc; Line = (& $lineAt $m.Index) }) }
            }
            if ($file.Name -eq 'CLAUDE.md') {
                foreach ($m in [regex]::Matches($text, '\(see\s+"([^"]+)"')) { & $add $m.Groups[1].Value $m.Index }
                foreach ($m in [regex]::Matches($text, '\(see(?!\s+(?:"|Strongbox for))')) { $script:Unnamed.Add(@{ Doc = $doc; Line = (& $lineAt $m.Index) }) }
            }
            foreach ($m in [regex]::Matches($text, '\b[Rr]ules?\s+`([a-z0-9-]+)`(?:(?:,|,?\s+and)\s+`([a-z0-9-]+)`)*')) {
                foreach ($id in @($m.Groups[1].Value) + @($m.Groups[2].Captures | ForEach-Object Value)) {
                    foreach ($p in $readers | Where-Object { $ruleIds.ContainsKey($_) }) {
                        $script:RuleIds.Add(@{ Doc = $doc; Line = (& $lineAt $m.Index); Id = $id; Profile = $p; Ids = $ruleIds[$p] })
                    }
                }
            }
        }
    }

    It 'finds pointers, and rule ids in CLAUDE.md, the skills and a hook' -ForEach @{ Count = $script:Pointers.Count; Docs = @($script:RuleIds | ForEach-Object Doc | Sort-Object -Unique) } {
        $Count | Should -BeGreaterThan 15
        $Docs | Should -Contain 'core/CLAUDE.md'
        $Docs | Should -Contain 'core/hooks/secrets-guard.ps1'
        @($Docs -like 'core/skills/*').Count | Should -BeGreaterThan 3
    }

    It '<Doc>:<Line> points at "<Name>", a heading on the <Profile> profile' -ForEach $script:Pointers {
        $Headings | Should -Contain $Name
    }

    It 'every other mention is of the file itself, not of an unnamed section' -ForEach @{ Found = $script:Unnamed } {
        @($Found | ForEach-Object { '{0}:{1}' -f $_.Doc, $_.Line }) | Should -BeNullOrEmpty
    }

    It '<Doc>:<Line> names rule <Id>, which the <Profile> profile holds' -ForEach $script:RuleIds {
        $Ids | Should -Contain $Id
    }
}

Describe 'where the retro and handoff skills send a rule' {
    BeforeAll {
        $skills = Join-Path $PSScriptRoot '..' 'core' 'skills'
        $script:Retro = Get-Content -Raw (Join-Path $skills 'retro' 'SKILL.md')
        $script:Handoff = Get-Content -Raw (Join-Path $skills 'handoff' 'SKILL.md')
    }

    It 'retro has a home for rules, and it is the list' {
        $Retro | Should -Match '(?m)^\s*\| The House Rules list, through `canvas rule propose`[^|]*\|[^|]*preference[^|]*\|'
    }

    It 'retro sends no rule or preference to memory' {
        $row = [regex]::Match($Retro, '(?m)^\s*\| A memory file[^|]*\|([^|]*)\|').Groups[1].Value
        $row | Should -Match 'Never a rule or a preference'
    }

    It 'a machine without the list keeps rules in its own part, not in this repo' {
        foreach ($text in $Retro, $Handoff) {
            $text | Should -Match 'the machine''s own part, `~/\.claude/dotclaude-local/CLAUDE\.md`'
            $text | Should -Not -Match 'profiles/work/CLAUDE\.md'
        }
        $Handoff | Should -Match 'a rule waiting to be recorded'
    }

    It 'handoff keeps the note out of git' {
        $Handoff | Should -Match 'Never commit the note'
    }

    It 'handoff tells its writer to state no rules' {
        $Handoff | Should -Match 'State no rules'
        $Handoff | Should -Not -Match '(?i)standing (rules|orders)'
    }
}
