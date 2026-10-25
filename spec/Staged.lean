import Staged.Rejection
import Agents.Hub

/-!
# Staged: from a pushed commit to a verdict, one stage at a time

The player judges every commit an agent pushes (spec §4, §5, §9). Here the
judgement is eight stages. Each stage takes the previous stage's output,
reads one more kind of fact (cheapest first), and gives a richer value or a
rejection of its own type. The types fix the order: `confine` accepts only
an `Admitted` value, which only `admit` makes.

| # | stage       | input        | output       | rejects with      | reads                       |
|---|-------------|--------------|--------------|-------------------|-----------------------------|
| 1 | `identify`  | ref name     | `Sender`     | `Misnamed`        | the ref name                |
| 2 | `trace`     | `Sender`     | `NewWork`    | `HistoryBreak`    | the commit graph            |
| 3 | `recognize` | `NewWork`    | `Recognized` | `Unrecognized`    | subject, changed files      |
| 4 | `admit`     | `Recognized` | `Admitted`   | `OutOfTurn`       | the task's phase            |
| 5 | `confine`   | `Admitted`   | `Confined`   | `Trespass`        | who writes each path        |
| 6 | `elaborate` | `Confined`   | `Elaborated` | `Malformed`       | the two Lean packages       |
| 7 | `weigh`     | `Elaborated` | `Weighed`    | `Counterevidence` | the check results           |
| 8 | `land`      | `Weighed`    | `Landing`    | (an effect)       | the merge onto `main`       |

`judge` runs them in order. A rejection says what the stage found, one cause
per constructor. What a rejection costs the task is a separate total map,
`Rejection.cost` (`Staged/Rejection.lean`): one strike for a `Spec.Reason`,
a wait, or nothing. So the strike reasons stay the operator's limits (spec
§10), and the rejections stay precise.

Each failure type describes the pushed commit as the stage finds it: it is
`Misnamed`, a `HistoryBreak`, `Unrecognized`, `OutOfTurn`, a `Trespass`,
`Malformed`, or meets `Counterevidence`. Each stage is a plain verb; the
value it passes on is the verb's participle where one reads well
(`Recognized`, `Admitted`, `Confined`, `Elaborated`, `Weighed`).

Why this module lives here: the stages read the git layer (`Player.lean`:
refs, paths, commits, the tree oracles) and the hub log (`Agents/Hub.lean`:
the transitions, the phase, the merge), so they sit over both, in a library
of their own. The failures the stages give sit one level lower, in
`Staged/Rejection.lean`, because the hub log reads them.

## Jargon

- agent: a session acting in one role (architect, planner, foreman, worker)
  in that role's own clone of the hub.
- push: an agent's branch as the player fetched it, `refs/incoming/<role>/<owner>`.
- sender: the role that pushed, and the branch its commits go to (`main` or a task).
- hub tip: the commit the hub's own branch points at before the push.
- new work: the commits a push adds on top of the hub tip.
- transition: what a commit asks of the hub (spec §9): plan, post, submit,
  send back, trim, accept, resolve, retire, … `HubLog.Commit` lists them.
  "Commit" stays the word for a git commit.
- marker: an empty commit whose subject starts with a transition's name
  (`block: …`, `accept: …`, spec §5).
- phase: where the task stands on the hub (`HubLog.Phase`); it names whose
  turn it is and which transitions it takes.
- writer: a role that may change a path on a branch. `writers` is the one
  ownership map: pins, scope, the foreman's bounds and `main`'s director
  paths are all its answers.
- pins: files a worker keeps byte for byte (spec §8.3). scope: files a worker
  may change (spec §8.3).
- run set: the checks a commit's components select (spec §6.6).
- task check: the checks a post adds; the post claims they fail (spec §6.3).
- landing: merging accepted work onto `main` (spec §11).
- strike: one count against a task on one `Spec.Reason`; at the reason's
  limit the task stops (spec §10).
- verdict: what the player does with the push in the end.
-/

namespace Staged
open Kernel

/-- What a commit asks of the hub (spec §9). The hub log calls it
`HubLog.Commit`.

Open: readers asked to rename `HubLog.Commit` → `Transition`, `drop` →
`retire`, and `Limits.needs`, which clashes with "asks". -/
abbrev Transition := HubLog.Commit

-- ===========================================================================
-- 1. identify: who pushed, from the ref name
-- ===========================================================================

/-- The role that pushed, and the branch its commits go to: `main` or one
task (spec §4 "provenance by fetch source"). -/
structure Sender where
  role : Role
  owner : Spec.Owner
  deriving Repr, DecidableEq

/-- Stage 1. Input: a ref name. Output: the `Sender`, or `none` for a ref the
player leaves alone. Reads: the name alone. Replaces spec §4 (provenance by
fetch source) and the bad-slug row of spec §9 `plan`. -/
def identify (ref : String) : Option (Except Misnamed Sender) :=
  match Spec.Ref.decode ref with
  | .ok (.incoming i) => some (.ok ⟨i.role, i.owner⟩)
  | .error (.malformed n) => some (.error (.taskName n))
  | .ok _ | .error .foreign => none

-- ===========================================================================
-- 2. trace: the push extends the hub's branch
-- ===========================================================================

