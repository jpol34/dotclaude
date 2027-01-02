This machine is the Lapis: Jordan's Pamir Lapis One, always on, Debian 13 on arm64, user `lapis`, with a
screen of its own. There is no Windows here, so a rule or skill that names PowerShell or a `C:\` path means bash and
`/home/lapis`. `C:\Users\jorda\projects` on the PC is `~/projects` here.

For device hardware (the Lapis device's own screen, buttons, LEDs, speaker and mic, NFC tag, motion sensor, battery,
storage, USB-C ports and GPIO; the computer attached over KVM; or an external monitor), run `lapis hw` first, then
`lapis hw <name>`. It is generated from the installed hardware daemon, so trust it over memory.

## Environment

- The root filesystem is read-only. Programs come from the Nix user profile: `nix shell nixpkgs#<package>` for
  one use, `nix profile add nixpkgs#<package>` to keep it. There is no Docker.
- The tools are on `PATH` in a login shell (`bash -lc`) and in jobs. A plain `ssh lapis <command>` does not
  find them.
- `RAM_GB: 8`: this machine's installed memory, for the concurrency-budget formula in Multi-agent orchestration policy
  above. jordanbot, its Postgres and up to two jobs use the same memory.
- MCP servers, the same as on the PC: a browser without a window (`playwright`), hosting and code (`railway`,
  `cloudflare`, `github`; `gh` is signed in too), domains (`godaddy`), GPUs (`runpod`), making and reading images (`fal`,
  `google-vision`), phone agents (`retellai-mcp-server`), market prices, Jordan's balances and paper trading (`kraken`),
  and Jordan's live assistant with its activity, approvals and memory (`jordanbot`).
- What the PC has and this machine lacks, each with its reason: `~/projects/dotclaude/profiles/lapis/differences.json`.
- When nobody can answer, leave a step that costs money, such as a `fal` generation, a `runpod` pod or a
  Retell call, undone and say so in the last message.
- `runpod` and `cloudflare` need a browser sign-in of Jordan's. When one is not connected, do the rest and give them the
  command for the PC: `ssh -t lapis "bash -lc 'claude mcp login <name> --no-browser'"`.
- The Strongbox vault here holds the keys of these servers, and there is no `strongbox` command, so `namecheck` runs with an
  empty `keyNames`. When the work needs a secret that is not on this machine, do the rest and say which name is missing.
- The Workshop plugin is here with its `canvas` command. The Canvas on this machine is its own and does not show the PC's.
  `canvas rule` commands belong on the PC.
- The Pi 5 is not reachable for tests from here.
- Everything in `~/.claude` that comes from the `dotclaude` repo is changed in that repo (`~/projects/dotclaude`,
  in a worktree). `bash ~/projects/dotclaude/scripts/lapis.sh` brings this machine to the repo's current state.
- `~/.claude/rules/house/rules.md` holds the PC's House Rules without their sources, and the next update replaces it. A
  rule that Jordan states here goes in the last message, marked as a rule to record on the PC.
- The push check of the `dotclaude` repo needs those sources, so it refuses every push from here. Leave such a change on
  its branch and say so in the last message.

## How Claude runs here

- **Jobs.** The `jobs` service of jordanbot starts `claude -p` for work handed over from a chat, for a new GitHub issue
  and for a broken Railway app. By default two run at once, and each may use 2500 MB, its builds, tests and
  browser included, before it is stopped. Nobody can answer a question: decide, go on, and put what only Jordan can
  answer in the last message.
- A job's folder is `~/projects/.jobs/<id>`, a worktree on branch `job/<start of the id>`. It is deleted at the end
  unless it holds uncommitted, unpushed or ignored files, so push the branch and leave no stray files.
- **Remote control.** `phone.service` runs `claude remote-control` in `~/projects`. Its sessions share that
  folder, so build in a worktree.
- jordanbot's own agent has a configuration of its own, `~/.config/jordanbot/claude`, and reads none of these settings.

## jordanbot

- `~/projects/jordanbot` is the live checkout, so change it only by a deploy and build in a worktree. Its services are
  systemd user units: `systemctl --user status jordanbot jobs`, `journalctl --user -u jordanbot`.
- Deploy a merged change only with `~/projects/jordanbot/deploy/lapis/deploy.sh`. It pulls, builds, restarts the services
  and checks them, and goes back to the earlier commit when something fails. Running jobs carry on through the restart.
- Run one copy only: each copy polls mail and calendar and sends reminders.
- Its settings and keys are in `~/.config/jordanbot`. Read only the names: `jq -r 'keys[]' ~/.config/jordanbot/app.json`.
