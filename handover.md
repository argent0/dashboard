# Handover: the spec in Lean

For the coding agent. The design moves from prose (`spec.md`, `architect-v3.md`) into one
Lean 4 package, `spec/`, which becomes the single source of truth for the loop and the
architecture. This file holds pending work alone: what is decided and built lives in
`spec/` and `src/` (their docstrings carry the reasons), and git history keeps every earlier
version of this file (the long one is `f125253`).

Each step ends with `lake build` green in `spec/`, green `cargo test -j 1 --test <t>` for
the targets it touches, `scripts/e2e.sh` when the ref layout changes, and one commit
through the `commit` skill (2 lines, 60 chars each).

Read first: `CLAUDE.md`, `spec/lakefile.lean`, `spec/Agents/*.lean` (start at `Hub.lean`),
`spec/Player.lean` (with `spec/Player/`), `spec/Staged.lean`, `spec/TestRunner.lean`,
`spec/Architect/Rules.lean`, `src/lean.rs`, `open-issues.md`; `spec.md` and
`architect-v3.md` as reference for what is still unported.

## Jargon

- **Hub log**: the shape of the hub (decision 12, built in `spec/Agents/`). A goal is a
  log of commits, each pushed by one of four roles; `Phase`, `Allowed` and `Spent` are the
  hub's rules; each role's state is a view of the log.
- **Git layer**: `spec/Player/`, one file per stage that reads it, the hub as git
  stores it: `Path`, `Tree`, `Blob`, `Commit`, `Ref`, ledgers, task records, note kinds, their spellings, the decoders, and the
  tree oracles `arch` and `plan` with their locality theorems. It sits under the hub log
  (operator, 2026-10-25).
- **Codec**: the functions between the hub log and the git layer: a log to refs and notes,
  and back.
- **Oracle**: a parameter for what the model leaves outside (a check's verdict, a merge, a
  tmux session). Theorems quantify over oracles.
- **Trace**: a JSON list of events with the player's outcome for each, recorded by
  `scripts/e2e.sh`.
- **Conformance**: replaying a trace through the compiled model (`lake exe replay`) and
  comparing its outcomes with the Rust player's.
- **Rendered spec**: Markdown generated from the spec package's docstrings, for the
  operator and agents' prompts.
- **Story**: a check over several components, from the operator's user stories.
- **Boundary**: one API between two components. **Tape**: what crossed one boundary in one
  live run, plus the view tree of the component that produced it.
- **Taped replay**: running a story with its dirty set live and every other component
  served from tapes. **Dirty set**: the components that run live; it starts at the task's
  changed components and grows by one whenever traffic on an edge differs from its tape.
  **Early cutoff**: a re-run component whose traffic equals its tape stops the change there.
- **Edge assertion**: a predicate over boundary traffic; its **assertion scope** is the set
  of edges it reads.

## Working rules (operator)

- **Prose freeze**: `spec.md` and `architect-v3.md` take no edits; every design change lands
  in Lean first.
- **Section references**: every declaration's docstring cites the prose it replaces (`§9`,
  `architect-v3 § Frames`), so coverage is checkable by grep until stage 8.
- **Executable first, proofs where they pay**: every rule a decidable function with
  `#eval`/`decide` examples.
- **Conformance is mandatory** from stage 4 on.
- **Domain vocabulary**: each domain names things in its own words; a name is judged inside
  its own domain, and a rename is due when it misleads there.
- **Probe first**: a design choice with real alternatives gets a probe and a blind read by
  fresh agents before it lands in `spec/`.

## Waiting on the operator

- `cargo install --path .` and `dashboard arch gen` in every project: the vendored library
  (`Architect*`, `Planner.Types`) changed several times since the last install, and
  `dashboard arch check` compares bytes.

## Pending work

### 1. The git layer under the hub log (operator, 2026-10-25)

Bring `spec/Player/` under the hub log. Next:

