import Agents.Planner
import Agents.Architect
import Agents.Foreman
import Agents.Worker
import Staged.Rejection

/-!
The hub of one goal (decision 12). Every event of the loop is a commit to
the hub, pushed by one role; the log holds them newest first. Each push is
one git commit, named by its own revision: a commit that carries work (a
design, a post, a submission) is that work, and any other is a marker, an
empty commit whose subject names it. The player is the hub's sole
writer: what it does, the checks and the merges, is the effect a legal
commit has on the hub, read through the oracles (`Oracles`). Git is how the
log is stored: the codec (`Codec.lean`) writes a log as refs and commits of
the git layer (`Player.lean`) and reads it back.

The hub's status is a function of the log: `status l` folds each commit's
effect into where the goal stands, the architect's answers, `main`, the
goal's branch tip, and the counters. Every push the hub takes
sits on the goal's branch and moves its tip: `main` until the plan, the
task's branch from the plan on. So the planner's question and abandon and
the architect's same are markers on `main`, and `main` moves with them.
A commit is legal when its author may make it at the status of the log
before it (`Allowed`): the role that pushes it, a design on `main`, a trim
on the goal's branch, a resolution of the recorded merge, a continuation of
the same task. Its effect then reads the oracles
through two stages of the staged verification (`Staged.lean`): `confine`,
a commit outside its author's paths (`owns`, a `Staged.Trespass`), and
`weigh`, a post whose tests pass, a submission that fails the checks and
a send-back whose test passes (`failing`, a `Staged.Counterevidence`).
`Commit.rejection` is what they find, and `Commit.refusal` the strike it
costs, through `Staged.Rejection.cost`. A landing merges onto `main`
through `merge`; a proposal passes `archOk` or is refused with the
rejection `confine` or `elaborate` gives. Past a limit, the effect is the
stop. `Hub Legal l` is a legal log: each commit is legal at the log before
it. Each role's state is a view of it (`Agents/Views.lean`).
-/
namespace HubLog
open Kernel

/-- What merging a revision onto `main` gives: the merge commit, or the
paths in conflict. -/
inductive Merge
  | onto (merge : Revision)
  | conflict (paths : List String)

/-- A commit to the hub of one goal: what it asks of the hub. The
revision is the push's own (`Push.rev`): for a commit that carries work, the
work; for a marker, the empty commit.

Open: readers asked to rename `HubLog.Commit` → `Transition` (as
`Staged.Transition` reads it) and `drop` → `retire`. -/
inductive Commit
  -- the planner's
  /-- A marker on `main` that names a need to the architect. -/
  | ask (what : String)
  /-- The task's first commit: it declares the task. -/
  | plan (p : Plan)
  /-- A marker on `main`. -/
  | abandon (why : String)
  /-- A marker that lands the tip the hub holds: the work the foreman
  recommends, or its trim. -/
  | accept
  /-- Drops the checks the foreman names. -/
  | trim
  /-- Declares the task again, revised. -/
  | continue (p : Plan)
  /-- The planner's resolution of a conflict: a merge of the recorded `main`
  into the tip, which then lands. -/
  | resolve
  | drop (why : String)
  -- the architect's
  /-- A design: a commit on `main`. -/
  | propose
  /-- Architecture stays; a marker on `main`. -/
  | same
  -- the foreman's
  /-- The prompt and the failing tests. -/
  | post
  | unsure (why : String)
  /-- A note on the submission, with a new failing test. -/
  | sendBack
  | recommend (trim : List String)
  | reply
  -- the worker's
  | submit
  | contest (test why : String)
  deriving Repr, DecidableEq

def Commit.author : Commit → Role
  | .ask _ | .plan _ | .abandon _ | .accept | .trim | .continue _ | .resolve
  | .drop _ => .planner
  | .propose | .same => .architect
  | .post | .unsure _ | .sendBack | .recommend _ | .reply => .foreman
  | .submit | .contest .. => .worker

/-- A commit as it reaches the hub: pushed by `role`, on a ref of its own
as the git commit `rev`. -/
structure Push where
  role : Role
  rev : Revision
  commit : Commit
  deriving Repr, DecidableEq

/-- The log, newest first. -/
abbrev Log := List Push

