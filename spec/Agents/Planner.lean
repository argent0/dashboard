import Agents.Machine
import Agents.Architect
import Staged.Rejection

/-!
The planner's work. It starts with something to plan: a goal, or a
dropped task to replan. Every plan waits on an architect `Settle` that
unlocks (`Settle.Ok`: `changed` or `same`). A closed consult stores the
full `Settle` (including `refused`); the planner escalates or asks again.
Then it commits a plan and decides on what the hub reports back.
-/
namespace Planner
open Kernel
open Architect (Settle)

/-- Something to plan. -/
inductive Goal
  | fromOperator (text : String)
  /-- A task that was dropped for `cause`, to plan again. The planner starts
  this machine from a `dropped` end it chooses to replan (`State.replan`);
  the operator may hand it one too. -/
  | replan (task : TaskName) (cause : Cause)

/-- One closed consult: the need and the architect's full `Settle`. -/
structure Consult where
  what : String
  settle : Settle

/-- How the architect answered a need. -/
abbrev Answer := Consult

/-- What the hub reports about a running plan. -/
inductive Advice
  /-- The foreman recommends acceptance; `trim` names the task checks it
  would drop from the suite. -/
  | recommend (trim : List String)
  /-- The foreman is unsure. -/
  | doubt (why : String)
  /-- The task stopped. -/
  | stopped (c : Cause)
  /-- Landing it hit a merge conflict on `paths`. -/
  | conflict (paths : List String)

/-- The cause a drop on this advice records: a stop keeps its own. -/
def Advice.cause : Advice → Cause
  | .stopped c => c
  | .recommend _ | .doubt _ | .conflict _ => .retired

/-- The planner's possible decisions on each advice. -/
inductive Decision : Advice → Type
  /-- Land `tip`, the work the foreman recommends (or its trim). -/
  | accept {t} : Decision (.recommend t)
  /-- Commit `rev`, which drops the checks of `t`; the hub runs the checks on it, and acceptance waits again. -/
  | trim {t} (rev : Revision) (h : t ≠ []) : Decision (.recommend t)
  /-- Continue with a revised plan. -/
  | continue {w} (p : Plan) : Decision (.doubt w)
  | resolve {paths} (merge : Revision) : Decision (.conflict paths)
  | drop {a} (why : String) : Decision a

/-- Advice the hub reports from the work; a conflict comes from landing. -/
def Advice.isReport : Advice → Bool
  | .conflict _ => false
  | .recommend _ | .doubt _ | .stopped _ => true

/-- The planner's live states. -/
inductive Live
  /-- Goal in hand; architect has yet to settle. The start, and after a
  limit with no prior settle. -/
  | awaiting (g : Goal)
  /-- Architect settled `s` with `ok`; may plan. `Ok` makes `refused`
  impossible here. -/
  | settled (g : Goal) (s : Settle) (ok : Settle.Ok s)
  /-- Asked the architect for `what`; `prior` is an unlocking settle already
  in hand. -/
  | designing (g : Goal) (what : String) (prior : Option Settle.Unlocked)
  /-- Plan `p` runs. -/
  | running (g : Goal) (p : Plan)
  /-- Advice `a` waits for a decision. -/
  | advised (g : Goal) (p : Plan) (a : Advice)
  /-- Accepted or resolved; the hub lands it. -/
  | landing (g : Goal) (p : Plan)

/-- The planner's ends. -/
inductive End
  /-- `p` is on `main`. -/
  | landed (p : Plan)
  /-- `p` was dropped for `c`, with why. -/
  | dropped (g : Goal) (p : Plan) (c : Cause) (why : String)
  /-- Given up before any plan ran, with why. -/
  | abandoned (g : Goal) (why : String)

abbrev State := At Live End
@[match_pattern] abbrev State.awaiting (g : Goal) : State := .live (.awaiting g)
@[match_pattern] abbrev State.settled (g : Goal) (s : Settle) (ok : Settle.Ok s) : State :=
  .live (.settled g s ok)
@[match_pattern] abbrev State.designing (g : Goal) (what : String)
    (prior : Option Settle.Unlocked) : State :=
  .live (.designing g what prior)
@[match_pattern] abbrev State.running (g : Goal) (p : Plan) : State := .live (.running g p)
@[match_pattern] abbrev State.advised (g : Goal) (p : Plan) (a : Advice) : State :=
  .live (.advised g p a)
@[match_pattern] abbrev State.landing (g : Goal) (p : Plan) : State := .live (.landing g p)
@[match_pattern] abbrev State.landed (p : Plan) : State := .done (.landed p)
@[match_pattern] abbrev State.dropped (g : Goal) (p : Plan) (c : Cause) (why : String) : State :=
  .done (.dropped g p c why)
