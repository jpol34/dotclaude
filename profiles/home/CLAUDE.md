Personal machine, full autonomy is fine (Bash/PowerShell auto-approved). Still confirm before
destructive git ops, force-push, or anything that touches production data directly.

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

- MCP servers available: `railway` (deploys, logs, metrics, domains, env vars), `playwright`
  (E2E test authoring/running), `chrome-devtools` (live debugging: console, network, perf,
  lighthouse), `github` (hosted, no Docker — PRs, issues, checks).
- `gh` CLI is also authenticated and works for anything the MCP does; use whichever is less
  overhead for the call at hand.
