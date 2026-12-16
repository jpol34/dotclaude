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
