#!/usr/bin/env bash
# Brings the Lapis to the current state of this repo's main branch on GitHub: the first run installs, later ones update.
# On the PC it copies the House Rules and the Workshop plugin to the device and then runs itself there. On the device it
# does the rest.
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

# Workshop has no remote, so the PC pushes its `live` branch into a checkout on the device. Programs there are on PATH
# only in a login shell.
send_workshop() {
  local lapis=(ssh -o BatchMode=yes lapis) live changes
  live=$(git -C "$HOME/projects/workshop" rev-parse --verify refs/heads/live) || return 1
  "${lapis[@]}" "bash -lc 'mkdir -p ~/projects/workshop-live && cd ~/projects/workshop-live && { [ -d .git ] || git init -q -b live; } && git config receive.denyCurrentBranch updateInstead'" || return 1
  GIT_SSH_COMMAND='ssh -o BatchMode=yes' git -C "$HOME/projects/workshop" push -q \
    --receive-pack="bash -lc 'git-receive-pack \"\$0\"'" lapis:projects/workshop-live "$live:refs/heads/live" || true
  # Asked after a refused push too, because git does not name the files that are in its way.
  changes=$("${lapis[@]}" "bash -lc 'cd ~/projects/workshop-live && git status --short --untracked-files=no'") || return 1
  [ -z "$changes" ] || { printf '~/projects/workshop-live on the Lapis has local changes:\n%s\n' "$changes" >&2; return 1; }
  "${lapis[@]}" "bash -lc 'cd ~/projects/workshop-live && [ \"\$(git rev-parse HEAD)\" = $live ] && [ -x plugin/bin/canvas ]'" ||
    { echo "~/projects/workshop-live on the Lapis is not at $live with a plugin/bin/canvas that runs." >&2; return 1; }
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
    local unsent=
    copy_house_rules
    send_workshop || unsent=1
    ssh -o BatchMode=yes lapis "bash -ls -- ${*:+$(printf '%q ' "$@")}" <"${BASH_SOURCE[0]}"
    [ -z "$unsent" ] || { echo 'Workshop was not sent to the Lapis; the reason is above.' >&2; return 1; }
  fi
}
# On the device this file arrives on stdin, so nothing in main may read it.
main "$@" </dev/null