/-- What git says about a push, read before this stage (spec §5). -/
structure GitFacts where
  hubTip : Revision
  pushed : Spec.Commit
  /-- The pushed tip descends from the hub tip (spec §5 "Fast-forward
  only"). -/
  extendsHub : Bool
  /-- The hub tip descends from the pushed tip: the push adds nothing. -/
  alreadyInHub : Bool
  /-- The merge commits between the hub tip and the pushed tip (spec §5). -/
  merges : List Revision := []
  /-- The files that differ between the hub tip and the pushed tip. For the
  planner's resolution, the files that differ from git's own merge of its two
  parents (spec §11). -/
  changed : List Spec.Path := []

/-- A push that extends the hub: the commit on top, and what it changes
(spec §5). -/
structure NewWork where
  sender : Sender
  hubTip : Revision
  tip : Spec.Commit
  changed : List Spec.Path
  deriving Repr

/-- Stage 2. Input: the `Sender`. Output: the `NewWork`, or `none` when the
push adds nothing. Reads: the commit graph (`GitFacts`). Replaces spec §5
"Fast-forward only" and "No merge commits from agents". -/
def trace (g : GitFacts) (s : Sender) : Option (Except HistoryBreak NewWork) :=
  if g.alreadyInHub then none
  else if !g.extendsHub then some (.error .rewritten)
  else match s.role, g.merges with
    | .planner, _ | _, [] => some (.ok ⟨s, g.hubTip, g.pushed, g.changed⟩)
    | _, m :: _ => some (.error (.agentMerge m))

-- ===========================================================================
-- 3. recognize: which transition the commit is
-- ===========================================================================

/-- New work read as the transition it makes (spec §9). Nothing about it is
checked yet. -/
structure Recognized where
  work : NewWork
  transition : Transition

/-- The push the hub log reads: the sender's role, the commit, the
transition (spec §9). -/
def Recognized.push (r : Recognized) : HubLog.Push :=
  ⟨r.work.sender.role, r.work.tip.id, r.transition⟩

/-- A commit message's first line (spec §5 "Marker commits"). -/
def subject (c : Spec.Commit) : String := (c.message.splitOn "\n").headD ""
/-- The word before the first `:` of the subject (spec §5 "Marker
commits"). -/
def marker (c : Spec.Commit) : String := ((subject c).splitOn ":").headD ""
/-- The subject after `<marker>:`: a marker's text, and the test a contest
names (spec §18). -/
def afterMarker (c : Spec.Commit) : String :=
  (":".intercalate ((subject c).splitOn ":").tail).trimAscii.toString
/-- The message after the subject and its blank line: a contest's why, and
the checks a recommendation drops, one per line. -/
def body (c : Spec.Commit) : String :=
  match c.message.splitOn "\n" with
  | _ :: "" :: rest => "\n".intercalate rest
  | _ => ""

/-- Stage 3. Input: the `NewWork`. Output: the transition it makes. Reads: the
sender's role, the subject's marker, the changed files and the parents.
Replaces spec §5 "Marker commits", the commit column of spec §9, and the
player's `is_trim` (spec §6.5: a planner commit that leaves `tasks/` alone is
a trim). A marker's text is its subject after the marker; a planner commit
on a task's files whose marker is `continue` declares the task again. -/
def recognize (w : NewWork) : Except Unrecognized Recognized :=
  (Recognized.mk w) <$> transition
where
  /-- The transition alone (spec §9). -/
  transition : Except Unrecognized Transition :=
    let s := afterMarker w.tip
    let touches (p : Spec.Path → Bool) := w.changed.any p
    if w.changed.isEmpty then
      match w.sender.role, marker w.tip with
      | .worker, "block" => .ok (.block s)
      | .worker, "contest" => .ok (.contest s (body w.tip))
      | .foreman, "unsure" => .ok (.unsure s)
      | .foreman, "recommend" =>
        .ok (.recommend (((body w.tip).splitOn "\n").filter (!·.isEmpty)))
      | .planner, "ask" => .ok (.ask s)
      | .planner, "abandon" => .ok (.abandon s)
      | .planner, "accept" => .ok .accept
      | .planner, "retire" => .ok (.drop s)
      | .architect, "decline" => .ok (.decline s)
      | _, _ => .error (.marker (subject w.tip))
    else
      match w.sender.role with
      | .worker => .ok .submit
      | .architect => .ok .propose
      | .foreman =>
        if touches (· matches .prompt _) then .ok .post
        else if touches (· matches .review _ _) then .ok .sendBack
        else if touches (· matches .taskFile _ ("contests" :: _)) then .ok .reply
        else .error (.files w.changed)
      | .planner =>
        if w.tip.parents.length == 2 then .ok .resolve
        else match w.changed.filterMap (·.task?) with
          | t :: _ =>
            if marker w.tip == "continue" then .ok (.continue { name := t })
            else .ok (.plan { name := t })
          | [] => .ok .trim

-- ===========================================================================
-- 4. admit: the phase takes this transition from this role
-- ===========================================================================

/-- What `admit` reads from the hub: the task's phase, and the tasks its post
depends on that are still off `main` (spec §9 `post`). -/
structure Standing where
  phase : HubLog.Phase
  openDependencies : List TaskName := []

/-- A transition the task's phase takes now (spec §9). -/
structure Admitted where
  recognized : Recognized
  phase : HubLog.Phase

/-- The new work an admitted transition carries (spec §5). -/
def Admitted.work (a : Admitted) : NewWork := a.recognized.work
/-- The transition admitted (spec §9). -/
def Admitted.transition (a : Admitted) : Transition := a.recognized.transition

/-- The transitions each phase takes, beside the planner's decisions that
`admit` handles first (spec §9's state column). As `HubLog.Allowed` lists
them. -/
def phaseTakes : HubLog.Phase → Transition → Bool
  | .toPlan, .ask _ | .toPlan, .plan _ | .toPlan, .abandon _ => true
  | .designing _, .propose | .designing _, .decline _ => true
  | .posting .., .unsure _ => true
  | .serving _, .submit | .serving _, .contest .. | .serving _, .block _ => true
  | .asking _ (.review ..), .sendBack | .asking _ (.review ..), .recommend _ => true
  | .asking _ (.contest ..), .reply | .asking .., .unsure _ => true
  | .doubting .., .continue _ => true
  | _, _ => false

/-- `phaseTakes` agrees with the hub log: every push `HubLog.Allowed` admits
is one the phase takes, or a post or a planner's decision, which `admit`
handles first (spec §9). -/
theorem phaseTakes_of_allowed {lim : HubLog.Limits} {o : HubLog.Oracles} {ph : HubLog.Phase}
    {s : HubLog.Spent} {m hd : Revision} {p : HubLog.Push}
    (h : HubLog.Allowed lim o ph s m hd p) :
    phaseTakes ph p.commit = true ∨
      p.commit matches .post | .accept | .trim | .resolve | .drop _ := by
  cases h <;> simp [phaseTakes]

/-- Stage 4. Input: the `Recognized` transition. Output: `Admitted`. Reads:
the task's phase, its open dependencies, the commit's parents. Replaces the
"task is `tested`" / "task is `conflicted`" / "all `depends_on` accepted"
checks of spec §9 and the exact-`main` rule of spec §11. -/
def admit (st : Standing) (r : Recognized) : Except OutOfTurn Admitted :=
  let ok : Except OutOfTurn Admitted := .ok ⟨r, st.phase⟩
  match r.transition, st.phase with
  | .accept, .deciding .. | .trim, .deciding .. => ok
  | .accept, _ | .trim, _ => .error .decidesBeforeRecommendation
  | .drop _, ph => if ph.awaitsPlanner then ok else .error .retiresLiveTask
  | .resolve, .resolving _ _ _ _ onto =>
    if r.work.tip.parents == [r.work.hubTip, onto] then ok else .error (.mergesOtherMain onto)
  | .post, .posting .. =>
    if st.openDependencies.isEmpty then ok else .error (.dependenciesOpen st.openDependencies)
  | t, ph =>
    if ph.turn != some r.work.sender.role then .error (.othersTurn ph.turn)
    else if phaseTakes ph t then ok else .error .outOfOrder

-- ===========================================================================
-- 5. confine: every changed path is one the sender writes
-- ===========================================================================

/-- What `main` lets a director role write (spec §5 "`main` is player-only,
except …"). -/
structure MainBranch where
  /-- The roadmap's `docs_paths`: each an exact file or a directory (spec
  §5). -/
  docsPaths : List String := []
  /-- The paths that ride along with a design: an API's `gen/` files, and a
  new module's scaffold files and `shared` (architect-v3 § Frames). -/
  rideAlong : Spec.Path → Bool := fun _ => false

/-- What a task branch lets each role write. Each field is computed from the
manifest at the task's base (spec §8.3) or recorded on the hub. -/
structure TaskBranch where
  name : TaskName
  /-- The worker's pins, taken at launch and at each send-back (spec §8.3). -/
  pins : Spec.Pins := {}
  /-- The worker's scope (spec §8.3). -/
  scope : Spec.Scope := fun _ => false
  /-- The foreman's bounds: `foremanBounds`, `Foreman.inBounds` at the
  commit's manifest (spec §17). -/
  foremanBounds : Spec.Path → Bool := fun _ => false
  /-- The `files` of the checks the task added: what a trim may drop (spec §6.5). -/
  taskCheckFiles : List Spec.Path := []
  /-- The paths of the recorded conflict: what a resolution may change (spec §11). -/
  conflict : List Spec.Path := []

/-- The foreman's bounds as `writers` reads them: `Foreman.inBounds` on each
path's spelling, at manifest `m` with the roadmap's `lockFiles`, for task `s`
on components `cs` with its own checks `own`; `added p` says the commit
creates `p` (spec §17). -/
def foremanBounds (m : Manifest) (lockFiles : List String) (s : TaskName)
    (cs : List Component) (own : List Check) (added : Spec.Path → Bool) : Spec.Path → Bool :=
  fun p => Foreman.inBounds m lockFiles s cs own p.encode (added p)

/-- The branch a push goes to, with what its writers may change there (spec
§4, §8.1). -/
inductive Branch
  /-- `main`, where the architect and the planner commit (spec §5). -/
  | main (m : MainBranch)
  /-- A task's branch (spec §8.1). -/
  | task (t : TaskBranch)

/-- The one ownership map: the roles that may change path `p` on branch `b`.
An empty list: nobody writes `p` there. Replaces spec §5 "Path ownership" and
"`main` is player-only", spec §8.3 pins and scope, spec §17's foreman bounds,
and the player's `path_allowed`.

On `main`: the architect writes the architecture package and what rides
along with it; the planner writes the roadmap, the prompts and the docs.
On a task branch: the worker writes its scope minus its pins; the foreman
writes its bounds; the planner writes the task's declaration, what a trim
drops and the recorded conflict. -/
def writers : Branch → Spec.Path → List Role
  | .main m, p =>
    let docs := m.docsPaths.any fun d => p.encode == d || p.encode.startsWith (d ++ "/")
    (if p.inArch || m.rideAlong p then [.architect] else []) ++
    (if p == .roadmap || p == .prompts || docs then [.planner] else [])
  | .task t, p =>
    let s := t.name
    let planner := p == .taskDecl s || p == .tests s || p == .workerTests s ||
      t.taskCheckFiles.contains p || t.conflict.contains p
    (if t.scope p && (t.pins.get p).isNone then [.worker] else []) ++
    (if t.foremanBounds p then [.foreman] else []) ++
    (if planner then [.planner] else [])

/-- An admitted transition whose changed paths the sender writes (spec §5
"Path ownership"). -/
structure Confined where
  admitted : Admitted

/-- The new work a confined transition carries (spec §5). -/
def Confined.work (c : Confined) : NewWork := c.admitted.work
/-- The transition confined (spec §9). -/
def Confined.transition (c : Confined) : Transition := c.admitted.transition

/-- Stage 5. Input: the `Admitted` transition. Output: `Confined`. Reads:
`writers` on the sender's branch; for a worker, its checks whose `covers`
leave the task's modules (`coverageOutside`, read from the commit's
manifest). Replaces spec §5 "Path ownership" and "`main` is player-only",
spec §8.3 pins and scope, spec §6.5 "touches nothing else", spec §11 "differs
from git's own merge only on the recorded paths". -/
def confine (b : Branch) (coverageOutside : List String) (a : Admitted) :
    Except Trespass Confined :=
  let sender := a.work.sender.role
  let foreign := a.work.changed.filter fun p => !(writers b p).contains sender
  let others := foreign.filter fun p => !(writers b p).isEmpty
  let nobodys := foreign.filter fun p => (writers b p).isEmpty
  if !others.isEmpty then .error (.writtenByOthers sender others)
  else if !nobodys.isEmpty then .error (.writtenByNobody sender nobodys)
  else match sender, coverageOutside with
    | .worker, c :: _ => .error (.coversOtherModule c)
    | _, _ => .ok ⟨a⟩

-- ===========================================================================
-- 6. elaborate: the two Lean packages at the commit elaborate
-- ===========================================================================

/-- A confined transition with the architecture and the plan its tree
declares (decisions 5, 7, 8 of the handover; spec §9 `plan`). -/
structure Elaborated where
  confined : Confined
  manifest : Dashboard.Manifest
  plan : Spec.Plan

/-- The new work an elaborated transition carries (spec §5). -/
def Elaborated.work (e : Elaborated) : NewWork := e.confined.work
/-- The transition elaborated (spec §9). -/
def Elaborated.transition (e : Elaborated) : Transition := e.confined.transition

/-- Stage 6. Input: the `Confined` transition. Output: `Elaborated`, with the
manifest and the plan. Reads: the oracles on the commit's tree, and the refs
for a plan's name. Replaces spec §9 `plan`/`replan` checks and `arch check`
(spec §5, architect-v3). -/
def elaborate (o : Spec.Oracles) (refs : List Spec.Ref) (c : Confined) :
    Except Malformed Elaborated := do
  let tree := c.work.tip.tree
  let m ← (o.arch tree).mapError .architecture
  let p ← (o.plan tree).mapError .tasks
  match c.transition with
  | .plan pl => if Spec.fresh refs pl.name then pure ⟨c, m, p⟩ else throw (.nameTaken pl.name)
  | _ => pure ⟨c, m, p⟩

-- ===========================================================================
-- 7. weigh: the checks bear out the transition's claim
-- ===========================================================================

/-- The claim of transition `t` on a task declared as `task?` (spec §9,
§6.3, §6.5, §14, §15). -/
def Transition.claim (task? : Option Dashboard.Task) : Transition → Claim
  | .post => match task? with
    | some (.flakyFix ..) => .flakeReproduces
    | _ => .taskCheckFails
  | .submit => match task? with
    | some (.spike _) => .claimsHold
    | _ => .runSetPasses
  | .trim => .trimmedRunSetPasses
  | .sendBack => .runSetFails
  | _ => .nothing

/-- The task the sender's branch builds, as the commit's plan declares it
(spec §8.1). -/
def Elaborated.task? (e : Elaborated) : Option Dashboard.Task :=
  match e.work.sender.owner with
  | .task s => e.plan.tasks.find? (·.header.name == s)
  | .main => none

/-- The claim of an elaborated transition (spec §9). -/
def Elaborated.claim (e : Elaborated) : Claim := e.transition.claim e.task?

/-- The check results at the commit, read before this stage (spec §6, §9). -/
structure CheckResults where
  /-- The task check's failing checks (spec §6.3). -/
  taskCheckFailing : List String := []
  /-- The run set's failing checks (spec §6.6). -/
  runSetFailing : List String := []
  /-- Of the run set's failing checks, those that fail on `main` too (spec
  §6.6, §11). -/
  failingOnMain : List String := []
  /-- Milliseconds past the suite's `[budget]`, if any (spec §15.1). -/
  overBudgetMs : Option Nat := none
  /-- A spike's first claim that fails, its findings read as a claim (spec
  §14). -/
  failingClaim : Option String := none
  /-- A flaky-test fix's evidence on `main`: passes, out of runs (spec §15). -/
  flakeRuns : Nat × Nat := (0, 0)

