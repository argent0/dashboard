# Handover: the spec in Lean

For the coding agent. The design moves from prose (`spec.md`, `architect-v3.md`) into one
Lean 4 package, `spec/`, which becomes the single source of truth for the loop and the
architecture. Each stage ends with `lake build` green in `spec/`, green
`cargo test -j 1 --test <t>` for the targets it touches, and one commit through the
`commit` skill (2 lines, 60 chars each).

Read first: `CLAUDE.md`, `spec.md` (whole), `architect-v3.md` (whole),
`spec/Architect/*.lean`, `spec/Planner/Types.lean`, `spec/Player.lean`, `src/lean.rs`, `open-issues.md`,
and for the agent split `probes/agents/` (all of it; `probes/agents/build.sh` builds it).

## Jargon

- **Spec package**: the Lake package `spec/` at the repo root, pinned to Lean v4.35.0. It
  replaces `spec.md` and `architect-v3.md`.
- **Domains**: one Lean library per role, each a directory of `spec/`:
  - **Architect** (`Architect.lean`, `Architect/`): what the director writes in
    `architecture/`. `Architect.Types` is its data (`Module`, `Root`, `Api`, `Idl`, `Frame`,
    `Fixture`, …), keyword-free; `Architect.Syntax` its commands (`module`, `api`, `idl`,
    `frame`, `fixture` … `where`); `Architect` imports both and is what
    `Architecture.lean`, `Apis/` and `Frames/` import; `Architect.Export` is the exporter
    (imports `Lean`). Stage 2 adds `Architect/Rules.lean`, vendored: the structural rules
    the commands and the exporter enforce (decision 11).
    - **Testing domain** (`Architect/Tests.lean`, `Architect/Tests/`): the suite.
      `Architect.Tests.Types` holds `Check`, `Suite`, `impacted` (stories join it later);
      `Architect.Tests.Syntax` the `check` and `suite` commands; `Architect.Tests` imports
      both, and `Tests.lean` and `Tests/*.lean` import it beside `Architecture`. So `check`
      and `suite` are tokens in suite files alone.
  - **Planner** (`Planner/`): what the director writes in `tasks/`. `Planner.Types` is its
    data (`Slug`, `Roadmap`, `Task`, …), importing `Architect.Types` alone, keyword-free.
  - **Player** (`Player.lean`, `Player/`): the model of the hub and the player's rules,
    importing the two `…Types` modules alone.
  Types depend in that order, architect ← planner ← player, with no back edge (probed: 8
  cross edges). The Lean namespace stays `Dashboard` for the vendored data, `Spec` for the
  model.
- **Vendored library**: `Architect.lean`, `Architect/{Types,Syntax,Export}.lean`,
  `Architect/Tests.lean`, `Architect/Tests/{Types,Syntax}.lean` and `Planner/Types.lean`, which `dashboard arch gen` copies into a project's `architecture/`
  under the same module names (the list lives in `src/lean.rs`).
- **Token leak**: a keyword a syntax module declares is reserved in every file importing it,
  transitively. The model imports only `…Types` modules to stay clear of it.
- **Model**: pure Lean data and functions for the hub and the player (`Hub`, `Event`,
  `validate`, `step`, `status`). It runs with `#eval` and compiles to an executable.
- **Oracle**: a parameter standing for something the model leaves outside, such as a
  check's verdict on a tree or a tmux session being alive. Theorems quantify over oracles.
- **Language oracle**: an oracle for a fact about target-language source, such as "this `T`
  derives nothing". The spec states what a lint guarantees; the lint stays the
  implementation.
- **Invariant**: a property of every reachable hub state, proved by induction over `step`.
- **Trace**: a JSON list of events with the player's outcome for each (imported or rejected
  with a reason, resulting refs, statuses), recorded by `scripts/e2e.sh`.
- **Conformance**: replaying a trace through the compiled model (`lake exe replay`) and
  comparing its outcomes with the Rust player's.
- **Rendered spec**: a Markdown document generated from the spec package's docstrings, for
  the operator and for agents' prompts.
- **Domain hub**: the hub as the loop sees it: revisions, branches, work and typed records
  (ledgers, task records, verdicts). Rules, `validate`, `step` and `status` read it alone.
- **Store**: git as the place the domain hub is kept: refs, notes, blobs, ref names.
- **Codec**: `encode : Hub → Store` and `decode : Store → Except … Hub`, with the
  round trip `decode (encode h) = .ok h`. The slug grammar and every git spelling live here.
- **Author**: the role that made a revision (was `Source`).
- **Architect** and **Planner** (roles): the director's two halves (operator,
  2026-10-24). The architect writes `architecture/`, `prompts.kdl` and `docs_paths` on
  `main`; the planner writes `tasks/Roadmap.lean` on `main` and runs the task lifecycle on
  task branches.
- **Work**: a branch tip an author hands the player, fetched from its clone, waiting for a
  verdict (was `Incoming`, spelled `refs/incoming/…`).
- **Author check**: the proposed import rule that a new revision's git author equals
  `Work.author` of the work it arrived as.
- **Pattern synonym**: a Lean definition marked `@[match_pattern]`, usable as a value and in
  a `match`, such as `Ref.main := .branch .main`.
- **Decoder**: `decode`, the function from a git name (a ref name, a tree path) to the
  model's `Ref` or `Path`; `encode` is its inverse. The slug grammar lives here.
- **Probe**: a throwaway Lean file that writes real rules with a candidate design to test
  how it reads.
- **Architecture**: the Lean package `architecture/` in a project's tree, as source:
  `Architecture.lean`, `Apis/`, `Tests.lean`, `Tests/<slug>[.worker].lean`, `Frames/`,
  `scaffold/` and the vendored library. In the model, the files where
  `Path.inArch` holds. History and ownership rules read these files (paths and blobs).
- **Manifest**: the architecture as data, the value its export yields: its `Settings`,
  modules, roots, APIs, fixtures, checks, suite, IDLs and frames (`config::ArchConfig` plus
  `idl::Idl`s in Rust). In the model it is `structure Manifest`, grouping the architecture's
  own types; every manifest rule reads it. The package holds more than the manifest
  carries: `scaffold/` and the vendored DSL have no field, so the add-module scaffold rule
  and `arch check`'s byte comparison read files. Scope: `architect-v3.md` and the
  old `Dsl.lean` header used "manifest" for `Architecture.lean`'s top-level declarations
  alone; the spec package, `Architect.Types` header included, uses this broad meaning.
- **Tasks package**: the Lake package `tasks/` in a project, requiring `../architecture`.
  `tasks/Roadmap.lean` holds the phases, `[limits]` and `docs_paths`; `tasks/<slug>/Task.lean`
  declares one task. It replaces `roadmap.toml` and every `task.toml`.
- **Plan**: the tasks package as data, `structure Plan` in the model (a `Roadmap` plus the
  `Task`s a tree declares).
- **Plan oracle**: `plan : Tree → Except String Plan`, the oracle for elaborating a tree's
  tasks package and exporting it; the twin of the manifest oracle.
- **Blob**: a file's contents, named by git's blob hash. The model compares blobs and reads
  them only through oracles.
- **Locality**: an oracle reads a part of the tree, such as `arch` reading `architecture/`.
  Stated as an assumption beside each oracle.
- **Manifest oracle**: `arch : Tree → Except String Manifest`, the oracle for elaborating
  a tree's `architecture/` package and exporting it. Every rule that reads a manifest takes
  it as a parameter.
- **Story**: a check over several components, written from the operator's list of user
  stories (architect-v3 § User story tests). Under taped replay, a story is a **story
  subgraph** (its `covers` plus the APIs between them), a tape per edge, and edge assertions.
- **Boundary**: one API between two components, where a value crosses from caller to callee
  and back. One API per connected pair, so the module graph names every boundary.
- **Tape**: the recording of what crossed one boundary during one live run: each request
  with its response, plus the view tree of the component that produced it.
- **Taped replay**: running a story with only its dirty set live and every other component
  served from tapes.
- **Dirty set**: the components that run live in one replay. It starts as the task's
  changed components and grows by one component whenever traffic on an edge differs from
  its tape.
- **Early cutoff**: a re-run component whose traffic equals its tape stops the change
  there, since everything past it sees identical inputs.
- **Edge assertion**: a predicate over boundary traffic (IDL values on one or more edges).
  Its **assertion scope** is the set of edges it reads.

- **Agent machine** (operator, 2026-10-24): one role's own view of its work, as a
  state type and an indexed type `Step : State → State → Type` whose constructors are
  its legal transitions, each carrying its message. A transition with no constructor
  is unwritable. Every machine starts in a state holding something to do and ends in
  states with no step out. Five roles, five machines: architect, planner, foreman,
  worker, player (the player runs two: one per task, one per architect question).
- **Run**: a path of steps, `Run Step s u`; `Run.keeps` lifts a property every step
  keeps to every run.
- **Request with indexed response**: a message whose reply type is a function of the
  message, as `Foreman.Response : Ask → Type`, `Worker.Reply : Move → Type`,
  `Planner.Decision : Advice → Type`. A reply to the wrong request is ill-typed.
- **Local theorem**: a theorem about one machine alone. Every theorem is local.
- **Domain vocabulary** (operator, 2026-10-24): each domain names things in its own
  words, so one word may mean different things in two domains. A name is judged inside
  its own domain.
- **Edge**: the meeting of two roles, as an indexed type `Sync` whose constructors pair
  the steps each side takes for one exchanged message, with shared indices (the same
  round, revision, ask).
- **Projection**: a function from an edge's `Sync` to each side's `Step` (or `Run`).
  That the projections type-check is the whole check between roles: construction,
  with no theorem.
- **Side**: one side of an edge between two moments: yet to start, started in its start
  state, or a run of its machine (`Kernel.Side`).
- **Spine** (operator, 2026-10-24): the side an edge is indexed by. The player's run is
  the spine of every edge it takes part in; the planner's run is the spine of
  `PlannerArchitect`. A composed loop is one spine run with one edge run per peer, all
  indexed by that same run.
- **Solo step**: a step of one role that no edge covers.

## Progress

- Stage 0: done, commit `8957a99`. `lake build` and `lean_arch`, `scaffold`, `frame`,
  `fixture`, `proofs`, `--lib` green.
- Stage 1: done. `spec/Player.lean` (vocabulary, decoders, `Oracles` with locality and
  the two "keeps the manifest" theorems), `spec/Player/Examples.lean` (round trips, rules
  as pattern matches, a concrete `Oracles` proving its assumptions satisfiable), and in
  `Dsl.lean`: `deriving DecidableEq` throughout plus `Slug`, `Roadmap` (with `Limits`,
  `Budget`, `Sandbox`, `Player`, `Phase`) and `Task`. Probed deviations, see
  "Stage 1 results". The vendored bytes changed: `cargo install --path .` pending the
  operator, since projects then need `dashboard arch gen` to pass `arch check`.
- Stage 1 fix (domain layout): `Dsl.lean` split into `Dashboard/{ArchTypes, ArchSyntax,
  PlanTypes}.lean`, the shim gone, `Manifest.suite` back to its name, and two examples
  guarding what a director writes: `Examples/Roadmap.lean` (every roadmap field, imports
  `PlanTypes` alone) and `Examples/Task.lean` (`#writable` reads the token table and fails
  on a task field spelled like a keyword). Cause: `strikes := { suite := 3 }` failed to parse
  under the stage-1 layout. Then domain-first directories (operator, 2026-10-23):
  `Architect/`, `Planner/`, `Player/`, one Lean library each; projects `import Architect`.
  A project's `tasks/Roadmap.lean` imports `Planner.Types`
  alone; `Task.lean` gets the architecture's tokens through `Architecture`.
