BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Manifest.ps1')

    function Invoke-ThreeWay {
        param($D, $L, $C, [bool]$DP = $true, [bool]$LP = $true, [bool]$CP = $true)
        Resolve-ThreeWay -Desired $D -Last $L -Current $C -DesiredPresent $DP -LastPresent $LP -CurrentPresent $CP
    }
}

Describe 'Get-ContentHash' {
    It 'hashes CRLF and LF text the same' {
        Get-ContentHash -Text "a`r`nb`r`n" | Should -Be (Get-ContentHash -Text "a`nb`n")
    }

    It 'returns lowercase SHA-256 hex of the UTF-8 bytes' {
        Get-ContentHash -Text 'abc' | Should -Be 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    }

    It 'hashes the empty string' {
        Get-ContentHash -Text '' | Should -Be 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'
    }

    It 'distinguishes different text' {
        Get-ContentHash -Text 'a' | Should -Not -Be (Get-ContentHash -Text 'b')
    }
}

Describe 'ConvertTo-CanonicalJson' {
    It 'is independent of key order' {
        $a = [ordered]@{ b = 1; a = [ordered]@{ y = 2; x = 3 } }
        $b = [ordered]@{ a = [ordered]@{ x = 3; y = 2 }; b = 1 }
        ConvertTo-CanonicalJson -InputObject $a | Should -Be (ConvertTo-CanonicalJson -InputObject $b)
    }

    It 'sorts keys recursively with no whitespace' {
        $o = [ordered]@{ z = @(1, [ordered]@{ d = 'x'; c = $true }); a = $null }
        ConvertTo-CanonicalJson -InputObject $o | Should -BeExactly '{"a":null,"z":[1,{"c":true,"d":"x"}]}'
    }

    It 'treats PSCustomObject and hashtable alike' {
        $p = [pscustomobject]@{ b = 'two'; a = 1 }
        ConvertTo-CanonicalJson -InputObject $p | Should -BeExactly '{"a":1,"b":"two"}'
    }

    It 'keeps array order and single-element arrays' {
        ConvertTo-CanonicalJson -InputObject @(@('b', 'a')) | Should -BeExactly '["b","a"]'
        ConvertTo-CanonicalJson -InputObject @('only') | Should -BeExactly '["only"]'
        ConvertTo-CanonicalJson -InputObject @() | Should -BeExactly '[]'
        ConvertTo-CanonicalJson -InputObject (, @('only')) | Should -BeExactly '[["only"]]'
    }

    It 'renders scalars as JSON' {
        ConvertTo-CanonicalJson -InputObject 'say "hi"' | Should -BeExactly '"say \"hi\""'
        ConvertTo-CanonicalJson -InputObject 42 | Should -BeExactly '42'
        ConvertTo-CanonicalJson -InputObject $false | Should -BeExactly 'false'
        ConvertTo-CanonicalJson -InputObject $null | Should -BeExactly 'null'
    }

    It 'matches for JSON parsed from differently ordered text' {
        $a = '{ "b": [1, 2], "a": { "k": "v" } }' | ConvertFrom-Json
        $b = '{"a":{"k":"v"},"b":[1,2]}' | ConvertFrom-Json -AsHashtable
        ConvertTo-CanonicalJson -InputObject $a | Should -Be (ConvertTo-CanonicalJson -InputObject $b)
    }
}