/-- A transition whose claim the checks bear out (spec §9). `toFix` is what
the worker is handed: the failing task check of a post, the failing test of
a send-back. -/
structure Weighed where
  elaborated : Elaborated
  toFix : List String

/-- The new work a weighed transition carries (spec §5). -/
def Weighed.work (w : Weighed) : NewWork := w.elaborated.work
/-- The transition weighed (spec §9). -/
def Weighed.transition (w : Weighed) : Transition := w.elaborated.transition

/-- Stage 7. Input: the `Elaborated` transition. Output: `Weighed`. Reads:
the check results at the commit, against the transition's `Claim`. Replaces
the "task check fails" / "run set passes" / "run set now fails" columns of
spec §9, spec §6.5, §14's claims, §15's evidence and §15.1's suite budget. -/
def weigh (r : CheckResults) (e : Elaborated) : Except Counterevidence Weighed :=
  let ok (toFix : List String) : Except Counterevidence Weighed := .ok ⟨e, toFix⟩
  match e.claim with
  | .nothing => ok []
  | .taskCheckFails =>
    if r.taskCheckFailing.isEmpty then .error .passes else ok r.taskCheckFailing
  | .runSetFails =>
    if r.runSetFailing.isEmpty then .error .passes else ok r.runSetFailing
  | .flakeReproduces =>
    let (p, n) := r.flakeRuns
    if 0 < p && p < n then ok [] else .error (.steady p n)
  | .trimmedRunSetPasses =>
    if r.runSetFailing.isEmpty then ok [] else .error (.fails r.runSetFailing)
  | .runSetPasses =>
    if !r.runSetFailing.isEmpty then
      if r.runSetFailing.all r.failingOnMain.contains then .error (.mainFailsToo r.runSetFailing)
      else .error (.fails r.runSetFailing)
    else match r.overBudgetMs with
      | some ms => .error (.slow ms)
      | none => ok []
  | .claimsHold =>
    match r.failingClaim with
    | some c => .error (.claimFails c)
    | none => ok []

