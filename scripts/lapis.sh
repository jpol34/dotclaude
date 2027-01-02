#!/usr/bin/env bash
# Brings the Lapis to the current state of this repo's main branch on GitHub: the first run installs, later ones update.
# On the PC it copies the House Rules, the Workshop plugin and the keys of its servers to the device and then runs itself
# there. On the device it does the rest, with two programs that are not in Nix: Kraken's and namecheck.
# Arguments go to `dotclaude.ps1 apply`.
set -euo pipefail

# The checksum is that of kraken-cli-aarch64-unknown-linux-gnu.tar.gz in the release.
kraken_version=0.4.1
kraken_sha256=4962f74fe65625397044b105f467fbbd67dc63954c6b0b7268b405e53f49c55f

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

# The names of the keys that the servers of the lapis profile use, one on each line.
key_names() {
  (cd "$(dirname "${BASH_SOURCE[0]}")" && pwsh -NoProfile -NonInteractive -Command '
    $ErrorActionPreference = "Stop"
    Import-Module ./Dotclaude.psm1
    $servers = Get-McpTemplates -Repo (Split-Path $PWD) -Profile lapis
    $names = @($servers.Values | ForEach-Object { Get-McpPlaceholderNames $_.Definition } | Select-Object -Unique)
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    [Console]::Out.Write(-join ($names | ForEach-Object { "$_`n" }))')
}

# Writes the value of $KEY_NAME in the vault of the PC to standard output, as UTF-8 and with nothing after it. Ends with 3
# when it cannot be read and with 4 when `strongbox set <name> -` would store something else.
read_key() {
  (cd "$HOME" && pwsh -NoProfile -NonInteractive -Command '
    $ErrorActionPreference = "Stop"
    try { $value = & ./projects/strongbox/bin/strongbox.ps1 get $env:KEY_NAME "--real" 3>$null 6>$null } catch { exit 3 }
    if ($value -isnot [string] -or -not $value) { exit 3 }
    if ($value -match "[\r\n]\z") { exit 4 }
    try { $bytes = [Text.UTF8Encoding]::new($false, $true).GetBytes($value) } catch { exit 4 }
    $out = [Console]::OpenStandardOutput()
    $out.Write($bytes, 0, $bytes.Length)
    $out.Flush()')
}

# A value goes through one pipe from vault to vault and is never in a variable here, so `bash -x` does not show it.
# What the two Strongbox commands print is dropped, because an error can quote a value.
send_key() {
  local name=$1 store status
  printf -v store 'exec pwsh -NoProfile -NonInteractive -File ~/strongbox/bin/strongbox.ps1 set %q -' "$name"
  printf -v store 'bash -lc %q >/dev/null 2>&1' "$store"
  KEY_NAME=$name read_key 2>/dev/null | ssh -o BatchMode=yes lapis "$store" || {
    status=("${PIPESTATUS[@]}")
    case ${status[0]} in
      3) problems+=("The key $name was not sent: it is missing from the PC's vault, the vault is locked, or Strongbox did not run.") ;;
      4) problems+=("The key $name was not sent: it ends with a line break or is not valid text, so it would not arrive as it is.") ;;
      *) problems+=("The key $name could not be stored on the Lapis. What it holds there may be damaged, so run this again.") ;;
    esac
  }
}

# Every key goes over on every run: to skip the ones the Lapis has, it would have to tell something about their values.
send_keys() {
  local names name
  names=$(key_names) || { problems+=('The names of the keys could not be read from the lapis profile; no key was sent.'); return; }
  # ~/strongbox is the checkout that Jordan's Strongbox server runs from, so it is used as it is.
  ssh -o BatchMode=yes lapis "bash -lc 'pwsh -NoProfile -NonInteractive -File ~/strongbox/Register-StrongboxVault.ps1 && pwsh -NoProfile -NonInteractive -File ~/strongbox/Install-StrongboxModule.ps1'" >/dev/null ||
    { problems+=("The vault on the Lapis could not be made ready; the reason is above.${names:+ Keys not sent: ${names//$'\n'/, }}"); return; }
  while IFS= read -r name; do
    [ -z "$name" ] || send_key "$name"
  done <<<"$names"
}

# Both installs put the new program in place with one rename, after it has answered, so the older one works until then
# and stays when something fails. They run inside a condition, where `set -e` does nothing.
# A run that was killed leaves its folder behind. One of today may belong to a run that is still going.
remove_old_work() { find "$1" -mindepth 1 -maxdepth 1 -name '.new.*' -mmin +1440 -exec rm -rf {} +; }

