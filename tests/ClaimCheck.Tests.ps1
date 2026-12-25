BeforeAll {
    Set-StrictMode -Version Latest
    $script:Hook = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'core' 'hooks' 'claim-check.ps1'

    # Runs the hook as Claude Code does. Text is the additionalContext, read from stdout as strict UTF-8.
    function Invoke-Hook([string]$Payload) {
        $psi = [Diagnostics.ProcessStartInfo]::new('pwsh', [string[]]('-NoProfile', '-File', $script:Hook))
        $psi.RedirectStandardInput = $psi.RedirectStandardOutput = $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false, $true)
        $p = [Diagnostics.Process]::Start($psi)
        $p.StandardInput.Write($Payload); $p.StandardInput.Close()
        $errTask = $p.StandardError.ReadToEndAsync()
        $out = $p.StandardOutput.ReadToEnd()
        $p.WaitForExit()
        $text = ''
        if ($out) {
            $o = $out | ConvertFrom-Json
            $o.hookSpecificOutput.hookEventName | Should -Be 'PostToolUse'
            $text = $o.hookSpecificOutput.additionalContext
        }
        [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $errTask.Result; Text = $text }
    }

    # Writes a report (and its raw pages, if any) in a fresh plans folder and runs the hook on it.
    function Invoke-ClaimCheck {
        param([string]$Text, [hashtable]$Pages, [string]$Name = 'DEMO-research-1.md', [string]$RawTask = 'DEMO')
        $reports = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) 'plans' 'demo' 'reports'
        New-Item -ItemType Directory -Force -Path $reports | Out-Null
        if ($null -ne $Pages) {
            $rawDir = Join-Path $reports 'raw' $RawTask
            New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
            foreach ($k in $Pages.Keys) { [IO.File]::WriteAllText((Join-Path $rawDir $k), $Pages[$k]) }
        }
        $report = Join-Path $reports $Name
        [IO.File]::WriteAllText($report, $Text)
        $payload = @{ tool_name = 'Write'; tool_input = @{ file_path = $report } } | ConvertTo-Json -Compress
        Invoke-Hook $payload
    }
}

