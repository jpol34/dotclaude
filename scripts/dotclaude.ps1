param(
    [Parameter(Mandatory, Position = 0)][string]$Verb,
    [string]$ClaudeHome,
    [string]$ClaudeJsonPath,
    [string]$LocalDir,
    [switch]$Json,
    [string]$Resolve,
    [string]$Profile,
    [string]$Range,
    [switch]$Staged,
    [string]$Message,
    [switch]$SkipHook
)
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Dotclaude.psm1') -Force
exit (Invoke-Dotclaude @PSBoundParameters)