- Stage 1 follow-up (naming, operator, 2026-10-23): `Node` is now `Component` (a module
  or a root) and `Header.modules` is now `Header.components`. `Component` names what
  all four uses share: `Api.consumer`, `Fixture.users`, `Check.covers`, and a task's
  scope. `impacted`/`impactedTo` take `components`, and `src/lean.rs` ascribes
  `Dashboard.Component`. Open: Rust's `task.toml` key and `TaskConfig.modules`, plus
  spec.md §6.6 and §8 prose, still say `modules`. Rename them to `components` when the
  tasks package replaces `task.toml`, so the Lean field and its Rust reader share one
  name. The vendored bytes changed again, so `cargo install --path .` and `dashboard arch gen`
  in projects are pending the operator.
- Stage 1 follow-up (testing domain, operator, 2026-10-23): `Check`, `Suite`, `impacted`
  and the `check`/`suite` commands moved from `Architect.{Types,Syntax}` to
  `Architect/Tests/{Types,Syntax}.lean`, imported together as `Architect.Tests`. Cause:
  token leak. `check` and `suite` were tokens in `Architecture.lean`, every API file and
  every `Task.lean`; now they're tokens in suite files alone. Suite files open with
  `import Architecture`, `import Architect.Tests`, `open Dashboard` (the starter, every
  test fixture and `scripts/e2e.sh` updated). `Planner.Types` and `Player` import
  `Architect.Tests.Types`; `Architect.Export` imports `Architect.Tests`; the project
  lakefile's `Architect` lib gains the root `Architect.Tests`; `lean::keywords()` reads
  both syntax files. `Planner/Examples/Task.lean` now writes the flaky fix's check as a
  `Check` literal, and its `#guard_msgs` example uses `Token.store`. The agent prompts
  name the import (`worker.launch` and the task agent's rule on `Tests/<slug>.lean`), with
  `worker.launch`'s `max-bytes` raised to 1600 and the global one to 6208. The vendored bytes changed: `cargo install --path .` and
  `dashboard arch gen` in projects pending the operator.
- Stage 1 follow-up (operator, 2026-10-23): `Phase.hidden` is gone from `Planner.Types`
  and from Rust (`config::Phase`, `render.rs`'s collapsed phases and their test). Every
  phase shows in `status`. spec.md §8 still lists `hidden` (prose freeze).
- Stage 1 follow-up (operator, 2026-10-23): `Task.flakyFix`'s field `stable` is `check`
  again, matching Rust's `[check]` table; `#writable Dashboard.Task` guards it.
- Stage 1 follow-up (sum types, operator, 2026-10-23): `Check.covers` is
  `Covers := | all | only (cs : List Component)`, replacing the `covers` list plus
  `all : Bool`; the `check` macro writes `.all` or `.only […]`. The export's JSON writes
  `"covers": "all"` or `"covers": ["a", …]`, read by Rust's `config::Covers`
  (`All | Only(Vec<String>)`, the same shape in TOML and in the check-result notes).
  `Planner.Sandbox` is
  `| off | jail (network : Network := .offline) (writable := [])` with
  `Network := | offline | online`, the roadmap's default `.jail`. Open: Rust's
  `[sandbox]` table still holds `enabled` and `network` booleans; the tasks-package move
  gives it this shape. The vendored bytes changed: `cargo install --path .` and
  `dashboard arch gen` in projects pending the operator.
- Stage 1 follow-up (milestones, operator, 2026-10-23): a milestone is a point the
  roadmap reaches, set apart from the tasks. `Header.milestone : Bool` is gone;
  `Roadmap.milestones : List Milestone` with `Milestone := { id, title?, after : List
  Slug }` holds them, mirrored by `roadmap.toml`'s `[[milestones]]` (`config::Milestone`,
  validated: unique `id`, `after` non-empty without repeats). It is reached once every
  task in `after` is accepted (a spike: explored); `render.rs` shows each as `reached` or
  `pending` with what it still waits on, and phase rows lose the `⚑` mark. Spikes and
  speedups may be anchors. spec.md §8 still lists `milestone` in `task.toml` (prose freeze).
- Stage 1 follow-up (adapters, operator, 2026-10-23): `display` and `store` are
  `Adapter := | display | store`, carried by the scalar kinds alone:
  `TypeKind.prim (p) (adapters := [])`, `.refTo owner ty (adapters := [])`, `.tuple ps`.
  `TypeDecl` loses its two Bools; the `type` macro rejects an adapter after a product.
  The export writes `"kind": {"repr": …, "adapters": […]}` (and `{"ref": …, "adapters":
  […]}`); Rust's `idl::Kind` mirrors it (`Repr(Repr, Vec<Adapter>)`, `Ref(.., Vec<Adapter>)`,
  `Tuple`), and serde rejects adapters on a product. `Token.store` stays a Bool: one
  adapter, valid on every token. architect-v3.md keeps its prose (freeze).

- Stage 2, step 1 (manifest and suite rules, decision 11): `Architect/Rules.lean`
  (vendored) holds `Manifest` (moved from `Player.lean`), `rule`, `ensure`, the path
  helpers (`relPath`, `under`, `overlaps`) and each declaration's `problems`:
  `Settings`, `Module`, `Root`, `Api`, `Fixture`, `Check`, and `Frame.placement`. Every
  command expands to its `def` plus `#eval Dashboard.ensure (….problems x)`, so a
  broken block fails `lake build` at the block. `Manifest.problems` adds the cross-file
  rules (unique names, declared references, one API per pair, the DAG via `cycle`, impls
  outside API paths, `linked` and fixture overlaps including `test_paths` and check
  `files`, totals, idl pairing, frame placement); `Architect.Export` builds the manifest
  (`manifest`), appends its problems to `errors`, and defines `#wellformed` for editor
  use. New: every path field must be relative. Rust lost `ArchConfig::validate`,
  `validate_fixtures`, `cycle`, the totals in `arch::check`, frame placement in
  `frame.rs`, idl pairing and suite checks in `lean.rs`. Then (operator, 2026-10-24) `retry_on`
  became substrings, so Lean holds every suite rule (spec §16 still says regexes).
  `Check::validate` stays for `task.toml` until the tasks package. Examples:
  `spec/Architect/Examples/Rules.lean`.
- Stage 2, step 2 (IDL rules 10–17): `Idl.problems i a` = `shape` (identifiers,
  products, refinements, elements, containers, instances, signatures, usage, token
  failures, "no constructors") ++ `tunnels` (bounds and the API's string/bytes caps)
  ++ `budgets` (the eight `max_*`), each line prefixed `api <name>:`. The `idl` macro
  ends with `#eval Dashboard.ensure (Dashboard.Idl.problems <api>.spec <api>)`, and
  `Manifest.problems` includes it. Typed away: a sum naming a later sum (Lean rejects
  the forward reference). Rust lost `Idl::validate`, `from_export`, `unbounded`,
  `Pred`/`Atom` `check` and the budget/tunnel errors in `arch::bindings`; these
  problems now fail `arch::load`.
- Stage 2, step 3 (cross-API IDL rules): `Manifest.refProblems a i` (the class-API
  consume rule, container refs, refs: a known target sharing a component, never
  itself, declaring the type; forwarded `display`/`store`; a re-exported token keeps
  its kind; a cross-language API refs only cross-language ones) and
  `Manifest.refCycles`, both in `Manifest.problems`, so the exporter reports them.
  Rust's copies left `arch::bindings`, which keeps what its generators render: the
  TypeScript class-API and Kotlin container limits, the gen file under the API's
  paths, and `instances_present` (reads files).
- Stage 2, step 4 (frames): `Manifest.frameProblems f` (with `visibleApis`,
  `Idl.sumList`, `Idl.typeNames`, `pascal`, `snake`): every type name resolves (prim,
  local, or an API the module sees; `api.T` when ambiguous), local types and fns
  declared once, no local type containing itself, calls are frame fns or fns of an
  API the module consumes, `branch` names exactly one sum input, and a frame fn
  standing for an API fn (by `snake` name, every fn of the API) has its signature.
  `frame.rs` `Plan::new` keeps Rust's naming (snake_case fns, names the skeleton
  takes, stand-in methods, two callees on one method, two types on one Rust name);
  its resolution errors stay as guards. Stage 2's structural rules are complete;
  the budget raise path moves to stage 3, stories wait for their probe.
- Stage 1 follow-up (two layers, operator, 2026-10-24): the model speaks the loop's
  language and git stays in a store codec. Probe first, then implement; see
  "Stage 1 follow-up: the two-layer hub". The director splits into architect and
  planner (operator, 2026-10-24). Probed: "Two-layer results".
- Foreman rename: done, `938511d` (Lean), `36f4723` (Rust, tests, e2e), `edb8952` (the
  four targets `ffd692d` left unbuilt). Every target and `scripts/e2e.sh` green. The
  skill is edited; `cargo install --path .` and `dashboard arch gen` wait for the
  operator.
- Agent split: designed and probed (operator, 2026-10-24), six blind-read rounds; the
  probe lives in `probes/agents/`. Its "Open" list (the hub's place, the reply file,
  interrupts) waits for the operator.
