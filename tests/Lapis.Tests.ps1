BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $RepoRoot 'scripts' 'Dotclaude.psm1') -Force
    $script:Req = Get-Content -Raw (Join-Path $RepoRoot 'requirements.json') | ConvertFrom-Json -AsHashtable
    $script:V = [version]'2.1.358'
    $script:NewId = { [guid]::NewGuid().ToString('N') }

    # On Windows `bash` on PATH can be WSL's, which has another file system, so Git's own is used.
    $script:Bash = if ($IsWindows) { [IO.Path]::GetFullPath((Join-Path (& git --exec-path) '../../../bin/bash.exe')) } else { 'bash' }

    function Write-TestFile([string]$Path, [string]$Text) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
        [IO.File]::WriteAllText($Path, $Text.Replace("`r`n", "`n"), [Text.UTF8Encoding]::new($false))
    }

    function Get-Items([string]$Repo, [string]$Profile, $Manifest, [string]$ClaudeHome) {
        if (-not $ClaudeHome) { $ClaudeHome = Join-Path $TestDrive (& $script:NewId) }
        if (-not $Manifest) { $Manifest = New-EmptyManifest }
        @(Get-FilesPlan -Repo $Repo -Profile $Profile -ClaudeHome $ClaudeHome -Manifest $Manifest -Version $script:V -Requirements $script:Req)
    }

    # Runs a script with HOME changed for that run only. Programs in $BinDir come before all others; the folder is put
    # on PATH inside bash, because Git's bash.exe puts its own folders first.
    function Invoke-Bash([string[]]$Arguments, [string]$HomeDir, [string]$BinDir) {
        $old = $env:HOME
        try {
            $env:HOME = $HomeDir
            if ($BinDir) { $Arguments = @('-c', 'PATH=$(cd "$0" && pwd):$PATH exec bash "$@"', $BinDir.Replace('\', '/')) + $Arguments }
            $out = & $script:Bash @Arguments 2>&1
            [pscustomobject]@{ Code = $LASTEXITCODE; Out = (@($out) -join "`n") }
        }
        finally { $env:HOME = $old }
    }
}

Describe 'profile.json' {
    BeforeEach {
        $script:Repo = Join-Path $TestDrive (& $NewId)
        foreach ($s in 'alpha', 'winonly') { Write-TestFile (Join-Path $Repo "core/skills/$s/SKILL.md") "---`nname: $s`ndescription: d`n---`nbody`n" }
        Write-TestFile (Join-Path $Repo 'core/hooks/win.ps1') "exit 0`n"
        Write-TestFile (Join-Path $Repo 'profiles/home/agents/verify.md') "---`nname: verify`ndescription: d`n---`nbody`n"
        $script:SetProfile = { param($config) Write-TestFile (Join-Path $Repo 'profiles/lapis/profile.json') (ConvertTo-Json $config) }
    }

    It 'leaves out core items and borrows an agent from another profile, for its own profile only' {
        & $SetProfile @{ leaveOut = @('skills/winonly', 'hooks/win.ps1'); borrow = @('profiles/home/agents/verify.md') }
        $items = Get-Items $Repo lapis
        $items.Id | Should -Be @('alpha', 'verify.md')
        $items[1].Source | Should -Be 'profiles/home/agents/verify.md'
        (Get-Items $Repo work).Id | Should -Be @('alpha', 'winonly', 'win.ps1')
    }

    It 'removes an item that was installed before it was left out' {
        $claude = Join-Path $TestDrive (& $NewId)
        Write-TestFile (Join-Path $claude 'hooks/win.ps1') "exit 0`n"
        $m = New-EmptyManifest
        $m.files['hooks/win.ps1'] = @{ sha256 = (Get-ContentHash -Text "exit 0`n"); source = 'core/hooks/win.ps1' }
        & $SetProfile @{ leaveOut = @('hooks/win.ps1') }
        (Get-Items $Repo lapis $m $claude | Where-Object Id -eq 'win.ps1').Action | Should -Be 'remove'
    }

    It 'stops on <Name>' -ForEach @(
        @{ Name = 'a left-out item that is not in the repo'; Config = @{ leaveOut = @('skills/gone') } }
        @{ Name = 'a borrowed file that is not in the repo'; Config = @{ borrow = @('profiles/home/agents/gone.md') } }
        @{ Name = 'a borrowed skill that is not in the repo'; Config = @{ borrow = @('profiles/home/skills/gone') } }
        @{ Name = 'a borrowed file of a skill'; Config = @{ borrow = @('core/skills/alpha/SKILL.md') } }
    ) {
        & $SetProfile $Config
        { Get-Items $Repo lapis } | Should -Throw '*profile.json*'
    }

    It 'links a borrowed skill like any other, for its own profile only, and removes the link when it is no longer borrowed' {
        $skill = Join-Path $Repo 'profiles/home/skills/deep'
        Write-TestFile (Join-Path $skill 'SKILL.md') "---`nname: deep`ndescription: d`n---`nbody`n"
        $claude = Join-Path $TestDrive (& $NewId)
        $m = New-EmptyManifest
        $apply = { Invoke-FilesApply -Items (Get-Items $Repo lapis $m $claude) -ClaudeHome $claude -BackupDir (Join-Path $claude 'backups') -Manifest $m }

        & $SetProfile @{ borrow = @('profiles/home/skills/deep') }
        & $apply
        $link = Join-Path $claude 'skills/deep'
        $state = Get-FilesPathState -Path $link
        $state.State | Should -Be 'link'
        $state.Target | Should -Be (ConvertTo-FilesFullPath $skill)
        (Get-Items $Repo lapis $m $claude | Where-Object Id -eq 'deep').Action | Should -Be 'noop'
        (Get-Items $Repo work).Id | Should -Not -Contain 'deep'

        & $SetProfile @{}
        & $apply
        Test-Path -LiteralPath $link | Should -BeFalse
        Join-Path $skill 'SKILL.md' | Should -Exist
    }
}

Describe 'the lapis profile' {
    BeforeAll {
        $script:Items = Get-Items $RepoRoot lapis
        $script:Settings = Get-DesiredSettings -Repo $RepoRoot -Profile lapis
        $script:Mcp = Get-McpTemplates -Repo $RepoRoot -Profile lapis
        $script:Text = Get-ClaudeMdText -Repo $RepoRoot -Profile lapis -LocalDir (Join-Path $TestDrive 'none')
    }

    It 'installs every core skill, agent and hook except the ones it leaves out' {
        $config = Get-Content -Raw (Join-Path $RepoRoot 'profiles/lapis/profile.json') | ConvertFrom-Json
        $core = @(Get-Items $RepoRoot none | ForEach-Object Source)
        $left = @($config.leaveOut | ForEach-Object { "core/$_" })
        @($core | Where-Object { $_ -notin $Items.Source }) | Sort-Object | Should -Be ($left | Sort-Object)
        $Items.Id | Should -Contain 'deploy-verifier.md'
    }

    It 'borrows ponder with its hook, and name' {
        foreach ($source in 'skills/ponder', 'hooks/ponder.cjs', 'skills/name') { $Items.Source | Should -Contain "profiles/home/$source" }
    }

    It 'enables Workshop and the plugins of core, each from a marketplace it can reach' {
        $plugins = $Settings.enabledPlugins
        @($plugins.Keys) | Sort-Object | Should -Be @('frontend-design@claude-plugins-official', 'workshop@workshop')
        $plugins.Values | Should -Not -Contain $false
        $markets = $Settings.extraKnownMarketplaces
        foreach ($plugin in $plugins.Keys) { @($markets.Keys) | Should -Contain ($plugin -split '@')[1] }
        ConvertTo-CanonicalJson $markets['workshop'] | Should -Be '{"source":{"path":"/home/lapis/projects/workshop-live","source":"directory"}}'
    }

    It 'holds the whole shared CLAUDE.md, unchanged' {
        $core = [IO.File]::ReadAllText((Join-Path $RepoRoot 'core/CLAUDE.md')).Replace("`r`n", "`n").TrimEnd("`n")
        $Text.StartsWith("$core`n`n") | Should -BeTrue
        $Text | Should -Match '(?m)^- `RAM_GB: 8`'
    }

    It 'lets a session ask to skip permission prompts and makes none do so by itself' {
        # Background sessions ignore bypassPermissions unless the acceptance is in the user's settings.
        $Settings['skipDangerousModePermissionPrompt'] | Should -BeTrue
        foreach ($key in 'permissions', 'autoMode', 'skipAutoPermissionPrompt', 'sandbox') { $Settings.Contains($key) | Should -BeFalse -Because $key }
        ConvertTo-CanonicalJson $Settings | Should -Not -Match 'bypassPermissions|defaultMode|dangerously'
    }

    It 'registers every core hook as core does, except the browser reaper' {
        $core = Get-Content -Raw (Join-Path $RepoRoot 'core/settings.json') | ConvertFrom-Json -AsHashtable -Depth 100
        $list = { param($hooks) foreach ($name in $hooks.Keys) { foreach ($group in $hooks[$name]) { foreach ($hook in $group.hooks) { "$name [$($group['matcher'])] $(ConvertTo-CanonicalJson $hook)" } } } }
        $own = @(& $list $Settings.hooks)
        $missing = @(& $list $core.hooks | Where-Object { $_ -cnotin $own })
        $missing.Count | Should -Be 1
        $missing[0] | Should -BeLike 'SessionStart *mcp-browser-reaper.ps1*'
        $own -join "`n" | Should -Not -Match 'mcp-browser-reaper'
        $own -join "`n" | Should -Match 'SessionStart .*guard-check\.sh'
    }

    It 'has every server of the laptop, and none needs a Windows program or a variable that only the PC sets' {
        $pc = Get-McpTemplates -Repo $RepoRoot -Profile home
        @($Mcp.Keys) | Sort-Object | Should -Be (@($pc.Keys) | Sort-Object)
        foreach ($server in $Mcp.Values) { ConvertTo-CanonicalJson $server.Definition | Should -Not -Match 'wsl|\.exe|\.ps1|\\|\$\{' }
        $Mcp.playwright.Definition.args | Should -Contain '--headless'
        $Mcp.kraken.Definition.command | Should -Be '/home/lapis/.local/bin/kraken'
        $Mcp.kraken.Definition.args | Should -Be @('mcp', '-s', 'market,account,paper')
        $Mcp.kraken.Definition.env['KRAKEN_API_KEY'] | Should -Be '{{strongbox:kraken-api-key}}'
        $Mcp.kraken.Definition.env['KRAKEN_API_SECRET'] | Should -Be '{{strongbox:kraken-api-secret}}'
    }

    It 'takes each key from Strongbox, and reaches every server on the web as the laptop does' {
        $names = @($Mcp.Values | ForEach-Object { Get-McpPlaceholderNames $_.Definition }) | Sort-Object
        $names | Should -Be (@('FAL_API_KEY', 'GOOGLE_VISION_API_KEY', 'kraken-api-key', 'kraken-api-secret', 'mcp.github.token', 'retell-personal-mcp-key') | Sort-Object)
        $pc = Get-McpTemplates -Repo $RepoRoot -Profile home
        foreach ($name in $pc.Keys) {
            if ($pc[$name].Definition['type'] -ne 'http') { continue }
            $expected = (ConvertTo-CanonicalJson $pc[$name].Definition).Replace('${FAL_API_KEY}', '{{strongbox:FAL_API_KEY}}')
            ConvertTo-CanonicalJson $Mcp[$name].Definition | Should -Be $expected
        }
    }

    It 'gives a reason for each thing that differs from the laptop' {
        $differences = Get-Content -Raw (Join-Path $RepoRoot 'profiles/lapis/differences.json') | ConvertFrom-Json -AsHashtable
        @($differences.Keys) | Should -Be @('servers', 'plugins', 'skills', 'hooks', 'agents', 'commands', 'settings')
        foreach ($kind in $differences.Keys) {
            foreach ($name in $differences[$kind].Keys) { $differences[$kind][$name] | Should -Match '\w{2,} .*\.$' -Because "$kind, $name" }
        }
        $differences.servers.Count | Should -Be 0
        @($differences.plugins.Keys) | Should -Be @('agents-observe@agents-observe')
        $skills = { param($profile) @(Get-Items $RepoRoot $profile | Where-Object Kind -eq 'skill' | ForEach-Object Id) }
        $own = & $skills lapis
        @($differences.skills.Keys) | Sort-Object | Should -Be (& $skills home | Where-Object { $_ -notin $own } | Sort-Object)
    }

    It 'tells a session where the differences are, where rules go, how to deploy and what to do about a cost' {
        $own = [IO.File]::ReadAllText((Join-Path $RepoRoot 'profiles/lapis/CLAUDE.md'))
        foreach ($name in $Mcp.Keys) { $own | Should -Match "``$([regex]::Escape($name))``" }
        $own | Should -Match 'profiles/lapis/differences\.json'
        $own | Should -Match '`canvas rule` commands belong on the PC'
        $own | Should -Match '`~/projects/jordanbot/deploy/lapis/deploy\.sh`'
        $own | Should -Not -Match 'git pull --ff-only && npm ci|Workshop plugin and its `canvas` command are not here'
        $own | Should -Match '(?s)costs money.{0,200}undone'
    }

    It 'every hook that the <P> profile registers is a script it installs' -ForEach @(@{ P = 'home' }, @{ P = 'lapis' }) {
        $installed = @(Get-Items $RepoRoot $P | Where-Object Kind -eq 'hook' | ForEach-Object Id)
        $registered = @([regex]::Matches((ConvertTo-CanonicalJson (Get-DesiredSettings -Repo $RepoRoot -Profile $P)), '\.claude/hooks/([\w.-]+)') | ForEach-Object { $_.Groups[1].Value })
        $registered.Count | Should -BeGreaterThan 5
        $registered | Where-Object { $_ -notin $installed } | Should -BeNullOrEmpty
    }
}

Describe 'secrets-guard hook' {
    BeforeAll {
        function Invoke-SecretsGuard([string]$Command, [string]$AgentType) {
            $payload = @{ tool_name = 'Bash'; tool_input = @{ command = $Command } }
            if ($AgentType) { $payload.agent_type = $AgentType }
            ConvertTo-Json $payload -Compress | & pwsh -NoProfile -File (Join-Path $RepoRoot 'core/hooks/secrets-guard.ps1') 2>&1 | Out-Null
            $LASTEXITCODE
        }
    }

    It 'refuses a subagent the vault folder with either slash, and lets the main session through' {
        Invoke-SecretsGuard 'ls ~/.secretmanagement/localstore' 'general-purpose' | Should -Be 2
        Invoke-SecretsGuard 'dir secretmanagement\localstore' 'general-purpose' | Should -Be 2
        Invoke-SecretsGuard 'ls ~/.secretmanagement/localstore' '' | Should -Be 0
        Invoke-SecretsGuard 'ls ~/projects' 'general-purpose' | Should -Be 0
    }
}

Describe 'guard-check hook' {
    BeforeEach {
        $script:HomeDir = Join-Path $TestDrive (& $NewId)
        $script:Hooks = Join-Path $HomeDir '.claude' 'hooks'
        New-Item -ItemType Directory -Path $Hooks -Force | Out-Null
        Copy-Item (Join-Path $RepoRoot 'core/hooks/*') $Hooks
        Copy-Item (Join-Path $RepoRoot 'profiles/lapis/hooks/guard-check.sh') $Hooks
        $script:Check = { Invoke-Bash @((Join-Path $Hooks 'guard-check.sh').Replace('\', '/')) $HomeDir }
    }

    It 'is silent while every guard refuses' {
        $r = & $Check
        $r.Code | Should -Be 0
        $r.Out | Should -BeNullOrEmpty
    }

    It 'names a guard that is missing and one that lets the call through, and no other' {
        Remove-Item -LiteralPath (Join-Path $Hooks 'secrets-guard.ps1')
        [IO.File]::WriteAllText((Join-Path $Hooks 'piped-git-guard.cjs'), 'process.exit(0)')
        $r = & $Check
        $r.Code | Should -Be 0
        $o = $r.Out | ConvertFrom-Json
        $o.hookSpecificOutput.hookEventName | Should -Be 'SessionStart'
        $o.hookSpecificOutput.additionalContext | Should -BeLike '*secrets-guard.ps1 piped-git-guard.cjs.*'
        $o.hookSpecificOutput.additionalContext | Should -Not -BeLike '*review-desk-guard*'
        $o.systemMessage | Should -Be $o.hookSpecificOutput.additionalContext
    }

    It 'checks every script that core registers on PreToolUse' {
        $core = Get-Content -Raw (Join-Path $RepoRoot 'core/settings.json') | ConvertFrom-Json -AsHashtable -Depth 100
        $check = Get-Content -Raw (Join-Path $RepoRoot 'profiles/lapis/hooks/guard-check.sh')
        foreach ($m in [regex]::Matches((ConvertTo-CanonicalJson $core.hooks.PreToolUse), '\.claude/hooks/([\w.-]+)')) {
            $check | Should -Match "must_refuse $([regex]::Escape($m.Groups[1].Value)) "
        }
    }
}

Describe 'scripts/lapis.sh on the PC' {
    BeforeAll {
        # A copy of the scripts without the profiles, so a run has no keys to send unless a test names some.
        $script:CopyScripts = {
            param([string]$To)
            New-Item -ItemType Directory -Path (Join-Path $To 'scripts') -Force | Out-Null
            foreach ($part in 'lapis.sh', 'Dotclaude.psm1', 'lib') { Copy-Item (Join-Path $RepoRoot 'scripts' $part) (Join-Path $To 'scripts') -Recurse }
            (Join-Path $To 'scripts/lapis.sh').Replace('\', '/')
        }
        $script:Script = & $CopyScripts (Join-Path $TestDrive (& $NewId))
    }

    BeforeEach {
        # A stand-in for ssh: it runs a command in a folder that plays the device, and keeps what the last step gets.
        $script:Root = Join-Path $TestDrive (& $NewId)
        $script:Mark = & $NewId
        $script:Pc = Join-Path $Root 'pc'
        $script:Device = Join-Path $Root 'device'
        $script:Bin = Join-Path $Root 'bin'
        $script:House = Join-Path $Pc '.claude' 'rules' 'house'
        New-Item -ItemType Directory -Path $Device, $House -Force | Out-Null
        $unix = { param($p) $p.Replace('\', '/') }
        Write-TestFile (Join-Path $Bin 'ssh') @"
#!/usr/bin/env bash
cmd="`${@: -1}"
printf '%s\n' "`$*" >>'$(& $unix $Root)/calls'
[ ! -e '$(& $unix $Root)/away' ] || exit 255
if env | grep -q '$($Mark.Insert(1, '[').Insert(3, ']'))'; then echo 'environment of ssh' >>'$(& $unix $Root)/found-ssh'; fi
for name in `$(cat '$(& $unix $Root)/drop' 2>/dev/null); do
  case "`$cmd" in *set*"`$name"*) head -c 3 >/dev/null; exit 255 ;; esac
done
case "`$cmd" in
  *' bash -ls '*) printf '%s' "`$cmd" >'$(& $unix $Root)/args'; cat >'$(& $unix $Root)/stdin'; exit "`$(cat '$(& $unix $Root)/stuck' 2>/dev/null || echo 0)" ;;
  *) export HOME='$(& $unix $Device)'; cd "`$HOME" && bash -c "`$cmd" ;;
esac
"@
        if (-not $IsWindows) { & chmod +x (Join-Path $Bin 'ssh') }
        foreach ($step in 'Register-StrongboxVault', 'Install-StrongboxModule') {
            Write-TestFile (Join-Path $Device "strongbox/$step.ps1") "Add-Content -LiteralPath '$Root/steps' -Value $step`n"
        }
        # Git for Windows turns line ends on a checkout, which Linux does not.
        Write-TestFile (Join-Path $Device '.gitconfig') "[core]`n`tautocrlf = false`n"
        $script:Workshop = Join-Path $Pc 'projects/workshop'
        & git init -q -b main $Workshop
        & git -C $Workshop config core.autocrlf false
        & git -C $Workshop config commit.gpgsign false
        & git -C $Workshop config user.name t
        & git -C $Workshop config user.email t@example.com
        # Commits on the PC's `live`, which like the real one is not the branch that is checked out.
        $script:SaveLive = {
            param([string]$Text)
            & git -C $Workshop checkout -q -B live
            Write-TestFile (Join-Path $Workshop 'plugin/bin/canvas') "#!/usr/bin/env bash`necho $Text`n"
            & git -C $Workshop add plugin
            & git -C $Workshop update-index --chmod=+x plugin/bin/canvas
            & git -C $Workshop commit -q -m $Text
            & git -C $Workshop checkout -q -B main
            & git -C $Workshop rev-parse live
        }
        $script:Live = & $SaveLive one
        $script:Copy = Join-Path $Device 'projects/workshop-live'
        $script:CopyCanvas = Join-Path $Copy 'plugin/bin/canvas'
        & git init -q -b main $House
        & git -C $House config core.autocrlf false
        $script:SaveList = {
            param([string]$Text)
            [IO.File]::WriteAllText((Join-Path $House 'rules.md'), $Text)
            & git -C $House add rules.md
            & git -C $House -c user.name=t -c user.email=t@example.com commit -q -m list
        }
        & $SaveList ("# House rules`n`nRank order.`n`n- [owls] (jordan) Count the owls.`n" + '<!-- {"source":{"words":"made-up words"}} -->' + "`n- [teal] (limit) It is teal.`n" + '<!-- {"source":{}} -->' + "`n")
        $script:DeviceList = Join-Path $Device '.claude/rules/house/rules.md'
        $script:StateFile = Join-Path $Device '.local/state/dotclaude-setup.json'
        # What the device half is told about the part of the PC.
        $script:Told = { (Invoke-Bash @('-c', ([IO.File]::ReadAllText((Join-Path $Root 'args')) -replace ' timeout .*', '; printf %s "$RUN_PROBLEMS"')) $Pc).Out }
        $script:Run = { param([string[]]$Rest) Invoke-Bash (@($Script) + @($Rest | Where-Object { $_ })) $Pc $Bin }
    }

    It 'sends the rules without their sources, again after a change, and sends itself to the device' {
        $r = & $Run
        $r.Code | Should -Be 0 -Because $r.Out
        [IO.File]::ReadAllText($DeviceList) | Should -Be "# House rules`n`nRank order.`n`n- [owls] (jordan) Count the owls.`n- [teal] (limit) It is teal.`n"
        (Get-Content -Raw (Join-Path $Root 'stdin')) | Should -Be (Get-Content -Raw $Script)
        (Get-Content -Raw (Join-Path $Root 'args')).Trim() | Should -Be "RUN_PROBLEMS='' timeout -k 30 1800 bash -ls --"

        & $SaveList "# House rules`n`n- [owls] (jordan) Count no owls.`n"
        (& $Run).Code | Should -Be 0
        [IO.File]::ReadAllText($DeviceList) | Should -Be "# House rules`n`n- [owls] (jordan) Count no owls.`n"
    }

    It 'sends nothing when a source is not on a line of its own' {
        & $SaveList ("- [owls] (jordan) Count the owls. " + '<!-- {"source":{"words":"made-up words"}} -->' + "`n")
        $r = & $Run
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Not -Match 'made-up words'
        $DeviceList | Should -Not -Exist
        Join-Path $Root 'stdin' | Should -Not -Exist
    }

    It 'passes a conflict choice through both shells unchanged' {
        # A file carries the JSON, because PowerShell and Windows each have rules of their own for quotes in arguments.
        Write-TestFile (Join-Path $Root 'call.sh') "bash '$Script' -Resolve '{`"claudemd:CLAUDE.md`":`"repo`"}'`n"
        (Invoke-Bash @((Join-Path $Root 'call.sh').Replace('\', '/')) $Pc $Bin).Code | Should -Be 0
        Write-TestFile (Join-Path $Root 'show.sh') ((Get-Content -Raw (Join-Path $Root 'args')).Replace('bash -ls --', 'printf "<%s>"') + "`n")
        (Invoke-Bash @((Join-Path $Root 'show.sh').Replace('\', '/')) $Pc).Out | Should -Be '<-Resolve><{"claudemd:CLAUDE.md":"repo"}>'
    }

    It 'stops before the device when the list has an uncommitted edit' {
        [IO.File]::WriteAllText((Join-Path $House 'rules.md'), 'edited')
        $r = & $Run
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match 'uncommitted edit'
        Join-Path $Root 'stdin' | Should -Not -Exist
        $state = Get-Content -Raw $StateFile | ConvertFrom-Json -AsHashtable
        $state.error | Should -Match 'House Rules could not be sent'
        $state.Contains('goodAt') | Should -BeFalse
    }

    It 'ends with 75 and sends nothing when the Lapis is away' {
        Write-TestFile (Join-Path $Root 'away') ''
        $r = & $Run
        $r.Code | Should -Be 75
        $r.Out | Should -Match 'could not be reached'
        @(Get-Content (Join-Path $Root 'calls')).Count | Should -Be 1
    }

    It 'ends with <Code> when the device half ends with <Half>' -ForEach @(
        @{ Half = 255; Code = 75 }, @{ Half = 75; Code = 75 }, @{ Half = 124; Code = 75 }, @{ Half = 137; Code = 75 }, @{ Half = 1; Code = 1 }
    ) {
        Write-TestFile (Join-Path $Root 'stuck') "$Half"
        (& $Run).Code | Should -Be $Code
    }

    It 'gives every connection a limit for a dead line' {
        (& $Run).Code | Should -Be 0
        $calls = @(Get-Content (Join-Path $Root 'calls'))
        $calls.Count | Should -BeGreaterThan 4
        $calls | Should -Match 'ConnectTimeout=20 .*ServerAliveInterval=15 .*ServerAliveCountMax=4'
    }

    It 'makes the copy of Workshop on the first run and updates its checkout after a commit' {
        $r = & $Run
        $r.Code | Should -Be 0 -Because $r.Out
        & git -C $Copy rev-parse HEAD | Should -Be $Live
        & git -C $Copy branch --show-current | Should -Be 'live'
        & git -C $Copy config receive.denyCurrentBranch | Should -Be 'updateInstead'
        [IO.File]::ReadAllText($CopyCanvas) | Should -Be "#!/usr/bin/env bash`necho one`n"

        $next = & $SaveLive two
        $r = & $Run
        $r.Code | Should -Be 0 -Because $r.Out
        & git -C $Copy rev-parse HEAD | Should -Be $next
        [IO.File]::ReadAllText($CopyCanvas) | Should -Be "#!/usr/bin/env bash`necho two`n"
        & git -C $Copy status --porcelain | Should -BeNullOrEmpty
    }

    It 'changes nothing in the copy of Workshop when there is nothing new' {
        (& $Run).Code | Should -Be 0
        $state = { (Get-Item $CopyCanvas).LastWriteTimeUtc.Ticks; Get-Content (Join-Path $Copy '.git/logs/HEAD'); Get-Content (Join-Path $Copy '.git/config') }
        $before = & $state
        $r = & $Run
        $r.Code | Should -Be 0 -Because $r.Out
        & $state | Should -Be $before
    }

    It 'ends with an error that names local changes in the copy, <Name>, and leaves them' -ForEach @(
        @{ Name = 'with a new commit to send'; New = $true }
        @{ Name = 'with nothing new to send'; New = $false }
    ) {
        (& $Run).Code | Should -Be 0
        Write-TestFile $CopyCanvas "edited there`n"
        if ($New) { & $SaveLive two | Out-Null }
        Remove-Item (Join-Path $Root 'stdin')
        $r = & $Run
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match 'local changes'
        $r.Out | Should -Match 'plugin/bin/canvas'
        [IO.File]::ReadAllText($CopyCanvas) | Should -Be "edited there`n"
        & git -C $Copy rev-parse HEAD | Should -Be $Live
        Join-Path $Root 'stdin' | Should -Exist
    }

    It 'updates the device and then ends with an error when Workshop cannot be sent: <Name>' -ForEach @(
        @{ Name = 'the push fails'; Break = { Write-TestFile (Join-Path $Copy '.git/hooks/pre-receive') "#!/bin/sh`nexit 1`n"; if (-not $IsWindows) { & chmod +x (Join-Path $Copy '.git/hooks/pre-receive') } } }
        @{ Name = 'the copy has a commit of its own'; Break = { & git -C $Copy -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m own } }
        @{ Name = 'the copy is on another branch'; Break = { & git -C $Copy checkout -q -b other } }
        @{ Name = 'the PC has no Workshop'; Break = { Rename-Item $Workshop 'gone' } }
    ) {
        (& $Run).Code | Should -Be 0
        & $SaveLive two | Out-Null
        & $Break
        Remove-Item (Join-Path $Root 'stdin')
        $r = & $Run
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match 'Workshop was not sent'
        & $Told | Should -Match 'Workshop was not sent'
        Join-Path $Root 'stdin' | Should -Exist
    }

    Context 'with keys to send' {
        BeforeEach {
            # A copy of the repo whose profiles name made-up keys.
            $script:KeyRepo = Join-Path $Root 'repo'
            $script:KeyScript = & $CopyScripts $KeyRepo
            $script:SetNames = {
                param([string]$Profile, [string[]]$Names)
                $servers = [ordered]@{}
                foreach ($n in $Names) { $servers["server$($servers.Count)"] = @{ type = 'http'; url = 'https://example.com'; headers = @{ Authorization = "Bearer {{strongbox:$n}}" } } }
                Write-TestFile (Join-Path $KeyRepo "profiles/$Profile/mcp.json") (ConvertTo-Json $servers -Depth 9)
            }

            # The two sides run at the same time, so each writes files of its own.
            # Both vaults are folders with a file for each key. In a vault `made-up-key` stands as $Mark, which no other
            # process on this machine holds, and the stand-ins look for it while a value is on its way.
            $script:Temp = Join-Path $Root 'tmp'
            $script:PcVault = Join-Path $Root 'pc-vault'
            $script:DeviceVault = Join-Path $Root 'device-vault'
            New-Item -ItemType Directory -Path $Temp, $PcVault, $DeviceVault | Out-Null
            $script:SetKey = { param([string]$Vault, [string]$Name, [string]$Value) [IO.File]::WriteAllText((Join-Path $Vault $Name), $Value.Replace('made-up-key', $Mark), [Text.UTF8Encoding]::new($false)) }
            $script:GetKey = { param([string]$Name) $f = Join-Path $DeviceVault $Name; if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f).Replace($Mark, 'made-up-key') } }
            Write-TestFile (Join-Path $Root 'look.ps1') @"
param([string]`$Side)
`$mark = '$($Mark.Insert(1, '[').Insert(3, ']'))'
`$commands = if (`$IsWindows) { (Get-CimInstance Win32_Process).CommandLine } else { & ps -eww -o args }
if (`$commands -match `$mark) { Add-Content "$Root/found-`$Side" "process list, `$Side" }
if ((Get-ChildItem env:).Value -match `$mark) { Add-Content "$Root/found-`$Side" "environment, `$Side" }
# Another PowerShell makes and deletes a file there while it starts.
if (Get-ChildItem '$Temp' -Recurse -File -Force -ErrorAction Ignore | Where-Object { `$file = `$_.FullName; try { [IO.StreamReader]::new([IO.File]::Open(`$file, 'Open', 'Read', 'ReadWrite, Delete')).ReadToEnd() -match `$mark } catch { Start-Sleep -Milliseconds 200; if ([IO.File]::Exists(`$file)) { throw } } }) { Add-Content "$Root/found-`$Side" "temporary folder, `$Side" }
Add-Content "$Root/looked-`$Side" looked
"@
            Write-TestFile (Join-Path $Pc 'projects/strongbox/bin/strongbox.ps1') @"
`$ErrorActionPreference = 'Stop'
& '$Root/look.ps1' pc
if (`$args[0] -cne 'get' -or `$args[2] -cne '--real') { throw 'Refusing to reveal.' }
if (Test-Path '$Root/locked') { throw 'The vault is locked.' }
`$file = Join-Path '$PcVault' `$args[1]
if (-not (Test-Path -LiteralPath `$file)) { [Console]::Error.WriteLine('Strongbox: missing or unreadable secret.'); throw 'missing' }
`$value = [IO.File]::ReadAllText(`$file)
if (`$value -match 'unreadable') { Write-Host `$value; Write-Warning `$value; [Console]::Error.WriteLine(`$value); throw "Cannot read `$value" }
`$value
"@
            # Like the real one it drops line breaks at the end of its input and refuses an empty value.
            Write-TestFile (Join-Path $Device 'strongbox/bin/strongbox.ps1') @"
`$ErrorActionPreference = 'Stop'
if (`$args[0] -cne 'set' -or `$args[2] -cne '-') { throw 'Usage' }
Add-Content '$Root/steps' "set `$(`$args[1])"
`$all = [IO.MemoryStream]::new()
[Console]::OpenStandardInput().CopyTo(`$all)
`$value = [Text.Encoding]::UTF8.GetString(`$all.ToArray()).TrimEnd("``r", "``n")
& '$Root/look.ps1' device
if (-not `$value) { throw 'Usage' }
if (`$value -match 'unwritable') { Write-Host `$value; [Console]::Error.WriteLine(`$value); throw "Cannot store `$value" }
[IO.File]::WriteAllText((Join-Path '$DeviceVault' `$args[1]), `$value, [Text.UTF8Encoding]::new(`$false))
"Set '`$(`$args[1])'."
"@
            $script:RunKeys = {
                param([switch]$Trace)
                $old = @{}
                foreach ($v in 'TEMP', 'TMP', 'TMPDIR') { $old[$v] = [Environment]::GetEnvironmentVariable($v); [Environment]::SetEnvironmentVariable($v, $Temp) }
                try { Invoke-Bash (@(if ($Trace) { '-x' }) + $KeyScript) $Pc $Bin }
                finally { foreach ($v in $old.Keys) { [Environment]::SetEnvironmentVariable($v, $old[$v]) } }
            }
            $script:Steps = { @(Get-Content (Join-Path $Root 'steps')) }
            $script:AssertUnseen = {
                param($Result)
                $Result.Out | Should -Not -Match $Mark
                Get-Content (Join-Path $Root 'found-*') -ErrorAction Ignore | Should -BeNullOrEmpty
                Get-ChildItem $Root -Recurse -File -Force | Where-Object { $_.DirectoryName -notin $PcVault, $DeviceVault } |
                    Where-Object { [IO.File]::ReadAllText($_.FullName) -match $Mark } | Should -BeNullOrEmpty
            }
        }

        It 'sends the keys that the lapis profile names, and nothing shows them on the way' {
            & $SetNames lapis 'owl.key', 'teal.key', 'owl.key'
            & $SetNames home 'home.key'
            foreach ($n in 'owl.key', 'teal.key', 'home.key', 'spare.key') { & $SetKey $PcVault $n "made-up-key of $n" }
            $r = & $RunKeys -Trace
            $r.Code | Should -Be 0 -Because $r.Out
            & $GetKey 'owl.key' | Should -BeExactly 'made-up-key of owl.key'
            & $GetKey 'teal.key' | Should -BeExactly 'made-up-key of teal.key'
            (Get-ChildItem $DeviceVault).Name | Should -Be @('owl.key', 'teal.key')
            & $Steps | Should -Be @('Register-StrongboxVault', 'Install-StrongboxModule', 'set owl.key', 'set teal.key')
            Get-Content (Join-Path $Root 'calls') -Raw | Should -Not -Match 'home\.key|spare\.key'
            Get-Content (Join-Path $Root 'calls') -Tail 1 | Should -BeLike '*bash -ls --*'
            # The search itself ran on both sides, while each value was on its way.
            foreach ($side in 'pc', 'device') { @(Get-Content (Join-Path $Root "looked-$side")).Count | Should -Be 2 }
            & $AssertUnseen $r
        }

        It 'brings a value over byte for byte' {
            $values = [ordered]@{
                quotes    = 'made-up-key ''single'' "double" `tick`'
                shell     = 'made-up-key $HOME $(id) \n \\ %s !x *'
                letters   = "made-up-key $([char]0xfc)$([char]0x6f22)$([char]::ConvertFromUtf32(0x1f989))"
                lines     = "made-up-key one`ntwo`r`nthree"
                spaces    = " `t--made-up-key "
                'odd $n'' x' = 'made-up-key under an odd name'
            }
            foreach ($n in $values.Keys) { & $SetKey $PcVault $n $values[$n] }
            & $SetNames lapis @($values.Keys)
            $r = & $RunKeys
            $r.Code | Should -Be 0 -Because $r.Out
            foreach ($n in $values.Keys) { & $GetKey $n | Should -BeExactly $values[$n] -Because $n }
            & $AssertUnseen $r
        }

        It 'names each key that fails, leaves its older value and sends the others' {
            # The PC has no such key, cannot read it or may not send it; the Lapis cannot store it; the connection breaks.
            $bad = [ordered]@{
                'missing.key'    = @{ Value = $null; Why = "missing from the PC's vault" }
                'unreadable.key' = @{ Value = 'made-up-key unreadable'; Why = "missing from the PC's vault" }
                'newline.key'    = @{ Value = "made-up-key`n"; Why = 'ends with a line break' }
                'return.key'     = @{ Value = "made-up-key`r"; Why = 'ends with a line break' }
                'unwritable.key' = @{ Value = 'made-up-key unwritable'; Why = 'could not be stored on the Lapis' }
                'dropped.key'    = @{ Value = 'made-up-key new'; Why = 'could not be stored on the Lapis' }
            }
            & $SetNames lapis (@('one.key') + $bad.Keys + 'two.key')
            foreach ($n in 'one.key', 'two.key') { & $SetKey $PcVault $n "made-up-key of $n" }
            foreach ($n in $bad.Keys) {
                if ($bad[$n].Value) { & $SetKey $PcVault $n $bad[$n].Value }
                & $SetKey $DeviceVault $n "made-up-key older $n"
            }
            Write-TestFile (Join-Path $Root 'drop') 'dropped.key'
            $r = & $RunKeys -Trace
            $r.Code | Should -Not -Be 0
            $said = @($r.Out -split "`n" -match '^The ')
            $said.Count | Should -Be $bad.Count -Because $r.Out
            foreach ($n in $bad.Keys) {
                @($said -match [regex]::Escape($n)) | Should -Match $bad[$n].Why -Because $n
                & $GetKey $n | Should -BeExactly "made-up-key older $n"
            }
            foreach ($n in 'one.key', 'two.key') { & $GetKey $n | Should -BeExactly "made-up-key of $n" }
            Join-Path $Root 'stdin' | Should -Exist
            foreach ($n in $bad.Keys) { & $Told | Should -Match ([regex]::Escape($n)) }
            & $AssertUnseen $r
        }

        It 'names every key and leaves the Lapis as it is when the vault of the PC is locked' {
            & $SetNames lapis 'one.key', 'two.key'
            foreach ($n in 'one.key', 'two.key') { & $SetKey $PcVault $n 'made-up-key new'; & $SetKey $DeviceVault $n 'made-up-key older' }
            Write-TestFile (Join-Path $Root 'locked') ''
            $r = & $RunKeys
            $r.Code | Should -Not -Be 0
            foreach ($n in 'one.key', 'two.key') {
                $r.Out | Should -Match ([regex]::Escape($n))
                & $GetKey $n | Should -BeExactly 'made-up-key older'
            }
            & $AssertUnseen $r
        }

        It 'sends no key when <Script> fails on the Lapis, names the keys and updates the device' -ForEach @(
            @{ Script = 'Register-StrongboxVault' }, @{ Script = 'Install-StrongboxModule' }
        ) {
            & $SetNames lapis 'one.key'
            & $SetKey $PcVault 'one.key' 'made-up-key new'
            Write-TestFile (Join-Path $Device "strongbox/$Script.ps1") "throw 'no seal'`n"
            $r = & $RunKeys
            $r.Code | Should -Not -Be 0
            $r.Out | Should -Match 'no seal'
            $r.Out | Should -Match 'one\.key'
            Join-Path $Root 'looked-*' | Should -Not -Exist
            Join-Path $Root 'stdin' | Should -Exist
        }

        It 'still names a key that was not sent when the update of the device fails too' {
            & $SetNames lapis 'bad.key'
            Write-TestFile (Join-Path $Root 'stuck') '1'
            $r = & $RunKeys
            $r.Code | Should -Not -Be 0
            $r.Out | Should -Match 'bad\.key'
            $r.Out | Should -Match 'not brought up to date'
        }

        It 'ends with an error when the servers of the profile cannot be read' {
            Write-TestFile (Join-Path $KeyRepo 'profiles/lapis/mcp.json') '{ not json'
            $r = & $RunKeys
            $r.Code | Should -Not -Be 0
            $r.Out | Should -Match 'names of the keys'
            Join-Path $Root 'stdin' | Should -Exist
        }

        It 'replaces a key that has changed on the next run' {
            & $SetNames lapis 'one.key'
            & $SetKey $PcVault 'one.key' 'made-up-key first'
            (& $RunKeys).Code | Should -Be 0
            & $SetKey $PcVault 'one.key' 'made-up-key second'
            (& $RunKeys).Code | Should -Be 0
            & $GetKey 'one.key' | Should -BeExactly 'made-up-key second'
        }
    }
}

