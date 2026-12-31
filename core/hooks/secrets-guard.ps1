# PreToolUse guard for Bash/PowerShell. Blocks secrets-touching commands when the call
# originates from a subagent (hook payload's agent_type is non-empty), not the main session.
#
# Why: a research subagent given a broad Bash-capable agent type and an open-ended
# "research the security properties of X" prompt reverse-engineered and decrypted a live
# secrets vault unprompted (2026-09). Nobody told it to; it wasn't a missing instruction, it was
# unrestricted capability. This hook narrows capability directly instead of trusting a prompt.
#
# Not a guarantee: pattern matching on command text is defense-in-depth, evadable by a
# sufficiently motivated agent with any code-execution access (different language, obfuscated
# command, copy-then-read). The real fix is dispatching secrets-adjacent subagents with a
# no-Bash agent type in the first place: rule `secrets-research-agent`, and
# ~/.claude/CLAUDE.md "Secrets-touching subagents".

$ErrorActionPreference = 'Stop'

$payload = [Console]::In.ReadToEnd()
if ([string]::IsNullOrWhiteSpace($payload)) { exit 0 }

try {
    $event = $payload | ConvertFrom-Json
} catch {
    [Console]::Error.WriteLine("secrets-guard: could not parse hook input; allowing.")
    exit 0
}

$agentType = $event.agent_type
if ([string]::IsNullOrWhiteSpace($agentType)) { exit 0 }  # main session: allow

$cmd = $event.tool_input.command
if ([string]::IsNullOrWhiteSpace($cmd)) { exit 0 }

# Narrow, first-pass pattern list. Expected to need broadening as false positives/negatives
# surface in practice — see CLAUDE.md "Secrets-touching subagents".
$patterns = @(
    'Get-Secret\b',
    'Set-Secret\b',
    'Remove-Secret\b',
    'Get-SecretInfo\b',
    'Set-SecretInfo\b',
    'Get-StrongboxSecret\b',
    'Set-StrongboxSecret\b',
    'Remove-StrongboxSecret\b',
    'secretmanagement[\\/]localstore',
    'RelayDevLocal',
    '\bStrongbox\b.*-Vault',
    '-Vault\s+Strongbox'
)

foreach ($p in $patterns) {
    if ($cmd -match $p) {
        [Console]::Error.WriteLine("BLOCKED by secrets-guard: subagent (agent_type='$agentType') attempted a secrets-touching command.")
        [Console]::Error.WriteLine('Rule `secrets-research-agent` names the agent to use instead; see ~/.claude/CLAUDE.md "Secrets-touching subagents".')
        [Console]::Error.WriteLine("Command: $cmd")
        exit 2
    }
}

exit 0