/-- What the hub reads a commit through. `base`: `main` when the goal
starts. `parents rev`: the commits `rev` sits on, as git records them. `checks rev`: the
checks at `rev`, the list a task posted at `rev` is weighed against. `failing
rev`: which of those checks fail at `rev`. `merge main rev`: merging `rev` onto
`main`. `archOk rev`: the architect's design at `rev` passes `confine`
and `elaborate`, or the
rejection they give. `owns r rev`: how `rev`, pushed by `r`, leaves `r`'s
paths, if it does: `confine`'s `Staged.Trespass` over `Staged.writers`
, whose cost is the worker's `pins`
and `scope` and the others' `ownership`. `certification rev`: the job
certification the hub stores with the submission `rev`, if any. Open: these path rules become
rules over the tree when the hub log's oracles meet the git layer's. -/
structure Oracles where
  base : Revision
  parents : Revision → List Revision
  failing : Revision → List String
  merge : Revision → Revision → Merge
  archOk : Revision → Except Staged.Rejection Unit
  owns : Role → Revision → Option Staged.Trespass
  checks : Revision → List String := fun _ => []
  certification : Revision → Option Worker.JobCertification := fun _ => none

/-- The hub's limits; `strikes` is the roadmap's `[limits.strikes]`. Open:
`continues`, `conflicts`, `proposals` and `needs` have no roadmap key yet. -/
structure Limits where
  /-- Send-backs allowed per task. -/
  reviewRounds : Nat := 2
  /-- Contests allowed per task. -/
  contestRounds : Nat := 2
  /-- A strike at its reason's count stops the task. -/
  strikes : Dashboard.StrikeLimits := {}
  /-- Orders to continue allowed per task. -/
  continues : Nat := 2
  /-- Merge conflicts allowed per task. -/
  conflicts : Nat := 2
  /-- Proposals judged per architect question. -/
  proposals : Nat := 3
  /-- Questions to the architect per goal.

  Open: readers asked to rename `needs`, which clashes with "asks". -/
  needs : Nat := 2

/-- The strike limit of reason `r`. -/
def Limits.strike (lim : Limits) : Reason → Nat
  | .ownership => lim.strikes.ownership
  | .pins => lim.strikes.pins
  | .scope => lim.strikes.scope
  | .post => lim.strikes.post
  | .review => lim.strikes.review
  | .suite => lim.strikes.suite

/-- A legal log: each commit is legal at the log before it. -/
inductive Hub (Legal : Log → Push → Type) : Log → Type
  | empty : Hub Legal []
  | commit {l c} : Hub Legal l → Legal l c → Hub Legal (c :: l)

def Hub.length {Legal : Log → Push → Type} : {l : Log} → Hub Legal l → Nat
  | _, .empty => 0
  | _, .commit h _ => h.length + 1

/-- A role's view along a legal log: a view `v` of each log, and the role's
part `R` in each commit, give a run of parts from the empty log's view to
the log's. This is the projection; that `part` type-checks is the check. -/
def Hub.project {Legal : Log → Push → Type} {V : Type} (v : Log → V) (R : V → V → Type)
    (part : ∀ {l c}, Hub Legal l → Legal l c → R (v l) (v (c :: l))) :
    {l : Log} → Hub Legal l → Run R (v []) (v l)
  | _, .empty => .stay
  | _, .commit h lg => (Hub.project v R part h).snoc (part h lg)

/-- The worker's move a foreman ask answers. -/
def _root_.Foreman.Ask.held : Foreman.Ask → Worker.Move
  | .review _ _ => .submit
  | .contest _ t w => .contest t w

/-- A task's work on the hub: the worker's job, and the round of the
foreman's post. -/
structure Work where
  job : Worker.Job
  postedAt : Nat

def Work.assignment (w : Work) : Foreman.Assignment := ⟨w.job.plan, w.postedAt⟩

/-- The work after a note that makes `fl` fail. -/
def Work.sentBack (w : Work) (note : Revision) (fl : List String) : Work :=
  { w with job := { w.job with failing := fl, notes := w.job.notes ++ [note] } }

def Work.replied (w : Work) (rev : Revision) : Work :=
  { w with job := { w.job with notes := w.job.notes ++ [rev] } }

/-- The work after its landing onto `m` broke `fl`: it builds on `m`. -/
def Work.merged (w : Work) (m : Revision) (fl : List String) : Work :=
  { w with job := { w.job with base := m, failing := fl } }

/-- A worker's move the hub holds, with its work: the worker waits on it. -/
abbrev Held := Option (Work × Worker.Move)

def notesOf : Held → List Revision
  | some (w, _) => w.job.notes
  | none => []

