BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Report.ps1')

    function New-Item16 {
        param([string]$Action, [string]$Kind = 'skill', [string]$Id = 'demo', [string]$Detail = '')
        [pscustomobject]@{
            Kind = $Kind; Id = $Id; Action = $Action
            Source = $null; Target = 'C:\x'; Detail = $Detail
        }
    }
    $script:AllActions = 'create', 'update', 'remove', 'noop', 'local-edit', 'conflict',
        'skip-version', 'remove-version', 'skip-missing-secret'
}

Describe 'Format-Plan' {
    It 'renders <_>' -ForEach @('create','update','remove','noop','local-edit','conflict','skip-version','remove-version','skip-missing-secret') {
        $out = Format-Plan -Items @(New-Item16 -Action $_ -Id 'thing' -Detail 'needs 2.1.0') -Version '2.1.346'
        if ($_ -eq 'noop') { $out | Should -Match 'Unchanged: 1' } else { $out | Should -Match 'thing' }
    }

    It 'throws on an unknown action' {
        { Format-Plan -Items @(New-Item16 -Action 'explode') -Version '1.0.0' } | Should -Throw
    }

    It 'contains no em dash for any action' {
        $items = $script:AllActions | ForEach-Object { New-Item16 -Action $_ -Detail 'x' }
        (Format-Plan -Items $items -Version '1.0.0') | Should -Not -Match ([string][char]0x2014)
    }

    It 'always shows both version lists and the unchanged count, even with no items' {
        $out = Format-Plan -Items @() -Version '2.1.346'
        $out | Should -Match 'Now fits'
        $out | Should -Match 'No longer fits'
        $out | Should -Match 'Unchanged: 0'
        $out | Should -Match '2\.1\.346'
    }

    It 'groups conflicts, local edits, changes and missing secrets under their headings' {
        $items = @(
            New-Item16 -Action conflict -Id 'a'
            New-Item16 -Action local-edit -Id 'b'
            New-Item16 -Action create -Id 'c'
            New-Item16 -Action skip-missing-secret -Kind mcp -Id 'srv' -Detail 'github-token'
            New-Item16 -Action noop -Id 'd'
            New-Item16 -Action noop -Id 'e'
        )
        $out = Format-Plan -Items $items -Version '2.1.346'
        $out | Should -Match 'Needs your choice'
        $out | Should -Match 'Edited here'
        $out | Should -Match 'Changes'
        $out | Should -Match 'Missing secrets'
        $out | Should -Match 'Unchanged: 2'
        $out | Should -Match 'github-token'
    }

    It 'uses plain nouns and not internal kind names' {
        $out = Format-Plan -Items @(New-Item16 -Action create -Kind claudemd -Id 'CLAUDE.md') -Version '1.0.0'
        $out | Should -Match 'instructions file'
    }

    It 'shows the minimum version for skipped items' {
        $out = Format-Plan -Items @(New-Item16 -Action skip-version -Id 'new' -Detail 'needs 2.2.0') -Version '2.1.0'
        $out | Should -Match 'needs 2\.2\.0'
    }

    It 'uses LF line endings only' {
        $out = Format-Plan -Items @(New-Item16 -Action create) -Version '1.0.0'
        $out | Should -Not -Match "`r"
    }
}
