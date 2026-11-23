import Agents.Machine
import Staged.Rejection

/-!
The architect's work. It designs the architecture on `main`: components,
APIs, frames, fixtures and checks. A planner names a need; the architect
settles it (`changed` with a new revision, or `same`), or hits the proposal
limit and the planner escalates. `maxProposals` is how many proposals the
hub judges per need: past it, the last refusal ends the need.
-/
namespace Architect
open Kernel

/-- A need a planner names while planning. -/
inductive Question
  | need (what : String)

/-- One settle vocabulary: what the architect emits and the planner hears. -/
inductive Settle
  /-- `rev` is the new architecture on `main`. -/
  | changed (rev : Revision)
  /-- Architecture stays; no new revision. -/
  | same
  /-- The hub refused the last proposal it judges with `r` (limit hit). -/
  | refused (r : Staged.Rejection)

/-- Witness that `s` unlocks planning: only `changed` and `same`. -/
inductive Settle.Ok : Settle → Type
  | changed {rev : Revision} : Ok (.changed rev)
  | same : Ok .same

/-- An unlocking settle: full `Settle` with `Ok` by construction. -/
structure Settle.Unlocked where
  settle : Settle
  ok : Settle.Ok settle

def Settle.Unlocked.changed (rev : Revision) : Settle.Unlocked :=
  ⟨.changed rev, .changed⟩

def Settle.Unlocked.same : Settle.Unlocked := ⟨.same, .same⟩

/-- The architect's live states. -/
inductive Live
  /-- Something to design, with `n` proposals refused so far. The start is
  `n = 0`. -/
  | asked (q : Question) (n : Nat)

/-- The architect's ends: a need closed with a `Settle`. -/
inductive End
  /-- `rev` is the new architecture on `main`. -/
  | changed (q : Question) (rev : Revision)
  /-- Architecture stays; no new revision. -/
  | same (q : Question)
  /-- The hub refused the last proposal it judges with `r` (limit hit). -/
  | refused (q : Question) (r : Staged.Rejection)

/-- The settle this end records. -/
def End.settle : End → Settle
  | .changed _ rev => .changed rev
  | .same _ => .same
  | .refused _ r => .refused r

abbrev State := At Live End
@[match_pattern] abbrev State.asked (q : Question) (n : Nat) : State := .live (.asked q n)
@[match_pattern] abbrev State.changed (q : Question) (rev : Revision) : State :=
  .done (.changed q rev)
@[match_pattern] abbrev State.same (q : Question) : State := .done (.same q)
@[match_pattern] abbrev State.refused (q : Question) (r : Staged.Rejection) : State :=
  .done (.refused q r)

variable (maxProposals : Nat)

/-- The architect's legal transitions. Propose and hub judgment are one
push; `accept` carries the revision the hub took. -/
inductive Step : Live → State → Type
  | accept {q n} (rev : Revision) : Step (.asked q n) (.changed q rev)
  /-- Refused, with proposals left: design again. -/
  | refusedAgain {q n} (rev : Revision) (r : Staged.Rejection) (h : n + 1 < maxProposals) :
      Step (.asked q n) (.asked q (n + 1))
  /-- Refused, with no proposal left: escalate. -/
  | refusedLast {q n} (rev : Revision) (r : Staged.Rejection) (h : maxProposals ≤ n + 1) :
      Step (.asked q n) (.refused q r)
  | same {q n} : Step (.asked q n) (.same q)

/-- Start: the first ask of a need. -/
def Live.isStart : Live → Bool
  | .asked _ 0 => true
  | .asked _ (_ + 1) => false

/-- The architect's map: it settles a need or hits the proposal limit. -/
def map : Map where
  name := "architect"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [asked]
  actors := modes% Live [asked]
  edges := edges% Live End Step [
    accept : asked ⟶ changed,
    refusedAgain : asked ⟶ asked,
    refusedLast : asked ⟶ refused,
    same : asked ⟶ same]
  peers := ["hub"]

/-- The architect as a machine, judged `maxProposals` times per need. -/
abbrev machine : Machine where
  Live := Live
  End := End
  Step := Step maxProposals
  mode := Live.ctorIdx
  ending := End.ctorIdx
  label := Step.ctorIdx
  start := Live.isStart
  acts := fun _ => true
  map := map
  sound st := by cases st <;> simp [map, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | asked _ n => cases n <;> simp_all [Live.isStart, map, Live.ctorIdx]
  actsSound s := by cases s <;> simp [map, Live.ctorIdx]

def State.question : State → Question
  | .asked q _ | .changed q _ | .same q | .refused q _ => q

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

/-- What bounds the architect's work on a need: one step per proposal
left, and one to settle. -/
def State.fuel : State → Nat
  | .asked _ n => (maxProposals - n) + 1
  | .changed .. | .same _ | .refused .. => 0

/-- Every need ends within `maxProposals + 1` steps. -/
theorem run_bounded (r : (machine maxProposals).Run s t) :
    r.length ≤ State.fuel maxProposals s :=
  Run.bounded (State.fuel maxProposals) (fun {s t} st => by
    cases s with
    | done => exact st.elim
    | live s => cases st <;> simp [State.fuel] <;> omega) r

end Architect
