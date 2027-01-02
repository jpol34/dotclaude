<#
.SYNOPSIS
Installs the Windows task that keeps the Lapis in step with this PC: it runs lapis.sh at sign-in and once a day.
.DESCRIPTION
The task starts each hour and ends at once when the run of the day is done. So a Lapis that is away is tried again an
hour later. Output goes to lapis.log in %LOCALAPPDATA%\dotclaude.
.PARAMETER Remove
Takes the task away. A run that is going on is left to end.
.PARAMETER Run
What the task itself calls.
#>
param([switch]$Remove, [switch]$Run)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$TaskName = 'dotclaude-lapis'

function Get-LapisTaskXml {
    param([string]$Script = (Join-Path $HOME 'projects\dotclaude\scripts\lapis-task.ps1'))
    # The path of PowerShell itself holds its version and changes with an update.
    $pwsh = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
    if (-not (Test-Path -LiteralPath $pwsh)) { $pwsh = (Get-Process -Id $PID).Path }
    $text = { param($Value) [Security.SecurityElement]::Escape($Value) }
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # The task's own limit is for a run that the limit in Invoke-LapisRun could not end. Both are under an hour, so a run
    # that hangs costs no later start.
    @"
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Brings the Lapis to the state of dotclaude, with the House Rules, Workshop and keys of this PC.</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <UserId>$user</UserId>
      <Delay>PT1M</Delay>
    </LogonTrigger>
    <TimeTrigger>
      <StartBoundary>2027-01-01T00:20:00</StartBoundary>
      <Repetition>
        <Interval>PT1H</Interval>
      </Repetition>
    </TimeTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$user</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <ExecutionTimeLimit>PT50M</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$(& $text (Join-Path $env:SystemRoot 'System32\conhost.exe'))</Command>
      <Arguments>$(& $text "--headless `"$pwsh`" -NoProfile -NonInteractive -File `"$Script`" -Run")</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

function Install-LapisTask {
    param([string]$Script = (Join-Path $HOME 'projects\dotclaude\scripts\lapis-task.ps1'))
    if (-not (Test-Path -LiteralPath $Script)) { throw "$Script is not there. The task runs from the checkout of dotclaude in ~/projects." }
    # -Force replaces a task of the same name.
    Register-ScheduledTask -TaskName $TaskName -Xml (Get-LapisTaskXml -Script $Script) -Force | Out-Null
}

function Uninstall-LapisTask {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction Ignore) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false }
}

# The oldest program of this session started when the user signed in.
function Get-SignInTime {
    $session = (Get-Process -Id $PID).SessionId
    Get-Process | Where-Object SessionId -eq $session | ForEach-Object { try { $_.StartTime } catch { } } | Sort-Object | Select-Object -First 1
}

function Invoke-LapisRun {
    param(
        [string]$Script = (Join-Path $PSScriptRoot 'lapis.sh'),
        [string]$Folder = (Join-Path $env:LOCALAPPDATA 'dotclaude'),
        [datetime]$SignedInAt = (Get-SignInTime),
        [datetime]$Now = (Get-Date),
        # The device ends its own part after 30 minutes. Before that the PC sends rules, Workshop and keys, which takes two
        # starts of PowerShell for each key.
        [int]$LimitSeconds = 45 * 60
    )
    New-Item -ItemType Directory -Path $Folder -Force | Out-Null
    $log = Join-Path $Folder 'lapis.log'
    $last = Join-Path $Folder 'lapis-last-run'
    # Windows gives the lock back when this program ends, whatever ends it.
    try { $lock = [IO.File]::Open((Join-Path $Folder 'lapis.lock'), 'OpenOrCreate', 'ReadWrite', 'None') } catch [IO.IOException] { return }
    try {
        if (Test-Path -LiteralPath $last) {
            $done = (Get-Item -LiteralPath $last).LastWriteTime
            if ($done.Date -eq $Now.Date -and $done -gt $SignedInAt) { return }
        }
        # A program of an ended run can still have the log open, which must not stop this one.
        if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 1MB) { Move-Item -LiteralPath $log "$log.old" -Force -ErrorAction Ignore }
        $write = {
            param($Text)
            $file = [IO.StreamWriter]::new([IO.File]::Open($log, 'Append', 'Write', 'ReadWrite, Delete'))
            try { $file.Write("$(Get-Date -Format s) $Text`n") } finally { $file.Dispose() }
        }
        & $write 'start'
        # WSL has a bash of its own, with another file system.
        $bash = [IO.Path]::GetFullPath((Join-Path (& git --exec-path) '../../../bin/bash.exe'))
        & $bash -c 'exec timeout -k 30 "$2" bash "$0" >>"$1" 2>&1 </dev/null' $Script.Replace('\', '/') $log.Replace('\', '/') $LimitSeconds
        $code = $LASTEXITCODE
        # Away (75) or hung (124, 137): the next hour tries again. Anything else would end the same way then.
        if ($code -in 75, 124, 137) { & $write "ended with $code, next try in an hour"; return }
        & $write "ended with $code"
        [IO.File]::WriteAllText($last, '')
        (Get-Item -LiteralPath $last).LastWriteTime = $Now
    }
    finally { $lock.Dispose() }
}

if ($MyInvocation.InvocationName -eq '.') { return }
if ($Run) { Invoke-LapisRun }
elseif ($Remove) { Uninstall-LapisTask; "The task $TaskName is gone." }
else { Install-LapisTask; "The task $TaskName runs lapis.sh at sign-in and once a day. To run it now: Start-ScheduledTask $TaskName" }