- **The test runner, what is left** (operator, 2026-10-25). The machine is in
  `spec/TestRunner.lean`. Pending:
  - One run decides: `runs`, `min_pass`, `retry_failed` and `retry_on` leave `Check`
    (`Architect/Tests/Types.lean:29–32`, `Architect/Rules.lean:124–131` with its
    examples, `Architect/Export.lean:144`) and Rust (`config.rs`, `checks.rs`,
    `player.rs`, `render.rs`, `draft.rs`, `speedup.rs`, `records.rs`, `prompts.kdl`).
  - The flake ledger and the flaky-test-fix task kind go with them: `LedgerKind.flakes`,
    `NoteKind.flakes`, `Spec.Reason.evidence`, `Planner/Types.lean:145–150`,
    `src/flaky.rs`, `Runner::run_evidence`, spec §15 and §16.
  - Timing: `[budget]` becomes `T`, the total run's limit, and `check_timeout` becomes
    `t`, one limit per partial run whatever its size. Their roadmap keys are open.
  - The hub log and `Staged` read the runner's reports: `HubLog.Oracles.failing` and
    `Staged.CheckResults` become `TestRunner.Report`s. Finish and landing ask for the
    same partial run (today the finish diffs from the last tip, `src/checks.rs:1116`,
    and the landing from the base, `src/player.rs:3370`), so with `main` at the base
    the landing gets the finish's evidence. Then `Landing.brokenByTask` goes, and with
    it the strike in `Landing.strike?`, `Landing.kernelStrike?`, `HubLog.land` and
    `Spent.land`.
  - Open: whether the failing checks' names are evidence or reference (`Passing`).
  - Rust: the runner as its own process, the player and every role its clients;
    `dashboard test` replaces the queue (`src/queue.rs`). Its memory is its own: the
    `refs/notes/dashboard` and `dashboard-views` notes belong to it alone. Open:
    whether `run_list`, `regen_locks` and `build` move into it.
- **The staged verification, what is left.** The stages and their failures are in
  `spec/Staged.lean` and `spec/Staged/Rejection.lean`; the hub log reads `Trespass` and
  `Rejection` through its oracles and strikes through `cost`. Pending:
  - The operator decides the `Open:` lines there: a trim's stray paths, a worker's
    empty commit, `othersTurn`'s cost, and the renames `HubLog.Commit` → `Transition`,
    `drop` → `retire`, `Limits.needs`.
  - `HubLog.land` and `Spent.land` keep their own four outcomes; reading
    `Staged.Landing` reshapes the `split`s in `Views` and `Bounded`. Best done with the
    test runner's landing above.
  - `Kernel.Reason` (6 counters) folds into `Spec.Reason` (12 once `evidence` goes)
    once `Spec.Reason` sits under `Kernel` (`Cause.strikes` holds a reason, and `Player`
    imports `Kernel`). The spelled-out bound in `Bounded.lean` then grows to 12 strike
    limits.
  - `HubLog.Allowed` and `Staged.admit` stay two readings of one rule, tied by
    `phaseTakes_of_allowed`; `OutOfTurn` has no counterpart in the hub log.
  - `writers` reads stand-ins (`pins`, `scope`, `foremanBounds`, `rideAlong`) until the
    `Path` split gives it the manifest. `recognize` reads a planner commit with no
    `tasks/<task>/` path as a trim; Rust's `is_trim` looks at the sender's task alone.
  - The Rust player (`src/player.rs`) follows the stages, one stage per function.
- **`Path` splits by concern.** Today one type holds the spelling, the package, the task
  and the part a file plays; its catch-alls alias the specific constructors, so
  `decode (encode p) = p` fails and a `Tree` can hold one git file under two keys. Proposed:
  `Path` as plain segments (the `Tree` key, shared with `Agents/` in place of `String`), a
  `Slot` for files whose part their spelling fixes; `Staged.writers` then reads pins,
  scope and `Foreman.inBounds` from it (pins are the foreman's territory seen from the
  worker). Module name proposed: `Layout`.

Then:

- `Spec.Hub` (refs to commits) becomes the store, the codec's target; the domain hub is the
  hub log.
- The codec: from a log to refs, ledgers, task records and notes, and back, with the round
  trip as a theorem on keys and a `#guard` on whole examples.
- The hub log's `Oracles` (over `Revision`) meet the git layer's (over `Tree`): `archOk`
  and `owns` read the manifest through `arch`, so the locality theorems
  (`arch_of_tasks_only`, `plan_of_rest`) reach the hub log.
- `main` takes commits from the architect (`architecture/`, `prompts.kdl`) and the planner
  (`tasks/Roadmap.lean`): `Staged.writers` on `main` names the two apart, and Rust's
  `path_allowed` follows. Tension: `docs_paths` lives in `tasks/Roadmap.lean` and decides
  the planner's paths.
- Naming, for the operator: `incoming` or `pushed` for the holding refs (two blind
  readers found `Incoming` clear); the library `Player` and its "the model" label, proposed
  `Git` (`spec/Git.lean`), "the hub as git stores it, under the hub log".
- Rust follows the git layer when items 3 and 4 touch those files: `slug` (1,634 uses in
  `src/`) becomes `TaskName`; the player's identity, spelled `dashboard-player`
  (`spike.rs:175`, `git.rs:448`, `player.rs:745`) and `dashboard` (`queue.rs:90`), follows
  `Author.encode`; the fetch refspecs (`src/player.rs` 1674–1702, 1949–1952, 4848–4862,
  5332) follow `Ref.encode`.