/-- Where the goal stands on the hub. -/
inductive Phase
  /-- Goal in hand; architect has yet to settle. The start. -/
  | awaiting
  /-- Architect settled `s` with `ok`; the planner may plan. -/
  | settled (s : Architect.Settle) (ok : Architect.Settle.Ok s)
  /-- The architect designs `what`; `prior` is an unlocking settle already
  in hand. -/
  | designing (what : String) (prior : Option Architect.Settle.Unlocked)
  /-- An end. -/
  | abandoned (why : String)
  /-- The foreman posts for `p`. -/
  | posting (p : Plan) (held : Held)
  /-- The worker builds. -/
  | serving (w : Work)
  /-- The foreman owes the answer to `k`. -/
  | asking (w : Work) (k : Foreman.Ask)
  /-- The planner decides on the recommendation for `sub`; `tip` is what
  an accept lands: `sub`'s revision, or the trim on it. -/
  | deciding (w : Work) (trim : List String) (tip : Revision) (sub : Worker.JobCertification)
  /-- The planner decides on the foreman's doubt. -/
  | doubting (a : Foreman.Assignment) (why : String) (held : Held)
  /-- Stopped for `cause`; `worker` tells whether a worker was there. -/
  | stopping (a : Foreman.Assignment) (prompt : Revision) (cause : Cause) (worker : Bool)
  /-- The planner resolves a conflict on `paths`: merging `tip` onto
  `onto`, the `main` it was recorded against. The worker waits
  on `sub`. -/
  | resolving (w : Work) (paths : List String) (sub : Worker.JobCertification)
      (tip onto : Revision)
  /-- On `main`. An end. -/
  | landed (p : Plan)
  /-- Dropped for `cause`; `worker` holds the worker's end cause. An end. -/
  | dropped (p : Plan) (cause : Cause) (why : String) (worker : Option Cause)

def Phase.awaitsPlanner : Phase → Bool
  | .deciding .. | .doubting .. | .stopping .. | .resolving .. => true
  | .awaiting | .settled .. | .designing .. | .abandoned _ | .posting .. | .serving _ | .asking ..
  | .landed _ | .dropped .. => false

/-- The ends: no commit is legal there. -/
def Phase.final : Phase → Bool
  | .abandoned _ | .landed _ | .dropped .. => true
  | .awaiting | .settled .. | .designing .. | .posting .. | .serving _ | .asking .. | .deciding ..
  | .doubting .. | .stopping .. | .resolving .. => false

/-- The stop of work `w` for `c`. -/
def Work.stop (w : Work) (c : Cause) : Phase := .stopping w.assignment w.job.prompt c true

/-- The `main` the work on the hub builds on; `m` where no work is out. -/
def Phase.base (m : Revision) : Phase → Revision
  | .serving w | .asking w _ | .deciding w .. | .resolving w .. => w.job.base
  | .awaiting | .settled .. | .designing .. | .abandoned _ | .posting .. | .doubting ..
  | .stopping .. | .landed _ | .dropped .. => m

/-- Whose turn it is: the one role that may push. The ends have none. -/
def Phase.turn : Phase → Option Role
  | .awaiting | .settled .. | .deciding .. | .doubting .. | .stopping .. | .resolving .. =>
      some .planner
  | .designing .. => some .architect
  | .posting .. | .asking .. => some .foreman
  | .serving _ => some .worker
  | .abandoned _ | .landed _ | .dropped .. => none

/-- Strikes, one counter per reason. They never reset. -/
structure Strikes where
  ownership : Nat := 0
  pins : Nat := 0
  scope : Nat := 0
  post : Nat := 0
  review : Nat := 0
  suite : Nat := 0

def Strikes.get (k : Strikes) : Reason → Nat
  | .ownership => k.ownership
  | .pins => k.pins
  | .scope => k.scope
  | .post => k.post
  | .review => k.review
  | .suite => k.suite

/-- One more strike for `r`. -/
def Strikes.add (k : Strikes) : Reason → Strikes
  | .ownership => { k with ownership := k.ownership + 1 }
  | .pins => { k with pins := k.pins + 1 }
  | .scope => { k with scope := k.scope + 1 }
  | .post => { k with post := k.post + 1 }
  | .review => { k with review := k.review + 1 }
  | .suite => { k with suite := k.suite + 1 }

/-- What a goal has spent: each a count of commits in the log. -/
structure Spent where
  /-- Questions asked. -/
  needs : Nat := 0
  /-- Proposals refused since the last question. -/
  refusals : Nat := 0
  /-- Send-backs whose test fails: the round. -/
  rounds : Nat := 0
  contests : Nat := 0
  strikes : Strikes := {}
  continues : Nat := 0
  conflicts : Nat := 0

