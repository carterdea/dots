# CI lock: opt in at the entry points

## Problem

`ci-queue-hook` guesses from the text of each agent Bash call whether it is heavy, and queues anything it cannot recognize. The lock then covers the whole command, including sleeps, polls, edits and opaque `/tmp` scripts. Each fix teaches the classifier one more safe shape (#119, #126, #165, #171, #173, #177, #179), and agents keep writing new ones.

Heavy-lane runs from `~/.local/state/ci-lock/ci-lock.log`, Dec 15 to Dec 24:

| Queued by | Runs | Slot time | Wait | Done in under 30 s | Polling loops |
|---|---|---|---|---|---|
| Agent Bash hook (guessed) | 510 | 8.4 h | 6.1 h | 409 (80%) | 48 |
| Lefthook (explicit) | 238 | 7.2 h | 5.0 h | 105 | 0 |

## Model

Lock where the heavy work is declared, not where an agent happens to type it.

1. Lefthook queues pre-push and pre-commit through the `LEFTHOOK_BIN` shim. Unchanged.
2. Each repo's heavy package scripts (`test`, `check`, `e2e`, `typecheck`, `lint`) acquire `ci-lock` themselves, falling back to running directly where `ci-lock` is not installed (CI). `ci-lock` is re-entrant per lane (`CI_LOCK_HELD_<LANE>`), so a pre-push that calls `bun run test` does not deadlock.
3. The hook queues only commands that name a known suite or check, and lets everything else run. It becomes a safety net for direct runner calls.

Trade-off: a script that calls a runner directly, not through a package script, runs unqueued. That costs speed and memory pressure, not correctness. Today's opposite mistake blocks a heavy slot for 25 to 33 minutes.

## Phase 1: shadow

The shadow is `decide` itself, run with `opt_in=1`. Every place `decide` queues something it cannot see inside (an opaque script, a dynamic command, an awk program file, an install beside an unknown command) goes through `opaque`, which in shadow mode queues only when the command's text names a suite or check. All other exemptions and patterns are shared, so the shadow can only release or re-lane what `decide` queues, never queue more.

- [x] `opaque` in `bin/ci-queue-hook`; the shadow runs only when `decide` queues
- [x] A disagreement is a `SHADOW` line after its decision in `queue-hook.log`, under the same lock and rotation; enforce nothing
- [x] Bats tests: opaque work is released, suites beside it still queue, a check beside it moves to the check lane, every `decide` exemption holds, enforcement is unchanged
- [x] Replay last week's transcript commands
- [ ] Install and collect about five working days of `SHADOW` lines
- [ ] Review each `SHADOW` release against its run time in `ci-lock.log`; any that ran a real suite gets a rule or a phase 2 entry point

Exit: no `SHADOW` release of a command that held a heavy slot for more than 2 minutes doing suite work, without a named fix.

## Phase 2: repo entry points take the lock

- [ ] Pick the wrapper shape (one-line script in each repo, or a `ci-lock` fallback mode) and test it with lefthook re-entrancy in `tests/ci_lock.bats`
- [ ] rezio-app: `test`, `check`, `e2e` on heavy; `typecheck`, `lint` on check
- [ ] sale-sight, ea-dash, service-ops-ai
- [ ] Remaining repos with lefthook
- [ ] Confirm CI still runs each script unwrapped

## Phase 3: enforce

- [ ] Close suite-pattern gaps first, since an unlisted suite will run unqueued: `npm|pnpm|yarn test` without `run`, `vitest --run`, `cargo test`, and runner names that match paths or packages (`playwright-report`, `@playwright/test`)
- [ ] Make `opaque` always use the opt-in rule and delete `opt_in` and the `SHADOW` line
- [ ] Rewrite bats tests that pin "unrecognized means queue"
- [ ] Update the threat-model header in `bin/ci-queue-hook`

## Phase 4: instructions

- [ ] Replace wait-loop guidance (#169) with "run suites through package scripts" in `agents/AGENTS.md`

## Measures

Weekly, from `ci-lock.log`: heavy-lane wait hours, share of heavy runs under 30 s (baseline 80% for hook-queued runs), and slot time held by polling loops.
