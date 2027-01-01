Personal machine, full autonomy is fine (Bash/PowerShell auto-approved).

## RunPod GPU pods

`hangar` (`github.com/jpol34/hangar`) is the standard library for RunPod pod lifecycle —
create/resume/stop/status/delete via its `PodSpec`/`start_pod()` API. When a project needs to spin
up a RunPod GPU pod, add `hangar` as a dependency and use it instead of hand-rolling a new
`runpod_client.py`/`start_pod.py` per project — that duplication is exactly what `hangar` was
extracted from (trellis and laya-bench both used to carry near-identical copies).

Declare the dependency as a direct PEP 508 URL, not a bare name:
`"hangar @ git+https://github.com/jpol34/hangar"` in `[project.dependencies]`, plus
`[tool.hatch.metadata] allow-direct-references = true` if the project uses hatchling. A bare
`"hangar"` name collides with an unrelated existing PyPI package (a data-versioning tool) —
`[tool.uv.sources]` only redirects that name under `uv`, not under plain `pip install` (which
Railway/Docker builds typically use), so a bare name silently pulls the wrong package in any
non-uv install path. Any Dockerfile installing it also needs `git` in the base image — pip needs
the `git` binary to resolve a VCS URL.

`hangar` itself is pod-lifecycle mechanics only — it does not decide *when* a pod should be
running. Turning a pod on/off today is manual (each project's `<name>-pod-up`/`-down`/`-status`
CLI scripts) plus a dumb in-pod watchdog that force-stops after a fixed max-hours ceiling
regardless of activity. There's no demand-based auto-start or idle-based auto-stop yet — treat
that as an open gap, not something already handled, if a task depends on it.

## Environment

- **Agents at once: 6**, heavy and light together, Jordan's number for this machine. `WORKSHOP_RAM_GB` in the home
  settings gives Workshop that cap; it is not the installed memory. Heavy test runs still wait for free memory.
- MCP servers on everywhere: `railway` (deploys, logs, metrics), `playwright` (E2E), `github` (PRs,
  issues, checks) and the rest of dotclaude's core and home `mcp.json`. These four are off unless the project
  added them. To add one, run its line from Bash in the project's folder, then start or resume a session:
  - `claude mcp add -s local windows-mcp -- uvx windows-mcp serve`
  - `claude mcp add -s local twilio -- pwsh -NoProfile -File C:/Users/jorda/.claude/mcp/twilio-mcp.ps1`
  - `claude mcp add -s local chrome-devtools -- npx -y chrome-devtools-mcp@latest`
  - `claude mcp add -s local gcloud -- npx -y @google-cloud/gcloud-mcp`
- Console and network checks use playwright or Claude in Chrome. Performance traces need
  chrome-devtools turned on.
- `gh` CLI is also authenticated and works for anything the MCP does; use whichever is less
  overhead for the call at hand.
- Jordan's avatar and project mark is in `jpol34/brand` (`~/projects/brand/dist`); copy files from
  there.