-- ===========================================================================
-- 8. land: an accepted tip merges onto `main`
-- ===========================================================================

/-- What `land` reads: `main`, the `main` the task's branch last saw, and
git's merge and the run set at a commit (spec §11). -/
structure Merger where
  main : Revision
  /-- The `main` commit the task branch last saw (spec §11). -/
  base : Revision
  merge : Revision → Revision → HubLog.Merge
  failing : Revision → List String

/-- What merging an accepted tip onto `main` gives (spec §11). -/
inductive Landing
  /-- On `main`, at merge commit `merge` (spec §11). -/
  | onMain (merge : Revision)
  /-- Git's merge conflicts on `paths`; the planner resolves against `main`.
  Free (spec §11). -/
  | conflict (paths : List String) (main : Revision)
  /-- The run set fails on the merge, and `main` moved since the task's base:
  the worker fixes it on the new `main`. Free (spec §11). -/
  | brokenByMain (checks : List String)
  /-- The run set fails on the merge, and `main` held still: the one landing
  that strikes (spec §11).

  Open: a broken landing strikes `suite` in `Hub.lean`, `accept` in spec §11. -/
  | brokenByTask (checks : List String)
  deriving Repr

/-- The tip a landing merges: the tip the task's phase holds for an accept,
or the resolution (spec §11). -/
def Weighed.landingTip (w : Weighed) : Revision :=
  w.elaborated.confined.admitted.phase.landing w.work.tip.id