@[match_pattern] abbrev State.abandoned (g : Goal) (why : String) : State :=
  .done (.abandoned g why)

def after (g : Goal) (p : Plan) : (a : Advice) → Decision a → State
  | _, .accept => .landing g p
  | _, .trim .. => .advised g p (.recommend [])
  | _, .continue p' => .running g p'
  | _, .resolve _ => .landing g p
  | a, .drop why => .dropped g p a.cause why

/-- The planner's legal transitions. -/
inductive Step : Live → State → Type
  | need {g} (what : String) : Step (.awaiting g) (.designing g what none)
  | needAgain {g s ok} (what : String) :
      Step (.settled g s ok) (.designing g what (some ⟨s, ok⟩))
  /-- Architect settled: architecture changed. -/
  | changed {g w prior} (rev : Revision) :
      Step (.designing g w prior) (.settled g (.changed rev) .changed)
  /-- Architect settled: architecture stays. -/
  | same {g w prior} : Step (.designing g w prior) (.settled g .same .same)
  /-- Proposal limit hit, no prior settle: back to awaiting. -/
  | limited {g w} (r : Staged.Rejection) :
      Step (.designing g w none) (.awaiting g)
  /-- Proposal limit hit, prior unlocking settle kept. -/
  | limitedKeep {g w u} (r : Staged.Rejection) :
      Step (.designing g w (some u)) (.settled g u.settle u.ok)
  | plan {g s ok} (p : Plan) : Step (.settled g s ok) (.running g p)
  | abandon {g} (why : String) : Step (.awaiting g) (.abandoned g why)
  | abandonSettled {g s ok} (why : String) : Step (.settled g s ok) (.abandoned g why)
  | report {g p} (a : Advice) (h : a.isReport = true) : Step (.running g p) (.advised g p a)
  | conflict {g p} (paths : List String) : Step (.landing g p) (.advised g p (.conflict paths))
  | decide {g p a} (d : Decision a) : Step (.advised g p a) (after g p a d)
  | land {g p} : Step (.landing g p) (.landed p)
  /-- The merge broke the checks: the work goes on. -/
  | reopened {g p} : Step (.landing g p) (.running g p)

/-- The states where the planner acts. -/
def Live.acts : Live → Bool
  | .awaiting _ | .settled .. | .advised .. => true
  | .designing .. | .running .. | .landing .. => false

def Live.isStart : Live → Bool
  | .awaiting _ => true
  | .settled .. | .designing .. | .running .. | .advised .. | .landing .. => false

/-- What a dropped end hands a new planner machine to start from. -/
def State.replan : State → Option Goal
  | .dropped _ p c _ => some (.replan p.name c)
  | .live _ | .landed _ | .abandoned .. => none

/-- A decision always moves on: no advice is decided twice. -/
theorem decision_moves_on (g : Goal) (p : Plan) (a : Advice) (d : Decision a) :
    after g p a d ≠ .advised g p a := by
  cases d with
  | trim rev h => intro e; simp [after] at e; exact h e
  | _ => simp [after]

/-- A stop's cause reaches the dropped end, and so the replan. -/
theorem drop_keeps_cause (g : Goal) (p : Plan) (c : Cause) (why : String) :
    (after g p (.stopped c) (.drop why)).replan = some (.replan p.name c) := rfl

/-- The planner's map: it hears the architect, plans, decides on each
advice, and ends. -/
def map : Map where
  name := "planner"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [awaiting]
  actors := modes% Live [awaiting, settled, advised]
  edges := edges% Live End Step [
    need : awaiting ⟶ designing,
    needAgain : settled ⟶ designing,
    changed : designing ⟶ settled,
    same : designing ⟶ settled,
    limited : designing ⟶ awaiting,
    limitedKeep : designing ⟶ settled,
    plan : settled ⟶ running,
    abandon : awaiting ⟶ abandoned,
    abandonSettled : settled ⟶ abandoned,
    report : running ⟶ advised,
    conflict : landing ⟶ advised,
    decide : advised ⟶ landing | advised | running | dropped,
    land : landing ⟶ landed,
    reopened : landing ⟶ running]
  peers := ["hub"]

/-- The planner as a machine. -/
abbrev machine : Machine where
  Live := Live
  End := End
  Step := Step
  mode := Live.ctorIdx
  ending := End.ctorIdx
  label := Step.ctorIdx
  start := Live.isStart
  acts := Live.acts
  map := map
  sound st := by
    cases st with
    | decide d => cases d <;> simp [map, after, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
    | _ => simp [map, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | awaiting _ => simp_all [Live.isStart, map, Live.ctorIdx]
    | _ => simp_all [Live.isStart]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

end Planner
