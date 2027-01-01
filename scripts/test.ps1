<#
.SYNOPSIS
Runs test files, each in its own PowerShell, two at a time, and exits with the number of files that failed.
.DESCRIPTION
The main checkout is live, so started there it tests the checked-out commit in the worktree beside it named gate.
.PARAMETER Path
The test files to run, relative to the repo.
.PARAMETER All
Runs every test file: the full check.
.PARAMETER Workers
How many files run at once. With four, the tests that start many programs miss their time limits.
#>
param(
    [Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Path,
    [switch]$All,
    [int]$Workers = 2
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([bool]$Path -eq [bool]$All) { throw 'Name the test files to run, or use -All.' }

$root = Split-Path $PSScriptRoot
$own, $shared = git -C $root rev-parse --path-format=absolute --git-dir --git-common-dir
if ($LASTEXITCODE) { throw "$root is not a git checkout." }
if ($own -eq $shared) {
    $commit = git -C $root rev-parse --verify HEAD
    if ($LASTEXITCODE) { throw "$root has no commit to test." }
    $tree = "$root-wt/gate"
    if (Test-Path $tree) {
        $changes = git -C $tree status --porcelain
        if ($LASTEXITCODE) { throw "$tree is not a worktree." }
        if ($changes) { throw "$tree has changes of its own, so it can't stand for a commit." }
        git -C $tree checkout --quiet --detach $commit
    } else {
        # Forced, because git still lists a worktree whose folder was deleted by hand.
        git -C $root worktree add --quiet --force --detach $tree $commit
    }
    if ($LASTEXITCODE) { throw "$tree could not be put at $commit." }
    Write-Output "Testing $commit in $tree"
    & pwsh -NoProfile -File "$tree/scripts/test.ps1" -Workers $Workers -All:$All @Path
    exit $LASTEXITCODE
}
# The slowest files start first, so none is left running alone at the end.
$slow = 'PonderTrigger', 'PonderCompare', 'Hooks', 'Scrub', 'ClaimCheck'
$tests = Get-ChildItem (Join-Path $root 'tests') -Filter '*.Tests.ps1'
$asked = @($Path | Where-Object { $_ -like '*.Tests.ps1' } | ForEach-Object { Split-Path $_ -Leaf })
$unknown = @($asked | Where-Object { $_ -notin $tests.Name })
if ($unknown) { throw "No such test file: $($unknown -join ', ')" }
if (-not $All -and -not $asked) { throw 'None of the paths is a test file.' }
$files = @($tests | Where-Object { $All -or $_.Name -in $asked } | Sort-Object {
    $place = $slow.IndexOf($_.Name.Split('.')[0])
    $place -lt 0 ? $slow.Count : $place
}, Name)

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
