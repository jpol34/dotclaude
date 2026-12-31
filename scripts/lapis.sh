#!/usr/bin/env bash
# Brings the Lapis to the current state of this repo's main branch on GitHub: the first run installs, later ones update.
# On the PC it copies the House Rules to the device and then runs itself there. On the device it does the rest.
# Arguments go to `dotclaude.ps1 apply`.
set -euo pipefail

# Sends the rules as a session reads them. The comment under each rule quotes private chats and stays on the PC, as the
# list's own pre-push hook demands.
copy_house_rules() {
  local list="$HOME/.claude/rules/house" rules
  git -C "$list" diff --quiet HEAD || { echo "The House Rules list has an uncommitted edit: git -C $list diff" >&2; return 1; }
  rules=$(git -C "$list" show HEAD:rules.md | grep -v '^[[:space:]]*<!--')
  case "$rules" in *'<!--'* | *'"source":'*) echo 'A comment of the House Rules list is not on a line of its own; nothing was sent.' >&2; return 1 ;; esac
  printf '%s\n' "$rules" | ssh -o BatchMode=yes lapis 'mkdir -p ~/.claude/rules/house && cd ~/.claude/rules/house && cat >rules.md.new && mv rules.md.new rules.md'
}

update_device() {
  local repo="$HOME/projects/dotclaude" cli broken
  cli="$repo/scripts/dotclaude.ps1"
  [ -f "$HOME/.claude/rules/house/rules.md" ] || { echo 'The House Rules list is missing. Run this script on the PC once.' >&2; return 1; }
  # Two hooks need pwsh as well, so it belongs in the profile.
  command -v pwsh >/dev/null || nix profile add nixpkgs#powershell
  [ -d "$repo" ] || gh repo clone jpol34/dotclaude "$repo"
  [ "$(git -C "$repo" branch --show-current)" = main ] || { echo "$repo is not on main." >&2; return 1; }
  git -C "$repo" pull -q --ff-only
  [ -f "$HOME/.claude/dotclaude-local/config.json" ] || pwsh -NoProfile -File "$cli" init -Profile lapis
  pwsh -NoProfile -File "$cli" apply "$@"

  broken=$(bash "$HOME/.claude/hooks/guard-check.sh")
  [ -z "$broken" ] || { echo "$broken" >&2; return 1; }
  echo 'Every guard refuses what it must.'
}

main() {
  if [ -d /nix/var/nix/profiles/lapis-vendor ]; then
    update_device "$@"
  else
    copy_house_rules
    ssh -o BatchMode=yes lapis "bash -ls -- ${*:+$(printf '%q ' "$@")}" <"${BASH_SOURCE[0]}"
  fi
}
# On the device this file arrives on stdin, so nothing in main may read it.
main "$@" </dev/null
