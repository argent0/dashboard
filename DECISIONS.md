# Decisions

## D-002 — One test run decides (2026-10-25)

**Decision:** one run of a check decides its verdict; `runs`, `min_pass`, `retry_failed`
and `retry_on` leave `Check`, in Lean and in Rust.
**Why:** the test runner's machine (`spec/TestRunner.lean`) runs each check once.
**Code:** contradicts `spec/Architect/Tests/Types.lean:29`; `Architect/Rules.lean`,
`Architect/Export.lean`, `src/config.rs`, `src/checks.rs`, `src/player.rs`,
`src/render.rs`, `src/draft.rs`, `src/speedup.rs`, `src/records.rs`, `prompts.kdl`.

## D-003 — The flake ledger and the flaky-test-fix task go (2026-10-25)

**Decision:** with one run deciding (D-002), the flake ledger and the flaky-test-fix task
kind go.
**Why:** a flake is visible only across several runs of one check.
**Code:** contradicts `spec/Player/Identify.lean:35`, `:65`; `Spec.Reason.evidence`,
`Planner/Types.lean`, `src/flaky.rs`, `Runner::run_evidence`.

## D-004 — Two time limits: T and t (2026-10-25)

**Decision:** `[budget]` becomes `T`, the limit on the total run, and `check_timeout`
becomes `t`, one limit per partial run whatever its size. Their roadmap keys are open.
**Why:** the test runner's machine times total and partial runs.
**Code:** contradicts `src/config.rs:22`, `:33`.

## D-005 — The hub log reads the runner's reports (2026-10-25)

**Decision:** `HubLog.Oracles.failing` and `Staged.CheckResults` become
`TestRunner.Report`s, and finish and landing ask for the same partial run, so with `main`
at the base the landing carries the finish's evidence; `Landing.brokenByTask` and its
strike go.
**Why:** one run decides; the landing reads the finish's report.
**Code:** contradicts `spec/Staged.lean:493`, `src/checks.rs:1116` (finish diffs from the
last tip), `src/player.rs:3370` (landing diffs from the base); `Landing.strike?`,
`Landing.kernelStrike?`, `HubLog.land`, `Spent.land`.

## D-006 — The test runner is its own process (2026-10-25)

**Decision:** the test runner runs as its own process, with the player and every role as
its clients; `dashboard test` replaces the queue, and the `refs/notes/dashboard` and
`dashboard-views` notes belong to the runner alone.
**Why:** the runner's memory is private to it (`spec/TestRunner.lean`).
**Code:** `src/queue.rs`, `src/checks.rs`, `src/player.rs`.

## D-007 — The director splits into architect and planner (2026-10-24)

**Decision:** the director becomes two roles, as in `Kernel.Role`: the architect owns
`architecture/`, `prompts.kdl` and `docs_paths` on `main`; the planner owns
`tasks/Roadmap.lean` on `main` and plans, replans, trims, accepts, resolves and retires
on task branches. Each works in its own clone (the operator's repository is the
architect's; `dashboard init` creates the planner's), a revision's git author equals its
clone's role, a race on `main` is a `history` rejection owned by `_main`, and a task whose
fork point's architecture differs from `main`'s shows as stale.
**Why:** the architect decides first; the planner plans how to build it.
**Code:** `src/init.rs`, `src/paths.rs`, `src/player.rs`, `src/fsm.rs` (`Actor::Director`),
`src/draft.rs`, `src/marker.rs`, `src/records.rs`, `prompts.kdl`, the skill
`~/.claude/skills/dashboard`.

## D-008 — The tasks package replaces TOML (2026-10-23)

**Decision:** `roadmap.toml` and `tasks/<slug>/task.toml` become `tasks/Roadmap.lean` and
`tasks/<task>/Task.lean`, written in the Lean DSL; `modules` becomes
`components`, `Sandbox` takes the shape `| off | jail (network) (writable)`, and the plan
rules live in `Planner/Rules.lean`.
**Why:** TOML leaves the project.
**Code:** contradicts `src/config.rs:1`, `:59` (`enabled`, `network` booleans);
`Check::validate`, `TaskConfig::validate`, the player's readers.

## D-009 — A foreman leads several workers (2026-10-24)

**Decision:** a task has several workers, each with an id; strikes and escalation count
per worker (a ledger owner is `_main`, a task, or a task's worker), and a worker at its
strike limit goes to the foreman, which relaunches it or hands its piece to a fresh one,
within `max_relaunches` and `max_replacements`; the task escalates to the planner when
either runs out.
**Why:** unstated.
**Code:** `spec/Agents/Hub.lean:160` (`Work` holds one job), `StrikeLimits`, the ledgers.

## D-010 — Stories are taped replay with edge assertions (2026-10-23)

**Decision:** a story runs its dirty set live and serves every other component from
tapes, one per edge, and its assertions read boundary traffic alone. The dirty set starts
at the task's changed components and grows by one component whenever traffic on an edge
differs from its tape; a pass that adds nothing ends the run, and the tapes of every
crossed edge are rewritten. An assertion keeps its recorded verdict when every tape in its
scope was replayed. A call with no tape entry fails the story.
**Terms:** *story*: a check over several components. *Edge*: one API between two
components. *Tape*: what crossed one edge in one live run, keyed by the view tree of the
component that produced it. *Dirty set*: the components that run live. *Scope*: the edges
an assertion reads.
**Why:** module tests cover each component's insides; stories cover how components talk.
**Code:** `spec/Architect/Tests/Types.lean` gains `Story`, `Assertion`, `Tape`; a probe of
tape capture through the generated stubs comes first.

## D-011 — The incumbent asks the test runner for partial-run evidence (2026-10-25)

**Decision:** the player asks the test runner for total runs alone. The incumbent, the
role whose commit makes a claim (the foreman's post, the worker's submission, the
planner's trim), asks the test runner directly for the partial run, and its commit
carries the runner's report as evidence; the player reads that report in `weigh`. This
names who asks in D-005, whose other lines hold.
**Why:** the operator: the incumbent has to provide the evidence, and the test runner
provides it.
**Code:** contradicts `src/checks.rs:1116` and `src/player.rs:3370` (the player runs the
finish's and the landing's run sets); `Staged.CheckResults`, `HubLog.Oracles.failing`,
`HubLog.Push` (gains the evidence), the player's output alphabet (keeps total runs).