/-- Stage 8. Input: a `Weighed` accept or resolution. Output: the `Landing`.
Reads: git's merge of the tip onto `main`, and the run set on the merge. An
effect: it rejects nothing, and `Landing.strike?` says which outcome
strikes. Replaces spec §11 "Acceptance". -/
def land (g : Merger) (w : Weighed) : Landing :=
  match g.merge g.main w.landingTip with
  | .conflict paths => .conflict paths g.main
  | .onto m =>
    let broken := g.failing m
    if broken.isEmpty then .onMain m
    else if g.base != g.main then .brokenByMain broken
    else .brokenByTask broken

/-- The strike a landing costs, by spec §11.

Open: a broken landing strikes `suite` in `Hub.lean`, `accept` in spec §11. -/
def Landing.strike? : Landing → Option Spec.Reason
  | .brokenByTask _ => some .accept
  | .onMain _ | .conflict .. | .brokenByMain _ => none

/-- The strike a landing costs in the hub log (`HubLog.land`, spec §11).

Open: a broken landing strikes `suite` in `Hub.lean`, `accept` in spec §11. -/
def Landing.kernelStrike? : Landing → Option Kernel.Reason
  | .brokenByTask _ => some .suite
  | .onMain _ | .conflict .. | .brokenByMain _ => none

