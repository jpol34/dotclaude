---
name: diagnosing-bugs
description: Use when something is broken, throwing, failing, flaky or slow and the cause is not obvious, or when the user says "diagnose" or "debug this". Builds a tight pass/fail feedback loop first, then ranked hypotheses, then the fix with a regression test.
---

# Diagnosing Bugs

A discipline for hard bugs and performance regressions. Skip a phase only with a stated reason.

## Secrets

This skill has you show commands, outputs and captured artifacts. Redact every secret first by
writing `<REDACTED>` in its place. Source credentials through Strongbox (`strongbox get <name>`)
into an environment variable the loop reads, so the value never appears in a command you show or a
file you write. Captured artifacts carry auth headers: quote only the lines that carry the signal.

If the redacted output is not enough to diagnose the bug, say so and ask Jordan.

## Phase 1: Build a feedback loop

**This is the skill.** With a tight pass/fail signal that goes red on *this* bug, you will find the
cause, because bisection, hypothesis testing and instrumentation all consume that signal. Without
one, reading code will not save you.

Spend most of your effort here. Be aggressive and creative, and keep going.

### Ways to build one, roughly in this order

1. **Failing test** at whatever seam reaches the bug: unit, integration, e2e. When the suite is
   noisy, run it through the `qa-runner` agent so the output stays out of the main context.
2. **Curl or HTTP script** against a running dev server.
3. **CLI invocation** with a fixture input, diffing stdout against a known-good snapshot.
4. **Headless browser script** (Playwright) that drives the UI and asserts on DOM, console or
   network.
5. **Replay a captured trace.** Save a real request, payload or event log to disk and replay it
   through the code path in isolation.
6. **Throwaway harness.** A minimal subset of the system (one service, mocked dependencies) that
   reaches the bug's code path with a single call.
7. **Property or fuzz loop.** For "sometimes wrong output", run 1000 random inputs and look for the
   failure mode.
8. **Bisection.** When the bug appeared between two known commits, wrap the check in a script that
   exits 0 on good and non-zero on bad, then let `git bisect run <script>` find the commit. Exit
   code 125 tells bisect to skip a commit that cannot be tested.
9. **Differential loop.** Run the same input through the old and new version (or two configs) and
   diff the outputs.
10. **Human in the loop.** Last resort. When a person must click, write a script that prompts them
    for each step and captures what they report, so the loop stays structured and its output still
    comes back to you.

### Tighten the loop

Once you have a loop, treat it as a product:

- **Faster:** cache setup, skip unrelated init, narrow the test scope.
- **Sharper:** assert on the specific symptom. "Didn't crash" is too weak.
- **Deterministic:** pin time, seed the RNG, isolate the filesystem, freeze the network.

A 30-second flaky loop is barely better than none. A 2-second deterministic one is what you want.

### Non-deterministic bugs

Aim for a higher reproduction rate over a clean repro. Loop the trigger 100 times, run in parallel,
add stress, narrow timing windows, inject sleeps. A bug that fails half the time is debuggable; one
that fails 1% of the time is not yet, so keep raising the rate.

### When you cannot build a loop

Stop and say so. List what you tried. Ask Jordan for one of: access to an environment that
reproduces it, a redacted captured artifact (HAR file, log dump, core dump, timestamped screen
recording), or permission to add temporary production instrumentation. Do not move on to
hypotheses without a loop.

### Done when

You can name **one command** (a script path, a test invocation, a curl) that you have already run
at least once, with its invocation and redacted output shown, and that is:

- [ ] **Red-capable:** it drives the real code path and asserts the user's exact symptom, so it
  goes red on this bug and green once fixed.
- [ ] **Deterministic:** same verdict every run, or a pinned high reproduction rate for flaky bugs.
- [ ] **Fast:** seconds, not minutes.
- [ ] **Agent-runnable:** you can run it unattended. A human step goes through the structured
  prompt script above.

If you notice yourself reading code to build a theory before this command exists, stop. Jumping to
a hypothesis is the failure this skill exists to prevent.

## Phase 2: Reproduce and minimise

Run the loop and watch it go red. Confirm:

- [ ] It shows the failure the user described, not a different failure nearby. Wrong bug means
  wrong fix.
- [ ] It reproduces across runs, or at a high enough rate to debug against.
- [ ] You have captured the exact symptom (error message, wrong output, timing) so later phases can
  check the fix against it.

Then shrink the repro to the smallest scenario that still goes red. Cut inputs, callers, config,
data and steps one at a time, re-running the loop after each cut. A minimal repro leaves fewer
suspects for Phase 3 and becomes the regression test in Phase 5. Stop when every remaining element
is load-bearing: removing any one turns the loop green.

## Phase 3: Hypothesise

Write **3 to 5 ranked hypotheses** before testing any. A single hypothesis anchors on the first
plausible idea.

Each one must be falsifiable, with its prediction stated:

> If <X> is the cause, then <changing Y> will make the bug disappear, and <changing Z> will make it
> worse.

A hypothesis with no prediction is a hunch. Sharpen it or drop it.

Show the ranked list to Jordan before testing. He may re-rank it at once ("we just deployed a change
to #3") or rule some out. If he is away, proceed with your own ranking.

## Phase 4: Instrument

Each probe maps to a prediction from Phase 3. Change one variable at a time.

1. A debugger or REPL if the environment supports one. One breakpoint beats ten logs.
2. Targeted logs at the boundaries that tell hypotheses apart.
3. Never "log everything and grep".

Tag every debug log with a unique prefix such as `[DEBUG-a4f2]`, so cleanup is one grep.

**Performance regressions:** logs usually mislead. Take a baseline measurement first (timing
harness, profiler, query plan), then bisect. Measure before fixing.

## Phase 5: Fix and regression test

Write the regression test before the fix, but only at a **correct seam**: one where the test
exercises the real bug pattern as it occurs at the call site. A seam that is too shallow (a
single-caller test for a bug that needs several callers, a unit test that cannot recreate the
triggering chain) gives false confidence.

If no correct seam exists, that is a finding. Record it: the architecture is keeping the bug from
being locked down.

With a correct seam:

1. Turn the minimised repro into a failing test there.
2. Watch it fail. If you forced the red by mutating code or a fixture, diff against a pristine copy
   to prove the mutation landed.
3. Apply the fix.
4. Watch it pass.
5. Re-run the Phase 1 loop against the original, un-minimised scenario.

## Phase 6: Clean up

Required before calling it fixed. Apply `verification-before-completion` to each item:

- [ ] The Phase 1 loop no longer reproduces the bug.
- [ ] The regression test passes, or the missing seam is recorded.
- [ ] No `[DEBUG-...]` instrumentation remains (grep the prefix).
- [ ] Throwaway harnesses are deleted or moved to a clearly marked debug location.
- [ ] The commit or PR message states which hypothesis was correct, so the next person debugging
  learns from it.

---

Adapted from [mattpocock/skills](https://github.com/mattpocock/skills/blob/main/skills/engineering/diagnosing-bugs/SKILL.md),
MIT License, Copyright (c) 2026 Matt Pocock.