- Rust stores some facts twice (`src/records.rs`): rejections (ref and note,
  `:154`), impure and flakes (owner twice), escalated, escalation-cleared, the imports
  note's actor, explorations. The codec keeps each once.
- The `arch` and `runsets` notes are oracle memos keyed by the `architecture/` tree, and
  the `test`/`queue` refs are retention handles: they belong to the codec alone.

### 2. The agent split, next (proposed 2026-10-25)

Recommended order A, B, C:

- **A. The Rust mapping**: a table of each function in `fsm.rs`, `player.rs`, `report.rs`
  and `records::foreman_scope_at` beside the machine, oracle or theorem covering it, and
  what is missing on either side. A read, no code. The Rust player runs many tasks on one
  `main`, so A shows what B must cover.
- **B. A log of many goals and the operator**: `main` moves under a goal, so the free
  re-pin of a broken landing goes live (`Ok.base` goes, the fuel gains a term for it);
  fuel per goal; the operator as a role (`Question.goal` and `Goal.replan` gain a source).
  It reworks `Status`, `Bounded` and the examples.
- **C. A blind read** of the hub log by two fresh agents.

Open points:

- Interrupts (pause, questions to the foreman): a request served in any live phase. A
  probe of pause over the hub log cost ~110 errors over ~8 proofs; every match over
  `Phase` names each constructor, so a new phase shows every place it reaches.
