import Agents.Kernel
import Staged.Rejection

/-!
The planner's work. It starts with something to plan: a goal, or a
dropped task to replan. It may ask the architect for a design first, and
keeps each answer (`Answer`): the revision a design landed as, the reason
of a refusal, the why of a decline. Then it commits a plan and decides on
what the hub reports back.
-/
namespace Planner
open Kernel

/-- Something to plan. -/
inductive Goal
  | fromOperator (text : String)
  /-- A task that was dropped for `cause`, to plan again. The planner starts
  this machine from a `dropped` end it chooses to replan (`State.replan`);
  the operator may hand it one too. -/
  | replan (task : TaskName) (cause : Cause)

/-- How the architect answered a need. -/
inductive Answer
  /-- `rev` is on `main`. -/
  | designed (what : String) (rev : Revision)
  /-- The hub refused its last proposal with `r`: `confine` or `elaborate`
  rejected it (spec §5, architect-v3). -/
  | refused (what : String) (r : Staged.Rejection)
  | declined (what : String) (why : String)

/-- What the hub reports about a running plan. -/
inductive Advice
  /-- The foreman recommends acceptance; `trim` names the task checks it
  would drop from the suite (spec §6.5). -/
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
  /-- Commit `rev`, which drops the checks of `t` (`dashboard trim`, spec
  §6.5); the hub runs the run set on it, and acceptance waits again. -/
  | trim {t} (rev : Revision) (h : t ≠ []) : Decision (.recommend t)
  /-- Continue with a revised plan. -/
  | continue {w} (p : Plan) : Decision (.doubt w)
  | resolve {paths} (merge : Revision) : Decision (.conflict paths)
  | drop {a} (why : String) : Decision a

/-- Advice the hub reports from the work; a conflict comes from landing. -/
def Advice.isReport : Advice → Bool
  | .conflict _ => false
  | .recommend _ | .doubt _ | .stopped _ => true

inductive State
  /-- Something to plan, with the architect's answers so far. The start is
  `heard = []`. -/
  | toPlan (g : Goal) (heard : List Answer)
  /-- Asked the architect for `what`. -/
  | designing (g : Goal) (what : String) (heard : List Answer)
  /-- Plan `p` runs. -/
  | running (g : Goal) (p : Plan)
  /-- Advice `a` waits for a decision. -/
  | advised (g : Goal) (p : Plan) (a : Advice)
  /-- Accepted or resolved; the hub lands it. -/
  | landing (g : Goal) (p : Plan)
  /-- `p` is on `main`. An end. -/
  | landed (p : Plan)
  /-- `p` was dropped for `c`, with why. An end. -/
  | dropped (g : Goal) (p : Plan) (c : Cause) (why : String)
  /-- Given up before any plan ran, with why. An end. -/
  | abandoned (g : Goal) (why : String)

def after (g : Goal) (p : Plan) : (a : Advice) → Decision a → State
  | _, .accept => .landing g p
  | _, .trim .. => .advised g p (.recommend [])
  | _, .continue p' => .running g p'
  | _, .resolve _ => .landing g p
  | a, .drop why => .dropped g p a.cause why

/-- The planner's legal transitions. -/
inductive Step : State → State → Type
  | need {g hs} (what : String) : Step (.toPlan g hs) (.designing g what hs)
  /-- The architect answered: designed, refused, or declined. -/
  | designed {g w hs} (rev : Revision) :
      Step (.designing g w hs) (.toPlan g (hs ++ [.designed w rev]))
  | refused {g w hs} (r : Staged.Rejection) :
      Step (.designing g w hs) (.toPlan g (hs ++ [.refused w r]))
  | declined {g w hs} (why : String) :
      Step (.designing g w hs) (.toPlan g (hs ++ [.declined w why]))
  | plan {g hs} (p : Plan) : Step (.toPlan g hs) (.running g p)
  | abandon {g hs} (why : String) : Step (.toPlan g hs) (.abandoned g why)
  | report {g p} (a : Advice) (h : a.isReport = true) : Step (.running g p) (.advised g p a)
  | conflict {g p} (paths : List String) : Step (.landing g p) (.advised g p (.conflict paths))
  | decide {g p a} (d : Decision a) : Step (.advised g p a) (after g p a d)
  | land {g p} : Step (.landing g p) (.landed p)
  /-- The merge broke the run set: the work goes on. -/
  | reopened {g p} : Step (.landing g p) (.running g p)

/-- The states where the planner acts. -/
def State.acts : State → Bool
  | .toPlan .. | .advised .. => true
  | .designing .. | .running .. | .landing .. | .landed _ | .dropped .. | .abandoned .. => false

def State.isStart : State → Bool
  | .toPlan _ [] => true
  | .toPlan _ (_ :: _) | .designing .. | .running .. | .advised .. | .landing .. | .landed _
  | .dropped .. | .abandoned .. => false

/-- What a dropped end hands a new planner machine to start from. -/
def State.replan : State → Option Goal
  | .dropped _ p c _ => some (.replan p.name c)
  | .toPlan .. | .designing .. | .running .. | .advised .. | .landing .. | .landed _
  | .abandoned .. => none

/-- A decision always moves on: no advice is decided twice. -/
theorem decision_moves_on (g : Goal) (p : Plan) (a : Advice) (d : Decision a) :
    after g p a d ≠ .advised g p a := by
  cases d with
  | trim rev h => intro e; simp [after] at e; exact h e
  | _ => simp [after]

/-- A stop's cause reaches the dropped end, and so the replan. -/
theorem drop_keeps_cause (g : Goal) (p : Plan) (c : Cause) (why : String) :
    (after g p (.stopped c) (.drop why)).replan = some (.replan p.name c) := rfl

theorem landed_is_final : Step (.landed p) t → False := nofun
theorem dropped_is_final : Step (.dropped g p c w) t → False := nofun
theorem abandoned_is_final : Step (.abandoned g w) t → False := nofun

end Planner
