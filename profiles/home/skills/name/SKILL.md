---
name: name
description: Find a name for a product, package, repo or project by generating candidates with the namecheck CLI and checking domains, package registries, code hosts, trademarks and social handles. Use when asked to name something, to check whether a name is free, or when /name is invoked.
---

# name

The model supplies seeds and themes only. `namecheck` generates the candidates and checks them, and Jordan picks.

## 1. Check the tool

Run `namecheck --version`. If the command is not found, tell Jordan to install it by running `npm link` in the
namecheck repo, and stop. Do not install it yourself or fall back to checking names by hand.

## 2. Seeds

Ask for seed words and themes, or infer them from the work in front of you (what it does, who uses it, its tone).
Offer 3 to 8 short seed words. Do not invent finished names and present them as checked.

## 3. Project settings

Write `namecheck.config.json` next to the work (the repo or folder being named). Set only what differs from the
defaults:

- `tlds`: the domain endings that matter, for example `["com", "dev"]`.
- `checks`: the registries and hosts that matter, for example `npm` for a JS package, `pypi` for Python, `crates`
  for Rust, `github`, `appstore` for an app.
- `gates`: checks a name must pass to be ranked at all, for example `["domain:com", "npm"]`. Every gate must also
  be in `checks`.
- `keyNames`: the names of stored keys, which turn on the keyed lookups. `porkbunApiKey` and `porkbunSecretKey`
  add registrar price and premium status to the domain checks, and `githubToken` is used by the `github` check.
  Whenever a name is set, namecheck runs the key command (`strongbox get <name>` by default) itself, from inside
  node. The Bash secrets hook sees only the `namecheck` command line, so it cannot block that read. Add an entry
  only for a key Jordan has stored, and only in the main session (see Limits).

An unknown setting stops the run with the field name; fix the file and rerun.

## 4. Generate and check

From the folder holding the config, run:

```
namecheck gen <seed>... --config namecheck.config.json --check --out names.csv
```

It writes the candidate list to `names.csv`, prints the ranked Markdown table and writes `names.namecheck.md` and
`names.namecheck.json`. Read the JSON for
the details; a big run is cached, so a rerun is cheap.

## 5. Present

Show the ranked table. For every unknown cell, say why it is unknown (the reason from the JSON, such as a missing
key, a timeout or a rate limit). Unknown never counts as free. Link-only columns (some trademark offices and social
sites) are links for Jordan to open, not results.

Check a little more on the top few if asked, then let Jordan pick. A name is a matter of taste: give the facts, not a
verdict.

## Limits

- Never buy or reserve a domain, and never sign up for anything. Buying is Jordan's call.
- Keys are read whenever `keyNames` names them, whatever is in `checks`. Any agent this skill dispatches runs
  namecheck with its own config whose `keyNames` is empty, for example:

  ```json
  { "keyNames": {} }
  ```

  Only the main session, with keys Jordan has stored, uses a config that sets `keyNames`. When a key is not
  stored, leave its entry out and say which column is skipped.
- Never print a key.