/-- The hub's status: where the goal stands, the architect's answers
(oldest first), `main`, the goal's branch tip, and what the goal has spent.
`head` is `main` until the plan, and the task's branch tip from the plan
on: the commit the next push sits on. -/
structure Status where
  phase : Phase := .awaiting
  answers : List Planner.Consult := []
  main : Revision
  head : Revision
  spent : Spent := {}

variable (lim : Limits) (o : Oracles)

/-- What the hub finds wrong with commit `c` at revision `rev`, if anything
: `confine` first, its author's paths (`owns`),
then `weigh`, its claim against the checks (`failing`). -/
def Commit.rejection (rev : Revision) : Commit → Option Staged.Rejection
  | .post => match o.owns .foreman rev with
    | some t => some (.trespass t)
    | none =>
      if o.failing rev = [] then some (.counterevidence .taskCheckFails .passes) else none
  | .submit => match o.owns .worker rev with
    | some t => some (.trespass t)
    | none =>
      if o.failing rev = [] then none
      else some (.counterevidence .checksPass (.fails (o.failing rev)))
  | .sendBack => match o.owns .foreman rev with
    | some t => some (.trespass t)
    | none => if o.failing rev = [] then some (.counterevidence .checksFail .passes) else none
  | .reply => (o.owns .foreman rev).map .trespass
  | .ask _ | .plan _ | .abandon _ | .accept | .trim | .continue _ | .resolve | .drop _
  | .propose | .same | .unsure _ | .recommend _ | .contest .. => none

/-- The strike the hub counts for commit `c` at `rev`, if refused: its rejection's cost (`Staged.Rejection.kernelStrike?`). The four
commits that run `confine` and `weigh` are the ones refused. -/
def Commit.refusal (rev : Revision) (c : Commit) : Option Reason :=
  match c with
  | .post | .submit | .sendBack | .reply =>
    (c.rejection o rev).bind Staged.Rejection.kernelStrike?
  | .ask _ | .plan _ | .abandon _ | .accept | .trim | .continue _ | .resolve | .drop _
  | .propose | .same | .unsure _ | .recommend _ | .contest .. => none

/-- Every rejection the hub finds costs a strike it counts: the
stages lose no refusal on the way to `Kernel.Reason`. -/
theorem Commit.refusal_of_rejection (rev : Revision) (c : Commit)
    (h : (c.rejection o rev).isSome) : (c.refusal o rev).isSome := by
  cases c <;> simp only [Commit.rejection, Commit.refusal] at h ⊢
  all_goals first
    | (cases ho : o.owns _ _ with
        | some t => simpa [ho, Option.bind] using Staged.Trespass.kernelStrike t
        | none => simp only [ho, Option.map] at h ⊢; (try split) <;> simp_all <;> rfl)
    | simp at h

/-- What landing `rev`, built on `base`, onto `main` `m` spends: failing
checks are a strike when `main` held still, and free when `main` brought
them in.

Open: a broken landing strikes `suite` here, `accept`. -/
def Spent.land (s : Spent) (base m rev : Revision) : Spent :=
  match o.merge m rev with
  | .onto m' =>
    if o.failing m' = [] then s
    else if base = m then { s with strikes := s.strikes.add .suite } else s
  | .conflict _ => { s with conflicts := s.conflicts + 1 }

/-- What a landing at phase `ph` merges onto `main`: the tip the planner
accepts, or `rev`, the resolution. -/
def Phase.landing (rev : Revision) : Phase → Revision
  | .deciding _ _ tip _ => tip
  | .awaiting | .settled .. | .designing .. | .abandoned _ | .posting .. | .serving _ | .asking ..
  | .doubting .. | .stopping .. | .resolving .. | .landed _ | .dropped .. => rev

/-- What a push the hub takes at phase `ph` spends, at `main` `m`. -/
def Spent.spend (s : Spent) (ph : Phase) (m : Revision) (p : Push) : Spent :=
  match p.commit with
  | .ask _ => { s with needs := s.needs + 1, refusals := 0 }
  | .propose => match o.archOk p.rev with
    | .ok _ => s
    | .error _ => { s with refusals := s.refusals + 1 }
  | .contest .. => { s with contests := s.contests + 1 }
  | .sendBack => { s with rounds := s.rounds + 1 }
  | .continue _ => { s with continues := s.continues + 1 }
  | .accept | .resolve => s.land o (ph.base m) m (ph.landing p.rev)
  | .plan _ | .abandon _ | .trim | .drop _ | .same | .post | .unsure _ | .recommend _
  | .reply | .submit => s

