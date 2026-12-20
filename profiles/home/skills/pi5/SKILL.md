---
name: pi5
description: Run a project's tests on Jordan's Raspberry Pi 5 (ssh alias "beacond"), a machine for tests only, reached only through footprint's pi.ts. Use when asked to run tests on the Pi or pi5, to set a project up for it, to read a PASS, FAIL, REFUSED or LAPTOP answer from it, before any ssh to it, or when /pi5 is invoked.
---

# pi5

The Pi runs test files for a worktree, so they don't take the laptop's memory. It is for tests only: don't put
services, databases or files on it.

## Rules

- **Only through `pi.ts`**, the footprint checkout's `scripts/pi/pi.ts`. Never use `ssh`, `scp` or `git push` to the Pi
  yourself, not even to look. In a footprint folder, `pi.ts setup --check` says whether the Pi answers and is as it
  should be, and changes nothing. `pi.ts status` lists this laptop's open jobs.
- **One job at a time.** When the Pi is busy, `pi.ts` waits or hands the tests back to the laptop. Don't cancel a job
  you didn't start.
- **Nothing secret goes there.** `pi.ts` checks for secrets and personal details before it sends. When it refuses, fix
  what it names; never get around the check.
- **Never restart or shut down the Pi** without Jordan's yes.

## Is this project set up?

Look for `.pi-test.json` at the root of the project's repo. Footprint is the only project set up.

**Without that file**, send nothing. Say that the project isn't set up for the Pi and what joining takes (see "Joining"),
and run the tests on the laptop with the project's own command. Being asked to run tests isn't a request to join.

## Running tests

`<footprint>` is footprint's main checkout, the first line of `git worktree list` in any footprint folder. Stand in the
worktree whose tests you mean; the folder goes as it is, uncommitted files included.

```
node "<footprint>/scripts/pi/pi.ts" test test/owners.test.ts
```

Names match any part of a test file's path, and several can follow each other. In the main checkout, add `--main` after
`test`. Run the command in the background and wait for its end: a job may take 20 minutes of tests, and a busy Pi adds
to that. If the wait is killed, type the same command again in the same folder and it picks the job up.

| Exit | Last word | Do |
|---|---|---|
| 0 | `PASS` | Carry on. It holds for Linux and for the folder as it was sent; the project's full check on the laptop still decides a merge |
| 1 | `FAIL` | Run the printed command, which runs the failed files on the laptop, before changing any code. If they pass there, say so and change nothing for it |
| 2 | `REFUSED` | Nothing was sent. Fix what it names |
| 3 | `LAPTOP` | No usable answer, with the reason. Run the printed command, if there is one. With none, try again later |

Some files always stay on the laptop. They are on the project's laptop-only list, and `pi.ts` names them.

The other commands (`full`, `wait`, `status`, `cancel`, `laptop`, `report`, `probe`, `setup`) are in
`scripts/pi/README.md` in footprint.

## Joining

Joining is a task of its own, done when Jordan asks for it:

1. Add `.pi-test.json` at the repo's root, with every key that footprint's has. `scripts/pi/settings.ts` in footprint
   checks them. The files named under `laptopOnly` and `beforeSend` have to exist in the project.
2. In the project's folder, run `pi.ts setup --apply`, then `pi.ts setup --check`, which ends with 0 when the Pi is ready.

What the project has to fit:

- Its tests run with vitest, the only runner `pi.ts` takes, and on Linux without the network.
- The Pi has one Node and one Playwright browser version, shared by every project. `node` has to be the version in
  footprint's `.pi-test.json`, because `setup --apply` replaces the Pi's Node when it differs.
- The personal-details check and the laptop's memory count in `pi.ts` are footprint's own modules, marked
  `footprint adapter` in its code. Check that they suit the project before its first job.

`setup --remove` takes the Pi's test set-up away for every project, so don't use it to take one project out.