- Agent split, step 1: `spec/Agents/{Kernel,Architect,Planner,Foreman,Worker,Player}.lean`,
  lib `Agents` (default target), 34 theorems, no `sorry`. Fixes 2–4, 6, 7, 9, 10 in the
  roles; the edges still live in `probes/agents/Edge/` (over the probe's `Model/`). Shape
  beyond the fix list:
  - Bounds (fix 4) as one counter record: `Player.Spent` per task, `Spent.Within lim`
    kept along every run (`run_within`), each loop spends one counter or stops the task
    (`postOut`, `failedOut`, `contestOut`, `sendBackOut`, `overRounds`, `brokenOut`,
    `conflictOut`), counters never reset (spec §10), and `Task.fuel` drops on every step,
    so every task ends (`run_bounded`). This replaces the `left` counters, so fix 10's
    `postsLeft`/`strikesLeft` has nothing left to name. The `continue` order, conflicts and
    proposals have player limits with no roadmap key yet (marked `Open:`).
  - Architect and review bounded the same way: `maxProposals`, `refusedAgain`/`refusedLast`,
    ends `Architect.State.refused` and `Player.Review.closed`; `Review.withdrawn` is the
    end after a decline (fix 6); `archOk : Revision → Except Reason Unit`.
  - Trim (fix 9) is the planner's `Decision.trim rev` and the player's `trimmed` (the run
    set passes at `rev`, which becomes the submission); `keep` is gone, so
    `Advice.recommend` and `Foreman.Response.recommend` carry `trim` alone.
  - Causes (fix 3): `Player.Step.drop` records `Task.cause` (a stop's own, else
    `.retired`); `Planner.State.dropped g p c why` and `State.replan` hand the slug and
    cause to a new `Goal.replan`; `Planner.State.abandoned` ends a goal with no plan run.
  - Foreman (fix 7): `posted a prompt` keeps the prompt it posted, `Assignment` the round;
    `unsure a why` waits for a revised assignment; `drop` from either waiting state.
    The writable scope: `Foreman.writable`, `inBounds`, `taskFile_pinned`. It leaves
    out Rust's fixture widening (users of fixtures the branch changes), an oracle.
  - Worker (fix 7): `Job.notes` collects send-back notes and contest replies;
    `Reply.sentBack note failing` sets the job's failing list.
- Agent split, step 2: `spec/Agents/Edge/{PlayerWorker,PlayerForeman,PlannerPlayer,
  ArchitectPlayer,PlannerArchitect}.lean` and `spec/Agents/Loop.lean`; no `sorry`.
  - Kernel: `Role`, `Steps` (one or more steps), `Side` (`none none` is `Empty`, a
    present peer moves by `Steps`), `Peer` (`Side` or a wait) and `Present` (for a peer
    that always exists), and a generic `EdgeRun Sync r` indexed by the spine's run.
  - Each `Sync` is indexed by the spine's step itself; `holds` takes the evidence
    `st.peers.contains .role = false` by `rfl` (`Player.Step.peers`, which reads `held`
    on `postOut` and `Task.holdsMove` on `drop`). The projection (`Sync.worker`,
    `.foreman`, `.planner`, `.architect`) is the check.
  - Identities (fix 2): worker states are `.building ⟨p, pr, fl, ns⟩ c.rounds`, foreman
    assignments `⟨p, c.rounds⟩` at the post and `⟨p, n⟩` after, asks carry `c.rounds`.
    `restart` takes the old job's notes into the new one (the old plan stays free).
  - Fix 1: `Planner.Step.reopened : landing → running`; `broken` pairs with it,
    `brokenOut`/`conflictOut` with `reopened` then the report.
  - Fix 5: `PlannerArchitect` takes `what`; `holds` for every planner step whose
    `Step.need?` names another need. Its `designed`/`declined`/`refused` syncs carry the
    architect's run to its end (`Steps`), which `ArchitectPlayer` pairs step by step.
  - Fix 8: `PlayerWorker.postOut` answers a held worker move with the stop.
  - Player changes found on the way: `deciding p c trim tip sub` keeps the worker's `sub`
    apart from what accept merges (a trim moves `tip`), and `accept merge` names the
    player's merge commit (with `merge := tip`, `broken` was unreachable after accept).
  - One rejected pairing per edge sits in a comment beside it, with its error, all
    checked against the build.
  - `Loop.Loop r`: the start, the goal, and one edge run per peer over `r` (planner
    from `running g s.plan`, foreman and worker from `none`). `Loop.Example.loop` (assign
    to land) and `brokenLoop` (the first merge breaks, the planner reopens, the second
    lands) type-check whole.
- Agent split, step 3: blind read done, rated 4 3 3 by both readers (S6: 3 2 2); see
  "Agent split results" and its fix list. Next: the operator picks from that list and
  decides the open points, then step 4.
- Mediation test (operator: "all interactions mediated by the player, or no player"):
  two probes, `probes/mediated/` (A) and `probes/hublog/` (B), four blind readers. See
  "Mediation test results". The operator chose B (decision 12). Next: step 5 of "The
  agent split".
- Agent split, step 5 (decision 12): `probes/hublog/` ported into `spec/Agents/`, no
  `sorry`, 36 theorems, 1629 lines. `Agents/Hub.lean` holds the probe's `Kernel` and `Hub`
  (namespace `HubLog`: `Commit`, `Merge`, `Oracles`, `Limits`, `Hub`, `Hub.project`,
  `Phase`, `Status`, `Spent`, `Allowed`, `Legal`, `Goal`, `Hub.ok`); `Views.lean`,
  `Bounded.lean`, `Example.lean` follow the probe. `Player.lean`, `Edge/` and
  `Loop.lean` are gone. `Kernel` gains `Run.snoc`, loses `EdgeRun`, and `Role` loses
  `player` (four authors). `Planner` takes the `Answer` list (`toPlan g heard`,
  `designing g what heard`, `Step.refused`); `Step.need?` left with the edges, and
  `State.replan`, `decision_moves_on`, `drop_keeps_cause` stay. Role docstrings say
  "the hub" for the player. The seven rejected examples in `Example.lean` still fail
  with their recorded errors. Next: step 6, the shared gaps as rules over the log.
- Agent split, step 6: the shared gaps as rules over the log; 41 theorems, no `sorry`.
  - `main` in the state: `Status` is one fold holding `phase`, `answers`, `main` and
    `spent`. `Oracles` gains `base` (`main` at the goal's start), `parents` and `owns`;
    `merge main rev` reads the `main` it merges onto. A design the hub takes and a
    landing's merge move `main` (`Commit.main?`).
  - Tip: `trim` sits on the tip (`parents rev = [tip]`), passes the run set and stays in
    the planner's paths. `resolving w paths sub tip onto` records the tip the conflict
    hit and the `main` it hit; `resolve` merges exactly those two (spec §11). Fixed on
    the way: a conflict after a trim recorded `sub` as the tip.
  - Author: the log is `List Push` (`role`, `commit`); each `Allowed` constructor fixes
    the role, and `Allowed.author` proves it is `Commit.author`. `Example.honest` pushes
    each commit by its author.
  - Scope: `owns : Role → Revision → Option Reason` (the foreman's `inBounds`, the
    worker's pins and scope, the planner's trim and resolution). `Commit.refusal` holds
    every refusal: owns first, then the evidence (post, suite, review). Each refusal
    counts a strike for its reason (spec §10): `Strikes` (one counter per reason),
    `Limits.strikes : Dashboard.StrikeLimits`, the helper `strike`. `Reason` gains `pins`
    and `scope`. The worker hears its real strikes left (`left`). Open: the path rules
    behind `owns` are stage 3's.
  - `continue` keeps the slug (`hs`).
  - Matches: every definition over `Phase` and the role states names each constructor;
    `Phase.next` keeps a commit wildcard per phase, for pairs `Allowed` admits none of.
  - Progress: `Phase.move` gives a legal push at every phase short of an end
    (`Phase.final`), so `Hub.ends`: a legal log that admits no push is at an end. With
    `Hub.bounded`, every goal reaches an end.
  - Bounds: `fuel_strike` pays a strike ten per counter, so a broken merge sending the
    work back to `serving` still lowers the fuel.
  - Examples: `scopeLog` (a scope strike), `main` after a landing and a design; four new
    rejected ones (a worker's accept, a design off `main`, a continuation as another
    task, a trim off the tip), eleven in all, each checked against the build.
  Still open from the reads: the operator role and a log of many goals.
- Broken merges (operator, 2026-10-25): only the worker hears what a broken landing
  broke; it has the context and writes the fix, and passes it up through its moves
  (`submit` to the foreman, `block` to the planner). 47 theorems, no `sorry`.
  - `Job.base`: the `main` the work builds on, set at the post. `Reply.merged main
    failing strikesLeft`: build again on `main`, against what broke, in the same round.
  - `land` splits on `w.job.base = m`: `main` held still, a suite strike (the spec's
    `accept` rejection); `main` brought it in, free (spec §11, decided free, no
    counter). `Spent.add` reads the phase for that (`Phase.base`).
  - `Ok` gains `base : ph.base m = m`: within one goal `main` holds still while work is
    out, so the free re-pin is unreachable here; it goes live with other goals' landings.
    Then the fuel needs a term for it, and `Ok.base` goes.
  - The planner's `reopened` stays a quiet step: its view moves, nothing wakes it.
  - One role acts at a time: `Phase.turn`, `State.acts` per role, `Allowed.turn` (every
    push comes from the turn's role), `Status.acts_turn` and `Status.one_acts`.
  - Examples: `m1` breaks `u`, the worker builds against it; (viii) rejected, the worker
    building against the post's `t`. The twelve rejected ones checked against the build.
  Next, proposed (2026-10-25), waiting on the operator:
  - A. Step 4, the Rust mapping: a table of each function in `fsm.rs`, `player.rs`,
    `report.rs` and `records::foreman_scope_at` beside the machine, oracle or theorem
    that covers it, and what is missing on either side. A read, no code; a few hours.
  - B. A log of many goals and the operator: `main` moves under a goal, so the free
    re-pin goes live; fuel per goal; the operator as a role. The largest step: it
    reworks `Status`, `Bounded` and the examples.
  - C. A blind read of the hub log by two fresh agents; the last read rated the edge
    shape, which is gone. About an hour.
  - Recommended: A, then B, then C. The Rust player already runs many tasks on one
    `main`, so A shows from real code what B must cover; C waits for the shape to settle.

## Decisions (operator, 2026-10-23)

1. The spec package is the single source of truth. Both `spec.md` and `architect-v3.md`
   merge into it and are deleted at the end (stage 8).
2. The architecture merges in fully: manifest rules, IDL, contracts, frames, fixtures,
   composition roots, budgets and the budget raise path.
3. The DSL core moves into the spec package. `src/lean.rs` vendors it from `spec/` with
   `include_str!`, so the director's manifest and the theorems share one `Module`, one
   `Api` and one `Idl`.
4. `Slug` is a constructor holding the task's name (`structure Slug where name :
   String`, variant B); `Ref` and `Path` are inductives; the decoder holds the slug
   grammar. See "Stage 1 design".
5. The model reads a commit's manifest through the manifest oracle (alternative A). The
   hub holds commits, trees and refs; the manifest is a function of the tree. See
   "Manifest: oracle (A) over stored (B)".

6. TOML leaves the project. `roadmap.toml` and `tasks/<slug>/task.toml` become the tasks
   package (`tasks/Roadmap.lean`, `tasks/<slug>/Task.lean`), written in the DSL. See
   "Tasks package: placement B over A".
7. Two oracles, `arch` and `plan`, one per package. A failing `plan` is §10's `plan`
   rejection, a failing `arch` an `ownership` one. Stated assumption: `plan t` fails
   whenever `arch t` fails (the tasks package requires the architecture package).
8. Each oracle states its locality: `arch t = arch (t.restrict Path.inArch)` and
   `plan t = plan (t.restrict fun p => p.inArch || p.inTasks)`, where `inArch` holds for
   `.arch`, `.tests`, `.workerTests` and `inTasks` for `.roadmap`, `.taskDecl`. It mirrors
   Rust's cache key (`HEAD:architecture`) and makes probe point 2 of "Tasks package" a
   theorem: a commit that changes only `tasks/` keeps `arch`, and one that changes only a
   prompt or a review keeps both.
9. Stories become taped replay with edge assertions only. Module tests cover each
   component's insides; stories cover how components talk. See "Stories: taped replay".
10. The testing domain is its own part of `Architect` (`Architect/Tests/`), so suite
    keywords stay in suite files.
11. Structural rules live in Lean alone (stage 2). `Architect/Rules.lean` holds them as
    functions returning problems; Rust's copies go (`config.rs` `validate`, `idl.rs`
    `validate`, the API budget errors in `arch.rs`). Each command checks what its own
    declaration shows (`module`, `root`, `api`, `fixture`, `idl` against its `Api`,
    `check`), so the error lands on the block. The cross-file rules (DAG, one API per
    pair, overlaps, totals, idl pairing, check names) run in the exporter as
    `#wellformed`. Measured rules (AST and byte budgets, ownership, lints, pinning) stay
    in Rust as oracles. `Manifest.problems` is the one function both use.
12. The hub log is the shape of the hub (option B, 2026-10-24). A goal is a log of
    commits, each by one role. `Phase`, `Allowed` and `Spent` are the hub's rules: what
    the player checks as the hub's sole writer, with every counter a fold over the log.
    Each role's state is a view of the log, and `Goal.<role>` turns every legal log into
    a run of that role's machine. `spec/Agents/` holds it (the probe `probes/hublog/` ported, then deleted); `probes/mediated/`
    (the player as a spine per exchange) is the alternative tested beside it. See
    "Mediation test results".

## Recommendations carried into the plan

- **Abstract git.** A commit is a parent list plus a tree; a tree is a map from path to
  blob; the hub is a map from ref to commit. Checks, tmux and language facts are oracles.
- **Executable first, proofs where they pay.** Every rule is a decidable function with
  `#eval`/`decide` examples. Full proofs go to the stage-5 theorems and view-reuse
  soundness (stage 6).
- **Conformance is mandatory.** It starts at stage 4 and grows with every later stage, so
  Rust stays faithful to the single source.
- **Prose freeze.** From stage 0 on, `spec.md` and `architect-v3.md` take no edits. Every
  design change lands in Lean first; the prose is reference material for the migration.
- **Section references.** Every declaration's docstring cites the prose it replaces
  (`§9`, `architect-v3 § Frames`), so coverage is checkable by grep until stage 8.

## Package layout

```
spec/
  lean-toolchain            leanprover/lean4:v4.35.0 (same as projects; see memory)
  lakefile.lean             libs Architect, Planner, Player (all default); exe replay, render
  Architect.lean            vendored: imports Architect.Types and Architect.Syntax
  Architect/Types.lean      vendored: architecture data, keyword-free
  Architect/Syntax.lean     vendored: architecture commands, plain Lean
  Architect/Export.lean     vendored: the exporter (imports Lean)
  Architect/Tests.lean      vendored: imports Architect.Tests.{Types,Syntax}; suite files import it
  Architect/Tests/Types.lean  vendored: Check, Suite, impacted (stories later), keyword-free
  Architect/Tests/Syntax.lean vendored: check, suite commands
  Architect/Rules.lean      vendored: structural rules, Manifest (stage 2)
  Planner/Types.lean        vendored: plan data, keyword-free
  Planner/Rules.lean        plan rules: kinds, dependencies (stage 2)
  Planner/Examples/*.lean   Roadmap (Planner.Types only), Task (+ `#writable`)
  Agents/Kernel.lean        shared words (Slug, Revision, Plan, Reason, Cause), Run, Side
  Agents/Architect.lean     the architect's machine (the agent split, next step)
  Agents/Planner.lean       the planner's machine
  Agents/Foreman.lean       the foreman's machine and its writable scope
  Agents/Worker.lean        the worker's machine
  Agents/Player.lean        the player's two machines: Task, Review
  Agents/Edge/*.lean        one edge per pair, indexed by the spine
  Agents/Loop.lean          the composition: one spine run, one edge run per peer
  Player.lean               player vocabulary (stage 1); imports the …Types modules only
  Player/Examples.lean      examples for the vocabulary
  Player/History.lean       §5 (stage 3)
  Player/Transition.lean    §9–§11: Valid, validate, step (stage 4)
  Player/Status.lean        §12 and the core theorems (stage 5)
  Player/Views.lean         §6, §20, §21 (stage 6)
  Player/Flows/*.lean       §13–§19 (stage 7)
  Replay.lean               trace replay executable
  Render.lean               rendered spec executable
```

## Stages

### 0. Skeleton and DSL move (done, `8957a99`)

- Create `spec/` as above with an empty `Spec` library.
- Move `src/lean/Dashboard.lean` to `spec/Spec/Arch/Dsl.lean` and `src/lean/Export.lean`
  to `spec/Spec/Arch/Export.lean`. Point the `include_str!` paths in `src/lean.rs` at them.
  The vendored names in a project stay `Dashboard.lean` and `Dashboard/Export.lean`, so
  projects see the same bytes.
- `Dsl.lean` stays plain Lean, so an API file elaborates fast.
- Done when: `lake build` in `spec/`; `cargo test -j 1 --test lean_arch`, `--test scaffold`,
  `--test frame`, `--test fixture`, `--test proofs` green.

### 1. Vocabulary (§2, §4, §8)

`Slug`, `Path`, `Blob`, `Tree`, `Commit`, `Ref` (`main`, `task/<slug>`,
`refs/retired/…`, `refs/explored/…`, `refs/rejected/…`, notes), `Hub`, `Source`
(director, task agent, worker, player), `Reason` (§10's eleven), `Limits`, `Roadmap`, `Task`,
`Pins`, `Scope`, `Manifest`, `Plan`. The architecture at each commit comes from the manifest
oracle applied to that commit's tree.

#### Stage 1 design (probed and confirmed 2026-10-23)

The model compares slugs for equality and freshness; it reads their spelling nowhere. So
`Slug`, `Ref` and `Path` are constructors, and git's string names live in the decoder.

```lean
structure Slug where
  name : String
  deriving DecidableEq, Repr
instance : Coe String Slug := ⟨Slug.mk⟩

inductive Ref where
  | main | task (s : Slug) | retired (s : Slug) | explored (s : Slug)
  | rejected (s : Slug) (n : Nat) -- plus the namespaces listed below

inductive Path where
  | roadmap | prompts
  | taskDecl (s : Slug) | prompt (s : Slug) | review (s : Slug) (round : Nat)
  | tests (s : Slug) | workerTests (s : Slug)   -- architecture/Tests/<slug>[.worker].lean
  | arch (rel : List String)                    -- other architecture/ files
  | other (rel : List String)                   -- module sources, docs, test files
```

A tree is a snapshot of files; a commit is parents plus a tree:

```lean
structure Blob where
  id : String                       -- git's blob hash
  deriving DecidableEq, Repr

structure Tree where
  files : List (Path × Blob)        -- sorted by path, one entry per path
  deriving DecidableEq, Repr

def Tree.get (t : Tree) (p : Path) : Option Blob := (t.files.find? (·.1 == p)).map (·.2)
def Tree.restrict (t : Tree) (keep : Path → Bool) : Tree := ⟨t.files.filter (keep ·.1)⟩
```

The canonical order makes equal snapshots equal values, so `decide` and traces compare
trees directly. Directories and modes stay outside; a merge's authorship (§5) lives on
`Commit`.

Rules then read as pattern matches. `path_allowed` (`src/player.rs`):

```lean
def directorMainOk (docs : List (List String)) : Path → Bool
  | .roadmap | .prompts | .arch _ | .tests _ | .workerTests _ => true
  | .other rel => docs.any (·.isPrefixOf rel)
  | _ => false
```

and `is_trim` is `changed.all (·.task? != some s)` over a `Path.task?` that names the
task owning a `tasks/<slug>/` file.

Probe results (every example elaborates; `decide` proves each one in 0.7 s total):

1. Variant B (`Slug` holds the name) gives examples that read like the hub:
   `fresh [.main, .task "alpha", .retired "beta"] "beta" = false`.
2. Variant A (`structure Slug where id : Nat`) was dropped: examples read `.task ⟨0⟩`,
   `#eval` prints `{ id := 1 }`, and decoding and trace output thread an intern table
   (a name ↦ number list) through the replay.
3. `encode (decode p) = p` holds on seven real paths, `architecture/Tests.lean` and
   `tasks/alpha/reviews/notes.md` included (they fall to `.arch` and `.other`).
4. The slug grammar (first char `[a-z0-9]`, then `[a-z0-9-]`; `valid_slug` in both
   `player.rs` and `draft.rs`) keeps `decode` unambiguous: its alphabet holds no `.`, so
   `architecture/Tests/x.worker.lean` is always `workerTests "x"`. `decode` checks the
   grammar; a malformed task branch decodes to §10's `plan` rejection. The stage-1
   docstring states this reason.
5. Module sources stay `.other`: `crates/core/src/lib.rs` belongs to a module by prefix
   against the manifest's `src`. `Path` names the hub's own files; scope and pins
   (stage 3) combine `Path` with the manifest.

#### Manifest: oracle (A) over stored (B) (probed and confirmed 2026-10-23)

```lean
structure Manifest where
  settings  : Settings := {}
  modules   : List Module := []
  roots     : List Root := []
  apis      : List Api := []
  fixtures  : List Fixture := []
  checks    : List Check := []
  suite     : Suite := {}      -- Player.lean imports no syntax
  idls      : List Idl := []
  frames    : List Frame := []

variable (arch : Tree → Except String Manifest)

def isRaise (parent c : Commit) : Bool :=
  match arch parent.tree, arch c.tree with
  | .ok old, .ok new => onlyBudgets old new
  | _, _ => false
```

The probe wrote three rules both ways: worker scope (manifest at `main`'s tip), budget
raise (a commit's manifest against its parent's) and the invariant "every commit on `main`
carries a well-formed manifest". All eight `#guard` tests pass for both.

1. A gives coherence (equal trees, equal manifests) by construction: a one-line theorem,
   `rw [e]`. B, a `manifest` field on `Commit`, needs coherence as an invariant of every
   `step`, and the probe built an incoherent B hub that evaluates without complaint.
2. A's fixtures are commits plus one oracle; tests write a small lookup from the
   architecture file's blob to a hand-written manifest.
3. Replay (stage 4) builds A's oracle from the trace: a table from tree to the exported
   JSON the player recorded.
4. `decide` compares manifests once the DSL types derive `DecidableEq` (probed on `Lang`,
   `Module`, `Settings`: 0.4 s). Stage 1 adds `deriving DecidableEq` across `Dsl.lean`;
   that changes the vendored bytes, so it ships with `cargo install --path .`.
5. `decide` stops at `String.isPrefixOf` and `String.splitOn`, and runs on lists of
   segments. Rules compare paths as `List String` segments; the decoder splits the DSL's
   `paths` strings, and `#guard` covers the decoder's own string work.

#### Tasks package: placement B over A (probed and confirmed 2026-10-23)

A put the declaration at `architecture/Tasks/<slug>.lean`; B puts it at
`tasks/<slug>/Task.lean` in its own package. Probe: real Lake packages and two hubs.

1. Elaboration is equal: about 0.13 s per task file. B's `require architecture from
   "../architecture"` builds; a slug with `-` works as `«gamma-x».Task` listed in `roots`
   (Lake's `globs` reject `«»`), so the runner names each task module.
2. B keeps the arch tree (the key of the export, run-set and cache notes) through plan and
   replan: `3b185ac6` at main, plan and replan. A gives three trees, so every plan and
   replan re-exports and recomputes run sets.
3. B keeps an accepted task's declaration immutable through §8.2's `tasks/<slug>/` rule. A
   puts it under `architecture/`, which `path_allowed` gives the director on `main`; a
   `decide` example shows the rewrite passes, and closing it needs a carve-out.
4. Both keep `dependsOn` as slugs: a dependency's declaration lives on its own branch until
   accepted, so `import alpha.Task` works only after alpha merges.
5. `tasks/Roadmap.lean` holds the phases; each `Task.lean` imports `Roadmap`; the package
   builds, and `architecture/` describes the product alone.

The model reads the packages through two oracles (decision 7), so the placement shows in
`Path` only:
`Path.roadmap` is `tasks/Roadmap.lean`, `Path.taskDecl s` is `tasks/<slug>/Task.lean`.

#### Stage 1 results (probed 2026-10-23)

Probes live in the session scratchpad; each result below is reproducible from its snippet.

1. **`Path.taskFile s rel`** for every other file under `tasks/<slug>/` (spike questions,
   baselines, claims, findings, contests, stray review files), in place of the fall to
   `.other`. With `.other`, `Path.task?` names no task for them, so `isTrim` answers
   `true` on all six real spike/contest paths where Rust's `is_trim` answers `false`;
   with `.taskFile` all six agree. `§8.2`'s immutability of `tasks/<slug>/` reads the
   same way.
2. **`Ref.incoming (i : Incoming)`** with four exact constructors (`directorMain`,
   `directorTask`, `worker`, `agent`) in place of `(who : Source) (o : Owner)`: the pair
   admits four states the hub never holds (a worker's `main`, any player branch), and
   their `encode` decodes to an error. `Incoming.source` gives the author.
3. **`Pins := Tree`** in place of `Path → Option Blob`: a tree is the exact map
   `refs/dashboard/pins/<slug>` yields (path ↦ blob hash), prints in a trace, compares
   with `decide`, and lists the broken pins; the function has no `Repr`, no
   `DecidableEq`, and needs the pinned path list from elsewhere.
4. **`Task` by kind** (the proposal) confirmed against a flat `TaskConfig`-shaped
   structure: the flat one needs six shape rules (`check` only on a flaky fix, `slow`
   only on a speed-up, `fix_paths`/`replace`/`evidence` only on a flaky fix) and admits
   values the inductive rejects at elaboration. Nine rules stay for stage 2 in both.
5. **`check` is a DSL token**, so a field named `check` is unwritable in a `Task.lean`
   without `«check»`. The flaky fix's check was `stable`; since the testing-domain split
   `check` is free in `Task.lean`, and the field is `check` again.
6. `Reason` holds thirteen, `Limits` holds `max_relaunches` (the proposals, as in Rust).
   `Ref` has two levels: `ledger (LedgerKind) (Owner) n` for `rejected`/`impure`/`flakes`
   with owner `_main` or a slug, `dashboard (DashKind) slug`, `note (NoteKind)`.
7. The hub keeps notes beside refs: `Hub.notes : List (NoteKind × commit × Blob)`.
8. Cost of the DSL change: `Dashboard.lean` elaborates in 3.5 s (3.0 s before), its olean
   is 9.0 MB (6.4 MB). IDL files `open Dashboard`; a namespace-local `type Task`,
   `sum Evidence`, `sum Player` still resolve to the IDL's own (probed).
9. `decide` stops at a definition built with named arguments (`Task.flakyFix … (check :=
   …)`) and at `Tree.ofList` (a string sort); `decide +kernel` or literal canonical trees
   reach them. Stage 2 tests use `decide +kernel` where needed.

Gap for the operator: no stage yet moves Rust from `roadmap.toml`/`task.toml` to the
tasks package (DSL syntax for `task … where`, the exporter, the runner, the player's
readers). Stage 1 adds the types only.

#### Proposals for the rest of stage 1 (settled by "Stage 1 results")

- `Reason` holds the thirteen reasons of `config::Reason`: §10's eleven plus `evidence`
  (§15) and `budget` (architect-v3 budgets).
- `Limits` holds `max_relaunches` beside `max_review_rounds` and `max_contest_rounds`.
- `Task` (in `Dsl.lean`) is an inductive with one constructor per kind (`task`, `spike`,
  `flakyFix`, `speedup`), each carrying its kind's fields, over a shared `Header`
  (`slug`, `title`, `phase`, `dependsOn`, `brief`). Kind rules from
  `TaskConfig::validate` (`src/config.rs`) hold by the type where they can; the rest are
  stage-2 rules. `dependsOn` is a list of slugs (probe point 4 below).
- `Pins` (`Path → Option Blob`) and `Scope` (`Path → Bool`) arrive as types; stage 3
  computes them from the manifest.
- `Ref` has two levels: `Ref.note (k : NoteKind)`, `Ref.dashboard (k : DashKind) (s :
  Slug)`, `Ref.incoming (src : Source) …`, so each kind list names its namespaces once.

Ref namespaces the Rust player uses today (from `src/*.rs`), for `Ref`'s constructors:
`refs/heads/main`, `refs/heads/task/<slug>`, `refs/retired/`, `refs/explored/`,
`refs/rejected/<slug>/<n>`, `refs/impure/`, `refs/flakes/`, `refs/incoming/{director,
worker,agent}/…`, `refs/dashboard/{pins,held,escalated,escalation-cleared,released,base,
test,agent,agent-asked,queue}/…`, and notes `refs/notes/dashboard` plus
`refs/notes/dashboard-{views,speedups,runsets,relaunches,rejections,impurities,imports,
flakes,explorations,escalations,escalations-cleared,conflicts,budget-raises,arch,
agent-reports}`.

#### Stories: taped replay (designed 2026-10-23, probe pending)

Today a story is a check covering several components, and it reruns whole whenever a task
touches any of them. Taped replay runs only what a change reaches.

A story subgraph sits inside the module DAG and exercises it through its boundaries. One
full run records a tape per edge. A task changing L then:

1. Starts the dirty set at the task's changed components, {L}. Every other component in
   the subgraph is served from tapes.
2. Runs the dirty set live and compares traffic on every edge touching it with its tape:
   - L → callee M: L's requests equal the tape, so M stays replayed; otherwise M joins.
   - caller K → L: L's responses equal the tape, so K stays replayed; otherwise K joins.
3. Repeats until a pass adds nothing. The subgraph is finite; the worst case is the whole
   subgraph, the cost of a full run today. In a diamond (A calls B and C, both call L),
   each edge decides alone, so B can go dirty while C stays replayed.
4. Rewrites the tapes of every edge it crossed, keyed by the new view trees.

Assertions are edge assertions only (decision 9), spread across the subgraph. Each one
keeps its recorded verdict when every tape in its scope was replayed, and is evaluated
again on the fresh tapes otherwise. Components run by the dirty set; assertions read
tapes, so they never force a component to run. The story's verdict is the conjunction.
A fact about a component's internal state is lifted to its boundary (a later call
observes it) or left to the component's module tests.

Shared state: a callee with several callers (L→M, P→M) keeps one sequence across its
tapes, and replay serves them in recorded order. A dirty caller sending a new request
shifts that order, so M runs live.

`impacted` stays the static run set (a story joins when its `covers` meet the task's
components); the dirty set is the dynamic run set inside one story. A call with no tape
entry is a component reaching outside its edges, a failure, so tapes prove the story's
edge list as views prove its `covers`. A root becomes an ordinary component on its
boundaries, which closes the gap of a root with no test evidence.

Sketch (types land in `Architect/Tests/Types.lean` after the probe):

```lean
structure Story where
  covers     : List Component
  edges      : List Api              -- the story subgraph's boundaries
  assertions : List Assertion        -- each with `scope : List Api`

-- replay: fixpoint over the dirty set, yields fresh tapes for the edges it crossed
-- verdict a = recorded a, when a.scope ∩ fresh = ∅; else a.eval tapes
theorem replay_sound : deterministic → replayVerdict s = fullVerdict s
```

Open, for the probe:

1. **Tape capture.** The generated stubs in `gen/` sit on every boundary and are pinned to
   the IDL: probe recording and serving through them in Rust, TypeScript and Kotlin.
2. **Assertion language.** Lean predicates over exported tapes (the player evaluates them,
   and `replay_sound` holds end to end) or target-language code run by the check.
3. **Opaque `T` on a boundary.** A consumer holds a generator's handle; replay rebuilds the
   value from the generator's own tape, or the boundary is marked live-only.
4. **Tape storage.** Tapes keyed by view tree, in a note beside `dashboard-runsets`.
5. **Nondeterminism.** Clock and randomness a component reads go on its tapes, so the
   determinism oracle covers replay.

### Stage 1 follow-up: the two-layer hub (operator, 2026-10-24)

The dashboard uses git for version control and, beside it, as a database: ledgers as
numbered refs, task records as key–value refs, sixteen note kinds as verdict tables, run
snapshots as temporary refs. The model's names followed git's (`Ref`, `Incoming`,
`Hub.notes`, `Blob`), and each naming discussion ended at the same point: git's word
stood where the loop's word belongs. The operator chose to isolate the model from git.

**What the hub holds, by meaning**

| Hub content | Domain meaning | Git mechanism |
|---|---|---|
| `main`, `task/<s>`, `retired/<s>`, `explored/<s>` | history: lines of revisions | branches, commits |
| `refs/incoming/…` | work waiting for a verdict | fetch refspecs (`src/player.rs:1692`, `:4848`, `:5332`) |
| `refs/{rejected,impure,flakes}/<owner>/<n>` | ledgers: numbered evidence per owner | refs as an append-only list |
| `refs/dashboard/<kind>/<s>`, `escalation-cleared` | task records: facts per task | refs as key–value |
| `refs/notes/dashboard[-<kind>]` (16) | verdicts and annotations per revision or view | notes as tables |
| `refs/dashboard/{test,queue}/<id>` | run snapshots | refs as temporary handles |

**Settled (operator)**

1. Two layers. The domain hub lives in `Player.lean`; `Ref`, `NoteKind`, the ref and path
   spellings and the decoders move to a new `Player/Git.lean`, the codec. Stages 3–7 read
   the domain hub alone.
2. `Source` is `Author`; `Incoming` is `Work`, with `Work.author` (was `Incoming.source`).
   Names weighed for `Work`: `Remote` (git's view, from the clone's side), `Inbox` (names
   the place), `Proposal`, `Offer` (collides with the accept transition). `Work` is the
   player's view and matches CLAUDE.md's "merges or retires work".
3. `Branch` (`main | task s | retired s | explored s`) is its own type, with
   `Work.branch : Work → Branch` (`architect ↦ main`, the rest `↦ task s`). `validate`
   takes `Work`: `validate : Hub → Work → Revision → Except Reason Transition`.
4. The director splits into two roles, aligned with the `Architect` and `Planner`
   domains:
   - **architect**: `architecture/`, `prompts.kdl` and `docs_paths` on `main`;
   - **planner**: `tasks/Roadmap.lean` on `main`, and plan, replan, trim, accept,
     resolve, retire on task branches.

   The architect decides first; the planner then plans how to build that decision.

   ```lean
   inductive Author | architect | planner | foreman | worker | player
   inductive Work
     | architect            -- main
     | plannerMain          -- main (tasks/Roadmap.lean)
     | planner (s : Slug)   -- task/s
     | worker (s : Slug)    -- task/s
     | foreman (s : Slug)   -- task/s
   ```

   Each constructor names one author (the player has none), so `Work.author` reads
   directly. `main` takes revisions from two authors, each against its own paths: the
   §5 rule for `main` splits into `architectMainOk` and `plannerMainOk` (today's
   `directorMainOk` in `spec/Player/Examples.lean`). Sessions (operator, 2026-10-24): two
   sessions with two clones, an architect clone and a planner clone, so the fetch alone
   proves the author and the author check pins exactly one author per clone. Cost: 18
   mentions of "director" in `spec/` Lean, 419 in Rust (about 20 modules), the director
   skill (`~/.claude/skills/dashboard`, which becomes an architect skill and a planner
   skill), `src/prompts.kdl`; the frozen prose keeps its word until stage 8. §2's roles
   table in the rendered spec lists both.

   Consequences for the probe to settle:
   - **The planner also writes `main`** (`tasks/Roadmap.lean`), hence `plannerMain`
     beside `planner s`. Weigh its name against the others (`planner` for `main` and
     `plannerTask s` is the alternative).
   - **Order (operator, 2026-10-24): architect, then planner.** The architect makes an
     architectural decision on `main`; the planner then plans how to build it, reading
     the architecture at `main`'s tip (the plan rule already checks a task's `modules`
     against `main`'s architecture, §9). So the two sessions work in sequence, and each
     `main` commit builds on the other's last one. A race on `main` is the exception: the
     later commit fails fast-forward, is rejected as `history` (a `_main` entry, shown and
     never counted, §10) and costs a refetch and a local rebase. Report how the order
     shows in the model: in the loop's flow (the architect's decision first, the
     planner's roadmap and plans after), and whether a rule or a status reads it, for
     example a task planned against an architecture `main` has since changed.
   - **Clone creation (operator, 2026-10-24).** The operator's repository, where
     `dashboard init` runs today, becomes the architect's clone and stays the operator's.
     `dashboard init` gives it the identity `architect` and creates the planner's clone from the hub (identity `planner`), the way the player
     creates worker and agent clones (`paths::worker_clone`, `paths::agent_clone`).
     Report the Rust touch points (`src/init.rs`, `src/paths.rs`, the fetch at
     `src/player.rs:1674`).

**Proposed, for the probe to confirm**

5. Domain hub shape (a sketch; the probe fixes it):

   ```lean
   structure Hub where
     revisions : List Revision            -- id, author, parents, snapshot, message
     branches  : List (Branch × RevId)
     work      : List (Work × RevId)
     ledgers   : List Entry               -- rejected / impure / flaky, per owner, numbered
     tasks     : List (Slug × TaskRecord) -- pins, held, escalated, released, base, agent, …
     verdicts  : List Verdict             -- check results per revision and per view
     -- one field per remaining note kind, by meaning
   ```

   Domain words for git's: `Revision` (commit), `Snapshot` (tree), `Id` for content
   identity, with "equal snapshots have equal ids" as a store assumption (the view-tree
   cache in §9 rests on it). `Path` stays domain (file roles); its spelling moves to the
   codec.
6. Provenance in the git author field. `Revision.author : Author` is part of the content,
   so one id has one author and the domain hub needs no import record. The fetch proves
   the author: the author check rejects a new revision whose git author differs from
   `Work.author` (a fourteenth `Reason`). Rust: the player writes `user.name` into the
   worker and agent clones at creation; its own commits take one name, `player` (today
   `dashboard-player` in `src/spike.rs:175` and `dashboard` in `src/queue.rs:90`); the
   director clone is the operator's repository, so `dashboard init` or the skills set the
   architect's and planner's identities there. Git spelling of authors: `architect`,
   `planner`, `task-agent`, `worker`, `player`. This stays a proposal until the probe
   reports, and lands in its own commit with the Rust side.
7. Pattern synonyms (`@[match_pattern] abbrev Ref.main := .branch .main`) where nested
   patterns read worse; probed to compile on v4.35.0. `Branch.slug?` for `fresh`.

**Probe first (the next agent's task)**

Write the probe as files in the session scratchpad that import the real `spec/`
libraries, and report before touching `spec/`:

1. **Domain layer.** `Author`, `Branch`, `Work` (with `author`, `branch`), `Revision`,
   `Snapshot`, and the domain `Hub` of point 5, with the split of point 4. Give every
   `LedgerKind`, `DashKind` and `NoteKind` a home in the domain hub: fill a table (git
   name → domain field → meaning → who writes it, §). Report kinds that store one fact
   twice (rejections appear as a ledger ref and as `dashboard-rejections` notes: confirm
   in `src/player.rs`).
2. **Codec.** `Player/Git.lean`-shaped: `Ref`, `NoteKind`, `encode`, `decode` for the whole
   hub, and the round trip as a theorem, or as `#guard`s over the examples in
   `spec/Player/Examples.lean` where a proof costs too much (report which).
3. **Real rules in both shapes**, side by side, to judge how they read: `fresh`,
   `architectMainOk` and `plannerMainOk` (from `directorMainOk`), `Work.author`, §5
   fast-forward ("a branch only extends"), one §10 strike count reading the ledgers, one
   §12 status fragment reading task records, and the `Oracles` theorems over `Snapshot`
   (`arch_of_tasks_only`, `plan_of_rest`).
4. **Ergonomics.** Pattern depth with and without pattern synonyms; whether `decide`
   reaches the new rules (or needs `+kernel`, see Stage 1 results point 9); elaboration
   time of `Player.lean` before and after.
5. **Impact sweep.** Every use of `Ref`, `Hub`, `Commit`, `Tree`, `Blob`, `Path`,
   `NoteKind`, `Source`, `Incoming` in `spec/` (today: `Player.lean`,
   `Player/Examples.lean`), with the lines each change touches; the plan text of stages
   3–7 that the split rewrites (stage 4's `Valid`/`validate` signatures, the trace format
   of conformance: domain values or git names); Rust lines that change with the ref
   spellings (`refs/incoming` → `refs/work`: 60 lines, all in `src/player.rs`); the
   director split across Rust, the skill and `src/prompts.kdl`, grouped by module.
6. **Report** as "Two-layer results" under this section, in the form of "Stage 1 results":
   one numbered finding per point, each reproducible from its snippet. Then the operator
   decides, and the implementation follows: `lake build` green in `spec/`, the touched
   cargo targets green, `scripts/e2e.sh` when the ref layout changes, one commit per step
   through the `commit` skill.

#### Two-layer results (probed 2026-10-24)

Three variants, each a probe over the real `spec/` libraries in the session scratchpad
(`/tmp/claude-1000/-home-aner-software-dashboard/919f8864-e193-47ac-a564-57b46e9fd490/scratchpad/`):
**A** typed tables by kind (point 5's sketch, `A/ProbeA/{Domain,Git,Rules,Check}.lean`,
`A/build.sh`), **B** one keyed store with domain words (`B/HubB/{Domain,Rules,Git,RoundTrip}.lean`),
**C** per-task aggregates (`C/{Domain,Git,Examples,WfGaps}.lean`, `C/run.sh`). Then four
readers with the code alone (A, B, C and today's `Player.lean`) reported their impression.

1. **Double storage, confirmed** (`src/records.rs`): rejections (ref holds owner and n,
   the note repeats them, `:154` says so), impure and flakes (owner twice), escalated (slug
   twice), escalation-cleared (slug and n twice), the imports note's actor (equals the fetch
   source and, under proposal 6, the git author), explorations (slug twice). A and C fold
   each pair into one row; B keeps them.
2. **Codec.** In all three the typed key round trip is a cheap theorem (B `Key.roundtrip`,
   A `branches_roundtrip`, ~20 lines, ~2 s) and the whole-hub round trip is a `#guard`.
   The whole-hub theorem needs a well-formedness predicate: A holds for canonical hubs
   (rows in decode's order), C needs a five-condition `Hub.Wf` (`C/WfGaps.lean`: duplicate
   slug, empty task, orphan note, one revision under two subjects, a double rejection).
   A drops the notes' `at` timestamps: a decision. Codec spellings of domain types live in
   the domain's namespace (`Spec.Author.encode`), or dot notation fails.
3. **Ref spelling.** C's `refs/work/<author>/<owner>` with `_main`
   (`refs/work/planner/_main`, refspec `+refs/heads/task/*:refs/work/planner/*`) keeps the
   valid slug `main` unambiguous. `refs/incoming` is spelled on 11 Rust lines, all in
   `player.rs` (1674–1702, 1949–1952, 4848–4862, 5332); the handover's 60 counts every
   "incoming" mention.
4. **Rules.** All three write `fresh`, `architectMainOk`, `plannerMainOk`, `mainOk : Work →
   Path → Bool`, `authorOk`, fast-forward (bounded ancestry walk), a strike count and a §12
   fragment; plain `decide` reaches every rule (literal snapshots), so `+kernel` stays
   unused. `arch_of_tasks_only` and `plan_of_rest` carry over to `Snapshot` with their
   proofs verbatim. B's strike count joins a key to a note through an `Id`; A reads
   `ledgers` alone; C reads `t.ledger.rejected`, with `_main` apart by type.
5. **Architect then planner.** Fast-forward alone orders `main`; no rule orders the authors.
   The order shows as a derived flag: the architecture at the task's fork point against
   `main`'s tip under `inArch` (A `archMoved` + `manifest_current`, C `archStale` +
   `archStale_false`, B `archMoved`). A sync merge clears it; it fits §12 as "stale".
   Tension: `architectMainOk` reads `docs_paths`, which lives in the planner's
   `tasks/Roadmap.lean`.
6. **Work naming.** All three proposers favour `plannerMain` / `planner s` (matches
   `refs/work/planner/{_main,…}`). Readers of A and B rated `Work` misleading ("a job");
   the C reader rated it guessable. Every reader flagged one actor under several names:
   `Author.taskAgent`, `Work.agent`, `Session.agent`, `DashKind.agent`. Settled below:
   **foreman**.
7. **Ergonomics.** A matches at depth 1 everywhere (synonyms only in the codec); B at
   depth 3, 2 with `@[match_pattern]` synonyms; C at depth 3 for an open tip, 1 with one
   synonym. Elaboration: today `Player.lean` 0.85 s; A Domain 1.15 s, B Domain 0.64 s,
   C Domain 1.04 s; rules files 0.5–0.6 s each.
8. **Readers.** Today's `Player.lean`: "the ref grid is the bulk of the file"; escalation
   appears four ways (`Player.lean:144–212`). B: the rules read as process, the data as a
   key-value store (`keys`, `Table`, `entry`, `record` rated misleading). A: the
   vocabulary holds, the shape still shows git (`List (Id × X)` per note, `Option Id` per
   ref); `imports`, `runs`, `runsets`, `archExports` rated misleading. C: the clearest
   process reading (`MainState`, `TaskState`, `status`), weakest at the six bare `Option
   Id` records (`pins`, `held`, `released`, `base`, `agentLaunched`, `agentAsked`).
   Shared suggestions: `Import` → transitions/classification; group the task records by
   meaning (`Hold {held, released}`, `AgentSession {launched, asked}`, `pinnedAt`,
   `plannedOn`); define "view"; a docstring per kind.
9. **Impact.** spec/: `Player.lean` and `Player/Examples.lean` alone (62 and 26 lines in A;
   the decoder, lines 369–558, moves to `Player/Git.lean`). Plan text: about 8 lines
   (stage 3 director paths, stage 4 signatures, stage 5 "moves refs", stage 6 "view tree",
   the trace format). Rust "director": 505 lines in 28 files (player 140, main 53, init 43,
   draft 41, fsm 30, prompts.kdl 29, marker 25, paths 21, records 20), `Actor::Director`
   48 uses; tests 628 lines in 24 files; skill 13 lines. Clone creation: `init.rs:55–91`,
   `:162–191`, `paths.rs:103–127` (a `planner_clone` beside `worker_clone`). The player's
   git identity is spelled three ways: `dashboard-player` (`spike.rs:175`, `git.rs:448`,
   `player.rs:745`), `dashboard` (`queue.rs:90`), `player` (`checks.rs:854`).
10. **Caches.** `arch` and `runsets` notes are oracle memos keyed by the `architecture/`
    tree; C leaves them in the codec, A keeps them as fields. `runs` (test/queue) are
    retention handles.

**Foreman (operator, 2026-10-24).** The task agent is the **foreman**: one role word in
`Author`, `Work`, the records, the ref spellings (`refs/work/foreman/<s>`), the clone
(`paths::foreman_clone`), Rust (`Actor::Foreman`), `prompts.kdl` and the skills. Cause:
"agent" names every role (each is a Claude session), and with frames the foreman will run
several workers, at once or in sequence; today it runs one. Records rename by meaning:
`agent` → `foremanTip`, `agentAsked` → `foremanAsked`, `agent-reports` → `foreman-reports`.
Open for the frames stage: `Work.worker` then gains a worker id beside the slug.
Settled (operator, 2026-10-24): strikes and escalation count **per worker**, so a ledger
owner becomes `_main`, a task, or a task's worker, and `StrikeLimits` apply per worker.
Settled (operator, 2026-10-24): a worker at its strike limit goes to the **foreman**, which
relaunches it or hands its piece to a fresh worker. The task escalates to the planner once
the foreman's own budget per task runs out. Settled (operator, 2026-10-24): two limits,
each per task: `Limits.max_relaunches` (relaunches of a worker, as today) and
`Limits.max_replacements` (pieces handed to a fresh worker). The task escalates to the
planner when either runs out. Rust
counts to rename: `agent` 214, `task agent` 176, `task-agent` 78, `TaskAgent` 31,
`task_agent` 28 (src/, `prompts.kdl`, the skill).

Recommendation (coding agent): A's tables as the domain hub, with caches and run handles
moved to the codec, plus C's `Hub.task : Slug → TaskState` as a derived view for §10 and
§12, and the readers' renames. Awaiting the operator's decision.

### The foreman rename (done, operator, 2026-10-24)

The task agent becomes the **foreman**, alone, before the two-layer hub and the
architect/planner split. A pure rename: one foreman and one worker per task, as today;
the director keeps its name in this step. Per-worker strikes, the foreman's escalation
handling and `max_replacements` wait for the frames stage (see "Foreman" above).
Greenfield: every spelling changes, with no aliases.

Spellings, old → new (one word everywhere; `foreman` in Lean and Rust identifiers):

| Surface | Old | New |
|---|---|---|
| Lean `Source` / Rust `records::Actor` | `taskAgent` / `TaskAgent` | `foreman` / `Foreman` |
| Lean `Incoming`, ref | `agent s`, `refs/incoming/agent/<s>` | `foreman s`, `refs/incoming/foreman/<s>` |
| task records | `refs/dashboard/{agent,agent-asked}/<s>` (`DashKind.agent`, `agentAsked`) | `refs/dashboard/{foreman-tip,foreman-asked}/<s>` (`foremanTip`, `foremanAsked`) |
| note | `refs/notes/dashboard-agent-reports` (`NoteKind.agentReports`) | `dashboard-foreman-reports` (`foremanReports`) |
| clone, branch | `paths::agent_clone`, local branch `agent/<slug>` | `paths::foreman_clone`, `foreman/<slug>` |
| roadmap key | `task_agent_cmd` (`Planner.Types`, `config.rs`), `task_agents_enabled` | `foreman_cmd`, `foremen_enabled` |
| CLI | `dashboard relaunch --agent` | `dashboard relaunch --foreman` |
| events | `agent_launched`, `agent_report`, `agent_died`, `agent_idle` (`EventKind::Agent*`) | `foreman_launched`, `foreman_report`, `foreman_died`, `foreman_idle` |
| prompts | `src/prompts.kdl` block `task-agent`, its text, `{slug}` branch lines | block `foreman`, text says "foreman" |
| records helpers | `records::agent_scope_at` and kin | `foreman_scope_at` and kin |
| tests | `tests/task_agent.rs` | `tests/foreman.rs` |

Where the words live (mentions of `task agent`/`agent` per file): `src/player.rs` 187,
`tests/task_agent.rs` 131, `scripts/e2e.sh` 73, `src/prompts.rs` 57, `src/records.rs` 51,
`src/fsm.rs` 43, `src/main.rs` 26, `src/render.rs` 25, `src/config.rs` 17,
`src/state.rs` 16, `src/events.rs` 14, `tests/staged.rs` 12, `spec/Player.lean` 12,
`src/prompts.kdl` 10, `src/report.rs` 9, `src/marker.rs` 7, `src/paths.rs` 4, then 1–3 in
`queue.rs`, `checks.rs`, `arch.rs`, `tests/{common,tmux,queue,player_transitions,player,
parallel,fixture,player_worker,flaky,events}.rs`, `spec/Player/Examples.lean`,
`spec/Planner/{Types,Examples/Task,Examples/Roadmap}.lean`, `spec/Architect/Export.lean`;
`~/.claude/skills/dashboard/SKILL.md` 22. Sort each hit: "agent" meaning the task agent
becomes "foreman"; "agent" meaning any session (the worker, "an agent's prompt file",
`prompts.kdl:1`) stays.

Steps, one commit each through the `commit` skill:

1. Lean: `spec/Player.lean`, `Player/Examples.lean`, `Planner/Types.lean`
   (`foreman_cmd`), docstrings in `Planner/Examples/*` and `Architect/Export.lean`.
   `lake build` green in `spec/`. The vendored bytes change (`Planner.Types`).
2. Rust and tests: the table above, `src/prompts.kdl` (check its `max-bytes` limits after
   the text change), `scripts/e2e.sh`. Green: `cargo test -j 1 --test <t>` for every
   touched target (`foreman`, `staged`, `player`, `player_transitions`, `player_worker`,
   `queue`, `parallel`, `tmux`, `events`, `flaky`, `fixture`, `--lib`), then
   `scripts/e2e.sh` (the ref layout changes).
3. The skill: `~/.claude/skills/dashboard/SKILL.md` (the CLI flag and events change), and
   `cargo install --path .` plus `dashboard arch gen` in projects, pending the operator.

### The agent split (operator, 2026-10-24)

This replaces "Next step: the foreman domain". The foreman domain grew into a split of the
whole loop: every role states its own view of its work as a machine, with inputs and
outputs, and roles meet only in edges. Probed in six rounds, each read blind by fresh
agents given the Lean files alone; the final probe is in the repo at `probes/agents/`
(`probes/agents/build.sh` builds it over `spec/`: 989 lines, 21 theorems, no `sorry`).

**Decisions (operator, 2026-10-24), in the order taken**

1. **Contract view.** A role's domain states what the role receives, what it writes and
   what it hands back; the player's checks read it.
2. **One view per role, with no main view.** A task, a check, a commit look different
   from each role: each role keeps its own types for them, in its own words. The player
   has its own view of its own work, like every other role; no type holds the whole
   loop.
3. **Inputs and outputs per role; theorems inside a role.** Every theorem is local to
   one machine. Work between roles is checked by construction: types, with no theorem.
4. **Machines as indexed types.** `Step : State → State → Type`, one constructor per
   legal transition, carrying its message. Proved in the probe: the steps out of a
   waiting state are exactly the replies to its request (`Worker.waiting_steps`,
   `Foreman.owing_steps`), end states have no step (`nofun`), and invariants hold along
   runs (`Worker.run_round`, `Player.rounds_bounded`, `Architect.run_keeps_question`).
5. **Every machine starts with something to do.** No idle start state:

   | Role | Start | Ends |
   |---|---|---|
   | Architect | `asked q`: an operator goal or a planner's need | `designed q rev`, `declined q why` |
   | Planner | `toPlan g`: a goal, or a dropped task to replan | `landed p`, `dropped why` |
   | Player, task | `ordered (.start p)`; later `ordered (.continue p')` | `landed p`, `dropped p c` |
   | Player, review | `checking rev`: an architect proposal | `accepted rev` |
   | Foreman | `toPost a`: its post | `accepted`, `dropped c` |
   | Worker | `building job 0` | `accepted`, `dropped c` |

   The foreman's life ends when the task is accepted or dropped. The player receives a
   plan to start or to continue.
6. **The architect is a role with its own machine.** It works on `main`, per question,
   while the others work per task. It proposes revisions; the player judges them
   (`archOk`, the `arch check` and ownership oracle); a planner's need starts an
   architect, and the architect's end answers the planner. The order "architect, then
   planner" is a type: the planner's `designing g what` waits on it.
7. **Edges are the construction between roles.** One edge per pair (`PlayerWorker`,
   `PlayerForeman`, `PlannerPlayer`, `PlannerArchitect`, `ArchitectPlayer`); each `Sync`
   pairs one exchange, and its projections into both sides' `Step` are the check. An
   illegal pairing fails to type-check (probed: the foreman accepting while the player
   serves the worker is rejected even with `sorry` evidence).
8. **The player's run is the spine.** Every edge the player takes part in is indexed by
   the player's step; `PlannerArchitect` by the planner's. Composition is one spine run
   plus one edge run per peer over that same run, so a shared step (the player's
   `clean`, which lands the planner, accepts the foreman and answers the worker) is one
   event in every edge by its type.

**What the blind reads showed** (two readers per round, same questions; ratings are
(a) finding what each role sees, (b) confidence the roles fit, (c) ease of extension):

| Probe | Shape | (a) (b) (c) | Finding |
|---|---|---|---|
| V1–V4 | foreman nouns | — | the split of a step's close into a commit (delivery) and a decision (ruling) read at once; `Verdict` + `Owed` read worst; `Keep { keep }`, `spell`, `tested` renamed |
| S1 | one player status, projected per role | 4 2 3 | gaps stay local to one view; rejected by decision 2 |
| S2 | parts per role, composed | 4 2 3 | "who spoke last" belongs to no part: stale counters, repeated rounds |
| S3 | channels per pair | 4 2 3 | channels drift apart with no joint step |
| S4 | agent views, `In`/`Out` per state | 4 2 2 | the player names a receiver's state freely; missing asks deadlock |
| S5 | indexed machines, indexed responses | 4 2 2 | each machine reads exactly; roles unconnected; player steps carry no message |
| S6 | S5 + edges + architect + starts | 3 2 2 | lifecycles and traces read exactly; composition and the fix list below |

**The design to implement**

- `Agents/Kernel.lean`: the shared words (`Slug`, `Revision`, `Plan`, `Reason`, `Cause`),
  `Run`, `Run.keeps`, `Side`. Shared words stay few: a role's view of a shared thing is
  its own type.
- `Agents/<Role>.lean` per role: `State`, its start predicate, `Step`, its request and
  indexed response types, its local theorems. The foreman's file also holds its writable
  scope (`writable`, `inBounds`, from the V4 probe: the task checks file, the task
  directory minus `Task.lean`, the run set's check files, the APIs with both ends in its
  components, their frames, the fixtures they use, `test_paths`, `lock_files`, and new
  files under the `files` its checks declare). Oracles stay parameters: `failing : Revision
  → List String` (the run set's failing checks), `archOk` (to become `Revision → Except
  Reason Unit`, so a refusal names its reason).
- `Agents/Edge/<A><B>.lean` per pair, indexed by the spine's step:

  ```lean
  inductive Sync : Player.Step lim failing s t → Option Worker.State → Option Worker.State → Type
  inductive EdgeRun : Run (Player.Step lim failing) s t → Option Worker.State → Option Worker.State → Type
    | stay : EdgeRun .stay w w
    | next : Sync st w w' → EdgeRun r w' w'' → EdgeRun (.next st r) w w''
  ```

  A player step the peer ignores gets a `holds` constructor whose evidence is that the
  step names no message to that peer (a `Step.peers : Step s t → List Role` read by
  `rfl`), so a step that talks to the worker enters `PlayerWorker` only as an exchange.
  `Side none none` becomes `Empty` and `.stay` leaves the exchange constructors: a step
  pairs with a peer that moves, starts, or provably waits.
- `Agents/Loop.lean`: `structure Loop (r : Run Player.Step s t)` with one `EdgeRun r …` per
  peer. It holds no state of its own; it is the composition, and it is a type.

**Fix list from the S6 reads** (both readers unless marked):

1. `broken` (the merge breaks the checks) leaves the planner in `landing` while the player
   serves again: the planner needs a `reopened : landing → running` step and its sync.
2. Identities: syncs accept any job `j` or assignment `a`; index them by the plan, as
   `.building ⟨p, prompt, fl⟩ n` and `.toPost ⟨p⟩`, everywhere.
3. Causes: `drop` overwrites every cause with `.retired`; the planner's `dropped` keeps
   the slug and the cause, which is what a `Goal.replan` starts from (the operator or the
   planner starts that new machine; say who in the docstring).
4. Bounds, each a local theorem: `sendBackPasses` (a `review` strike), `broken` (counts
   against the round's strikes), conflict and resolve, the architect's propose and refuse,
   contests (`max_contest_rounds`), `continue` orders.
5. One architect per need: `PlannerArchitect` is one edge per need, indexed by it.
6. `Architect.Step.decline` after a refusal leaves `Review.refused` waiting: add the
   review's end for a withdrawn question.
7. Messages kept: `Worker.Reply.sentBack` carries the note and the new failing list and the
   worker's job takes them; the foreman's assignment carries its prompt and round.
8. `postOut` on a continued order with a held worker move: answer the worker.
9. Unused words: `Reason.review`, `keep` (dropped at accept), `trim` (never applied: name the
   trim step, `dashboard trim`, §6.5).
10. Names. **Rule (operator, 2026-10-24): a word may mean different things in different
    domains; each domain is its own vocabulary.** The worker's `waiting` and the
    foreman's `waiting`, or the player's `accept` and the foreman's, stay as they are.
    A rename is due when a name misleads inside its own domain:
    - `Player.Step.sendBackPasses` reads as success, and it is a refusal: the send-back's
      new test passes on the worker's code, so it tests nothing. Name the refusal, e.g.
      `sendBackRefused`.
    - `Player.Review.refused` is a waiting state: the player waits for the architect's
      next proposal. Name the wait, e.g. `awaitingProposal`.
    - In the foreman's domain, `Response.accept` (its recommendation) and the end state
      `accepted` (the task landed) are two meanings in one domain: `Response.recommend`.
    - In the planner's domain, `Advice.recommend keep drop` and `Decision.drop` are two
      meanings of `drop`: the list becomes `trim`.
    - In the player's domain, `left` counts post refusals in `posting` and suite strikes
      in `serving`: `postsLeft` and `strikesLeft`.
    - Within-domain clarity, flagged once each: `Advice.fromWork` → `isReport`,
      `Goal.goal` → `Goal.fromOperator`.

**Open (for the operator)**

- How the agent machines meet the domain hub of "Two-layer results": the player's `Task`
  state read off the hub (the hub as the player's memory), or the hub as the player's
  output. Stages 3–7 are written against the hub's `validate` and `step`; the player's
  machine is that `step` seen per task.
- The foreman's reply file: `tasks/<slug>/contests/c<N>.md` today, `replies/c<N>.md`
  proposed by the V4 reads (it holds the foreman's reply, and readers took it for the
  worker's contest).
- Interrupts (pause, questions to the foreman): a request the player serves in any live
  state, beside the response it awaits. Unprobed.

**Steps, one commit each through the `commit` skill**

1. `Agents/Kernel.lean` and the five role machines in `spec/`, from `probes/agents/Model/`,
   with fixes 2–4, 6, 7, 9, 10 and their local theorems; a lakefile `lean_lib Agents`.
   `lake build` green.
2. The edges indexed by the spine, `EdgeRun`, `Loop`, with fixes 1, 5, 8; one negative
   example per edge kept as a comment beside it (an illegal pairing and the error it
   gets).
3. A blind read by two fresh agents with the questions of the S6 round (role lifecycles,
   the submission and accept traces, the architect path, a pause change request, gaps,
   guarantees, ratings), reported here as "Agent split results".
4. Then the operator decides the open points above, and the Rust side follows: which of
   `fsm.rs`, `player.rs`, `report.rs` and `records::foreman_scope_at` each machine
   replaces or calls (decision 11).

After decision 12 (proposed order, step 4 follows them):

5. Port `probes/hublog/` into `spec/Agents/`: `Hub`, `Views`, `Bounded` and `Example`
   take the place of `Player`, `Edge/` and `Loop`; the role machines stay, the planner
   with its `Answer` list.
6. The gaps both probes share, as rules over the log: `main` in the hub's state, so the
   oracles read history; `trim`, `resolve` and `accept` tied to the tip; a design lands
   on `main`; `Allowed` checks the author; scope as a rule; `continue` keeps the slug;
   matches without `_ =>` arms; a progress theorem (each phase short of an end admits a
   commit). The operator and a log of many goals come after.

#### Agent split results (blind read, 2026-10-24)

Two fresh readers, `spec/Agents/` alone, eight questions: lifecycles, the submission
trace, the accept trace, the architect path, a "pause" change request, gaps,
guarantees, ratings. Each checked its claims in scratch files.

| Probe | Shape | (a) (b) (c) | Finding |
|---|---|---|---|
| S6 | probe | 3 2 2 | (above) |
| A1 | `spec/Agents` | 4 3 3 | lifecycles and all four traces exact; the design loop is loose |
| A2 | `spec/Agents` | 4 3 3 | same; adds edge starts and the stop-time drop of the worker |

Both readers read every lifecycle, the submission, accept, trim, broken-merge and
conflict traces, and the architect path exactly, edge sync by edge sync. On pause, both
found the same plan: `Task.paused s`, `pause`/`resume` with `peers = []` (so `holds`
freezes every peer with no edge change), and a pause counter, because `step_fuel` fails
on the cycle. Both noted that wildcard matches (`holdsMove`, `spent`, `left`, `cause`,
`awaitsPlanner`) would let `paused` through silently.

**Fix list from the reads** (both readers unless marked):

1. The design loop is unlinked. `PlannerArchitect`'s `designed` takes any architect
   `Steps`, and `Architect.Step.accepted` has no premise, so a design reaches the planner
   with no review (both built it). Nothing ties `PlannerArchitect` to `ArchitectPlayer`;
   `Loop`'s docstring claims a composition that no type holds. Needs a `Design` structure
   (one architect run as the shared index of both edges) or the architect as the spine.
2. Scope unenforced: `Foreman.inBounds`/`writable` appear in no step, `Reason.ownership`
   comes from `archOk` alone, and a worker can receive `refused .ownership` with no edge
   that sends it. Either a task-commit oracle (`inScope`) on the player's steps, or the
   unused reply leaves the worker's `Reply`.
3. `tip` is lost: `accept merge` takes any revision, so the docstring "tip is what accept
   merges" is false. Tie `merge` to `tip` (a `mergeOf tip` oracle, or the conflict path).
   A failing trim has no step (no strike, no reply).
4. No progress theorem: `run_bounded` caps length, and a run may stop in a non-end
   (`stopping`). Wanted: every maximal run ends in an end, or each non-end has a step.
   `Step.peers` is a hand-kept table; `holds` checks it in one direction only.
5. Edge starts unpinned: `ArchitectPlayer.EdgeRun` leaves the architect's start free
   (A2); `Loop` pins the planner alone.
6. The planner forgets the design rev and, on `refused`, the reason (heard as
   `declined why`).
7. The worker is dropped at stop time, before the planner decides (A2): sound while
   `stopped` admits only `drop`, wrong once a retry decision exists.
8. No operator role: `Question.goal` and `Goal.replan` have no edge.
9. Names (Rule: each domain is its own vocabulary; these mislead inside one):
   - The foreman sits in `posted` after `postOut` refused its post.
   - `broken` tells the worker `refused .suite` with the old failing list, though its
     submission passed; the merge broke (A2: the worker never learns what broke).
   - `Planner.Step.reopened` ("the merge broke the run set") also carries `conflictOut`
     (A2).
   - `Foreman.Step.repost`'s docstring names a revised plan, which goes through
     `revised` (A2); `Assignment.round` is stale after the post and unchecked (A2).
   - `Task.spent (.stopping …) = {}`, so `Task.round` reads 0 there (A1).
   - `continue` names an `Order`, a `Decision`, a player step and a foreman sync (A1);
     `failing` is the oracle and a `Job` field (A1).
10. Unbounded alone: the planner's need/decline loop and replans (A1); the foreman and
   worker are bounded only through the player.

#### Mediation test results (blind read, 2026-10-24)

Two probes over `spec/`, same scope (task loop as in `spec/Agents`, design loop,
examples `loop`, `brokenLoop`, `design`, a bound, rejected examples checked), two fresh
readers each, the step 3 questions plus "design trace" and "add an operator".

- **A, mediated** (`probes/mediated/`, 1737 lines): `Player.Design` (asked, working,
  reviewing, designed, declined, refused) is the spine of `ArchitectPlayer` and
  `PlannerDesign`; `PlannerArchitect` is gone; `Loop.DesignLoop` composes one design.
- **B, hub log** (`probes/hublog/`, 1160 lines): a goal is a log of commits by four
  roles; `Phase`, `Allowed` and `Spent` (a fold over the log) are the rules; each role's
  state is a view of the log, and `Goal.worker/.foreman/.planner/.architect k` turn every
  legal log into a run of each machine; `Hub.bounded` bounds every legal log.

| Probe | (a) (b) (c) | Finding |
|---|---|---|
| A1 | 4 3 2 | edges sound per step; no lift or composition theorem; planner life unstitched |
| A2 | 4 3 2 | same; operator needs a new player spine; replans reset counters, unbounded |
| B1 | 4 3 2 | every legal log projects to every role; pause gave 110 errors over ~8 proofs |
| B2 | 4 3 3 | same; authorship unchecked; the planner's goal is outside the log |

Where they differ:
- Composition: B proves it for every legal log (one status, four views, one bound). A
  holds it per `Loop` value; the planner alone can hear a design nobody reviewed, and
  its need/heard and replan cycles are unbounded.
- Extension: A's cost is player matches plus three edges; B's is `Phase`, `Allowed`,
  four parts and the fuel proof. Both hide misses behind `_ =>` arms.
- Operator: A needs a player mediation machine for it; B needs a multi-goal log.
- B's `Phase` is the player's task machine without counters: the player's rules live
  in the hub, as in Rust (the player as the hub's sole writer).

Open in both: `trim`, `resolve` and `accept` take free revisions; a design counts as on
`main` unmerged; oracles ignore history (`main` stays outside the state); scope
unenforced; `continue` swaps the slug and keeps the old notes; no progress theorem
(B: any prefix of a legal log is legal); the worker hears a hard-coded strike count.

### 2. Architecture rules (architect-v3)

Order (decision 11): manifest and suite rules, then IDL rules, then frames. Stories and
the budget raise path move out: stories after their probe, the raise path to stage 3
(it reads the parent commit's manifest).

Decidable predicates on a manifest: module DAG, one API per connected pair, FSTOP shape,
constructor and argument budgets, module and total-module budgets, composition roots,
frames and their `calls`, fixtures and their users, contracts and caller-supplied proofs.
Opaque `T` and the mint/import lints are language oracles. The budget raise path becomes a
rule over two consecutive manifests. Stories (after the probe): `Story`, `Assertion` and
`Tape` types in `Architect/Tests/Types.lean`, a `story … where` command, and the rules
"a story's edges are APIs between its `covers`" and "each assertion's scope lies within its
story's edges".

### 3. History rules (§5)

Fast-forward, merge-commit authorship, path ownership, director paths on `main`
(`tasks/Roadmap.lean`, `prompts.kdl`, `architecture/`, `docs_paths`), `gen/` pinned to the IDL,
and the add-module scaffold rule (the module's files equal the scaffold's render).

### 4. Transitions, strikes, merges (§9–§11) and conformance

- `inductive Valid : Hub → Source → Commit → Transition → Prop` and
  `validate : Hub → Source → Commit → Except Reason Transition`, with
  `validate h s c = .ok t ↔ Valid h s c t`.
- `step : Oracle → Hub → Event → Hub`: strike counters, escalation, unblock merges, sync,
  landing with the landing run set, conflict record and resolution.
- `lake exe replay < trace.json` prints the model's outcomes. `scripts/e2e.sh` records
  traces; a new Rust test target `conformance` replays them and compares outcome by
  outcome, check verdicts taken from the trace as the oracle.
- Done when: the conformance target is green on every e2e scenario.

### 5. Status and core theorems (§12)

`status : Hub → Slug → Status`, total. Theorems:

- `accepted`, `retired` and `explored` are absorbing.
- For a deterministic oracle, every commit on `main` passes the suite.
- Every commit on `main` carries a well-formed architecture (stage 2).
- A task reaches a terminal or `escalated` status within a bound computed from `Limits`.
- Only `step` moves refs, and only player events create merges outside a resolution.

### 6. Tests and views (§6, §20, §21, architect-v3 § Tests)

Checks and thresholds, the project suite, the task check, stale tests, trimming, scoped
runs, run sets, views, check isolation, the task workspace, inter-module and user-story
tests. Theorem: when a check reads only its view, reusing a pass by view tree gives the
verdict a fresh run gives. Taped replay: `replay` as a fixpoint over the dirty set and
`replay_sound` (a replay's verdict equals a full run's, for deterministic components), the
view-reuse theorem applied edge by edge. Conformance grows to cover these events.

### 7. Peripheral flows (§13–§19)

Parking lot, spikes, flaky-test fixes and speed-ups, check retries and the flake ledger,
task agents, contests, prompts. Each adds events and statuses on top of `step`, with
conformance coverage.

### 8. Handover to the spec

- `lake exe render` writes the rendered spec; agents' prompts and the `dashboard` skill
  cite it.
- Carry each `open-issues.md` entry into the spec as a docstring marked `Open:` beside the
  declaration it concerns.
- Delete `spec.md`, `architect-v3.md`; update CLAUDE.md ("Design source of truth: `spec/`")
  and `~/.claude/skills/dashboard`.
- Done when: a grep for every `§n` heading of the old prose finds a citing declaration,
  and every test target plus `scripts/e2e.sh` is green.

## Pitfalls

- Lean toolchain: elan in `~/.elan`, v4.35.0 pinned; lake is found without PATH. Keep
  `spec/lean-toolchain` on that version.
- `dashboard arch check` compares a project's vendored library with the installed
  binary's copy. Stage 0 keeps the bytes identical; any later DSL edit is a product change
  and needs `cargo install --path .`.
- The first `lake build` after a reboot is slow; the 15 s test cap is relaxed for builds.
- `/home` is near full; big links stall. Keep dev debuginfo slim.
- After touching `src/player.rs`, `src/state.rs` or the ref layout, run `scripts/e2e.sh`.
