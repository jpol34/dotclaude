BeforeAll {
    Set-StrictMode -Version Latest
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:Hook = Join-Path $RepoRoot 'core' 'hooks' 'context-compact-check.cjs'

    # Runs the hook with HOME and USERPROFILE pointed at a temp folder holding the given status reading, if any.
    function Invoke-ContextHook {
        param([Nullable[double]]$Percent, [int]$AgeMinutes = 0)
        $homeDir = Join-Path $TestDrive ('home-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path (Join-Path $homeDir '.claude') | Out-Null
        if ($null -ne $Percent) {
            $updated = [DateTimeOffset]::UtcNow.AddMinutes(-$AgeMinutes).ToUnixTimeMilliseconds()
            $json = '{"usedPercentage":' + $Percent + ',"updatedAt":' + $updated + '}'
            [IO.File]::WriteAllText((Join-Path $homeDir '.claude' 'context-status.json'), $json)
        }
        $oldHome = $env:HOME; $oldProfile = $env:USERPROFILE
        try {
            $env:HOME = $homeDir; $env:USERPROFILE = $homeDir
            $out = '' | & node $script:Hook 2>&1
            [pscustomobject]@{ Code = $LASTEXITCODE; Out = ($out -join "`n") }
        } finally {
            $env:HOME = $oldHome; $env:USERPROFILE = $oldProfile
        }
    }
}

Describe 'context-compact-check hook' {
    It 'is silent below the threshold, with no reading, and with a stale reading' {
        foreach ($r in @((Invoke-ContextHook 50), (Invoke-ContextHook $null), (Invoke-ContextHook 90 -AgeMinutes 20))) {
            $r.Code | Should -Be 0
            $r.Out | Should -BeNullOrEmpty
        }
    }

    It 'at <Percent>% adds context that points at the Canvas and asks for no /compact' -ForEach @(@{ Percent = 70 }, @{ Percent = 90 }) {
        $r = Invoke-ContextHook $Percent
        $r.Code | Should -Be 0
        $o = $r.Out | ConvertFrom-Json
        $o.hookSpecificOutput.hookEventName | Should -Be 'UserPromptSubmit'
        $o.hookSpecificOutput.additionalContext | Should -BeLike "*$Percent% used*"
        $o.hookSpecificOutput.additionalContext | Should -BeLike '*Canvas*'
        $o.hookSpecificOutput.additionalContext | Should -BeLike '*autoCompactWindow*'
        $o.hookSpecificOutput.additionalContext | Should -Not -BeLike '*/compact*'
    }
}
