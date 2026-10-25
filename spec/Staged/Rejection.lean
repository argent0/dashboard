import Player

/-!
# What each stage of the staged verification finds, and what it costs

The player judges a pushed commit in eight stages (`Staged.lean`). Each
stage's failure is its own type here, one cause per constructor, and
`Rejection.cost` is the one total map from a failure to what it costs the
task: a strike for a `Spec.Reason` (spec §10), a wait, or nothing.

Why this module lives here: the hub log (`Agents/Hub.lean`) reads these
failures. Its oracles answer with them (`HubLog.Oracles.owns` gives a
`Trespass`, `archOk` a `Rejection`), and its strikes come from them through
`cost` (`HubLog.Commit.refusal`). So the failures sit under the hub log and
over the git layer (`Player.lean`), whose `Path`, `Reason` and `Ref` they
name; the stages themselves read the hub's phase and sit over the hub log,
in `Staged.lean`. The library `Staged` holds both modules: the verification
is one concern, split at the hub log.

## Jargon

- stage: one step of the verification; it takes the previous stage's
  output and gives a richer value, or a failure of its own type.
- rejection: a failure, tagged with the stage that found it.
- cost: what a rejection does to the task: a strike, a wait, or nothing.
- claim: what a transition says the checks show at its commit.
- counterevidence: check results that contradict the claim.
- trespass: a changed path whose writers leave out the sender.
-/

namespace Staged
open Kernel

-- ===========================================================================
-- 1. identify
-- ===========================================================================

/-- A ref name the player reads as a task, with a name outside the grammar
(spec §8.1; the bad-slug row of spec §9 `plan`). -/
inductive Misnamed
  /-- The task name breaks the grammar of spec §8.1. -/
  | taskName (name : String)
  deriving Repr, DecidableEq

-- ===========================================================================
-- 2. trace
-- ===========================================================================

/-- A push whose history the hub keeps out (spec §5 "Fast-forward only",
"No merge commits from agents"). -/
inductive HistoryBreak
  /-- The push rewrites the hub's branch: a rebase, amend, reset or force
  push (spec §5). -/
  | rewritten
  /-- A merge commit from a role other than the planner (spec §5). -/
  | agentMerge (commit : Revision)
  deriving Repr, DecidableEq

-- ===========================================================================
-- 3. recognize
-- ===========================================================================

/-- A commit that reads as none of its sender's transitions (spec §5
"Marker commits", the commit column of spec §9). -/
inductive Unrecognized
  /-- An empty commit whose subject starts with no marker of the sender's
  role (spec §5).

  Open: a worker's empty commit with no marker strikes `suite` in Rust,
  `ownership` here. -/
  | marker (subject : String)
  /-- Changed files in a pattern that fits no transition of the role (spec
  §9). -/
  | files (changed : List Spec.Path)
  deriving Repr

-- ===========================================================================
-- 4. admit
-- ===========================================================================

/-- A transition the task's phase refuses now (spec §9's "task is
`tested`", "all `depends_on` accepted" checks; spec §11's exact `main`). -/
inductive OutOfTurn
  /-- The phase waits on `whose`, a role other than the sender's (`none` at
  an end) (spec §9).

  Open: this costs nothing here, as in the first design; the third design
  strikes `ownership`; the spec is silent. -/
  | othersTurn (whose : Option Role)
  /-- An accept or a trim while the task awaits other work than the
  planner's decision (spec §9 `accept`, `trim`: the task is `tested`). -/
  | decidesBeforeRecommendation
  /-- A retire while the worker or the foreman holds the task (spec §9
  `retire`). -/
  | retiresLiveTask
  /-- A post while tasks it depends on are still off `main` (spec §9
  `post`). -/
  | dependenciesOpen (tasks : List TaskName)
  /-- A resolution that merges a `main` other than the recorded one (spec
  §11). -/
  | mergesOtherMain (recorded : Revision)
  /-- The sender's turn, and a transition the phase takes at another moment
  (a send-back while the foreman owes its post) (spec §9). -/
  | outOfOrder
  deriving Repr

-- ===========================================================================
-- 5. confine
-- ===========================================================================

