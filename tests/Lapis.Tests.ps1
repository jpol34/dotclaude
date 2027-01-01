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
        @{ Name = 'a borrowed skill'; Config = @{ borrow = @('core/skills/alpha') } }
    ) {
        & $SetProfile $Config
        { Get-Items $Repo lapis } | Should -Throw '*profile.json*'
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

    It 'keeps every guard of core as core registers it' {
        $core = Get-Content -Raw (Join-Path $RepoRoot 'core/settings.json') | ConvertFrom-Json -AsHashtable -Depth 100
        foreach ($hookEvent in 'PreToolUse', 'UserPromptSubmit', 'PostToolUse') {
            ConvertTo-CanonicalJson $Settings.hooks[$hookEvent] | Should -Be (ConvertTo-CanonicalJson $core.hooks[$hookEvent])
        }
    }

    It 'has a server list that needs no secret and no Windows program' {
        @($Mcp.Keys) | Sort-Object | Should -Be @('godaddy', 'jordanbot', 'playwright', 'railway')
        foreach ($server in $Mcp.Values) {
            Get-McpPlaceholderNames $server.Definition | Should -BeNullOrEmpty
            ConvertTo-CanonicalJson $server.Definition | Should -Not -Match 'wsl|\.exe|\.ps1|\\'
        }
        $Mcp.playwright.Definition.args | Should -Contain '--headless'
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
        $script:Script = (Join-Path $RepoRoot 'scripts' 'lapis.sh').Replace('\', '/')
    }

    BeforeEach {
        # A stand-in for ssh: it runs a command in a folder that plays the device, and keeps what the last step gets.
        $script:Root = Join-Path $TestDrive (& $NewId)
        $script:Pc = Join-Path $Root 'pc'
        $script:Device = Join-Path $Root 'device'
        $script:Bin = Join-Path $Root 'bin'
        $script:House = Join-Path $Pc '.claude' 'rules' 'house'
        New-Item -ItemType Directory -Path $Device, $House -Force | Out-Null
        $unix = { param($p) $p.Replace('\', '/') }
        Write-TestFile (Join-Path $Bin 'ssh') @"
#!/usr/bin/env bash
cmd="`${@: -1}"
case "`$cmd" in
  'bash -ls'*) printf '%s' "`$cmd" >'$(& $unix $Root)/args'; cat >'$(& $unix $Root)/stdin' ;;
  *) export HOME='$(& $unix $Device)'; cd "`$HOME" && bash -c "`$cmd" ;;
esac
"@
        if (-not $IsWindows) { & chmod +x (Join-Path $Bin 'ssh') }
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
        $script:Run = { param([string[]]$Rest) Invoke-Bash (@($Script) + @($Rest | Where-Object { $_ })) $Pc $Bin }
    }

    It 'sends the rules without their sources, again after a change, and sends itself to the device' {
        $r = & $Run
        $r.Code | Should -Be 0 -Because $r.Out
        [IO.File]::ReadAllText($DeviceList) | Should -Be "# House rules`n`nRank order.`n`n- [owls] (jordan) Count the owls.`n- [teal] (limit) It is teal.`n"
        (Get-Content -Raw (Join-Path $Root 'stdin')) | Should -Be (Get-Content -Raw $Script)
        (Get-Content -Raw (Join-Path $Root 'args')).Trim() | Should -Be 'bash -ls --'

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
        Join-Path $Root 'stdin' | Should -Exist
    }
}