Describe 'Read-Manifest and Write-Manifest' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString())
    }

    It 'returns an empty schema-1 manifest when none exists' {
        $m = Read-Manifest -LocalDir $script:Dir
        $m | Should -BeOfType [hashtable]
        $m.schema | Should -Be 1
        foreach ($k in 'links', 'files', 'settings', 'mcp') {
            $m[$k] | Should -BeOfType [hashtable]
            $m[$k].Count | Should -Be 0
        }
        Test-Path $script:Dir | Should -BeFalse
    }

    It 'round-trips a manifest, keeping date strings as strings' {
        $m = Read-Manifest -LocalDir $script:Dir
        $m.profile = 'home'
        $m.appliedAt = '2026-12-12T10:00:00.0000000Z'
        $m.files['agents/a.md'] = @{ sha256 = 'abc'; source = 'core/agents/a.md' }
        $m.settings['permissions/allow[]Bash(ls)'] = 'Bash(ls)'
        $m.settings['env/FOO'] = @('x')
        Write-Manifest -LocalDir $script:Dir -Manifest $m

        $r = Read-Manifest -LocalDir $script:Dir
        $r.profile | Should -Be 'home'
        $r.appliedAt | Should -BeOfType [string]
        $r.appliedAt | Should -Be '2026-12-12T10:00:00.0000000Z'
        $r.files['agents/a.md'].sha256 | Should -Be 'abc'
        ConvertTo-CanonicalJson -InputObject $r | Should -Be (ConvertTo-CanonicalJson -InputObject $m)
        Test-Path (Join-Path $script:Dir 'manifest.json.tmp') | Should -BeFalse
    }

    It 'writes LF-only UTF-8 without BOM' {
        Write-Manifest -LocalDir $script:Dir -Manifest (Read-Manifest -LocalDir $script:Dir)
        $bytes = [IO.File]::ReadAllBytes((Join-Path $script:Dir 'manifest.json'))
        $bytes[0] | Should -Be ([byte][char]'{')
        $bytes | Should -Not -Contain ([byte]13)
    }

    It 'leaves the old manifest readable when a write was interrupted' {
        $m = Read-Manifest -LocalDir $script:Dir
        $m.profile = 'home'
        Write-Manifest -LocalDir $script:Dir -Manifest $m
        Set-Content -LiteralPath (Join-Path $script:Dir 'manifest.json.tmp') -Value '{"schema":1,"prof' -NoNewline

        (Read-Manifest -LocalDir $script:Dir).profile | Should -Be 'home'
    }

    It 'replaces a stale tmp file on the next write' {
        New-Item -ItemType Directory -Path $script:Dir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:Dir 'manifest.json.tmp') -Value 'junk'
        $m = Read-Manifest -LocalDir $script:Dir
        $m.profile = 'work'
        Write-Manifest -LocalDir $script:Dir -Manifest $m
        (Read-Manifest -LocalDir $script:Dir).profile | Should -Be 'work'
        Test-Path (Join-Path $script:Dir 'manifest.json.tmp') | Should -BeFalse
    }

    It 'throws on invalid JSON and leaves the file untouched' {
        New-Item -ItemType Directory -Path $script:Dir | Out-Null
        $path = Join-Path $script:Dir 'manifest.json'
        Set-Content -LiteralPath $path -Value '{ not json' -NoNewline
        { Read-Manifest -LocalDir $script:Dir } | Should -Throw '*manifest*'
        Get-Content -Raw -LiteralPath $path | Should -BeExactly '{ not json'
    }

    It 'throws on a schema other than 1 and leaves the file untouched' {
        New-Item -ItemType Directory -Path $script:Dir | Out-Null
        $path = Join-Path $script:Dir 'manifest.json'
        Set-Content -LiteralPath $path -Value '{"schema":2}' -NoNewline
        { Read-Manifest -LocalDir $script:Dir } | Should -Throw '*schema*'
        Get-Content -Raw -LiteralPath $path | Should -BeExactly '{"schema":2}'
    }

    It 'throws when schema is missing' {
        New-Item -ItemType Directory -Path $script:Dir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:Dir 'manifest.json') -Value '{"files":{}}' -NoNewline
        { Read-Manifest -LocalDir $script:Dir } | Should -Throw '*schema*'
    }

    It 'refuses to write a manifest whose schema is not 1' {
        { Write-Manifest -LocalDir $script:Dir -Manifest @{ schema = 2 } } | Should -Throw '*schema*'
        Test-Path (Join-Path $script:Dir 'manifest.json') | Should -BeFalse
    }
}

Describe 'Resolve-ThreeWay (Contracts 3)' {
    It 'C equals D gives noop' {
        Invoke-ThreeWay -D 'x' -L 'old' -C 'x' | Should -Be 'noop'
    }

    It 'L absent and C equals D gives noop (first run)' {
        Invoke-ThreeWay -D 'x' -L $null -LP $false -C 'x' | Should -Be 'noop'
    }

    It 'L absent and C absent gives create' {
        Invoke-ThreeWay -D 'x' -L $null -LP $false -C $null -CP $false | Should -Be 'create'
    }

    It 'L absent, C present, C differs from D gives conflict' {
        Invoke-ThreeWay -D 'x' -L $null -LP $false -C 'y' | Should -Be 'conflict'
    }

    It 'L present, C equals L, D differs gives update' {
        Invoke-ThreeWay -D 'new' -L 'old' -C 'old' | Should -Be 'update'
    }

    It 'L present, C equals L, D absent gives remove' {
        Invoke-ThreeWay -D $null -DP $false -L 'old' -C 'old' | Should -Be 'remove'
    }

    It 'L present, C differs from L, D equals L gives local-edit' {
        Invoke-ThreeWay -D 'old' -L 'old' -C 'mine' | Should -Be 'local-edit'
    }

    It 'L present, C deleted locally, D equals L gives local-edit' {
        Invoke-ThreeWay -D 'old' -L 'old' -C $null -CP $false | Should -Be 'local-edit'
    }

    It 'L present, C differs from L, D differs from L gives conflict' {
        Invoke-ThreeWay -D 'new' -L 'old' -C 'mine' | Should -Be 'conflict'
    }

    It 'L present, C differs from L, D absent gives conflict' {
        Invoke-ThreeWay -D $null -DP $false -L 'old' -C 'mine' | Should -Be 'conflict'
    }

    It 'D and C both absent gives noop' {
        Invoke-ThreeWay -D $null -DP $false -L 'old' -C $null -CP $false | Should -Be 'noop'
    }

    It 'compares structured values by canonical JSON' {
        $d = [ordered]@{ a = 1; b = @('x', 'y') }
        $c = '{"b":["x","y"],"a":1}' | ConvertFrom-Json
        Invoke-ThreeWay -D $d -L $null -LP $false -C $c | Should -Be 'noop'
        Invoke-ThreeWay -D @{ a = 2 } -L @{ a = 1 } -C ([pscustomobject]@{ a = 1 }) | Should -Be 'update'
    }

    It 'distinguishes a present null value from an absent one' {
        Invoke-ThreeWay -D $null -DP $true -L $null -LP $false -C $null -CP $false | Should -Be 'create'
    }

    It 'does not treat array order as equal' {
        Invoke-ThreeWay -D @('a', 'b') -L @('a', 'b') -C @('b', 'a') | Should -Be 'local-edit'
    }
}
