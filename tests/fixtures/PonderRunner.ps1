# Set-up shared by the tests of ponder's two runners. Every message is invented, and claude is always the stand-in.
$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..' '..')).Path
$script:PonderHome = Join-Path $RepoRoot 'profiles' 'home'
$script:Scripts = Join-Path $PonderHome 'skills' 'ponder' 'scripts'

# A made-up machine: its own home, data folder and temp folder.
function New-Lab {
    $root = Join-Path $TestDrive ('lab-' + [guid]::NewGuid().ToString('N'))
    $lab = [pscustomobject]@{
        Home = Join-Path $root 'home'; Data = Join-Path $root 'data'; Fake = Join-Path $root 'fake'; Temp = Join-Path $root 'temp'
        Env = @{}; Process = $null; Streams = $null; Code = $null; Out = ''; Err = ''
    }
    foreach ($dir in (Join-Path $lab.Home '.claude' 'dotclaude-local'), $lab.Data, $lab.Fake, $lab.Temp) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Set-UserSettings $lab @{ enabledPlugins = @{ 'frontend-design@official' = $true; 'agents-observe@agents-observe' = $true; 'workshop@workshop' = $true } }
    Set-Content -LiteralPath (Join-Path $lab.Home '.claude' 'dotclaude-local' 'CLAUDE.md') -Value '- `RAM_GB: 16`: invented.'
    # Its own copy, so that each session's command line names the lab.
    Copy-Item (Join-Path $PSScriptRoot 'ponder-claude.cjs') $lab.Fake
    Set-Plan $lab @()
    $lab
}

function Write-JsonFile([string]$File, $Value) {
    [IO.File]::WriteAllText($File, (ConvertTo-Json -InputObject $Value -Depth 20))
}

function Set-UserSettings($Lab, [hashtable]$Settings) { Write-JsonFile (Join-Path $Lab.Home '.claude' 'settings.json') $Settings }
function Set-Plan($Lab, [object[]]$Rules) { Write-JsonFile (Join-Path $Lab.Fake 'plan.json') $Rules }

# Installs ponder in the lab's home, with its hook registered.
function Install-Ponder($Lab) {
    $claude = Join-Path $Lab.Home '.claude'
    New-Item -ItemType Directory -Force -Path (Join-Path $claude 'hooks'), (Join-Path $claude 'skills') | Out-Null
    Copy-Item (Join-Path $PonderHome 'hooks' 'ponder.cjs') (Join-Path $claude 'hooks')
    Copy-Item -Recurse (Join-Path $PonderHome 'skills' 'ponder') (Join-Path $claude 'skills')
    $command = "node '{0}'" -f ((Join-Path $claude 'hooks' 'ponder.cjs') -replace '\\', '/')
    $hook = @(@{ hooks = @(@{ type = 'command'; command = $command; shell = 'bash' }) })
    Set-UserSettings $Lab @{ hooks = @{ UserPromptSubmit = $hook; PostToolUse = @(@{ matcher = 'Skill' } + $hook[0]) } }
}

function Start-Runner($Lab, [string]$Script, [string[]]$Arguments) {
    $vars = @{
        USERPROFILE = $Lab.Home; HOME = $Lab.Home; TEMP = $Lab.Temp; TMP = $Lab.Temp; TMPDIR = $Lab.Temp
        PONDER_DIR = $Lab.Data; PONDER_REMIND = $null; PONDER_TEST = $null; PONDER_CLAUDE = Join-Path $Lab.Fake 'ponder-claude.cjs'
        FAKE_DIR = $Lab.Fake; CLAUDE_CONFIG_DIR = $null
    }
    foreach ($name in 'ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_BASE_URL', 'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY') { $vars[$name] = $null }
    foreach ($name in $Lab.Env.Keys) { $vars[$name] = $Lab.Env[$name] }
    $info = [Diagnostics.ProcessStartInfo]::new('node')
    $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    foreach ($arg in @(Join-Path $script:Scripts $Script) + $Arguments) { $info.ArgumentList.Add($arg) }
    foreach ($name in $vars.Keys) {
        if ($null -eq $vars[$name]) { $info.Environment.Remove($name) | Out-Null } else { $info.Environment[$name] = $vars[$name] }
    }
    $Lab.Process = [Diagnostics.Process]::Start($info)
    $Lab.Streams = @($Lab.Process.StandardOutput.ReadToEndAsync(), $Lab.Process.StandardError.ReadToEndAsync())
}

function Wait-Runner($Lab) {
    $Lab.Process.WaitForExit()
    $Lab.Code = $Lab.Process.ExitCode
    $Lab.Out = $Lab.Streams[0].Result
    $Lab.Err = $Lab.Streams[1].Result
}

function Invoke-Runner($Lab, [string]$Script, [string[]]$Arguments) {
    Start-Runner $Lab $Script $Arguments
    Wait-Runner $Lab
}

# Runs independent labs side by side, a few at a time.
function Invoke-Together([object[]]$Labs, [string]$Script, [string[]]$Arguments) {
    $running = @()
    foreach ($lab in $Labs) {
        while ($running.Count -ge 4) {
            Start-Sleep -Milliseconds 50
            $running = @($running | Where-Object { -not $_.Process.HasExited })
        }
        Start-Runner $lab $Script $Arguments
        $running += $lab
    }
    foreach ($lab in $Labs) { Wait-Runner $lab }
}

function Get-ResultFiles($Lab) { @(Get-ChildItem -Path (Join-Path $Lab.Data 'results') -File -ErrorAction SilentlyContinue | Sort-Object Name) }
function Get-Result($Lab) { Get-ResultFiles $Lab | Select-Object -Last 1 | Get-Content -Raw | ConvertFrom-Json -DateKind String }

# What the stand-in was given, one entry per session.
function Get-Seen($Lab, [string]$Kind) {
    Get-ChildItem -Path $Lab.Fake -Filter 'seen-*.json' | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName | ConvertFrom-Json } |
        Where-Object { -not $Kind -or $_.kind -eq $Kind }
}
function ConvertFrom-Bytes([string]$Base64) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Base64)) }

# Processes that belong to a lab, known by the lab's folder on their command line. A bare id proves nothing: Windows soon
# gives it to another program.
function Get-Left($Lab) {
    $name = Split-Path (Split-Path $Lab.Home) -Leaf
    $all = if ($IsWindows) { Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId, CommandLine }
    else { & ps -eww -o 'pid=,args=' | ForEach-Object { $id, $line = $_.Trim() -split ' ', 2; [pscustomobject]@{ ProcessId = $id; CommandLine = $line } } }
    @($all | Where-Object { $_.CommandLine -and $_.CommandLine.Contains($name) } | ForEach-Object { "$($_.ProcessId): $($_.CommandLine)" })
}

# A stand-in that was ended early never gets to its last line, however short its wait was.
function Get-Unended($Lab) { @(Get-Seen $Lab | Where-Object { $_.PSObject.Properties['child'] -and $_.PSObject.Properties['finished'] }) }

function Assert-NothingLeft($Lab) {
    Get-Unended $Lab | Should -BeNullOrEmpty
    @(Get-ChildItem -Path $Lab.Temp -Filter 'session-*').Count | Should -Be 0
    Get-Left $Lab | Should -BeNullOrEmpty
}
