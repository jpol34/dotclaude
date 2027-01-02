#!/usr/bin/env bash
# Brings the Lapis to the current state of this repo's main branch on GitHub: the first run installs, later ones update.
# On the PC it copies the House Rules, the Workshop plugin and the keys of its servers to the device and then runs itself
# there. On the device it does the rest, with two programs that are not in Nix: Kraken's and namecheck.
# Arguments go to `dotclaude.ps1 apply`.
# It ends with 75 when the Lapis could not be reached or another run is still going there, so that trying again later
# is enough, and with 1 when something has to be repaired. A run from the PC leaves its result in
# ~/.local/state/dotclaude-setup.json on the device, which jordanbot's healer reads.
set -euo pipefail

# The checksum is that of kraken-cli-aarch64-unknown-linux-gnu.tar.gz in the release.
kraken_version=0.4.1
kraken_sha256=4962f74fe65625397044b105f467fbbd67dc63954c6b0b7268b405e53f49c55f

# A connection that has died ends after a minute instead of holding up the run.
ssh_options=(-o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
on_lapis() { ssh "${ssh_options[@]}" lapis "$@"; }

# Runs on the device. With an error it keeps the time of the last good run.
record_run() {
  mkdir -p "$HOME/.local/state" && node -e '
    const fs = require("fs");
    const [file, error] = process.argv.slice(1);
    let last;
    try { last = JSON.parse(fs.readFileSync(file, "utf8")); } catch {}
    const next = error ? { goodAt: last?.goodAt, error } : { goodAt: new Date().toISOString(), error: null };
    fs.writeFileSync(`${file}.new`, `${JSON.stringify(next)}\n`);
    fs.renameSync(`${file}.new`, file);' "$HOME/.local/state/dotclaude-setup.json" "$1"
}

# Sends the rules as a session reads them. The comment under each rule quotes private chats and stays on the PC, as the
# list's own pre-push hook demands.
copy_house_rules() {
  local list="$HOME/.claude/rules/house" rules
  git -C "$list" diff --quiet HEAD || { echo "The House Rules list has an uncommitted edit: git -C $list diff" >&2; return 1; }
  rules=$(git -C "$list" show HEAD:rules.md | grep -v '^[[:space:]]*<!--') || return 1
  case "$rules" in *'<!--'* | *'"source":'*) echo 'A comment of the House Rules list is not on a line of its own; nothing was sent.' >&2; return 1 ;; esac
  printf '%s\n' "$rules" | on_lapis 'mkdir -p ~/.claude/rules/house && cd ~/.claude/rules/house && cat >rules.md.new && mv rules.md.new rules.md'
}

