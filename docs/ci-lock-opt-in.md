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

## Phase 1: shadow classifier

- [x] `listed_verdict` in `bin/ci-queue-hook`: queues suites and checks by name, skips everything else
- [x] Log disagreements with the current classifier to `queue-hook-shadow.log` (timestamp, current, listed, command); enforce nothing
- [x] Bats tests: opaque scripts and wait loops skip, suites queue inside `bash -c` and loops, checks stay on the check lane, only disagreements are logged
- [x] Replay last week's transcript commands through both classifiers
- [ ] Install and collect about five working days of shadow log
- [ ] Review each `QUEUE -> SKIP` disagreement against its run time in `ci-lock.log`; any that ran a real suite gets a rule or a phase 2 entry point
- [ ] Review each `SKIP -> QUEUE` disagreement; confirm each is a suite the current hook misses

Exit: no shadow `SKIP` of a command that held a heavy slot for more than 2 minutes doing suite work, without a named fix.

## Phase 2: repo entry points take the lock

- [ ] Pick the wrapper shape (one-line script in each repo, or a `ci-lock` fallback mode) and test it with lefthook re-entrancy in `tests/ci_lock.bats`
- [ ] rezio-app: `test`, `check`, `e2e` on heavy; `typecheck`, `lint` on check
- [ ] sale-sight, ea-dash, service-ops-ai
- [ ] Remaining repos with lefthook
- [ ] Confirm CI still runs each script unwrapped

## Phase 3: enforce

- [ ] Enforce `listed_verdict` in place of `decide`
- [ ] Delete `decide`'s opaque-script, dynamic-command and unknown-command fallbacks, and the shadow log
- [ ] Rewrite bats tests that pin "unrecognized means queue"
- [ ] Update the threat-model header in `bin/ci-queue-hook`

## Phase 4: instructions

- [ ] Replace wait-loop guidance (#169) with "run suites through package scripts" in `agents/AGENTS.md`

## Measures

Weekly, from `ci-lock.log`: heavy-lane wait hours, share of heavy runs under 30 s (baseline 80% for hook-queued runs), and slot time held by polling loops.
