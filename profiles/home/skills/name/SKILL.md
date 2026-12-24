---
name: name
description: Find a name for a product, package, repo or project by generating candidates with the namecheck CLI and checking domains, package registries, code hosts, trademarks and social handles. Use when asked to name something, to check whether a name is free, or when /name is invoked.
---

# name

`namecheck` generates coined candidates, the model adds its own original ones, `namecheck` checks them all, and
Jordan picks.

Every name must be original. Never propose or keep a name made by joining two words (`traceshed`, `fadetrail`,
`woodward`) or a word plus a suffix (`wipeward`, `deletify`). Jordan rejects these on sight.

## 1. Check the tool

Run `namecheck --version`. If the command is not found, tell Jordan to install it by running `npm link` in the
namecheck repo, and stop. Do not install it yourself or fall back to checking names by hand.

## 2. Seeds

Ask for seed words and themes, or infer them from the work in front of you (what it does, who uses it, its tone).
Offer 3 to 8 short seed words. Seeds steer the coined syllables; they never appear whole in a name.

## 2b. Your own candidates

Also write 10 to 30 original candidates of your own: invented words, roots from other languages, or references to
myth or nature. Put a short origin note beside each one (for example `huldren: from the Norse hulder, a hidden forest
spirit`). Never join two words or add a suffix to a word.

Short real roots (Latin, Greek, Norse) mostly have the .com taken: in the last run only 4 of 164 had it free.
Invented names of 7 to 9 letters do better, so lean on those and use a real root only as a starting sound.

These names are unchecked until the run in step 4. Never present one as free or checked before then.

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

Use the default kind (coined, syllable-built names). Pass `--kinds` with `affix`, `blend` or `compound` only when
Jordan asks for those by name.

It writes the candidate list to `names.csv`, prints the ranked Markdown table and writes `names.namecheck.md` and
`names.namecheck.json`. Read the JSON for
the details; a big run is cached, so a rerun is cheap.

Then add your own candidates from step 2b to `names.csv` (one per line, the origin notes kept aside) and run:

```
namecheck check names.csv --config namecheck.config.json
```

Drop any generated or written name that still reads as two words joined or a word plus a suffix.

## 5. Present

Show the ranked table, with the origin note beside each of your own names. For every unknown cell, say why it is unknown (the reason from the JSON, such as a missing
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