/-- What a push spends at phase `ph`, at `main` `m`: a strike if
refused. -/
def Spent.add (s : Spent) (ph : Phase) (m : Revision) (p : Push) : Spent :=
  match p.commit.refusal o p.rev with
  | some r => { s with strikes := s.strikes.add r }
  | none => s.spend o ph m p

/-- A strike for `r`: `stay` while strikes are left, else `stop`. -/
def strike (s : Spent) (r : Reason) (stay stop : Phase) : Phase :=
  if s.strikes.get r + 1 < lim.strike r then stay else stop

/-- Landing `tip` onto `main` `m` for work `w`, whose worker waits on `sub`:
on `main`; failing checks send the worker back on `m` with what broke; or
a conflict recorded against `m`. Failing checks are a strike when `main`
held still since the work's base, and free when `main` brought them in.

Open: a broken landing strikes `suite` here, `accept`. -/
def land (s : Spent) (m : Revision) (w : Work) (sub : Worker.JobCertification)
    (tip : Revision) : Phase :=
  match o.merge m tip with
  | .onto m' =>
    if o.failing m' = [] then .landed w.job.plan
    else if w.job.base = m then
      strike lim s .suite (.serving (w.merged m (o.failing m'))) (w.stop (.strikes .suite))
    else .serving (w.merged m (o.failing m'))
  | .conflict paths =>
    if s.conflicts + 1 ≤ lim.conflicts then .resolving w paths sub tip m
    else w.stop .conflicts

/-- A push's effect on the phase, at `main` `m`. Each phase names the
commits it takes; any other leaves it as it is, and `Allowed` admits none. -/
def Phase.next (s : Spent) (m : Revision) (ph : Phase) (p : Push) : Phase :=
  match ph, p.commit with
  | .awaiting, .ask what => .designing what none
  | .awaiting, .abandon why => .abandoned why
  | .awaiting, _ => .awaiting
  | .settled s ok, .ask what => .designing what (some ⟨s, ok⟩)
  | .settled .., .plan pl => .posting pl none
  | .settled .., .abandon why => .abandoned why
  | .settled s ok, _ => .settled s ok
  | .designing what prior, .propose => match o.archOk p.rev with
    | .ok _ => .settled (.changed p.rev) .changed
    | .error _ =>
      if s.refusals + 1 < lim.proposals then .designing what prior
      else match prior with
        | none => .awaiting
        | some u => .settled u.settle u.ok
  | .designing _ _, .same => .settled .same .same
  | .designing what prior, _ => .designing what prior
  | .abandoned why, _ => .abandoned why
  | .posting pl h, .post => match Commit.refusal o p.rev .post with
    | some r =>
      strike lim s r (.posting pl h) (.stopping ⟨pl, s.rounds⟩ p.rev (.strikes r) h.isSome)
    | none => .serving ⟨⟨pl, p.rev, m, o.failing p.rev, notesOf h, o.checks p.rev⟩, s.rounds⟩
  | .posting pl h, .unsure why => .doubting ⟨pl, s.rounds⟩ why h
  | .posting pl h, _ => .posting pl h
  | .serving w, .submit => match o.certification p.rev with
    | none => .serving w
    | some c => match Commit.refusal o p.rev .submit with
      | some r => strike lim s r (.serving w) (w.stop (.strikes r))
      | none => .asking w (.review s.rounds c)
  | .serving w, .contest t why =>
    if s.contests + 1 ≤ lim.contestRounds then .asking w (.contest s.rounds t why)
    else w.stop .contestRounds
  | .serving w, _ => .serving w
  | .asking w (.review n sub), .sendBack => match Commit.refusal o p.rev .sendBack with
    | some r => strike lim s r (.asking w (.review n sub)) (w.stop (.strikes r))
    | none =>
      if s.rounds + 1 ≤ lim.reviewRounds then .serving (w.sentBack p.rev (o.failing p.rev))
      else w.stop .reviewRounds
  | .asking w (.review _ sub), .recommend t => .deciding w t sub.rev sub
  | .asking w (.contest n t why), .reply => match Commit.refusal o p.rev .reply with
    | some r => strike lim s r (.asking w (.contest n t why)) (w.stop (.strikes r))
    | none => .serving (w.replied p.rev)
  | .asking w k, .unsure why => .doubting w.assignment why (some (w, k.held))
  | .asking w k, _ => .asking w k
  | .deciding w _ _ sub, .trim => .deciding w [] p.rev sub
  | .deciding w _ tip sub, .accept => land lim o s m w sub tip
  | .deciding w .., .drop why => .dropped w.job.plan .retired why (some .retired)
  | .deciding w t tip sub, _ => .deciding w t tip sub
  | .doubting _ _ h, .continue pl => .posting pl h
  | .doubting a _ h, .drop why => .dropped a.plan .retired why (h.map fun _ => .retired)
  | .doubting a why h, _ => .doubting a why h
  | .stopping a _ c wk, .drop why => .dropped a.plan c why (if wk then some c else none)
  | .stopping a pr c wk, _ => .stopping a pr c wk
  | .resolving w _ sub _ _, .resolve => land lim o s m w sub p.rev
  | .resolving w .., .drop why => .dropped w.job.plan .retired why (some .retired)
  | .resolving w paths sub tip onto, _ => .resolving w paths sub tip onto
  | .landed pl, _ => .landed pl
  | .dropped pl c why wc, _ => .dropped pl c why wc

/-- The architect consult a push closes, if any. -/
def answer? (s : Spent) (ph : Phase) (p : Push) : Option Planner.Consult :=
  match ph, p.commit with
  | .designing what _, .propose => match o.archOk p.rev with
    | .ok _ => some ⟨what, .changed p.rev⟩
    | .error r => if s.refusals + 1 < lim.proposals then none else some ⟨what, .refused r⟩
  | .designing what _, .same => some ⟨what, .same⟩
  | .designing .., _ => none
  | .awaiting, _ | .settled .., _ | .abandoned _, _ | .posting .., _ | .serving _, _ | .asking .., _
  | .deciding .., _ | .doubting .., _ | .stopping .., _ | .resolving .., _ | .landed _, _
  | .dropped .., _ => none

/-- Where `main` moves with a push at phase `ph`, at `main` `m`: to a
marker on `main`, to a design the hub takes, or to a landing's merge. -/
def Push.main? (ph : Phase) (m : Revision) (p : Push) : Option Revision :=
  match p.commit with
  | .ask _ | .abandon _ | .same => some p.rev
  | .propose => match o.archOk p.rev with
    | .ok _ => some p.rev
    | .error _ => none
  | .accept | .resolve => match o.merge m (ph.landing p.rev) with
    | .onto m' => if o.failing m' = [] then some m' else none
    | .conflict _ => none
  | .plan _ | .trim | .continue _ | .drop _ | .post | .unsure _ | .sendBack | .recommend _
  | .reply | .submit | .contest .. => none

/-- Whether the hub takes push `p` onto the goal's branch: a refused commit
and a refused design go to the rejected ledger instead. -/
def Push.taken (p : Push) : Bool :=
  match p.commit with
  | .propose => match o.archOk p.rev with
    | .ok _ => true
    | .error _ => false
  | _ => (p.commit.refusal o p.rev).isNone

def Status.next (st : Status) (p : Push) : Status where
  phase := st.phase.next lim o st.spent st.main p
  answers := match answer? lim o st.spent st.phase p with
    | some a => st.answers ++ [a]
    | none => st.answers
  main := (p.main? o st.phase st.main).getD st.main
  head := if p.taken o then p.rev else st.head
  spent := st.spent.add o st.phase st.main p

/-- The status of a log. -/
def status : Log → Status
  | [] => { main := o.base, head := o.base }
  | p :: l => (status l).next lim o p

/-- Who may push what, where the goal stands, at `main` `m` with the goal's
branch at `hd`. Each push is the git commit `rev`. `plan` needs a settle
phase (architect always speaks). -/
inductive Allowed : Phase → Spent → Revision → Revision → Push → Type
  | ask {s m hd} (rev : Revision) (what : String) (h : s.needs + 1 ≤ lim.needs) :
      Allowed .awaiting s m hd ⟨.planner, rev, .ask what⟩
  | askAgain {settle ok s m hd} (rev : Revision) (what : String) (h : s.needs + 1 ≤ lim.needs) :
      Allowed (.settled settle ok) s m hd ⟨.planner, rev, .ask what⟩
  | plan {settle ok s m hd} (rev : Revision) (p : Plan) :
      Allowed (.settled settle ok) s m hd ⟨.planner, rev, .plan p⟩
  | abandon {s m hd} (rev : Revision) (why : String) :
      Allowed .awaiting s m hd ⟨.planner, rev, .abandon why⟩
  | abandonSettled {settle ok s m hd} (rev : Revision) (why : String) :
      Allowed (.settled settle ok) s m hd ⟨.planner, rev, .abandon why⟩
  /-- A design is a commit on `main`. -/
  | propose {what prior s m hd} (rev : Revision) (h : o.parents rev = [m]) :
      Allowed (.designing what prior) s m hd ⟨.architect, rev, .propose⟩
  | same {what prior s m hd} (rev : Revision) :
      Allowed (.designing what prior) s m hd ⟨.architect, rev, .same⟩
  | post {p h s m hd} (rev : Revision) : Allowed (.posting p h) s m hd ⟨.foreman, rev, .post⟩
  | postUnsure {p h s m hd} (rev : Revision) (why : String) :
      Allowed (.posting p h) s m hd ⟨.foreman, rev, .unsure why⟩
  /-- The tip is admitted when the player has minted a matching job
  certification into the oracle: on this revision, on the job's checks. -/
  | submit {w s m hd c} (rev : Revision) (hc : o.certification rev = some c) (hr : c.rev = rev)
      (hs : c.checks = w.job.checks) : Allowed (.serving w) s m hd ⟨.worker, rev, .submit⟩
  | contest {w s m hd} (rev : Revision) (t why : String) :
      Allowed (.serving w) s m hd ⟨.worker, rev, .contest t why⟩
  | sendBack {w n sub s m hd} (rev : Revision) :
      Allowed (.asking w (.review n sub)) s m hd ⟨.foreman, rev, .sendBack⟩
  | recommend {w n sub s m hd} (rev : Revision) (t : List String) :
      Allowed (.asking w (.review n sub)) s m hd ⟨.foreman, rev, .recommend t⟩
  | reply {w n t why s m hd} (rev : Revision) :
      Allowed (.asking w (.contest n t why)) s m hd ⟨.foreman, rev, .reply⟩
  | askUnsure {w k s m hd} (rev : Revision) (why : String) :
      Allowed (.asking w k) s m hd ⟨.foreman, rev, .unsure why⟩
  /-- The planner's trim sits on the goal's branch, stays in its paths and
  passes the checks. -/
  | trim {w t tip sub s m hd} (rev : Revision) (ht : t ≠ []) (hp : o.failing rev = [])
      (hparent : o.parents rev = [hd]) (ho : o.owns .planner rev = none) :
      Allowed (.deciding w t tip sub) s m hd ⟨.planner, rev, .trim⟩
  /-- The planner lands the tip the hub holds. -/
  | accept {w t tip sub s m hd} (rev : Revision) :
      Allowed (.deciding w t tip sub) s m hd ⟨.planner, rev, .accept⟩
  /-- The same task goes on, with a revised plan. -/
  | continue {a why h s m hd} (rev : Revision) (p : Plan) (hs : p.name = a.plan.name)
      (hl : s.continues + 1 ≤ lim.continues) :
      Allowed (.doubting a why h) s m hd ⟨.planner, rev, .continue p⟩
  /-- The resolution merges exactly the recorded `main` into the goal's
  branch, and stays in its paths. -/
  | resolve {w paths sub tip onto s m hd} (rev : Revision) (h : o.parents rev = [hd, onto])
      (ho : o.owns .planner rev = none) :
      Allowed (.resolving w paths sub tip onto) s m hd ⟨.planner, rev, .resolve⟩
  | drop {ph s m hd} (rev : Revision) (why : String) (h : ph.awaitsPlanner = true) :
      Allowed ph s m hd ⟨.planner, rev, .drop why⟩

/-- A push is legal when its author may make it at the log before it. -/
abbrev Legal (l : Log) (p : Push) : Type :=
  Allowed lim o (status lim o l).phase (status lim o l).spent (status lim o l).main
    (status lim o l).head p

/-- The legal logs of one goal. -/
abbrev Goal := Hub (Legal lim o)

/-- Every legal push comes from its commit's author. -/
theorem Allowed.author (h : Allowed lim o ph s m hd p) : p.role = p.commit.author := by
  cases h <;> rfl

/-- Every legal push comes from the role whose turn it is. -/
theorem Allowed.turn (h : Allowed lim o ph s m hd p) : ph.turn = some p.role := by
  cases h with
  | drop rev why h => cases ph <;> simp_all [Phase.awaitsPlanner, Phase.turn]
  | _ => rfl

-- Progress -------------------------------------------------------------------

/-- Every phase short of an end admits a push. -/
def Phase.move {s m hd} : (ph : Phase) → ph.final = false →
    (p : Push) × Allowed lim o ph s m hd p
  | .awaiting, _ => ⟨_, .abandon "" ""⟩
  | .settled .., _ => ⟨_, .abandonSettled "" ""⟩
  | .designing .., _ => ⟨_, .same ""⟩
  | .posting .., _ => ⟨_, .postUnsure "" ""⟩
  | .serving _, _ => ⟨_, .contest "" "" ""⟩
  | .asking .., _ => ⟨_, .askUnsure "" ""⟩
  | .deciding .., _ => ⟨_, .accept ""⟩
  | .doubting .., _ => ⟨_, .drop "" "" rfl⟩
  | .stopping .., _ => ⟨_, .drop "" "" rfl⟩
  | .resolving .., _ => ⟨_, .drop "" "" rfl⟩
  | .abandoned _, h | .landed _, h | .dropped .., h => nomatch h

/-- A legal log that admits no push is at an end. With `Hub.bounded`
every goal reaches an end. -/
theorem Hub.ends {l : Log} (h : ∀ p, Legal lim o l p → False) :
    (status lim o l).phase.final = true := by
  cases hf : (status lim o l).phase.final
  · exact (h _ (Phase.move lim o _ hf).2).elim
  · rfl

-- What every legal log keeps -------------------------------------------------

/-- The phases with no worker. -/
def Phase.workerless : Phase → Bool
  | .awaiting | .settled .. | .designing .. | .abandoned _ => true
  | .posting _ h | .doubting _ _ h => h.isNone
  | .stopping _ _ _ wk => !wk
  | .dropped _ _ _ wc => wc.isNone
  | .serving _ | .asking .. | .deciding .. | .resolving .. | .landed _ => false

/-- No worker, no round; and the work builds on `main`. Within one goal
`main` holds still while work is out, so every broken landing is a
strike: the free one waits for other goals to land. -/
structure Ok (ph : Phase) (s : Spent) (m : Revision) : Prop where
  rounds : ph.workerless = true → s.rounds = 0
  base : ph.base m = m

theorem allowed_rounds (h : Allowed lim o ph s m hd p)
    (ok : ph.workerless = true → s.rounds = 0) :
    (ph.next lim o s m p).workerless = true → (s.add o ph m p).rounds = 0 := by
  intro hw
  cases h with
  | drop rev why hd =>
    cases ph with
    | doubting a w held =>
      cases held <;> simp_all [Phase.next, Spent.add, Spent.spend, Commit.refusal,
        Phase.workerless]
    | stopping a pr c wk =>
      cases wk <;> simp_all [Phase.next, Spent.add, Spent.spend, Commit.refusal,
        Phase.workerless]
    | _ => simp_all [Phase.next, Phase.workerless, Phase.awaitsPlanner]
  | _ =>
    simp only [Phase.next, Spent.add, Spent.spend, land, Spent.land, strike, Work.stop]
      at hw ⊢ <;>
      (repeat' split at hw) <;> (repeat' split) <;> simp_all [Phase.workerless]

theorem allowed_base (h : Allowed lim o ph s m hd p) (ok : ph.base m = m) :
    (ph.next lim o s m p).base ((p.main? o ph m).getD m) = (p.main? o ph m).getD m := by
  cases h with
  | drop rev why hd => cases ph <;> simp_all [Phase.awaitsPlanner, Phase.next, Phase.base]
  | _ =>
    simp only [Phase.next, Push.main?, Phase.landing, land, strike, Work.stop, Work.merged]
      at ok ⊢ <;>
      (repeat' split) <;> simp_all [Phase.base, Work.sentBack, Work.replied]

theorem allowed_ok (h : Allowed lim o ph s m hd p) (ok : Ok ph s m) :
    Ok (ph.next lim o s m p) (s.add o ph m p) ((p.main? o ph m).getD m) :=
  ⟨allowed_rounds lim o h ok.rounds, allowed_base lim o h ok.base⟩

theorem Hub.ok : {l : Log} → Goal lim o l →
    Ok (status lim o l).phase (status lim o l).spent (status lim o l).main
  | _, .empty => ⟨fun _ => rfl, rfl⟩
  | _, .commit h lg => allowed_ok lim o lg (Hub.ok h)

end HubLog