Describe 'claim-check: primary-quoted quotes against saved raw pages' {
    It 'passes a quote that is in a raw page and reports one that is not, for <Form>' -ForEach @(
        @{ Form = 'primary-quoted, URL'; Before = '- primary-quoted, https://a.example/x: '; After = '' }
        @{ Form = '[primary-quoted]'; Before = '- **Cap. [primary-quoted]** '; After = '' }
        @{ Form = '[PQ]'; Before = '- **Cap. [PQ]** '; After = '' }
        @{ Form = 'a trailing [PQ, note]'; Before = '- '; After = ' **[PQ, one run]**' }
    ) {
        $text = "# R`n`n$Before`"The cap is 100 users.`"$After`n$Before`"The cap is 200 users.`"$After`n"
        $r = Invoke-ClaimCheck $text @{ 'a.html' = '<p>Intro.</p>'; 'b.html' = '<p>The cap is 100 users.</p>' }
        $r.Code | Should -Be 0
        $r.Text | Should -BeLike '*1 of 2 primary-quoted*'
        $r.Text | Should -BeLike '*The cap is 200 users.*'
        $r.Text | Should -Not -BeLike '*The cap is 100 users.*'
    }

    It 'ignores a difference only in <What>' -ForEach @(
        @{ What = 'spaces and line breaks'; Quote = "one of`n  the caps applies"; Page = "one   of the`r`n`tcaps applies" }
        @{ What = 'HTML tags'; Quote = 'one of the caps, always'; Page = '<p>one <b class="x">of</b><br>the <!-- --><a href="/c">caps</a>, always</p>' }
        @{ What = 'HTML entities'; Quote = "R&D isn't capped"; Page = 'R&amp;D&nbsp;isn&rsquo;t capped' }
        @{ What = 'inner quote style'; Quote = "the 'cap' value"; Page = 'the &quot;cap&quot; value' }
        @{ What = 'markdown marks and links'; Quote = 'How many subagents can run'; Page = 'How **many** [subagents](https://a.example/s) can `run`' }
        @{ What = 'a markdown link with a title'; Quote = 'Use the cap value now'; Page = 'Use the [cap](https://a.example/x "Title here") value now' }
        @{ What = 'a markdown link with parentheses'; Quote = 'Use the cap value now'; Page = 'Use the [cap](https://a.example/cap_(limit)) value now' }
        @{ What = 'code that holds double quotes'; Quote = 'Set `"cap": 3` in the file'; Page = 'Set <code>"cap": 3</code> in the file' }
        @{ What = 'a marked cut'; Quote = 'The first part ... the last part'; Page = 'The first part, a middle, the last part' }
        @{ What = 'a closing full stop'; Quote = 'the cap applies.'; Page = 'the cap applies, except on Sunday' }
    ) {
        $r = Invoke-ClaimCheck "- primary-quoted, https://a.example: `"$Quote`"`n- primary-quoted, https://a.example: `"absent words`"`n" @{ 'a.html' = $Page }
        $r.Code | Should -Be 0
        $r.Text | Should -BeLike '*1 of 2 primary-quoted*absent words*'
    }

    It 'checks <Case>' -ForEach @(
        @{ Case = 'a quote between two code spans'; Line = 'The `cap` page says "wholly invented" about `limit`.'; Found = @('wholly invented') }
        @{ Case = 'two quotes that each hold a code span'; Line = '"The `snake_case` words" and "bad `code` here"'; Found = @('The `snake_case` words', 'bad `code` here') }
        @{ Case = 'a quote after a double-backtick span'; Line = 'Type ``a ` b`` for "wholly invented" and `c`'; Found = @('wholly invented') }
        @{ Case = 'the whole of a quote with double quotes inside'; Line = '"Then he never said "stop here" loudly"'; Found = @('Then he never said "stop here" loudly') }
        @{ Case = 'a quote that ends in an inner quote'; Line = '"Then he never said "stop here"" and "bad words"'; Found = @('Then he never said "stop here"', 'bad words') }
        @{ Case = 'a quote after an unclosed one'; Line = '"never closed, then "bad words" follow'; Found = @('bad words') }
    ) {
        $r = Invoke-ClaimCheck "- [PQ] $Line" @{ 'a.txt' = 'Then he said "stop here" loudly' }
        $r.Text | Should -BeLike "*$($Found.Count) of $($Found.Count) primary-quoted*"
        foreach ($f in $Found) { $r.Text.Contains("  `"$f`"") | Should -BeTrue }
    }

    It 'does not match the parts of a cut quote out of order' {
        $r = Invoke-ClaimCheck '- primary-quoted, u: "last part ... first part"' @{ 'a.txt' = 'first part then last part' }
        $r.Text | Should -BeLike '*1 of 1 primary-quoted*'
    }

    It 'gives one line for a report with <Case>' -ForEach @(
        @{ Case = 'no raw folder'; Pages = $null }
        @{ Case = 'an empty raw folder'; Pages = @{} }
    ) {
        $r = Invoke-ClaimCheck "- primary-quoted, u: `"first quote`"`n- primary-quoted, u: `"second quote`"`n" $Pages
        $r.Code | Should -Be 0
        @($r.Text -split "`n").Count | Should -Be 1
        $r.Err | Should -BeNullOrEmpty
        $r.Text | Should -BeLike '*2 primary-quoted*raw/DEMO/*not checked*'
    }

    It 'leaves alone <Case>' -ForEach @(
        @{ Case = 'a quote with no marker'; Text = '- secondary: "not in any page"'; Name = 'DEMO-research-1.md' }
        @{ Case = 'quotes inside code'; Text = '- **[PQ]** the profile has `"cap": 3`'; Name = 'DEMO-research-1.md' }
        @{ Case = 'curly quotes inside code'; Text = "- **[PQ]** run ``say $([char]0x201C)not in any page$([char]0x201D)``"; Name = 'DEMO-research-1.md' }
        @{ Case = 'quotes in a double-backtick span'; Text = '- **[PQ]** run ``say ` "not in any page"``'; Name = 'DEMO-research-1.md' }
        @{ Case = 'a plan that is no research report'; Text = '- primary-quoted, u: "not in any page"'; Name = 'DEMO-build-1.md' }
        @{ Case = 'a task name that leaves the raw folder'; Text = '- primary-quoted, u: "not in any page"'; Name = '..-research-1.md' }
    ) {
        $r = Invoke-ClaimCheck $Text @{ 'a.txt' = 'words' } -Name $Name
        $r.Code | Should -Be 0
        "$($r.Out)$($r.Err)" | Should -BeNullOrEmpty
    }
}

Describe 'claim-check: [src:] markers' {
    It 'passes a true marker and reports a wrong line, a missing quote and a missing file' {
        $name = 'raw/DEMO/cited.txt'
        $r = Invoke-ClaimCheck "[src: ${name}:2 `"beta two`"]" @{ 'cited.txt' = "alpha one`nbeta two`n" }
        $r.Code | Should -Be 0
        "$($r.Out)$($r.Err)" | Should -BeNullOrEmpty

        $r = Invoke-ClaimCheck "[src: ${name}:1 `"beta two`"] [src: ${name}:1 `"gamma`"] [src: none.txt:1 `"gamma`"]" @{ 'cited.txt' = "alpha one`nbeta two`n" }
        $r.Code | Should -Be 0
        $r.Text | Should -BeLike '*3 of 3 `[src:`]*line(s) 2, not 1*quote not found*file not found*'
    }

    It 'exits 0 with no output on the payload <Payload>' -ForEach @(@{ Payload = '{}' }, @{ Payload = 'not json' }) {
        $r = Invoke-Hook $Payload
        $r.Code | Should -Be 0
        "$($r.Out)$($r.Err)" | Should -BeNullOrEmpty
    }
}

Describe 'claim-check: output' {
    It 'puts [src:] and primary-quoted findings in one object, with the total in the first line' {
        $r = Invoke-ClaimCheck "[src: none.txt:1 `"gamma`"]`n`n- primary-quoted, u: `"absent one`"`n- primary-quoted, u: `"absent two`"`n" @{ 'a.txt' = 'words' }
        $r.Code | Should -Be 0
        $r.Err | Should -BeNullOrEmpty
        ($r.Text -split "`n")[0] | Should -BeLike 'claim-check: 3 finding(s) in DEMO-research-1.md*1 of 1 `[src:`]*2 of 2 primary-quoted*'
        $r.Text | Should -BeLike '*file not found*absent one*absent two*'
    }

    It 'puts [src:] findings and the no saved pages line in one object' {
        $r = Invoke-ClaimCheck "[src: none.txt:1 `"gamma`"]`n`n- primary-quoted, u: `"some words`"`n" $null
        ($r.Text -split "`n")[0] | Should -BeLike 'claim-check: 2 finding(s)*1 of 1 `[src:`]*1 primary-quoted*not checked*'
        $r.Text | Should -BeLike '*file not found*'
    }

    It 'prints nothing for a report whose claims all hold' {
        $r = Invoke-ClaimCheck "[src: raw/DEMO/a.txt:1 `"words`"]`n`n- primary-quoted, u: `"words`"`n" @{ 'a.txt' = 'words' }
        $r.Code | Should -Be 0
        "$($r.Out)$($r.Err)" | Should -BeNullOrEmpty
    }

    It 'stays parseable with curly quotes, a backslash and a line break in a quote' {
        $quote = "it$([char]0x2019)s in C:\temp\new`n  or $([char]0x201C)here$([char]0x201D)"
        $r = Invoke-ClaimCheck "- primary-quoted, u: `"$quote`"`n" @{ 'a.txt' = 'words' }
        $r.Code | Should -Be 0
        $r.Text.Contains(($quote -replace '\s+', ' ')) | Should -BeTrue
    }

    It 'keeps every finding of a long report' {
        $text = (1..400 | ForEach-Object { "- primary-quoted, u: `"absent words, number $_ of many`"" }) -join "`n"
        $r = Invoke-ClaimCheck $text @{ 'a.txt' = 'words' }
        ($r.Text -split "`n")[0] | Should -BeLike 'claim-check: 400 finding(s)*'
        [regex]::Matches($r.Text, 'absent words').Count | Should -Be 400
    }
}

Describe 'claim-check: the registered command' {
    BeforeAll {
        $repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $settings = Get-Content -Raw (Join-Path $repo 'core' 'settings.json') | ConvertFrom-Json -AsHashtable
        $script:Handler = @($settings.hooks.PostToolUse.hooks | Where-Object { $_.command -like '*claim-check.ps1*' })
        # Git Bash by path: a bare "bash" on Windows can be the WSL launcher.
        $script:Bash = $IsWindows ? (Join-Path (git --exec-path) '../../../bin/bash.exe') : 'bash'

        # A home that holds the hook, and a pwsh on PATH that logs each start before it runs the real one.
        $script:HookHome = Join-Path $TestDrive 'hook-home'
        $script:StartLog = Join-Path $HookHome 'starts.txt'
        New-Item -ItemType Directory -Force -Path (Join-Path $HookHome '.claude' 'hooks'), (Join-Path $HookHome 'bin') | Out-Null
        Copy-Item -LiteralPath $Hook -Destination (Join-Path $HookHome '.claude' 'hooks')
        $shim = Join-Path $HookHome 'bin' 'pwsh'
        [IO.File]::WriteAllText($shim, "#!/usr/bin/env bash`necho start >> `"`$HOME/starts.txt`"`nexec `"`$REAL_PWSH`" `"`$@`"`n")
        if (-not $IsWindows) { chmod +x $shim }

        function Invoke-Registered([string]$FilePath, [string]$Content) {
            Remove-Item -LiteralPath $StartLog -ErrorAction Ignore
            $payload = [ordered]@{
                hook_event_name = 'PostToolUse'; tool_name = 'Write'
                tool_input = [ordered]@{ file_path = $FilePath; content = $Content }
                tool_response = @{ filePath = $FilePath }
            } | ConvertTo-Json -Compress
            $psi = [Diagnostics.ProcessStartInfo]::new($Bash, [string[]]('-c', $Handler[0].command))
            $psi.RedirectStandardInput = $psi.RedirectStandardOutput = $psi.RedirectStandardError = $true
            $psi.StandardInputEncoding = $psi.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
            $psi.Environment['HOME'] = $HookHome
            $psi.Environment['REAL_PWSH'] = (Get-Process -Id $PID).Path
            $psi.Environment['PATH'] = (Join-Path $HookHome 'bin') + [IO.Path]::PathSeparator + $env:PATH
            $p = [Diagnostics.Process]::Start($psi)
            $errTask = $p.StandardError.ReadToEndAsync()
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $p.StandardInput.Write($payload); $p.StandardInput.Close()
            $p.WaitForExit()
            [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result; Started = Test-Path -LiteralPath $StartLog }
        }
    }

    It 'is one handler with no "if", which takes a single rule and anchors a bare pattern to the working folder' {
        $Handler.Count | Should -Be 1
        $Handler[0].ContainsKey('if') | Should -BeFalse
    }

    It 'brings the finding back for <Case>' -ForEach @(
        @{ Case = 'a plan outside the project'; Relative = 'docs/plans/demo.md'; Slash = '/' }
        @{ Case = 'a report deep under plans'; Relative = 'docs/plans/workshop/x/reports/DEMO-build-1.md'; Slash = '/' }
        @{ Case = 'a path in the platform separator'; Relative = 'docs/plans/demo two.md'; Slash = [IO.Path]::DirectorySeparatorChar }
        @{ Case = 'a path with an accented letter'; Relative = "docs/plans/caf$([char]0xE9).md"; Slash = '/' }
    ) {
        $file = (Join-Path $TestDrive $Relative) -replace '[\\/]', $Slash
        New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
        $text = "A `"quoted`" line.`n[src: none.txt:1 `"gamma`"]`n"
        [IO.File]::WriteAllText($file, $text)
        $r = Invoke-Registered $file $text
        $r.Code | Should -Be 0
        $r.Err | Should -BeNullOrEmpty
        $r.Started | Should -BeTrue
        $o = ($r.Out | ConvertFrom-Json).hookSpecificOutput
        $o.hookEventName | Should -Be 'PostToolUse'
        $o.additionalContext | Should -BeLike '*file not found*'
    }

    It 'starts no pwsh for <Case>' -ForEach @(
        @{ Case = 'a source file'; File = 'C:\work\app\src\index.ts'; Content = 'export {}' }
        @{ Case = 'a source file whose text names a plan'; File = 'C:\work\app\index.ts'; Content = '{"file_path":"C:/docs/plans/demo.md"}' }
        @{ Case = 'markdown outside a plans folder'; File = 'C:\work\app\README.md'; Content = 'words' }
        @{ Case = 'a file under plans that is no markdown'; File = 'C:\docs\plans\raw\page.html'; Content = 'words' }
    ) {
        $r = Invoke-Registered $File $Content
        $r.Code | Should -Be 0
        "$($r.Out)$($r.Err)" | Should -BeNullOrEmpty
        $r.Started | Should -BeFalse
    }
}
