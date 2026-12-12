Set-StrictMode -Version Latest

$script:KindNouns = @{
    skill    = 'skill'
    agent    = 'agent'
    command  = 'command'
    hook     = 'hook script'
    claudemd = 'instructions file'
    setting  = 'setting'
    mcp      = 'connected tool'
}

# Group per action; an action missing here makes Format-Plan throw, so new enum values cannot be forgotten.
$script:ActionGroups = @{
    'conflict'            = 'conflict'
    'local-edit'          = 'local'
    'create'              = 'change'
    'update'              = 'change'
    'remove'              = 'change'
    'skip-version'        = 'unfit'
    'remove-version'      = 'unfit'
    'skip-missing-secret' = 'secret'
    'noop'                = 'same'
}

function Get-PlanLine {
    param($Item)
    $noun = $script:KindNouns[[string]$Item.Kind]
    if (-not $noun) { throw "Unknown plan item kind: $($Item.Kind)" }
    $name = "$noun '$($Item.Id)'"
    $detail = if ($Item.Detail) { " ($($Item.Detail))" } else { '' }
    switch ($Item.Action) {
        'create'              { "Add $name$detail" }
        'update'              { "Update $name$detail" }
        'remove'              { "Remove $name$detail" }
        'conflict'            { "$name changed both here and in the repo$detail. Pick which one to keep." }
        'local-edit'          { "$name was edited on this machine$detail. It is kept as is, and you can promote it into the repo." }
        'skip-version'        { "$name is not installed because it needs a newer Claude$detail" }
        'remove-version'      { "$name is removed because this Claude is too old for it$detail" }
        'skip-missing-secret' { "$name is not set up because a secret is missing$detail" }
        default               { throw "Unknown plan action: $($Item.Action)" }
    }
}

function Format-Plan {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][string]$Version
    )

    $groups = @{ conflict = @(); local = @(); change = @(); unfit = @(); secret = @(); same = @() }
    foreach ($item in $Items) {
        $group = $script:ActionGroups[[string]$item.Action]
        if (-not $group) { throw "Unknown plan action: $($item.Action)" }
        $groups[$group] += $item
    }

    $out = [System.Collections.Generic.List[string]]::new()
    $out.Add("Plan for Claude $Version")

    $section = {
        param([string]$Title, [object[]]$Rows)
        $out.Add('')
        $out.Add($Title)
        if ($Rows.Count -eq 0) { $out.Add('  None') }
        foreach ($row in $Rows) { $out.Add('  - ' + (Get-PlanLine $row)) }
    }

    & $section 'Needs your choice' $groups.conflict
    & $section 'Edited here, to promote' $groups.local
    & $section 'Changes' $groups.change

    $out.Add('')
    $out.Add('Version')
    $out.Add("  Now fits (applied): $(@($groups.change | Where-Object { $_.Action -in 'create', 'update' }).Count)")
    $out.Add('  No longer fits or not yet fitting:')
    if ($groups.unfit.Count -eq 0) { $out.Add('    None') }
    foreach ($row in $groups.unfit) { $out.Add('    - ' + (Get-PlanLine $row)) }

    & $section 'Missing secrets' $groups.secret

    $out.Add('')
    $out.Add("Unchanged: $($groups.same.Count)")
    $out -join "`n"
}
