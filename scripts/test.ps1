<#
.SYNOPSIS
Runs every test file in its own PowerShell, two at a time, and exits with the number of files that failed.
.PARAMETER Workers
How many files run at once. With four, the tests that start many programs miss their time limits.
#>
param([int]$Workers = 2)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot
# The slowest files start first, so none is left running alone at the end.
$slow = 'PonderTrigger', 'PonderCompare', 'Hooks', 'Scrub', 'ClaimCheck'
$files = Get-ChildItem (Join-Path $root 'tests') -Filter '*.Tests.ps1' | Sort-Object {
    $place = $slow.IndexOf($_.Name.Split('.')[0])
    $place -lt 0 ? $slow.Count : $place
}, Name

$failed = $files | ForEach-Object -ThrottleLimit ([Math]::Max(1, $Workers)) -Parallel {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $run = "`$c = New-PesterConfiguration; `$c.Run.Path = 'tests/$($_.Name)'; `$c.Run.Exit = `$true; Invoke-Pester -Configuration `$c"
    $output = & pwsh -NoProfile -NonInteractive -WorkingDirectory $using:root -Command $run 2>&1 | Out-String
    $code = $LASTEXITCODE
    $ran = [regex]::Match($output, 'Tests Passed: (\d+)')
    # A file that ran no test proves nothing, so it counts as failed.
    $good = $code -eq 0 -and $ran.Success -and [int]$ran.Groups[1].Value -gt 0
    [Console]::Out.WriteLine(('{0} {1}: {2} passed, {3:n0} s' -f ($good ? 'ok  ' : 'FAIL'), $_.Name, ($ran.Success ? $ran.Groups[1].Value : 'none'), $clock.Elapsed.TotalSeconds))
    if (-not $good) {
        [Console]::Out.WriteLine($output)
        $_.Name
    }
}
$failed = @($failed)
Write-Output "$($files.Count) test files, $($failed.Count) failed$($failed ? ": $($failed -join ', ')" : '')"
exit $failed.Count
