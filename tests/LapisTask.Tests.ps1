# The task is checked without being registered.
Describe 'the task that keeps the Lapis in step' -Skip:(-not $IsWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../scripts/lapis-task.ps1')
        $script:Task = ([xml](Get-LapisTaskXml -Script 'C:\a & b\lapis-task.ps1')).Task
    }

    It 'is a definition that Windows accepts' {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $name = "dotclaude-test-$([guid]::NewGuid())"
        # 1 only checks the definition, 3 is the sign-in of the user.
        { $service.GetFolder('\').RegisterTask($name, (Get-LapisTaskXml), 1, $null, $null, 3) } | Should -Not -Throw
        { $service.GetFolder('\').RegisterTask($name, (Get-LapisTaskXml).Replace('PT1H', 'owl'), 1, $null, $null, 3) } | Should -Throw
        Get-ScheduledTask -TaskName $name -ErrorAction Ignore | Should -BeNullOrEmpty
    }

    It 'starts at sign-in and each hour without an end' {
        $Task.Triggers.LogonTrigger.UserId | Should -Be ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
        $Task.Triggers.TimeTrigger.Repetition.Interval | Should -Be 'PT1H'
        $Task.Triggers.TimeTrigger.Repetition['Duration'] | Should -BeNullOrEmpty
        $Task.Settings.StartWhenAvailable | Should -Be 'true'
    }

    It 'never runs twice at once, works on battery and has a limit under an hour' {
        $Task.Settings.MultipleInstancesPolicy | Should -Be 'IgnoreNew'
        $Task.Settings.DisallowStartIfOnBatteries | Should -Be 'false'
        $Task.Settings.StopIfGoingOnBatteries | Should -Be 'false'
        $limit = [Xml.XmlConvert]::ToTimeSpan($Task.Settings.ExecutionTimeLimit).TotalMinutes
        $limit | Should -BeGreaterThan 45
        $limit | Should -BeLessThan 60
    }

    It 'runs hidden, with the rights of the user, through a PowerShell path that survives an update' {
        $Task.Actions.Exec.Command | Should -BeLike '*\System32\conhost.exe'
        $Task.Actions.Exec.Arguments | Should -BeLike '--headless "*pwsh.exe" -NoProfile -NonInteractive -File "C:\a & b\lapis-task.ps1" -Run'
        $Task.Actions.Exec.Arguments | Should -Not -Match 'Microsoft\.PowerShell_\d'
        $Task.Principals.Principal.RunLevel | Should -Be 'LeastPrivilege'
        $Task.Principals.Principal.LogonType | Should -Be 'InteractiveToken'
    }

    It 'replaces the task of an earlier install' {
        Mock Register-ScheduledTask { }
        1..2 | ForEach-Object { Install-LapisTask -Script $PSCommandPath }
        Should -Invoke Register-ScheduledTask -Times 2 -Exactly -ParameterFilter { $TaskName -eq 'dotclaude-lapis' -and $Force -and $Xml -match 'LapisTask\.Tests\.ps1' }
        { Install-LapisTask -Script (Join-Path $TestDrive 'gone.ps1') } | Should -Throw '*is not there*'
        Should -Invoke Register-ScheduledTask -Times 2 -Exactly
    }

    It 'is taken away by name, and removing it twice is no error' {
        Mock Unregister-ScheduledTask { }
        Mock Get-ScheduledTask { [CimInstance]::new('MSFT_ScheduledTask') }
        Uninstall-LapisTask
        Mock Get-ScheduledTask { }
        Uninstall-LapisTask
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly -ParameterFilter { $TaskName -eq 'dotclaude-lapis' }
    }

    Context 'when it starts' {
        BeforeEach {
            $script:Folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory $Folder | Out-Null
            $script:Log = Join-Path $Folder 'lapis.log'
            $script:Calls = { @(Get-Content $Log -ErrorAction Ignore | Where-Object { $_ -ceq 'made-up run' }).Count }
            $script:Start = {
                param([string]$Body, [datetime]$Now = '2027-03-05T10:20', [datetime]$SignedInAt = '2027-03-01T08:00', [int]$Limit = 60)
                $file = Join-Path $Folder 'lapis.sh'
                [IO.File]::WriteAllText($file, "echo made-up run`n$Body`n")
                Invoke-LapisRun -Script $file -Folder $Folder -Now $Now -SignedInAt $SignedInAt -LimitSeconds $Limit
            }
        }

        It 'runs lapis.sh once a day, and again after a sign-in' {
            & $Start 'echo words; echo trouble >&2'
            & $Start '' '2027-03-05T11:20'
            & $Start '' '2027-03-05T23:20'
            & $Calls | Should -Be 1
            & $Start '' '2027-03-06T00:20'
            & $Calls | Should -Be 2
            & $Start '' '2027-03-06T09:20' '2027-03-06T09:00'
            & $Calls | Should -Be 3
            & $Start '' '2027-03-06T10:20' '2027-03-06T09:00'
            & $Calls | Should -Be 3
            $text = Get-Content -Raw $Log
            $text | Should -Match '(?m)^words$'
            $text | Should -Match '(?m)^trouble$'
        }

        It 'tries again in an hour when the Lapis is away, and not before the next day when something has to be repaired' {
            & $Start 'exit 75'
            & $Start 'exit 75' '2027-03-05T11:20'
            & $Start 'exit 1' '2027-03-05T12:20'
            & $Calls | Should -Be 3
            & $Start '' '2027-03-05T13:20'
            & $Calls | Should -Be 3
            Get-Content -Raw $Log | Should -Match 'ended with 75, next try in an hour'
        }

        It 'ends a run that hangs with everything it started, and tries again in an hour' {
            $mark = [guid]::NewGuid().ToString()
            $clock = [Diagnostics.Stopwatch]::StartNew()
            & $Start "pwsh -NoProfile -Command 'Start-Sleep 300 # $mark' | cat" -Limit 5
            $clock.Elapsed.TotalSeconds | Should -BeLessThan 60
            $left = { @(Get-CimInstance Win32_Process -Filter "CommandLine LIKE '%$mark%'" | Where-Object ProcessId -ne $PID).Count }
            # Windows can take a moment to end a program.
            for ($i = 0; $i -lt 20 -and (& $left); $i++) { Start-Sleep -Milliseconds 500 }
            & $left | Should -Be 0
            Get-Content -Raw $Log | Should -Match 'ended with 124'
            & $Start '' '2027-03-05T11:20'
            & $Calls | Should -Be 2
        }

        It 'does nothing while another run is going, and runs again when that one is over' {
            # Open to others, so that only what a run itself asks for keeps it out.
            $held = [IO.File]::Open((Join-Path $Folder 'lapis.lock'), 'OpenOrCreate', 'ReadWrite', 'ReadWrite')
            try { & $Start '' } finally { $held.Dispose() }
            & $Calls | Should -Be 0
            & $Start ''
            & $Calls | Should -Be 1
        }

        It 'runs while a program of an earlier run still has the log open' {
            [IO.File]::WriteAllText($Log, 'x' * 1.1MB)
            $open = [IO.File]::Open($Log, 'Open', 'Write', 'ReadWrite')
            try { & $Start '' } finally { $open.Dispose() }
            Get-Content -Raw $Log | Should -Match 'ended with 0'
        }

        It 'starts a new log when the old one is large' {
            [IO.File]::WriteAllText($Log, 'x' * 1.1MB)
            & $Start ''
            (Get-Item $Log).Length | Should -BeLessThan 1KB
            "$Log.old" | Should -Exist
        }
    }

    It 'knows when the user signed in' {
        $time = Get-SignInTime
        $time | Should -BeOfType datetime
        $time | Should -Not -BeGreaterThan (Get-Process -Id $PID).StartTime
    }
}
