import Agents.Machine
import Staged.Rejection

/-!
The architect's work. It designs the architecture on `main`: components,
APIs, frames, fixtures and checks. It starts with something to design, a
goal from the operator or a need a planner names, proposes a revision of
`main`, and the hub judges it. `maxProposals` is how many proposals the
hub judges per question: past it, the last refusal ends the question.
-/
namespace Architect
open Kernel

/-- Something to design. -/
inductive Question
  /-- A goal from the operator. -/
  | goal (text : String)
  /-- A need a planner names while planning. -/
  | need (what : String)

/-- The architect's live states. -/
inductive Live
  /-- Something to design, with `n` proposals refused so far. The start is
  `n = 0`. -/
  | asked (q : Question) (n : Nat)
  /-- Proposed `rev` as the answer; the hub judges it. -/
  | proposing (q : Question) (n : Nat) (rev : Revision)

/-- The architect's ends. -/
inductive End
  /-- `rev` is on `main`. -/
  | designed (q : Question) (rev : Revision)
  /-- Declined, with why. -/
  | declined (q : Question) (why : String)
  /-- The hub refused the last proposal it judges with `r` (`confine` or
  `elaborate`, spec §5, architect-v3). -/
  | refused (q : Question) (r : Staged.Rejection)

abbrev State := At Live End
@[match_pattern] abbrev State.asked (q : Question) (n : Nat) : State := .live (.asked q n)
@[match_pattern] abbrev State.proposing (q : Question) (n : Nat) (rev : Revision) : State :=
  .live (.proposing q n rev)
@[match_pattern] abbrev State.designed (q : Question) (rev : Revision) : State :=
  .done (.designed q rev)
@[match_pattern] abbrev State.declined (q : Question) (why : String) : State :=
  .done (.declined q why)
@[match_pattern] abbrev State.refused (q : Question) (r : Staged.Rejection) : State :=
  .done (.refused q r)

variable (maxProposals : Nat)

/-- The architect's legal transitions. -/
inductive Step : Live → State → Type
  | propose {q n} (rev : Revision) : Step (.asked q n) (.proposing q n rev)
  | accepted {q n rev} : Step (.proposing q n rev) (.designed q rev)
  /-- Refused, with proposals left: design again. -/
  | refusedAgain {q n rev} (r : Staged.Rejection) (h : n + 1 < maxProposals) :
      Step (.proposing q n rev) (.asked q (n + 1))
  /-- Refused, with no proposal left. -/
  | refusedLast {q n rev} (r : Staged.Rejection) (h : maxProposals ≤ n + 1) :
      Step (.proposing q n rev) (.refused q r)
  | decline {q n} (why : String) : Step (.asked q n) (.declined q why)

/-- The states where the architect acts. -/
def Live.acts : Live → Bool
  | .asked .. => true
  | .proposing .. => false

def Live.isStart : Live → Bool
  | .asked _ 0 => true
  | .asked _ (_ + 1) | .proposing .. => false

/-- The architect's map: it proposes until the hub takes a design, the
proposals run out, or it declines. -/
def map : Map where
  name := "architect"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [asked]
  actors := modes% Live [asked]
  edges := edges% Live End Step [
    propose : asked ⟶ proposing,
    decline : asked ⟶ declined,
    accepted : proposing ⟶ designed,
    refusedAgain : proposing ⟶ asked,
    refusedLast : proposing ⟶ refused]
  peers := ["hub"]

/-- The architect as a machine, judged `maxProposals` times per question. -/
abbrev machine : Machine where
  Live := Live
  End := End
  Step := Step maxProposals
  mode := Live.ctorIdx
  ending := End.ctorIdx
  label := Step.ctorIdx
  start := Live.isStart
  acts := Live.acts
  map := map
  sound st := by cases st <;> simp [map, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | asked _ n => cases n <;> simp_all [Live.isStart, map, Live.ctorIdx]
    | _ => simp_all [Live.isStart]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

def State.question : State → Question
  | .asked q _ | .proposing q .. | .designed q _ | .declined q _ | .refused q _ => q

/-- The architect answers the question it started with, and no other. -/
theorem step_keeps_question (st : (machine maxProposals).Next s t) :
    State.question t = State.question s := by
  cases s with
  | done => exact st.elim
  | live s => cases st <;> rfl

theorem run_keeps_question (r : (machine maxProposals).Run s t) :
    State.question t = State.question s :=
  Run.keeps (fun x => State.question x = State.question s)
    (fun st h => (step_keeps_question maxProposals st).trans h) r rfl

/-- What bounds the architect's work on a question: two steps per proposal
left, and one to end. -/
def State.fuel : State → Nat
  | .asked _ n => 2 * (maxProposals - n) + 2
  | .proposing _ n _ => 2 * (maxProposals - n) + 1
  | .designed .. | .declined .. | .refused .. => 0

/-- Every question ends within `2 * maxProposals + 2` steps. -/
theorem run_bounded (r : (machine maxProposals).Run s t) :
    r.length ≤ State.fuel maxProposals s :=
  Run.bounded (State.fuel maxProposals) (fun {s t} st => by
    cases s with
    | done => exact st.elim
    | live s => cases st <;> simp [State.fuel] <;> omega) r

end Architect