# Workshop has no remote, so the PC pushes its `live` branch into a checkout on the device. Programs there are on PATH
# only in a login shell.
send_workshop() {
  local live changes
  live=$(git -C "$HOME/projects/workshop" rev-parse --verify refs/heads/live) || return 1
  on_lapis "bash -lc 'mkdir -p ~/projects/workshop-live && cd ~/projects/workshop-live && { [ -d .git ] || git init -q -b live; } && git config receive.denyCurrentBranch updateInstead'" || return 1
  GIT_SSH_COMMAND="ssh ${ssh_options[*]}" git -C "$HOME/projects/workshop" push -q \
    --receive-pack="bash -lc 'git-receive-pack \"\$0\"'" lapis:projects/workshop-live "$live:refs/heads/live" || true
  # Asked after a refused push too, because git does not name the files that are in its way.
  changes=$(on_lapis "bash -lc 'cd ~/projects/workshop-live && git status --short --untracked-files=no'") || return 1
  [ -z "$changes" ] || { printf '~/projects/workshop-live on the Lapis has local changes:\n%s\n' "$changes" >&2; return 1; }
  on_lapis "bash -lc 'cd ~/projects/workshop-live && [ \"\$(git rev-parse HEAD)\" = $live ] && [ -x plugin/bin/canvas ]'" ||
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
  KEY_NAME=$name read_key 2>/dev/null | on_lapis "$store" || {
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
  on_lapis "bash -lc 'pwsh -NoProfile -NonInteractive -File ~/strongbox/Register-StrongboxVault.ps1 && pwsh -NoProfile -NonInteractive -File ~/strongbox/Install-StrongboxModule.ps1'" >/dev/null ||
    { problems+=("The vault on the Lapis could not be made ready; the output of the run says why.${names:+ Keys not sent: ${names//$'\n'/, }}"); return; }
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

# Adds what `apply` left undone and each server that does not answer. $2 is the code that `apply` ended with.
check_result() {
  local cli=$1 applied=$2 plan servers found
  plan=$(pwsh -NoProfile -File "$cli" plan -Json) ||
    { problems+=('Whether the Lapis has every key and server could not be checked: `dotclaude.ps1 plan` failed there.'); return; }
  # The first start of a server can include its download. --foreground keeps the command within reach of the signal that
  # ends a whole run.
  servers=$(cd "$HOME" && MCP_TIMEOUT=60000 timeout --foreground -k 10 300 claude mcp list 2>/dev/null) || servers='failed'
  # Only the state at the end of a line is passed on, because an address or a message of a server can hold anything.
  found=$(printf '%s' "$plan" | node -e '
    const [applied, servers] = process.argv.slice(1);
    const plan = JSON.parse(require("fs").readFileSync(0, "utf8"));
    const conflicts = plan.filter((item) => item.Action === "conflict").map((item) => `${item.Kind}:${item.Id}`);
    if (applied === "2") console.log(`Nothing was applied, because these changed both there and in the repo: ${conflicts.join(", ")}.`);
    if (servers === "failed") console.log("Whether the servers are connected could not be checked: `claude mcp list` failed.");
    for (const { Id: name, Detail: detail } of plan.filter((item) => item.Kind === "mcp" && item.Source)) {
      if (detail?.includes("secret") || detail?.includes("vault")) { console.log(`The server ${name} was left out: ${detail}.`); continue; }
      if (servers === "failed") continue;
      const line = servers.split("\n").find((text) => text.startsWith(`${name}: `))?.split(" \u2014 ")[0].trimEnd();
      if (line?.endsWith(" - \u2714 Connected")) continue;
      if (!line) console.log(`The server ${name} is not set up there.`);
      else if (line.endsWith(" - ! Needs authentication")) console.log(`The server ${name} needs a sign-in: ssh -t lapis "bash -lc \u0027claude mcp login ${name} --no-browser\u0027"`);
      else console.log(`The server ${name} is not connected: ${(/^.* - \S (.*)$/.exec(line)?.[1] ?? "its state is unknown")}.`);
    }' "$applied" "$servers") || { problems+=('Whether the Lapis has every key and server could not be checked: the answers were not as expected.'); return; }
  [ -z "$found" ] || mapfile -t -O "${#problems[@]}" problems <<<"$found"
}

# Called at every end of a run on the device, also when a command failed or the run was ended from outside.
# RUN_PROBLEMS is there, perhaps empty, when the PC started the run. Without the PC's part a run is not a good one.
end_device_run() {
  local status=$? all
  [ -z "$doing" ] || problems+=("The run on the Lapis stopped while $doing.")
  [ ${#problems[@]} = 0 ] || { status=1; printf '%s\n' "${problems[@]}" >&2 || true; }
  all=(${RUN_PROBLEMS:+"$RUN_PROBLEMS"} "${problems[@]}")
  if [ ${#all[@]} != 0 ] || [ -n "${RUN_PROBLEMS+set}" ]; then
    record_run "${all[*]}" || { echo 'The result of the run could not be written.' >&2; status=1; }
  fi
  exit "$status"
}

update_device() {
  mkdir -p "$HOME/.local/state"
  exec 9>>"$HOME/.local/state/dotclaude-setup.lock"
  flock -n 9 || { echo 'Another run is still going on the Lapis.' >&2; exit 75; }
  problems=() doing='starting'
  trap end_device_run EXIT
  # `timeout` signals twice, and the second one must not stop the result from being written.
  trap 'trap "" TERM; exit 143' TERM
  # The PC can go away during a run, and then nothing reads what is printed here.
  trap 'trap "" PIPE; exit 141' PIPE
  # Without 9, so a program that stays behind cannot hold the lock.
  device_steps "$@" 9>&-
}

device_steps() {
  local repo="$HOME/projects/dotclaude" cli broken failed=() applied=0
  cli="$repo/scripts/dotclaude.ps1"
  doing='looking for the House Rules, which a run on the PC sends'
  [ -f "$HOME/.claude/rules/house/rules.md" ]
  doing='installing PowerShell'
  # Two hooks need pwsh as well, so it belongs in the profile.
  command -v pwsh >/dev/null || nix profile add nixpkgs#powershell
  doing='bringing ~/projects/dotclaude up to the main branch on GitHub'
  [ -d "$repo" ] || gh repo clone jpol34/dotclaude "$repo"
  [ "$(git -C "$repo" branch --show-current)" = main ] || { echo "$repo is not on main." >&2; return 1; }
  git -C "$repo" pull -q --ff-only
  doing='installing Kraken and namecheck'
  install_kraken || failed+=(Kraken)
  install_namecheck || failed+=(namecheck)
  [ ${#failed[@]} = 0 ] || problems+=("Not installed or not up to date: ${failed[*]}.")
  doing='applying the lapis profile'
  [ -f "$HOME/.claude/dotclaude-local/config.json" ] || pwsh -NoProfile -File "$cli" init -Profile lapis
  # Its backups can hold the key of a server, so only this user may read them.
  (umask 077 && pwsh -NoProfile -File "$cli" apply "$@") || applied=$?
  # 2 is a conflict, which check_result names.
  [[ $applied = [02] ]] || problems+=("The lapis profile was not applied in full: \`dotclaude.ps1 apply\` ended with $applied.")

  doing='checking the guards'
  broken=$(bash "$HOME/.claude/hooks/guard-check.sh")
  if [ -z "$broken" ]; then
    echo 'Every guard refuses what it must.'
  else
    broken=${broken#*'"systemMessage":"'}
    problems+=("${broken%%'"'*}")
  fi
  doing='checking the keys and servers'
  check_result "$cli" "$applied"
  doing=
}

main() {
  if [ -d /nix/var/nix/profiles/lapis-vendor ]; then
    update_device "$@"
  else
    local problems=() text status=0
    on_lapis true || { echo 'The Lapis could not be reached, so nothing was sent.' >&2; return 75; }
    copy_house_rules || {
      text='The House Rules could not be sent, so nothing else was; the output of the run says why.'
      echo "$text" >&2
      on_lapis "bash -lc $(printf %q "$(declare -f record_run); record_run $(printf %q "$text")")" || return 75
      return 1
    }
    send_workshop || problems+=('Workshop was not sent to the Lapis; the output of the run says why.')
    send_keys
    text="${problems[*]}"
    # Half an hour is for the first run, which downloads PowerShell, Kraken and the packages of the servers. Ended by
    # `timeout`, the device still writes its result.
    on_lapis "RUN_PROBLEMS=$(printf %q "$text") timeout -k 30 1800 bash -ls -- ${*:+$(printf '%q ' "$@")}" <"${BASH_SOURCE[0]}" || status=$?
    [ "$status" = 0 ] || problems+=('The Lapis was not brought up to date; the output of the run says why.')
    [ ${#problems[@]} = 0 ] || printf '%s\n' "${problems[@]}" >&2
    # 255 is the connection's own failure; 124 and 137 mean that the half hour was over, which a slow download can use up.
    case $status in 75 | 124 | 137 | 255) return 75 ;; esac
    [ ${#problems[@]} = 0 ]
  fi
}
# On the device this file arrives on stdin, so nothing in main may read it.
# The `exit` is on the same line, so an edit of this file during a run adds nothing to it.
main "$@" </dev/null; exit