-- ===========================================================================
-- The verdict
-- ===========================================================================

/-- What the player does with a push (spec §5 "Rejection", §9, §11). -/
inductive Verdict
  /-- A ref the player leaves alone, or a push that adds nothing (spec §4). -/
  | ignored
  /-- A stage rejected it, at this cost (spec §5 "Rejection", §10). -/
  | rejected (r : Rejection) (cost : Cost)
  /-- The hub takes the transition (spec §9). -/
  | taken (w : Weighed)
  /-- The hub takes an accept or a resolution, and lands it (spec §11). -/
  | landing (w : Weighed) (l : Landing)

/-- Everything the stages read, gathered from git, the hub's status and the
check runs before `judge` starts (spec §4, §9). -/
structure Facts where
  git : GitFacts
  standing : Standing
  branch : Branch
  coverageOutside : List String := []
  oracles : Spec.Oracles
  refs : List Spec.Ref := []
  results : CheckResults := {}
  merger : Merger

/-- A rejection, with its cost (spec §5 "Rejection", §10). -/
def reject (r : Rejection) : Verdict := .rejected r r.cost

/-- The eight stages in order; the first rejection wins (spec §5, §9,
§11). -/
def judge (ref : String) (f : Facts) : Verdict :=
  match identify ref with
  | none => .ignored
  | some (.error e) => reject (.misnamed e)
  | some (.ok s) =>
  match trace f.git s with
  | none => .ignored
  | some (.error e) => reject (.historyBreak e)
  | some (.ok w) =>
  let stages : Except Rejection Weighed := do
    let r ← (recognize w).mapError .unrecognized
    let a ← (admit f.standing r).mapError .outOfTurn
    let c ← (confine f.branch f.coverageOutside a).mapError .trespass
    let e ← (elaborate f.oracles f.refs c).mapError .malformed
    (weigh f.results e).mapError (.counterevidence e.claim)
  match stages with
  | .error r => reject r
  | .ok w => match w.transition with
    | .accept | .resolve => .landing w (land f.merger w)
    | _ => .taken w

-- ===========================================================================
-- Examples
-- ===========================================================================

-- 1. identify
#guard match identify "refs/incoming/worker/alpha" with
  | some (.ok ⟨.worker, .task _⟩) => true | _ => false
#guard match identify "refs/heads/task/Alpha" with
  | some (.error (.taskName "Alpha")) => true | _ => false
#guard (identify "refs/notes/dashboard").isNone
-- A malformed task branch is §10's `plan` strike; a foreign ref none.
#guard match identify "refs/incoming/planner/a.b" with
  | some (.error e) => (Rejection.misnamed e).cost == .strike .plan | _ => false
#guard (identify "refs/incoming/worker/a.b").isNone

-- 2. trace
/-- A worker on task `alpha` (spec §4). -/
def workerAlpha : Sender := ⟨.worker, .task "alpha"⟩
/-- A push from `t0` to `t1` (spec §5). -/
def facts (extendsHub alreadyInHub : Bool) (merges : List Revision) : GitFacts :=
  { hubTip := "t0", pushed := { id := "t1", author := .agent .worker },
    extendsHub, alreadyInHub, merges }

#guard (trace (facts true true []) workerAlpha).isNone
#guard match trace (facts false false []) workerAlpha with
  | some (.error .rewritten) => true | _ => false
#guard match trace (facts true false ["m1"]) workerAlpha with
  | some (.error (.agentMerge "m1")) => true | _ => false
-- The planner's merge passes: `admit` checks it is the recorded resolution.
#guard match trace (facts true false ["m1"]) ⟨.planner, .task "alpha"⟩ with
  | some (.ok _) => true | _ => false

-- 3. recognize
/-- An empty commit by `role` on task `alpha` (spec §5 "Marker commits"). -/
def emptyCommit (role : Role) (message : String) : NewWork :=
  ⟨⟨role, .task "alpha"⟩, "t0", { id := "t1", author := .agent role, message }, []⟩

#guard match recognize (emptyCommit .worker "block: stuck") with
  | .ok ⟨_, .block _⟩ => true | _ => false
#guard match recognize (emptyCommit .worker "contest: alpha_parses") with
  | .ok ⟨_, .contest "alpha_parses" _⟩ => true | _ => false
#guard match recognize (emptyCommit .worker "contest: alpha_parses\n\nthe spec says so") with
  | .ok ⟨_, .contest "alpha_parses" "the spec says so"⟩ => true | _ => false
#guard match recognize (emptyCommit .worker "block: stuck") with
  | .ok ⟨_, .block "stuck"⟩ => true | _ => false
-- The markers on `main` (the planner's question, the architect's decline)
-- and the foreman's recommendation, whose body names the checks to drop.
#guard match recognize (emptyCommit .planner "ask: an api") with
  | .ok ⟨_, .ask "an api"⟩ => true | _ => false
#guard match recognize (emptyCommit .architect "decline: out of scope") with
  | .ok ⟨_, .decline "out of scope"⟩ => true | _ => false