- The foreman's reply file: `tasks/<task>/contests/c<N>.md` today (`prompts.kdl:423`),
  `replies/c<N>.md` proposed (readers took it for the worker's contest).
- Limits with no roadmap key yet: `continues`, `conflicts`, `proposals`, `needs`
  (`HubLog.Limits`).
- The path rules behind `owns` (stage 3).

### 3. The director split in Rust (operator, 2026-10-24)

The director becomes the architect and the planner, as in `Kernel.Role`:

- **architect**: `architecture/`, `prompts.kdl` and `docs_paths` on `main`.
- **planner**: `tasks/Roadmap.lean` on `main`; plan, replan, trim, accept, resolve,
  retire on task branches. The architect decides first; the planner plans how to build it.
- Two sessions, two clones: the operator's repository, where `dashboard init` runs,
  becomes the architect's clone (identity `architect`); `dashboard init` creates the
  planner's clone from the hub (identity `planner`), like `paths::worker_clone` and
  `paths::foreman_clone`. Touch points: `init.rs:55–91`, `:162–191`, `paths.rs:103–127`,
  the fetch at `player.rs:1674`.
- The author check: a new revision's git author equals the role of the clone it was
  fetched from, a new `Reason`. The player writes `user.name` into the clones it creates.
- A race on `main` fails fast-forward: a `history` rejection owned by `_main`, shown and
  never counted (§10).
- Staleness: a task whose fork point's architecture differs from `main`'s tip under
  `inArch` shows as "stale" in §12; a sync merge clears it.
- Size: "director" on 505 lines in 28 files of `src/` (player 140, main 53, init 43,
  draft 41, fsm 30, prompts.kdl 29, marker 25, paths 21, records 20), `Actor::Director`
  48 uses, tests 628 lines in 24 files, the skill 13 lines; the skill
  `~/.claude/skills/dashboard` becomes an architect skill and a planner skill.

### 4. The tasks package in Rust (decision 6)

`roadmap.toml` and `tasks/<slug>/task.toml` become `tasks/Roadmap.lean` and
`tasks/<task>/Task.lean` (types built: `Planner.Types`). Missing: the `task … where`
syntax, the exporter, the runner (each task module listed in `roots`, `«gamma-x».Task`
for a task name with `-`), and the player's readers. With it:

- `TaskConfig.modules` and the `task.toml` key become `components`.
- `config::Sandbox` (`enabled`, `network` booleans, `config.rs:59`) takes the Lean shape
  `| off | jail (network) (writable)`.
- `Check::validate` leaves Rust; `Planner/Rules.lean` holds the plan rules (task kinds,
  dependencies, the nine kind rules of `TaskConfig::validate`).

### 5. Foreman with several workers (frames stage, operator, 2026-10-24)

- `Work.worker` gains a worker id beside the task name.
- Strikes and escalation count per worker: a ledger owner is `_main`, a task, or a task's
  worker; `StrikeLimits` apply per worker.
- A worker at its strike limit goes to the foreman, which relaunches it or hands its piece
  to a fresh worker; two limits per task, `max_relaunches` and `max_replacements`. The
  task escalates to the planner when either runs out.

### 6. Stories: taped replay (decision 9, designed 2026-10-23, probe pending)

A story subgraph sits inside the module DAG (its `covers` plus the APIs between them).
One full run records a tape per edge. A task changing L then:

1. Starts the dirty set at {L}; every other component in the subgraph is served from tapes.
2. Runs the dirty set live and compares traffic on every edge touching it with its tape:
   L → callee M: L's requests equal the tape, so M stays replayed, else M joins;
   caller K → L: L's responses equal the tape, so K stays replayed, else K joins.
3. Repeats until a pass adds nothing (worst case: the whole subgraph, today's cost). In a
   diamond each edge decides alone.
4. Rewrites the tapes of every edge it crossed, keyed by the new view trees.

Assertions are edge assertions alone. Each keeps its recorded verdict when every tape in
its scope was replayed, and is evaluated again on fresh tapes otherwise; the story's
verdict is the conjunction. A fact about a component's insides is lifted to its boundary or
left to its module tests. A callee with several callers keeps one sequence across its
tapes, served in recorded order; a new request shifts it, so the callee runs live.
`impacted` stays the static run set; the dirty set is the dynamic one inside a story. A call
with no tape entry is a failure, so tapes prove a story's edge list. A root becomes an
ordinary component on its boundaries.

```lean
structure Story where
  covers     : List Component
  edges      : List Api              -- the story subgraph's boundaries
  assertions : List Assertion        -- each with `scope : List Api`

theorem replay_sound : deterministic → replayVerdict s = fullVerdict s
```

For the probe:

1. Tape capture through the generated stubs in `gen/`, in Rust, TypeScript and Kotlin.
2. Assertion language: Lean predicates over exported tapes, or target-language code.
3. Opaque `T` on a boundary: rebuilt from the generator's tape, or the boundary live-only.
4. Tape storage: keyed by view tree, in a note beside `dashboard-runsets`.
5. Nondeterminism: clock and randomness go on tapes, so the determinism oracle covers it.

Then: `Story`, `Assertion`, `Tape` in `Architect/Tests/Types.lean`, a `story … where`
command, and the rules "a story's edges are APIs between its `covers`" and "each
assertion's scope lies within its story's edges".

### 7. Stages 3–8

Each stage reads the hub log, with the git layer for paths and spellings.

- **3. History rules (§5)**: fast-forward, merge authorship, path ownership (the rules
  behind `owns`), the architect's and planner's paths on `main`, `gen/` pinned to the IDL,
  the add-module scaffold rule (the module's files equal the scaffold's render), and the
  budget raise path (a rule over a commit's manifest and its parent's).
- **4. Transitions and conformance (§9–§11)**: `validate` and `step` as the hub log's
  `Allowed` and `Phase.next` read through the codec; `lake exe replay < trace.json`;
  `scripts/e2e.sh` records traces; a Rust target `conformance` replays them outcome by
  outcome, check verdicts from the trace as the oracle. Done when green on every e2e
  scenario.
- **5. Status and core theorems (§12)**: `accepted`, `retired`, `explored` absorbing;
  every commit on `main` passes the suite (deterministic oracle) and carries a well-formed
  architecture; only the player moves refs, and merges outside a resolution are the
  player's.
- **6. Tests and views (§6, §20, §21, architect-v3 § Tests)**: checks and thresholds, the
  project suite, the task check, stale tests, trimming, scoped runs, run sets, views, check
  isolation, the task workspace. Theorem: a check reading only its view gives the same
  verdict on reuse by view tree as on a fresh run; `replay` as a fixpoint and
  `replay_sound`, the view theorem applied edge by edge.
- **7. Peripheral flows (§13–§19)**: parking lot, spikes, speed-ups, contests,
  prompts.
- **8. Handover to the spec**: `lake exe render` writes the rendered spec, cited by the
  prompts and the skill; each `open-issues.md` entry becomes an `Open:` docstring beside
  its declaration; `spec.md` and `architect-v3.md` go; CLAUDE.md says "Design source of
  truth: `spec/`". Done when a grep for every `§n` heading of the old prose finds a citing
  declaration and every test target plus `scripts/e2e.sh` is green.

Prose left to port when its stage comes: spec §8 lists `hidden`, `milestone` and `modules` (Lean: gone, `milestones`,
`components`).

## Pitfalls

- Lean toolchain: elan in `~/.elan`, v4.35.0 pinned; lake is found without PATH. Keep
  `spec/lean-toolchain` on that version.
- Any edit to the vendored library is a product change: `cargo install --path .`, then
  `dashboard arch gen` in projects.
- A keyword a syntax module declares is reserved in every file importing it, transitively:
  models import the `…Types` modules alone.
- The first `lake build` after a reboot is slow; the 15 s test cap is relaxed for builds.
- `/home` is near full; big links stall. Keep dev debuginfo slim.
- After touching `src/player.rs`, `src/state.rs` or the ref layout, run `scripts/e2e.sh`.
