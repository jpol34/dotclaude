# SessionStart hook on the Lapis. Claude Code lets a call through when its guard cannot start, so this gives each guard
# a call it must refuse and names every guard that does not. Prints nothing when all of them refuse.
hooks="$HOME/.claude/hooks"
failed=()

# The payload only goes to the guard's stdin; nothing in it runs.
must_refuse() {
  local name=$1 payload=$2
  shift 2
  printf '%s' "$payload" | "$@" "$hooks/$name" >/dev/null 2>&1
  # Only 2 is a refusal. A program that is missing gives 127, and a missing script 1 or 64.
  [ "$?" -eq 2 ] || failed+=("$name")
}

must_refuse secrets-guard.ps1 '{"agent_type":"check","tool_name":"Bash","tool_input":{"command":"Get-SecretInfo"}}' \
  pwsh -NoProfile -ExecutionPolicy Bypass -File
must_refuse piped-git-guard.cjs '{"tool_name":"Bash","tool_input":{"command":"git push | cat"}}' node
must_refuse review-desk-guard.cjs '{"tool_name":"Bash","tool_input":{"command":"kurrent review settle 1"}}' node

[ ${#failed[@]} -eq 0 ] && exit 0
text="Guards that do not work on this device: ${failed[*]}. They refuse nothing, so keep to the rules they enforce, and tell Jordan. To repair them: bash ~/projects/dotclaude/scripts/lapis.sh"
printf '{"systemMessage":"%s","hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$text" "$text"