#guard match recognize (emptyCommit .foreman "recommend\n\nalpha_parses\nalpha_runs") with
  | .ok ⟨_, .recommend ["alpha_parses", "alpha_runs"]⟩ => true | _ => false
-- A planner commit on the task's declaration: a plan, or with `continue`
-- the task declared again.
#guard match recognize { emptyCommit .planner "continue: narrower" with
    changed := [.taskDecl "alpha"] } with
  | .ok ⟨_, .continue _⟩ => true | _ => false
#guard match recognize { emptyCommit .planner "plan: alpha" with
    changed := [.taskDecl "alpha"] } with
  | .ok ⟨_, .plan _⟩ => true | _ => false
#guard match recognize (emptyCommit .worker "wip") with
  | .error (.marker "wip") => true | _ => false
#guard match recognize { emptyCommit .foreman "post" with changed := [.prompt "alpha"] } with
  | .ok ⟨_, .post⟩ => true | _ => false
-- A planner commit that leaves `tasks/<task>/` alone is a trim (spec §6.5);
-- one that adds a review note or edits a plan is none.
#guard match recognize { emptyCommit .planner "trim" with
    changed := [.tests "alpha", .other ["tests", "a.rs"]] } with
  | .ok ⟨_, .trim⟩ => true | _ => false
#guard match recognize { emptyCommit .planner "x" with changed := [.review "alpha" 1] } with
  | .ok ⟨_, .trim⟩ => false | _ => true
#guard match recognize { emptyCommit .planner "x" with
    changed := [.taskFile "alpha" ["reviews", "notes.md"]] } with
  | .ok ⟨_, .trim⟩ => false | _ => true

-- 4. admit
/-- A worker's job on task `alpha` (spec §17). -/
def job : Worker.Job := { plan := { name := "alpha" }, prompt := "p", base := "m", failing := [] }
/-- The job, as the hub holds it (spec §9). -/
def work : HubLog.Work := { job, postedAt := 0 }

-- An accept while the worker builds: before any turn rule.
#guard match admit ⟨.serving work, []⟩ ⟨emptyCommit .planner "accept: alpha", .accept⟩ with
  | .error .decidesBeforeRecommendation => true | _ => false
-- A send-back while the foreman owes its post.
#guard match admit ⟨.posting { name := "alpha" } none, []⟩
    ⟨emptyCommit .foreman "note", .sendBack⟩ with
  | .error .outOfOrder => true | _ => false
-- A worker submits while the foreman posts.
#guard match admit ⟨.posting { name := "alpha" } none, []⟩
    ⟨emptyCommit .worker "code", .submit⟩ with
  | .error (.othersTurn (some .foreman)) => true | _ => false
#guard match admit ⟨.serving work, []⟩ ⟨emptyCommit .worker "code", .submit⟩ with
  | .ok _ => true | _ => false

-- 5. confine
/-- Task `alpha`'s branch: the worker's crate, its pinned test (spec §8.3). -/
def alphaBranch : Branch := .task
  { name := "alpha",
    pins := ⟨[(.tests "alpha", ⟨"b1"⟩)]⟩,
    scope := fun p => p matches .other ("crates" :: "alpha" :: _) || p == .tests "alpha",
    foremanBounds := fun p => p == .tests "alpha" || p matches .prompt _ }

/-- An admitted transition by `role` that changes `changed` (spec §9). -/
def admitted (role : Role) (t : Transition) (changed : List Spec.Path) : Admitted :=
  ⟨⟨{ emptyCommit role "" with changed }, t⟩, .serving work⟩

#guard writers alphaBranch (.tests "alpha") == [.foreman, .planner]
#guard writers alphaBranch (.other ["crates", "alpha", "lib.rs"]) == [.worker]
#guard writers (.main {}) (.arch ["Architecture.lean"]) == [.architect]

-- `main`'s director paths (the player's `path_allowed`): the roadmap, the
-- prompts, the architecture package, and `docs_paths` as an exact file or a
-- directory prefix.
/-- `main` with one docs directory (spec §5). -/
def mainAdr : Branch := .main { docsPaths := ["docs/adr"] }
#guard writers mainAdr .roadmap == [.planner] && writers mainAdr .prompts == [.planner]
#guard writers mainAdr (.tests "alpha") == [.architect]
#guard writers mainAdr (.other ["docs", "adr", "0001.md"]) == [.planner]
#guard writers mainAdr (.other ["docs", "adr"]) == [.planner]
#guard writers mainAdr (.other ["docs", "adr-other", "0001.md"]) == []
#guard writers (.main {}) (.taskDecl "alpha") == []

-- The foreman's bounds read `Foreman.inBounds`: the task's checks file is
-- the foreman's, its `Task.lean` the planner's alone.
/-- Task `alpha`'s branch with the foreman's bounds from an empty manifest
(spec §17). -/
def boundedAlpha : Branch := .task
  { name := "alpha", foremanBounds := foremanBounds default [] "alpha" [] [] fun _ => false }
#guard writers boundedAlpha (.tests "alpha") == [.foreman, .planner]
#guard writers boundedAlpha (.taskDecl "alpha") == [.planner]
#guard writers boundedAlpha (.prompt "alpha") == [.foreman]