Describe 'scripts/lapis.sh on the device' {
    BeforeAll {
        # Plays GitHub's downloads. The first part of a path is the folder of a test, which says how to answer.
        $script:Web = Join-Path $TestDrive (& $NewId)
        Write-TestFile (Join-Path $Web 'server.cjs') @'
const fs = require('fs');
const path = require('path');
const [root, portFile] = process.argv.slice(2);
require('http').createServer((req, res) => {
  const [, id, ...rest] = req.url.split('/');
  const file = path.join(root, id, 'web', ...rest);
  if (!fs.existsSync(file)) { res.writeHead(404); res.end('Not Found'); return; }
  const body = fs.readFileSync(file);
  res.writeHead(200, { 'content-length': body.length });
  if (!fs.existsSync(path.join(root, id, 'cut'))) { res.end(body); return; }
  res.write(body.subarray(0, body.length >> 1), () => setTimeout(() => res.destroy(), 100));
}).listen(0, '127.0.0.1', function () {
  fs.writeFileSync(portFile + '.new', String(this.address().port));
  fs.renameSync(portFile + '.new', portFile);
});
'@
        $portFile = Join-Path $Web 'port'
        $start = @{ FilePath = 'node'; ArgumentList = @('server.cjs', '..', 'port'); WorkingDirectory = $Web; PassThru = $true }
        if ($IsWindows) { $start.WindowStyle = 'Hidden' }
        $script:Server = Start-Process @start
        while (-not (Test-Path $portFile)) {
            if ($Server.HasExited) { throw 'The stand-in for GitHub did not start.' }
            Start-Sleep -Milliseconds 50
        }
        $script:Port = [IO.File]::ReadAllText($portFile)
        $script:Archive = 'kraken-cli-aarch64-unknown-linux-gnu'
    }

    AfterAll { if ($Server -and -not $Server.HasExited) { $Server.Kill(); $Server.WaitForExit() } }

    BeforeEach {
        $script:Id = & $NewId
        $script:Root = Join-Path $TestDrive $Id
        $script:Device = Join-Path $Root 'device'
        $script:Bin = Join-Path $Root 'bin'
        $script:Programs = Join-Path $Device '.local/bin'
        $unix = { param($p) $p.Replace('\', '/') }
        $script:Commit = {
            param([string]$Repo, [string]$Message)
            & git -C $Repo -c core.autocrlf=false add -A
            & git -C $Repo -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m $Message
            & git -C $Repo rev-parse HEAD
        }

        # The real curl with the address of the stand-in.
        Write-TestFile (Join-Path $Bin 'curl') @"
#!/usr/bin/env bash
printf '%s\n' "`$*" >>'$(& $unix $Root)/downloads'
port=$Port; [ ! -e '$(& $unix $Root)/offline' ] || port=1
PATH=`${PATH#*:} exec curl "`${@/#https:\/\/github.com/http://127.0.0.1:`$port/$Id}"
"@
        Write-TestFile (Join-Path $Bin 'npm') @"
#!/usr/bin/env bash
printf '%s\n' "`$*" >>'$(& $unix $Root)/npm-calls'
mkdir node_modules
[ ! -e '$(& $unix $Root)/npm-fails' ] || { echo 'npm broke' >&2; exit 1; }
echo ok >node_modules/package
"@

        $script:SetKraken = {
            param([string]$Path, [string]$Says)
            Write-TestFile $Path "#!/usr/bin/env bash`n$Says`n"
            if (-not $IsWindows) { & chmod +x $Path }
        }
        # Puts a release on the stand-in and returns its checksum.
        $script:Release = {
            param([string]$Says)
            & $SetKraken (Join-Path $Root "release/$Archive/kraken") $Says
            $folder = Join-Path $Root 'web/krakenfx/kraken-cli/releases/download/v0.4.1'
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            Push-Location (Join-Path $Root 'release')
            try { & tar -czf archive.tar.gz $Archive } finally { Pop-Location }
            Move-Item (Join-Path $Root 'release/archive.tar.gz') (Join-Path $folder "$Archive.tar.gz") -Force
            (Get-FileHash (Join-Path $folder "$Archive.tar.gz")).Hash.ToLowerInvariant()
        }

        $script:Origin = Join-Path $Root 'namecheck'
        & git init -q -b main $Origin
        $script:SaveNamecheck = {
            param([string]$Version, [string]$Start = '')
            Write-TestFile (Join-Path $Origin 'src/cli.ts') "${Start}import { readFileSync } from 'node:fs';`nreadFileSync(new URL('../node_modules/package', import.meta.url));`nconsole.log('$Version', ...process.argv.slice(2));`n"
            & $Commit $Origin $Version
        }
        $script:Namecheck = & $SaveNamecheck one

        $source = Join-Path $Root 'dotclaude'
        & git init -q -b main $source
        Write-TestFile (Join-Path $source 'scripts/dotclaude.ps1') @"
if (`$args[0] -ceq 'plan') { [Console]::Out.Write([IO.File]::ReadAllText('$Root/plan.json')); exit }
Add-Content -LiteralPath '$Root/applied' -Value "`$args"
if (Test-Path '$Root/apply-code') { exit [int](Get-Content '$Root/apply-code') }
"@
        # The lines of `claude mcp list` are those of Claude Code 2.1.358.
        Write-TestFile (Join-Path $Bin 'claude') @"
#!/usr/bin/env bash
[ "`$*" = 'mcp list' ] || exit 9
[ ! -e '$(& $unix $Root)/claude-fails' ] || exit 1
# What a limit does to a run: a signal, twice, for every program of it.
[ ! -e '$(& $unix $Root)/ended' ] || { kill -TERM 0; kill -TERM 0; sleep 30; }
printf 'Checking MCP server health\xe2\x80\xa6\n\n'
cat '$(& $unix $Root)/servers'
"@
        Write-TestFile (Join-Path $Bin 'flock') "#!/usr/bin/env bash`n[ ! -e '$(& $unix $Root)/held' ]`n"
        if (-not $IsWindows) { & chmod +x (Join-Path $Bin 'curl') (Join-Path $Bin 'npm') (Join-Path $Bin 'claude') (Join-Path $Bin 'flock') }
        $script:SetPlan = {
            param([object[]]$Items)
            $rows = @($Items | ForEach-Object {
                    $row = [ordered]@{ Kind = 'mcp'; Id = 'owl'; Action = 'noop'; Source = 'core/mcp.json'; Target = ''; Detail = $null }
                    foreach ($field in $_.Keys) { $row[$field] = $_[$field] }
                    $row
                })
            Write-TestFile (Join-Path $Root 'plan.json') (ConvertTo-Json -InputObject $rows)
        }
        $script:SetServers = { param([string[]]$Lines) Write-TestFile (Join-Path $Root 'servers') (-join ($Lines | ForEach-Object { "$_`n" })) }
        $script:Tick = [char]0x2714
        $script:Cross = [char]0x2718
        & $SetPlan @{}
        & $SetServers "owl: npx -y owl - $Tick Connected"
        $script:StateFile = Join-Path $Device '.local/state/dotclaude-setup.json'
        $script:State = { Get-Content -Raw $StateFile | ConvertFrom-Json -AsHashtable -DateKind String }
        & $Commit $source first | Out-Null
        & git clone -q $source (Join-Path $Device 'projects/dotclaude') 2>&1 | Out-Null
        foreach ($file in '.claude/rules/house/rules.md', '.claude/dotclaude-local/config.json', '.claude/hooks/guard-check.sh') { Write-TestFile (Join-Path $Device $file) '' }
        Write-TestFile (Join-Path $Device '.gitconfig') "[core]`n`tautocrlf = false`n[url `"file:///$((& $unix $Origin).TrimStart('/'))`"]`n`tinsteadOf = https://github.com/jpol34/namecheck.git`n"

        $script:Text = [IO.File]::ReadAllText((Join-Path $RepoRoot 'scripts/lapis.sh'))
        $script:Pin = [regex]::Match($Text, '(?m)^kraken_sha256=([0-9a-f]{64})$').Groups[1].Value
        # The device half only, because the folder that tells the two machines apart is not here.
        # $Told is what the PC says about its own part; $null stands for a run that was started on the device.
        $script:Run = {
            param([string]$Checksum, $Told = '')
            $half = $Text.Replace("`nmain `"`$@`" </dev/null", "`nupdate_device `"`$@`" </dev/null")
            $half | Should -Not -BeExactly $Text
            if ($Checksum) { $Pin | Should -Not -BeNullOrEmpty; $half = $half.Replace($Pin, $Checksum) }
            Write-TestFile (Join-Path $Root 'half.sh') $half
            $env:RUN_PROBLEMS = $Told
            if ($Told -ceq '') { $Call = @('-c', 'RUN_PROBLEMS= exec timeout 600 bash "$0"') } else { $Call = @() }
            if (Test-Path (Join-Path $Root 'unread')) { $Call = @('-c', 'RUN_PROBLEMS= timeout 600 bash "$0" 2>&1 | true') }
            try { Invoke-Bash ($Call + (& $unix (Join-Path $Root 'half.sh'))) $Device $Bin }
            finally { $env:RUN_PROBLEMS = $null }
        }
        # Kraken is there already, so a run has nothing to download but namecheck.
        $script:RunReady = {
            param($Told = '')
            & $SetKraken (Join-Path $Programs 'kraken') 'echo "kraken 0.4.1"'
            & $Run '' $Told
        }
        $script:Call = { param([string]$Program, [string[]]$Rest) (Invoke-Bash (@('-c', '"$HOME/.local/bin/$0" "$@"', $Program) + $Rest) $Device).Out }
        $script:AssertTidy = {
            Get-ChildItem $Programs -Force | Where-Object Name -notin 'kraken', 'namecheck' | Should -BeNullOrEmpty
            Get-ChildItem (Join-Path $Device '.local/share/namecheck') -Force -ErrorAction Ignore | Where-Object Name -notmatch '^[0-9a-f]{40}$' | Should -BeNullOrEmpty
        }
    }

    It 'installs Kraken and namecheck, and leaves them alone when they are there' {
        $sum = & $Release 'echo "kraken 0.4.1"'
        $r = & $Run $sum
        $r.Code | Should -Be 0 -Because $r.Out
        & $Call kraken '--version' | Should -Be 'kraken 0.4.1'
        & $Call namecheck 'check', 'two words' | Should -Be 'one check two words'
        Get-Content (Join-Path $Root 'npm-calls') | Should -BeLike 'ci *--omit=dev*--ignore-scripts*'
        & $AssertTidy
        $state = { Get-ChildItem $Programs -Force | ForEach-Object { $_.Name; $_.LastWriteTimeUtc.Ticks }; Get-Content (Join-Path $Root 'downloads'), (Join-Path $Root 'npm-calls') }
        $before = & $state
        $r = & $Run $sum
        $r.Code | Should -Be 0 -Because $r.Out
        & $state | Should -Be $before
        @(Get-Content (Join-Path $Root 'applied')).Count | Should -Be 2
    }

    It 'removes what a killed run left a day ago, and nothing of a run that may still be going' {
        $folders = $Programs, (Join-Path $Device '.local/share/namecheck')
        foreach ($folder in $folders) {
            foreach ($name in '.new.before', '.new.now') { Write-TestFile (Join-Path $folder "$name/archive") 'x' }
            (Get-Item (Join-Path $folder '.new.before') -Force).LastWriteTime = (Get-Date).AddDays(-2)
        }
        $r = & $Run (& $Release 'echo "kraken 0.4.1"')
        $r.Code | Should -Be 0 -Because $r.Out
        foreach ($folder in $folders) { (Get-ChildItem $folder -Force -Filter '.new.*').Name | Should -Be '.new.now' }
    }

    It 'replaces another version of either program' {
        & $SetKraken (Join-Path $Programs 'kraken') 'echo "kraken 0.4.0"'
        $sum = & $Release 'echo "kraken 0.4.1"'
        (& $Run $sum).Code | Should -Be 0
        & $Call kraken '--version' | Should -Be 'kraken 0.4.1'

        $next = & $SaveNamecheck two
        $r = & $Run $sum
        $r.Code | Should -Be 0 -Because $r.Out
        & $Call namecheck | Should -Be 'two'
        (Get-ChildItem (Join-Path $Device '.local/share/namecheck') -Force).Name | Should -Be $next
        & $AssertTidy
    }

    It 'keeps the older Kraken, goes on and ends with an error when <Name>' -ForEach @(
        @{ Name = 'the checksum differs'; Break = { $script:Sum = '' }; Why = 'checksum' }
        @{ Name = 'the download is cut off'; Break = { Write-TestFile (Join-Path $Root 'cut') '' }; Why = 'download' }
        @{ Name = 'there is no network'; Break = { Write-TestFile (Join-Path $Root 'offline') '' }; Why = 'download' }
        @{ Name = 'the release is gone'; Break = { Remove-Item (Join-Path $Root 'web') -Recurse }; Why = 'download' }
        @{ Name = 'the new program does not run'; Break = { $script:Sum = & $Release 'exit 1' }; Why = 'does not run' }
    ) {
        & $SetKraken (Join-Path $Programs 'kraken') 'echo "kraken 0.4.0"'
        $script:Sum = & $Release 'echo "kraken 0.4.1"'
        & $Break
        $r = & $Run $Sum
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match "Kraken.*$Why"
        $r.Out | Should -Match 'not up to date.*: Kraken\.(\n|$)'
        & $Call kraken '--version' | Should -Be 'kraken 0.4.0'
        & $Call namecheck | Should -Be 'one'
        Join-Path $Root 'applied' | Should -Exist
        & $AssertTidy
    }

    It 'installs no Kraken at all when the checksum differs and there is none yet' {
        & $Release 'echo "kraken 0.4.1"' | Out-Null
        (& $Run).Code | Should -Not -Be 0
        Join-Path $Programs 'kraken' | Should -Not -Exist
        & $AssertTidy
    }

    It 'keeps the older namecheck, goes on and ends with an error when <Name>' -ForEach @(
        @{ Name = 'its repository cannot be reached'; Break = { Rename-Item $Origin 'gone' } }
        @{ Name = 'its packages cannot be installed'; Break = { & $SaveNamecheck two; Write-TestFile (Join-Path $Root 'npm-fails') '' } }
        @{ Name = 'the new version does not run'; Break = { & $SaveNamecheck two "throw new Error('broken');`n" } }
    ) {
        $sum = & $Release 'echo "kraken 0.4.1"'
        (& $Run $sum).Code | Should -Be 0
        Remove-Item (Join-Path $Programs 'kraken'), (Join-Path $Root 'applied')
        & $Break | Out-Null
        $r = & $Run $sum
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match 'not up to date.*: namecheck\.(\n|$)'
        & $Call namecheck | Should -Be 'one'
        & $Call kraken '--version' | Should -Be 'kraken 0.4.1'
        Join-Path $Root 'applied' | Should -Exist
        & $AssertTidy
    }

    It 'writes the time of a good run from the PC, and keeps it beside the error of a later one' {
        $r = & $RunReady
        $r.Code | Should -Be 0 -Because $r.Out
        $first = & $State
        @($first.Keys) | Should -Be @('goodAt', 'error')
        $first.error | Should -BeNullOrEmpty
        $age = [datetimeoffset]::UtcNow - [datetimeoffset]::Parse($first.goodAt)
        $age.TotalMinutes | Should -BeGreaterOrEqual 0
        $age.TotalMinutes | Should -BeLessThan 2

        & $SetServers "owl: npx -y owl - $Cross Failed to connect"
        (& $RunReady).Code | Should -Be 1
        $second = & $State
        $second.goodAt | Should -Be $first.goodAt
        $second.error | Should -Match 'owl'

        & $SetServers "owl: npx -y owl - $Tick Connected"
        (& $RunReady).Code | Should -Be 0
        $third = & $State
        $third.error | Should -BeNullOrEmpty
        $third.goodAt | Should -BeGreaterThan $first.goodAt
    }

    It 'is no good run when the PC could not do its part, and passes on what the PC says' {
        $r = & $RunReady "The key `"teal.key`" was not sent. Workshop was not sent."
        $r.Code | Should -Be 0 -Because $r.Out
        (& $State).error | Should -Be "The key `"teal.key`" was not sent. Workshop was not sent."
        (& $State).Contains('goodAt') | Should -BeFalse
    }

    It 'claims no good run when it was started on the device, and records an error there too' {
        (& $RunReady $null).Code | Should -Be 0
        $StateFile | Should -Not -Exist
        & $SetServers @()
        (& $RunReady $null).Code | Should -Be 1
        (& $State).error | Should -Match 'owl'
    }

    It 'ends with an error that says <Name>' -ForEach @(
        @{ Name = 'which key is missing'; Plan = @{ Action = 'skip-missing-secret'; Detail = 'secret made-up.key missing' }; Line = $null; Why = 'owl was left out: secret made-up\.key missing' }
        @{ Name = 'that the vault is not available'; Plan = @{ Action = 'skip-missing-secret'; Detail = 'Strongbox vault unavailable' }; Line = $null; Why = 'owl was left out: Strongbox vault unavailable' }
        @{ Name = 'that a server needs a sign-in'; Plan = @{}; Line = 'owl: https://example.com/ (HTTP) - ! Needs authentication'; Why = 'owl needs a sign-in: .*claude mcp login owl --no-browser' }
        @{ Name = 'that a server does not connect, without its words'; Plan = @{}; Line = 'owl: npx -y owl - CROSS Failed to connect DASH made-up words'; Why = 'owl is not connected: Failed to connect\.' }
        @{ Name = 'that a server does not connect when its words look like a state'; Plan = @{}; Line = 'owl: npx -y owl - CROSS Failed to connect DASH see - TICK Connected'; Why = 'owl is not connected: Failed to connect\.' }
        @{ Name = 'that a server connects without its tools'; Plan = @{}; Line = 'owl: npx -y owl - ! Connected DOT tools fetch failed DASH made-up words'; Why = 'owl is not connected: Connected .+ tools fetch failed\.' }
        @{ Name = 'that a server is not set up'; Plan = @{}; Line = 'owlet: npx -y owl - TICK Connected'; Why = 'owl is not set up there' }
    ) {
        & $SetPlan $Plan, @{ Id = 'fine' }
        $shown = "$Line".Replace('CROSS', $Cross).Replace('TICK', $Tick).Replace('DASH', [string][char]0x2014).Replace('DOT', [string][char]0xb7)
        & $SetServers "fine: npx -y fine - $Tick Connected", $shown
        $r = & $RunReady
        $r.Code | Should -Be 1
        $said = (& $State).error
        $said | Should -Match $Why
        $said | Should -Not -Match 'fine|made-up words'
        $r.Out | Should -Match $Why
        # The rest of the update was done before.
        Join-Path $Root 'applied' | Should -Exist
        & $Call namecheck | Should -Be 'one'
    }

    It 'names the conflicts when apply stops on them, and still checks the guards' {
        & $SetPlan @{ Kind = 'hook'; Id = 'owl.cjs'; Action = 'conflict' }, @{ Kind = 'setting'; Id = 'env/TEAL'; Action = 'conflict' }, @{ Kind = 'skill'; Id = 'fine' }
        Write-TestFile (Join-Path $Root 'apply-code') '2'
        $r = & $RunReady
        $r.Code | Should -Be 1
        (& $State).error | Should -Be 'Nothing was applied, because these changed both there and in the repo: hook:owl.cjs, setting:env/TEAL.'
        $r.Out | Should -Match 'Every guard refuses'
    }

    It 'ends with an error when <Name>' -ForEach @(
        @{ Name = 'apply fails'; Break = { Write-TestFile (Join-Path $Root 'apply-code') '1' }; Why = 'apply` ended with 1' }
        @{ Name = 'the plan cannot be read'; Break = { Write-TestFile (Join-Path $Root 'plan.json') 'broken' }; Why = 'could not be checked' }
        @{ Name = 'Claude does not list its servers'; Break = { Write-TestFile (Join-Path $Root 'claude-fails') '' }; Why = '`claude mcp list` failed' }
        @{ Name = 'a guard lets a call through'; Break = { Write-TestFile (Join-Path $Device '.claude/hooks/guard-check.sh') "echo '{`"systemMessage`":`"Guards that do not work: owl.cjs.`",`"x`":`"y`"}'" }; Why = '^Guards that do not work: owl\.cjs\.$' }
        @{ Name = 'the House Rules are not there'; Break = { Remove-Item (Join-Path $Device '.claude/rules/house/rules.md') }; Why = 'while looking for the House Rules' }
        @{ Name = 'GitHub cannot be read'; Break = { Rename-Item (Join-Path $Root 'dotclaude') 'gone' }; Why = 'while bringing ~/projects/dotclaude up to the main branch' }
    ) {
        & $Break
        $r = & $RunReady
        $r.Code | Should -Be 1
        (& $State).error | Should -Match $Why
    }

    It 'still writes its result when it is ended from outside' {
        Write-TestFile (Join-Path $Root 'ended') ''
        (& $RunReady).Code | Should -Not -Be 0
        (& $State).error | Should -Be 'The run on the Lapis stopped while checking the keys and servers.'
    }

    It 'still writes its result when the PC is gone and nothing reads its output' {
        Write-TestFile (Join-Path $Root 'unread') ''
        & $RunReady | Out-Null
        (& $State).error | Should -Be 'The run on the Lapis stopped while checking the guards.'
    }

    It 'does nothing and ends with 75 while another run is going' {
        Write-TestFile (Join-Path $Root 'held') ''
        (& $RunReady).Code | Should -Be 75
        $StateFile | Should -Not -Exist
        Join-Path $Root 'applied' | Should -Not -Exist
    }
}