/-- Changed paths whose writers leave out the sender (spec §5 "Path
ownership", spec §8.3 pins and scope). For a worker, `pins` and `scope` are
the strike reasons these map to (`Rejection.cost`). -/
inductive Trespass
  /-- Paths another role writes: for a worker, its pins (spec §8.3).

  Open: a trim's stray paths strike `accept` in Rust, `ownership` here. -/
  | writtenByOthers (sender : Role) (paths : List Spec.Path)
  /-- Paths nobody writes on this branch: for a worker, outside its scope
  (spec §8.3). -/
  | writtenByNobody (sender : Role) (paths : List Spec.Path)
  /-- A worker check whose `covers` names a module outside the task's
  (spec §8.3). -/
  | coversOtherModule (check : String)
  deriving Repr

-- ===========================================================================
-- 6. elaborate
-- ===========================================================================

/-- A tree whose Lean packages fail to give a manifest or a valid plan
(spec §9 `plan`/`replan` checks; `arch check`, spec §5 and architect-v3). -/
inductive Malformed
  /-- `architecture/` fails `arch check`: it fails to elaborate, or breaks a
  rule (architect-v3 § Enforcement). -/
  | architecture (message : String)
  /-- `tasks/` fails to elaborate: a dependency on an unknown or retired
  task, or a cycle (spec §9 `plan`). -/
  | tasks (message : String)
  /-- A plan names a task some branch, retired or explored ref already uses
  (spec §8.1). -/
  | nameTaken (task : TaskName)
  deriving Repr

-- ===========================================================================
-- 7. weigh
-- ===========================================================================

/-- What a transition says the checks show at its commit (the "task check
fails" / "run set passes" / "run set now fails" columns of spec §9). -/
inductive Claim
  /-- The transition runs no check (spec §9). -/
  | nothing
  /-- A post: the task check fails, so work is left to do (spec §6.3). -/
  | taskCheckFails
  /-- A flaky-test fix's post: its evidence shows the flake (spec §15). -/
  | flakeReproduces
  /-- A submission: the run set passes within its budget (spec §6.6). -/
  | runSetPasses
  /-- A trim: the run set passes without the dropped checks (spec §6.5). -/
  | trimmedRunSetPasses
  /-- A send-back: the run set fails on the new test (spec §9). -/
  | runSetFails
  /-- A spike's submission: every claim passes (spec §14). -/
  | claimsHold
  deriving Repr, DecidableEq

/-- Check results that contradict the claim (spec §9, §6.5, §14, §15, the
suite budget of spec §15.1). -/
inductive Counterevidence
  /-- The checks pass where the transition claims a failure (spec §6.3,
  §9 `send back`). -/
  | passes
  /-- These checks fail where the transition claims a pass (spec §6.6). -/
  | fails (checks : List String)
  /-- These checks fail where the transition claims a pass, and fail on
  `main` too: the work waits for `main` (spec §11). -/
  | mainFailsToo (checks : List String)
  /-- The evidence passes every run, or none: the check runs steady (spec
  §15). -/
  | steady (passes runs : Nat)
  /-- The suite runs `ms` past its `[budget]` (spec §15.1). -/
  | slow (ms : Nat)
  /-- A spike's claim fails (spec §14). -/
  | claimFails (claim : String)
  deriving Repr, DecidableEq

-- ===========================================================================
-- Rejections and their cost
-- ===========================================================================

/-- A rejected push: the stage that rejected it, and what it found (spec §5
"Rejection", §9's last column). The evidence stage also keeps the
claim, which picks the strike reason. -/
inductive Rejection
  /-- Stage 1, `identify` (spec §8.1). -/
  | misnamed (e : Misnamed)
  /-- Stage 2, `trace` (spec §5). -/
  | historyBreak (e : HistoryBreak)
  /-- Stage 3, `recognize` (spec §5, §9). -/
  | unrecognized (e : Unrecognized)
  /-- Stage 4, `admit` (spec §9, §11). -/
  | outOfTurn (e : OutOfTurn)
  /-- Stage 5, `confine` (spec §5, §8.3). -/
  | trespass (e : Trespass)
  /-- Stage 6, `elaborate` (spec §9, architect-v3). -/
  | malformed (e : Malformed)
  /-- Stage 7, `weigh` (spec §6, §9, §14, §15). -/
  | counterevidence (claim : Claim) (e : Counterevidence)
  deriving Repr

/-- What a rejection does to the task (spec §10). -/
inductive Cost
  /-- One strike for this reason (spec §10). -/
  | strike (r : Spec.Reason)
  /-- The hub keeps the commit out until `main` passes, then weighs it
  again (spec §11). -/
  | wait
  /-- The commit stays out; the task keeps its strikes (spec §10). -/
  | ignore
  deriving Repr, DecidableEq

/-- The total map from a rejection to its cost (spec §9's last column,
§10). -/
def Rejection.cost : Rejection → Cost
  | .misnamed _ => .strike .plan
  | .historyBreak _ => .strike .history
  | .unrecognized _ => .strike .ownership
  | .outOfTurn (.othersTurn _) => .ignore
  | .outOfTurn .decidesBeforeRecommendation => .strike .accept
  | .outOfTurn .retiresLiveTask => .strike .retire
  | .outOfTurn (.dependenciesOpen _) => .strike .post
  | .outOfTurn (.mergesOtherMain _) | .outOfTurn .outOfOrder => .strike .ownership
  | .trespass (.writtenByOthers .worker _) => .strike .pins
  | .trespass (.writtenByNobody .worker _) | .trespass (.coversOtherModule _) => .strike .scope
  | .trespass (.writtenByOthers _ _) | .trespass (.writtenByNobody _ _) => .strike .ownership
  | .malformed (.architecture _) => .strike .ownership
  | .malformed (.tasks _) | .malformed (.nameTaken _) => .strike .plan
  | .counterevidence c .passes => .strike (if c == .runSetFails then .review else .post)
  | .counterevidence c (.fails _) =>
    .strike (if c == .trimmedRunSetPasses then .accept else .suite)
  | .counterevidence _ (.mainFailsToo _) => .wait
  | .counterevidence _ (.steady ..) => .strike .evidence
  | .counterevidence _ (.slow _) => .strike .budget
  | .counterevidence _ (.claimFails _) => .strike .claims

/-- The hub log's strike counter (`Kernel.Reason`) for a `Spec.Reason`,
where it keeps one: the six reasons the two share (spec §10). -/
def kernelReason? : Spec.Reason → Option Kernel.Reason
  | .ownership => some .ownership
  | .pins => some .pins
  | .scope => some .scope
  | .post => some .post
  | .review => some .review
  | .suite => some .suite
  | .history | .plan | .accept | .retire | .claims | .evidence | .budget => none

/-- A rejection's strike in the hub log: its `cost`, read through
`kernelReason?` (spec §10). -/
def Rejection.kernelStrike? (r : Rejection) : Option Kernel.Reason :=
  match r.cost with
  | .strike s => kernelReason? s
  | .wait | .ignore => none

/-- Every trespass strikes a counter the hub log keeps (spec §5, §8.3), so
the hub's `owns` loses no rejection on its way to a strike. -/
theorem Trespass.kernelStrike (t : Trespass) : (Rejection.trespass t).kernelStrike?.isSome := by
  cases t with
  | writtenByOthers r _ | writtenByNobody r _ => cases r <;> rfl
  | coversOtherModule _ => rfl

-- ===========================================================================
-- Examples: the cost map
-- ===========================================================================

/-- One rejection per strike reason it reaches, and per cost (spec §10). -/
def everyRejection : List Rejection :=
  [ .misnamed (.taskName "A"), .historyBreak .rewritten, .historyBreak (.agentMerge "m"),
    .unrecognized (.marker "wip"), .unrecognized (.files []),
    .outOfTurn (.othersTurn none), .outOfTurn .decidesBeforeRecommendation,
    .outOfTurn .retiresLiveTask, .outOfTurn (.dependenciesOpen []),
    .outOfTurn (.mergesOtherMain "m"), .outOfTurn .outOfOrder,
    .trespass (.writtenByOthers .worker []), .trespass (.writtenByNobody .worker []),
    .trespass (.writtenByOthers .foreman []), .trespass (.coversOtherModule "c"),
    .malformed (.architecture ""), .malformed (.tasks ""), .malformed (.nameTaken "a"),
    .counterevidence .taskCheckFails .passes, .counterevidence .runSetFails .passes,
    .counterevidence .runSetPasses (.fails []), .counterevidence .trimmedRunSetPasses (.fails []),
    .counterevidence .runSetPasses (.mainFailsToo []),
    .counterevidence .flakeReproduces (.steady 5 5), .counterevidence .runSetPasses (.slow 1),
    .counterevidence .claimsHold (.claimFails "c") ]

-- Every `Spec.Reason` is some rejection's strike.
#guard Spec.Reason.all.all fun r => everyRejection.any (·.cost == .strike r)
-- Every `Kernel.Reason` is some rejection's strike in the hub log.
#guard [Kernel.Reason.ownership, .pins, .scope, .post, .review, .suite].all fun r =>
  everyRejection.any (·.kernelStrike? == some r)
-- `wait` and `ignore` are reached too.
#guard everyRejection.any (·.cost == .wait) && everyRejection.any (·.cost == .ignore)

-- A misnamed task branch is a `plan` strike (spec §10).
example : (Rejection.misnamed (.taskName "Alpha")).cost = .strike .plan := rfl
example : (Rejection.counterevidence .runSetFails .passes).cost = .strike .review := rfl
example : (Rejection.counterevidence .taskCheckFails .passes).cost = .strike .post := rfl
example : (Rejection.outOfTurn (.dependenciesOpen ["beta"])).cost = .strike .post := rfl
-- A worker's trespass on another role's path is a `pins` strike; a
-- foreman's, `ownership`.
example : (Rejection.trespass (.writtenByOthers .worker [])).kernelStrike? = some .pins := rfl
example : (Rejection.trespass (.writtenByOthers .foreman [])).kernelStrike? = some .ownership :=
  rfl
-- A broken architecture strikes `ownership` too, and stays a `Malformed`.
example : (Rejection.malformed (.architecture "x")).kernelStrike? = some .ownership := rfl

end Staged