-- A worker rewrites a pinned test: written by others, a `pins` strike.
#guard match confine alphaBranch [] (admitted .worker .submit [.tests "alpha"]) with
  | .error e => (Rejection.trespass e).cost == .strike .pins | _ => false
-- A worker writes outside its scope: written by nobody, a `scope` strike.
#guard match confine alphaBranch [] (admitted .worker .submit [.other ["README.md"]]) with
  | .error e => (Rejection.trespass e).cost == .strike .scope | _ => false
-- A worker check covering another module: a `scope` strike.
#guard match confine alphaBranch ["beta_api"]
    (admitted .worker .submit [.other ["crates", "alpha", "lib.rs"]]) with
  | .error (.coversOtherModule "beta_api") => true | _ => false
-- A planner's trim with a stray path: `ownership`.
#guard match confine alphaBranch [] (admitted .planner .trim [.tests "alpha", .prompt "alpha"]) with
  | .error e => (Rejection.trespass e).cost == .strike .ownership | _ => false
#guard match confine alphaBranch [] (admitted .worker .submit [.other ["crates", "alpha", "lib.rs"]]) with
  | .ok _ => true | _ => false

-- 6. elaborate
/-- Oracles that fail on every tree (spec §9, architect-v3). -/
def failingOracles : Spec.Oracles where
  arch _ := .error "bad"
  plan _ := .error "bad"
  arch_local _ := rfl
  plan_local _ := rfl
  plan_needs_arch _ _ _ := ⟨"bad", rfl⟩

/-- Oracles that pass on every tree (spec §9, architect-v3). -/
def passingOracles : Spec.Oracles where
  arch _ := .ok default
  plan _ := .ok {}
  arch_local _ := rfl
  plan_local _ := rfl
  plan_needs_arch _ _ h := nomatch h

/-- A planner's confined transition that changes nothing (spec §9). -/
def confined (t : Transition) : Confined := ⟨admitted .planner t []⟩

#guard match elaborate failingOracles [] (confined .trim) with
  | .error (.architecture "bad") => true | _ => false
#guard match elaborate passingOracles [.task "alpha"] (confined (.plan { name := "alpha" })) with
  | .error (.nameTaken _) => true | _ => false
#guard match elaborate passingOracles [] (confined (.plan { name := "alpha" })) with
  | .ok _ => true | _ => false

-- 7. weigh
/-- An elaborated transition with an empty manifest and plan (spec §9). -/
def elaborated (t : Transition) : Elaborated := ⟨confined t, default, {}⟩

#guard match weigh {} (elaborated .post) with
  | .error .passes => true | _ => false
#guard match weigh { runSetFailing := ["c"], failingOnMain := ["c"] } (elaborated .submit) with
  | .error (.mainFailsToo ["c"]) => true | _ => false
#guard match weigh { runSetFailing := ["c"] } (elaborated .trim) with
  | .error e => (Rejection.counterevidence .trimmedRunSetPasses e).cost == .strike .accept
  | _ => false
#guard match weigh { overBudgetMs := some 400 } (elaborated .submit) with
  | .error (.slow 400) => true | _ => false
#guard match weigh { runSetFailing := ["new_test"] } (elaborated .sendBack) with
  | .ok w => w.toFix == ["new_test"] | _ => false
#guard (Transition.claim (some (.flakyFix ⟨"alpha", "", "", [], [], ""⟩ default [] [] []))
  .post) == .flakeReproduces
#guard (Transition.claim (some (.spike ⟨"alpha", "", "", [], [], ""⟩)) .submit) == .claimsHold

-- 8. land
/-- A merger onto `main` `m1`, from `base`, whose merge fails `failing`
(spec §11). -/
def merger (base : Revision) (failing : List String) (conflicts : Bool := false) : Merger where
  main := "m1"
  base := base
  merge _ _ := if conflicts then .conflict ["a.rs"] else .onto "x"
  failing _ := failing

/-- An accept, weighed (spec §11). -/
def acceptedAlpha : Weighed := ⟨elaborated .accept, []⟩

#guard match land (merger "m1" []) acceptedAlpha with | .onMain "x" => true | _ => false
#guard match land (merger "m1" [] true) acceptedAlpha with
  | .conflict ["a.rs"] "m1" => true | _ => false
#guard match land (merger "m0" ["c"]) acceptedAlpha with
  | .brokenByMain _ => true | _ => false
#guard match land (merger "m1" ["c"]) acceptedAlpha with
  | l@(.brokenByTask _) => l.strike? == some .accept && l.kernelStrike? == some .suite
  | _ => false

-- The whole path: a worker's passing submission is taken.
/-- What the stages read for a worker's submission on `alpha` (spec §9). -/
def submitFacts : Facts where
  git := { facts true false [] with changed := [.other ["crates", "alpha", "lib.rs"]] }
  standing := ⟨.serving work, []⟩
  branch := alphaBranch
  oracles := passingOracles
  merger := merger "m1" []

#guard match judge "refs/incoming/worker/alpha" submitFacts with
  | .taken w => (w.transition matches .submit) | _ => false
#guard match judge "refs/incoming/worker/alpha" { submitFacts with results := { runSetFailing := ["c"] } } with
  | .rejected _ (.strike .suite) => true | _ => false
#guard match judge "refs/notes/dashboard" submitFacts with | .ignored => true | _ => false

end Staged
