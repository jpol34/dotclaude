BeforeAll {
    Set-StrictMode -Version Latest
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Version.ps1')
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Manifest.ps1')
    . (Join-Path $PSScriptRoot '..' 'scripts' 'lib' 'Mcp.ps1')

    # Built at runtime so no file in the repo holds a secret-shaped literal.
    $script:Secret = 'fake' + 'val' + ([guid]::NewGuid().ToString('N'))
    $script:Open = '{{' + 'strongbox:'
    $script:Requirements = Get-Content -Raw (Join-Path $PSScriptRoot '..' 'requirements.json') | ConvertFrom-Json -AsHashtable
    $script:Version = [version]'2.1.346'

    function Write-JsonFile([string]$Path, $Value) {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $Value -Depth 100), [Text.UTF8Encoding]::new($false))
    }

    function Read-Servers {
        if (-not (Test-Path -LiteralPath $script:ClaudeJson)) { return @{} }
        $j = Get-Content -Raw -LiteralPath $script:ClaudeJson | ConvertFrom-Json -AsHashtable -Depth 100
        if ($j.ContainsKey('mcpServers')) { $j.mcpServers } else { @{} }
    }

    function Set-Servers([hashtable]$Servers) {
        $j = if (Test-Path -LiteralPath $script:ClaudeJson) {
            Get-Content -Raw -LiteralPath $script:ClaudeJson | ConvertFrom-Json -AsHashtable -Depth 100
        } else { [ordered]@{ userID = 'u' } }
        $j['mcpServers'] = $Servers
        Write-JsonFile $script:ClaudeJson $j
    }

    # One fake at a time: the scriptblock reads script-scope state so it runs inside Mcp.ps1 unchanged.
    function New-FakeCli {
        param([switch]$AddType, [int]$FailAddCall = 0)
        $script:FakeState = @{
            Calls = [Collections.Generic.List[string]]::new(); AddCount = 0
            AddType = [bool]$AddType; FailAddCall = $FailAddCall
        }
        $cli = {
            param([string[]]$Arguments)
            $st = $script:FakeState
            $verb = $Arguments[1]
            $name = $Arguments[4]
            $st.Calls.Add("$verb $name")
            # Echoed output must never reach the caller's streams.
            Write-Output ($Arguments -join ' ')
            Write-Host ($Arguments -join ' ')
            $servers = Read-Servers
            if ($verb -eq 'add-json') {
                $st.AddCount++
                if ($st.AddCount -eq $st.FailAddCall) { return 1 }
                if ($servers.ContainsKey($name)) { return 1 }
                $def = $Arguments[5] | ConvertFrom-Json -AsHashtable -Depth 100
                if ($st.AddType -and -not $def.ContainsKey('type')) { $def['type'] = 'stdio' }
                $servers[$name] = $def
                Set-Servers $servers
                return 0
            }
            if ($verb -eq 'remove') {
                if (-not $servers.ContainsKey($name)) { return 1 }
                $servers.Remove($name)
                Set-Servers $servers
                return 0
            }
            return 2
        }
        @{ Cli = $cli; State = $script:FakeState }
    }

    function Get-Plan([hashtable]$Manifest, [scriptblock]$Resolver = $script:Resolver, [version]$Version = $script:Version, [hashtable]$Requirements = $script:Requirements) {
        @(Get-McpPlan -Repo $script:Repo -Profile 'home' -ClaudeJsonPath $script:ClaudeJson -Manifest $Manifest -Resolver $Resolver `
                -Version $Version -Requirements $Requirements)
    }

    function Get-GatedRequirements([string]$Item, [string]$Min) {
        $r = Get-Content -Raw (Join-Path $PSScriptRoot '..' 'requirements.json') | ConvertFrom-Json -AsHashtable
        $r['items'][$Item] = $Min
        $r
    }

    function Get-Item1([object[]]$Items, [string]$Id) { @($Items | Where-Object Id -EQ $Id)[0] }
}

Describe 'Mcp.ps1' {
    BeforeEach {
        $script:Root = Join-Path ([IO.Path]::GetTempPath()) ('mcp-tests-' + [guid]::NewGuid().ToString('N'))
        $script:Repo = Join-Path $script:Root 'repo'
        $script:ClaudeJson = Join-Path $script:Root '.claude.json'
        $script:BackupDir = Join-Path $script:Root 'backup'

        Write-JsonFile (Join-Path $script:Repo 'core' 'mcp.json') ([ordered]@{
                plain = [ordered]@{ type = 'stdio'; command = 'npx'; args = @('-y', 'pkg'); env = @{} }
            })
        Write-JsonFile (Join-Path $script:Repo 'profiles' 'home' 'mcp.json') ([ordered]@{
                web    = [ordered]@{ type = 'http'; url = 'https://example.invalid/mcp'; headers = @{ Authorization = "Bearer $($script:Open)tok}}" } }
                notype = [ordered]@{ command = 'node'; args = @("$($script:Open)arg}}") }
            })
        Set-Servers @{ unmanaged = @{ command = 'keep'; args = @() } }

        $secret = $script:Secret
        $script:Resolver = { param($n) if ($n -in 'tok', 'arg') { $secret } else { $null } }.GetNewClosure()
    }

    AfterEach {
        Remove-Item -Recurse -Force -LiteralPath $script:Root -ErrorAction SilentlyContinue
    }

    Describe 'Resolve-McpTemplate' {
        It 'substitutes a placeholder inside a larger string' {
            $def = @{ headers = @{ Authorization = "Bearer $($script:Open)tok}}" } }
            $r = Resolve-McpTemplate -Definition $def -Resolver $script:Resolver
            $r.Definition.headers.Authorization | Should -BeExactly "Bearer $($script:Secret)"
            $r.Missing | Should -HaveCount 0
            $r.Unavailable | Should -BeFalse
        }

        It 'substitutes inside arrays and env and keeps arrays as arrays' {
            $def = @{ args = @("$($script:Open)arg}}"); env = @{ K = "x-$($script:Open)tok}}-y" } }
            $r = Resolve-McpTemplate -Definition $def -Resolver $script:Resolver
            , $r.Definition.args | Should -BeOfType [object[]]
            $r.Definition.args[0] | Should -BeExactly $script:Secret
            $r.Definition.env.K | Should -BeExactly "x-$($script:Secret)-y"
        }

        It 'leaves ${VAR} references and the input untouched' {
            $def = @{ h = 'Bearer ${FAL_API_KEY}'; t = "$($script:Open)tok}}" }
            $r = Resolve-McpTemplate -Definition $def -Resolver $script:Resolver
            $r.Definition.h | Should -BeExactly 'Bearer ${FAL_API_KEY}'
            $def.t | Should -BeExactly "$($script:Open)tok}}"
        }

        It 'reports a null secret as missing' {
            $r = Resolve-McpTemplate -Definition @{ a = "$($script:Open)nope}}" } -Resolver $script:Resolver
            $r.Missing | Should -Be @('nope')
        }

        It 'catches a throwing resolver and marks the vault unavailable' {
            $r = Resolve-McpTemplate -Definition @{ a = "$($script:Open)tok}}" } -Resolver { throw 'vault locked' }
            $r.Unavailable | Should -BeTrue
        }

        It 'does not call the resolver when there is no placeholder' {
            $r = Resolve-McpTemplate -Definition @{ a = 'b' } -Resolver { throw 'should not run' }
            $r.Unavailable | Should -BeFalse
            $r.Missing | Should -HaveCount 0
        }
    }

    Describe 'Get-McpPlan' {
        It 'creates every repo server on a fresh machine and leaves unmanaged servers out' {
            $items = Get-Plan (New-EmptyManifest)
            ($items.Id | Sort-Object) | Should -Be @('notype', 'plain', 'web')
            $items.Action | Sort-Object -Unique | Should -Be @('create')
            (Get-Item1 $items 'plain').Source | Should -Be 'core/mcp.json'
            (Get-Item1 $items 'web').Source | Should -Be 'profiles/home/mcp.json'
            (Get-Item1 $items 'web').Kind | Should -Be 'mcp'
            (Get-Item1 $items 'web').Target | Should -Be 'web'
        }

        It 'lets the profile override a core server of the same name' {
            Write-JsonFile (Join-Path $script:Repo 'profiles' 'home' 'mcp.json') ([ordered]@{ plain = @{ command = 'other' } })
            $items = Get-Plan (New-EmptyManifest)
            (Get-Item1 $items 'plain').Source | Should -Be 'profiles/home/mcp.json'
        }

        It 'treats a missing .claude.json as no servers' {
            Remove-Item -LiteralPath $script:ClaudeJson
            (Get-Plan (New-EmptyManifest)).Action | Sort-Object -Unique | Should -Be @('create')
        }

        It 'gives noop with no manifest entry when the stored server has D plus extra keys' {
            Set-Servers @{ plain = @{ type = 'stdio'; command = 'npx'; args = @('-y', 'pkg'); env = @{}; extra = 1 } }
            (Get-Item1 (Get-Plan (New-EmptyManifest)) 'plain').Action | Should -Be 'noop'
        }

        It 'gives conflict with no manifest entry when the stored server differs' {
            Set-Servers @{ plain = @{ command = 'npx'; args = @('-y', 'other') } }
            (Get-Item1 (Get-Plan (New-EmptyManifest)) 'plain').Action | Should -Be 'conflict'
        }

        It 'gives skip-missing-secret naming the secret and leaves the server alone' {
            $resolver = { param($n) if ($n -eq 'arg') { 'x' } else { $null } }
            $items = Get-Plan (New-EmptyManifest) $resolver
            $web = Get-Item1 $items 'web'
            $web.Action | Should -Be 'skip-missing-secret'
            $web.Detail | Should -Be 'secret tok missing'
            (Get-Item1 $items 'notype').Action | Should -Be 'create'
        }

        It 'gives skip-missing-secret for every templated server when the resolver throws' {
            $items = Get-Plan (New-EmptyManifest) { throw 'vault locked' }
            foreach ($id in 'web', 'notype') {
                (Get-Item1 $items $id).Action | Should -Be 'skip-missing-secret'
                (Get-Item1 $items $id).Detail | Should -Be 'Strongbox vault unavailable'
            }
            (Get-Item1 $items 'plain').Action | Should -Be 'create'
        }

        It 'gives skip-version with the needed version for an mcp item override above this Claude, without resolving secrets' {
            $req = Get-GatedRequirements 'mcp:web' '9.0.0'
            $items = Get-Plan (New-EmptyManifest) { param($n) if ($n -eq 'arg') { 'x' } else { throw 'should not resolve' } } -Requirements $req
            $web = Get-Item1 $items 'web'
            $web.Action | Should -Be 'skip-version'
            $web.Detail | Should -Be 'needs 9.0.0'
            (Get-Item1 $items 'plain').Action | Should -Be 'create'
        }

        It 'gates every server on default.mcp' {
            $req = Get-GatedRequirements 'skill:none' '1.0.0'
            $req['default']['mcp'] = '3.0.0'
            (Get-Plan (New-EmptyManifest) -Requirements $req).Action | Sort-Object -Unique | Should -Be @('skip-version')
        }

        It 'never puts the secret into plan items' {
            $json = Get-Plan (New-EmptyManifest) | ConvertTo-Json -Depth 10
            $json | Should -Not -Match ([regex]::Escape($script:Secret))
        }

        Context 'after an apply' {
            BeforeEach {
                $script:Manifest = New-EmptyManifest
                $fake = New-FakeCli
                Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                    -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            }

            It 'gives noop for everything on the next plan' {
                (Get-Plan $script:Manifest).Action | Sort-Object -Unique | Should -Be @('noop')
            }

            It 'gives remove when a recorded server leaves the repo' {
                Write-JsonFile (Join-Path $script:Repo 'core' 'mcp.json') @{}
                $item = Get-Item1 (Get-Plan $script:Manifest) 'plain'
                $item.Action | Should -Be 'remove'
                $item.Source | Should -BeNullOrEmpty
            }

            It 'gives update when the repo changes and the stored server is as applied' {
                Write-JsonFile (Join-Path $script:Repo 'core' 'mcp.json') @{ plain = @{ command = 'npx'; args = @('-y', 'pkg2') } }
                (Get-Item1 (Get-Plan $script:Manifest) 'plain').Action | Should -Be 'update'
            }

            It 'gives local-edit when only the stored server changed' {
                $s = Read-Servers; $s.plain.args = @('-y', 'local'); Set-Servers $s
                (Get-Item1 (Get-Plan $script:Manifest) 'plain').Action | Should -Be 'local-edit'
            }

            It 'gives conflict when both changed' {
                $s = Read-Servers; $s.plain.args = @('-y', 'local'); Set-Servers $s
                Write-JsonFile (Join-Path $script:Repo 'core' 'mcp.json') @{ plain = @{ command = 'npx'; args = @('-y', 'pkg2') } }
                (Get-Item1 (Get-Plan $script:Manifest) 'plain').Action | Should -Be 'conflict'
            }

            It 'gives local-edit when a recorded server was deleted outside dotclaude' {
                $s = Read-Servers; $s.Remove('plain'); Set-Servers $s
                (Get-Item1 (Get-Plan $script:Manifest) 'plain').Action | Should -Be 'local-edit'
            }

            It 'gives remove-version for an applied server that no longer fits, and apply removes it and drops L' {
                $req = Get-GatedRequirements 'mcp:plain' '9.1.0'
                $items = Get-Plan $script:Manifest -Requirements $req
                $item = Get-Item1 $items 'plain'
                $item.Action | Should -Be 'remove-version'
                $item.Detail | Should -Be 'needs 9.1.0'
                $fake = New-FakeCli
                Invoke-McpApply -Items $items -Manifest $script:Manifest -BackupDir $script:BackupDir `
                    -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
                (Read-Servers).ContainsKey('plain') | Should -BeFalse
                $script:Manifest.mcp.ContainsKey('plain') | Should -BeFalse
                @($fake.State.Calls) | Should -Be @('remove plain')
            }

            It 'gives conflict for a gated server edited locally' {
                $s = Read-Servers; $s.plain.args = @('-y', 'local'); Set-Servers $s
                $item = Get-Item1 (Get-Plan $script:Manifest -Requirements (Get-GatedRequirements 'mcp:plain' '9.1.0')) 'plain'
                $item.Action | Should -Be 'conflict'
                $item.Detail | Should -Be 'needs 9.1.0'
            }
        }
    }

    Describe 'Invoke-McpApply' {
        BeforeEach {
            $script:Manifest = New-EmptyManifest
        }

        It 'adds with the resolved secret, records both hashes and leaves unmanaged servers' {
            $fake = New-FakeCli
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            $s = Read-Servers
            $s.web.headers.Authorization | Should -BeExactly "Bearer $($script:Secret)"
            $s.unmanaged.command | Should -Be 'keep'
            $script:Manifest.mcp.Keys | Sort-Object | Should -Be @('notype', 'plain', 'web')
            $script:Manifest.mcp.web.desiredSha256 | Should -Match '^[0-9a-f]{64}$'
            $script:Manifest.mcp.web.storedSha256 | Should -Be (Get-ContentHash -Text (ConvertTo-CanonicalJson -InputObject $s.web))
            $fake.State.Calls | Should -Not -Contain 'remove plain'
        }

        It 'gives noop on the second plan when the CLI adds type on store' {
            $fake = New-FakeCli -AddType
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            (Read-Servers).notype.type | Should -Be 'stdio'
            (Get-Item1 (Get-Plan $script:Manifest) 'notype').Action | Should -Be 'noop'
        }

        It 'records L for a first-run noop without calling the CLI' {
            Set-Servers @{ plain = @{ type = 'stdio'; command = 'npx'; args = @('-y', 'pkg'); env = @{} } }
            $fake = New-FakeCli
            $items = @(Get-Item1 (Get-Plan $script:Manifest) 'plain')
            Invoke-McpApply -Items $items -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            $fake.State.Calls | Should -HaveCount 0
            $script:Manifest.mcp.Keys | Should -Contain 'plain'
        }

        It 'backs up, removes then adds on update' {
            $fake = New-FakeCli
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            Write-JsonFile (Join-Path $script:Repo 'core' 'mcp.json') @{ plain = @{ command = 'npx'; args = @('-y', 'pkg2') } }
            $fake.State.Calls.Clear()
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            $fake.State.Calls | Should -Be @('remove plain', 'add-json plain')
            (Read-Servers).plain.args[1] | Should -Be 'pkg2'
            $backup = Get-Content -Raw (Join-Path $script:BackupDir 'mcp' 'plain.json') | ConvertFrom-Json
            $backup.args[1] | Should -Be 'pkg'
            (Get-Item1 (Get-Plan $script:Manifest) 'plain').Action | Should -Be 'noop'
        }

        It 'backs up, removes and drops the manifest entry on remove' {
            $fake = New-FakeCli
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            Write-JsonFile (Join-Path $script:Repo 'core' 'mcp.json') @{}
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            (Read-Servers).ContainsKey('plain') | Should -BeFalse
            $script:Manifest.mcp.ContainsKey('plain') | Should -BeFalse
            Test-Path (Join-Path $script:BackupDir 'mcp' 'plain.json') | Should -BeTrue
        }

        It 're-adds the saved definition when the add after a remove fails, then stops' {
            $fake = New-FakeCli
            Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            $before = (Read-Servers).web | ConvertTo-Json -Depth 10 -Compress
            $recorded = $script:Manifest.mcp.web.desiredSha256
            $profileFile = Join-Path $script:Repo 'profiles' 'home' 'mcp.json'
            $p = Get-Content -Raw $profileFile | ConvertFrom-Json -AsHashtable
            $p.web.url = 'https://example.invalid/v2'
            $p.notype.args = @('changed')
            Write-JsonFile $profileFile $p
            $items = @(Get-Plan $script:Manifest | Sort-Object { $_.Id -ne 'web' })

            $failing = New-FakeCli -FailAddCall 1
            $output = $null
            $err = $null
            try {
                $output = Invoke-McpApply -Items $items -Manifest $script:Manifest -BackupDir $script:BackupDir `
                    -Cli $failing.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver *>&1
            }
            catch { $err = $_ }

            $err | Should -Not -BeNullOrEmpty
            "$err" | Should -Match "'web'"
            "$err" | Should -Not -Match ([regex]::Escape($script:Secret))
            ($output | Out-String) | Should -Not -Match ([regex]::Escape($script:Secret))
            ((Read-Servers).web | ConvertTo-Json -Depth 10 -Compress) | Should -Be $before
            $failing.State.Calls | Should -Be @('remove web', 'add-json web', 'add-json web')
            $script:Manifest.mcp.web.desiredSha256 | Should -Be $recorded
            $script:Manifest.mcp.Keys | Should -Contain 'plain'
        }

        It 'keeps earlier manifest entries and stops when a create fails' {
            $items = @(Get-Plan $script:Manifest | Sort-Object { $_.Id -ne 'plain' })
            $failing = New-FakeCli -FailAddCall 2
            { Invoke-McpApply -Items $items -Manifest $script:Manifest -BackupDir $script:BackupDir `
                    -Cli $failing.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver } |
                Should -Throw
            $script:Manifest.mcp.Keys | Should -Be @('plain')
            $failing.State.Calls | Should -HaveCount 2
        }

        It 'leaves local-edit, conflict and skip items alone' {
            $items = @(
                [pscustomobject]@{ Kind = 'mcp'; Id = 'plain'; Action = 'local-edit'; Source = 'core/mcp.json'; Target = 'plain'; Detail = $null }
                [pscustomobject]@{ Kind = 'mcp'; Id = 'web'; Action = 'conflict'; Source = 'profiles/home/mcp.json'; Target = 'web'; Detail = $null }
                [pscustomobject]@{ Kind = 'mcp'; Id = 'notype'; Action = 'skip-missing-secret'; Source = 'profiles/home/mcp.json'; Target = 'notype'; Detail = 'secret arg missing' }
            )
            $fake = New-FakeCli
            Invoke-McpApply -Items $items -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver
            $fake.State.Calls | Should -HaveCount 0
            $script:Manifest.mcp.Count | Should -Be 0
        }

        It 'emits no output, so neither CLI output nor the secret is echoed' {
            $fake = New-FakeCli
            $output = Invoke-McpApply -Items (Get-Plan $script:Manifest) -Manifest $script:Manifest -BackupDir $script:BackupDir `
                -Cli $fake.Cli -Repo $script:Repo -ClaudeJsonPath $script:ClaudeJson -Resolver $script:Resolver *>&1
            $output | Should -BeNullOrEmpty
            (Get-Content -Raw $script:ClaudeJson) | Should -Match ([regex]::Escape($script:Secret))
            ($script:Manifest | ConvertTo-Json -Depth 10) | Should -Not -Match ([regex]::Escape($script:Secret))
        }
    }
}