install_kraken() (
  bin="$HOME/.local/bin" name=kraken-cli-aarch64-unknown-linux-gnu
  mkdir -p "$bin" && remove_old_work "$bin"
  [ "$("$bin/kraken" --version 2>/dev/null)" != "kraken $kraken_version" ] || exit 0
  work=$(mktemp -d "$bin/.new.XXXXXX") || exit 1
  trap 'rm -rf "$work"' EXIT
  curl -fsSL --connect-timeout 20 --speed-limit 1000 --speed-time 60 -o "$work/archive" \
    "https://github.com/krakenfx/kraken-cli/releases/download/v$kraken_version/$name.tar.gz" ||
    { echo 'Kraken: the download failed.' >&2; exit 1; }
  sha256sum <"$work/archive" | grep -q "^$kraken_sha256 " ||
    { echo 'Kraken: the checksum of the download differs from the one in lapis.sh.' >&2; exit 1; }
  tar -xzf "$work/archive" -C "$work" "$name/kraken" && [ "$("$work/$name/kraken" --version)" = "kraken $kraken_version" ] ||
    { echo "Kraken: the downloaded program does not run as version $kraken_version." >&2; exit 1; }
  mv -f "$work/$name/kraken" "$bin/kraken"
)

# Keeps namecheck at the main branch of its repository, as on the PC.
install_namecheck() (
  bin="$HOME/.local/bin" all="$HOME/.local/share/namecheck" url=https://github.com/jpol34/namecheck.git
  mkdir -p "$bin" "$all" && remove_old_work "$all"
  commit=$(git ls-remote "$url" refs/heads/main) && commit=${commit%%[[:space:]]*} && [ -n "$commit" ] ||
    { echo 'namecheck: its repository could not be read.' >&2; exit 1; }
  ! { grep -qsF "/$commit/" "$bin/namecheck" && "$bin/namecheck" --version >/dev/null 2>&1; } || exit 0
  work=$(mktemp -d "$all/.new.XXXXXX") || exit 1
  trap 'rm -rf "$work"' EXIT
  git clone -q --depth 1 -b main "$url" "$work/repo" && commit=$(git -C "$work/repo" rev-parse HEAD) &&
    (cd "$work/repo" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error >/dev/null) &&
    node "$work/repo/src/cli.ts" --version >/dev/null ||
    { echo 'namecheck: the new version could not be installed.' >&2; exit 1; }
  printf '#!/usr/bin/env bash\nexec node "$HOME/.local/share/namecheck/%s/src/cli.ts" "$@"\n' "$commit" >"$work/start" &&
    chmod +x "$work/start" && rm -rf "${all:?}/$commit" && mv "$work/repo" "$all/$commit" && mv -f "$work/start" "$bin/namecheck" || exit 1
  for old in "$all"/*/; do
    [ "$old" = "$all/$commit/" ] || rm -rf "$old"
  done
)

update_device() {
  local repo="$HOME/projects/dotclaude" cli broken failed=()
  cli="$repo/scripts/dotclaude.ps1"
  [ -f "$HOME/.claude/rules/house/rules.md" ] || { echo 'The House Rules list is missing. Run this script on the PC once.' >&2; return 1; }
  # Two hooks need pwsh as well, so it belongs in the profile.
  command -v pwsh >/dev/null || nix profile add nixpkgs#powershell
  [ -d "$repo" ] || gh repo clone jpol34/dotclaude "$repo"
  [ "$(git -C "$repo" branch --show-current)" = main ] || { echo "$repo is not on main." >&2; return 1; }
  git -C "$repo" pull -q --ff-only
  install_kraken || failed+=(Kraken)
  install_namecheck || failed+=(namecheck)
  [ -f "$HOME/.claude/dotclaude-local/config.json" ] || pwsh -NoProfile -File "$cli" init -Profile lapis
  # Its backups can hold the key of a server, so only this user may read them.
  (umask 077 && pwsh -NoProfile -File "$cli" apply "$@")

  broken=$(bash "$HOME/.claude/hooks/guard-check.sh")
  [ -z "$broken" ] || { echo "$broken" >&2; return 1; }
  echo 'Every guard refuses what it must.'
  [ ${#failed[@]} = 0 ] || { echo "Not installed or not up to date, for the reason above: ${failed[*]}" >&2; return 1; }
}

main() {
  if [ -d /nix/var/nix/profiles/lapis-vendor ]; then
    update_device "$@"
  else
    local problems=()
    copy_house_rules
    send_workshop || problems+=('Workshop was not sent to the Lapis; the reason is above.')
    send_keys
    ssh -o BatchMode=yes lapis "bash -ls -- ${*:+$(printf '%q ' "$@")}" <"${BASH_SOURCE[0]}" ||
      problems+=('The Lapis was not brought up to date; the reason is above.')
    [ ${#problems[@]} = 0 ] || { printf '%s\n' "${problems[@]}" >&2; return 1; }
  fi
}
# On the device this file arrives on stdin, so nothing in main may read it.
main "$@" </dev/null
