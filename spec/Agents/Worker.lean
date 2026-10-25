import Agents.Machine
import TestRunner

/-!
The worker's work. One worker per task. It starts with something to do, a
job: the plan, the prompt and the checks that fail. It asks the test runner
to run the job's whole run set on a revision, as often as it likes; a
passing run is its evidence, and only evidence opens a submission. Each commit
it makes is a request; the reply has a type fixed by that request. It ends
when the task is accepted or dropped.

## Jargon

- run set: the checks the hub weighs a submission against (spec §6.6),
  `Job.runSet`.
- evidence: a revision on which the job's whole run set ran and the report
  reads `inTime passed`. The worker holds it from the report to its next move;
  every hub reply clears it.
-/
namespace Worker
open Kernel

/-- What the worker is handed. `base` is the `main` it builds on; `notes`
are the foreman's notes and contest replies, oldest first; `runSet` is the
checks the hub weighs its submission against. -/
structure Job where
  plan : Plan
  prompt : Revision
  base : Revision
  failing : List String
  notes : List Revision := []
  runSet : List String := []

/-- A commit the worker makes: a request the hub answers. -/
inductive Move
  /-- The work, for review. -/
  | submit (rev : Revision)
  | contest (test why : String)
  | block (why : String)

/-- The moves that need no evidence. -/
def Move.isSubmit : Move → Bool
  | .submit _ => true
  | .contest .. | .block _ => false

/-- The hub's possible replies to each move. -/
inductive Reply : Move → Type
  /-- Back, with the foreman's note and the checks that now fail. -/
  | sentBack {rev} (note : Revision) (failing : List String) : Reply (.submit rev)
  /-- Refused: why, and strikes left. -/
  | refused {rev} (r : Reason) (strikesLeft : Nat) : Reply (.submit rev)
  | accepted {rev} : Reply (.submit rev)
  /-- Its landing onto `main` broke the checks `failing`: build again on
  `main`, in the same round. `some n` when the failure is the work's own,
  a suite strike with `n` left; `none` when `main` brought it in (spec §11). -/
  | merged {rev} (main : Revision) (failing : List String) (strikesLeft : Option Nat) :
      Reply (.submit rev)
  | replied {t w} (reply : Revision) : Reply (.contest t w)
  /-- Go on with a revised job, in the same round. -/
  | restarted {m} (j : Job) : Reply m
  | dropped {m} (c : Cause) : Reply m

/-- The worker's live states. -/
inductive Live
  /-- Something to do: build job `j`, round `round`, holding `evidence`, the
  revision whose run passed. The start is round 0, with no evidence. -/
  | building (j : Job) (round : Nat) (evidence : Option Revision)
  /-- Asked the test runner to run the run set on `rev`; its report is due. -/
  | testing (j : Job) (round : Nat) (rev : Revision)
  /-- Made move `m`; its reply is due. -/
  | waiting (j : Job) (round : Nat) (m : Move)

/-- The worker's ends. -/
inductive End
  /-- The task was accepted. -/
  | accepted
  /-- The task was dropped. -/
  | dropped (c : Cause)

abbrev State := At Live End
@[match_pattern] abbrev State.building (j : Job) (round : Nat)
    (e : Option Revision := none) : State := .live (.building j round e)
@[match_pattern] abbrev State.testing (j : Job) (round : Nat) (rev : Revision) : State :=
  .live (.testing j round rev)
@[match_pattern] abbrev State.waiting (j : Job) (round : Nat) (m : Move) : State :=
  .live (.waiting j round m)
@[match_pattern] abbrev State.accepted : State := .done .accepted
@[match_pattern] abbrev State.dropped (c : Cause) : State := .done (.dropped c)

/-- Where reply `r` to move `m` leaves the worker: building, with no
evidence. -/
def after (j : Job) (n : Nat) : (m : Move) → Reply m → State
  | _, .sentBack note fl => .building { j with failing := fl, notes := j.notes ++ [note] } (n + 1)
  | _, .refused .. => .building j n
  | _, .accepted => .accepted
  | _, .merged main fl _ => .building { j with base := main, failing := fl } n
  | _, .replied r => .building { j with notes := j.notes ++ [r] } n
  | _, .restarted j' => .building j' n
  | _, .dropped c => .dropped c

/-- The request the worker makes on `rev`: the job's whole run set. -/
def Job.run (j : Job) (rev : Revision) : TestRunner.Request := .part ⟨rev, j.runSet⟩

/-- The evidence report `r` gives on `rev`: `rev` itself when the run set
passed in time. -/
def evidence (rev : Revision) : TestRunner.Report → Option Revision
  | ⟨.inTime .passed, _⟩ => some rev
  | ⟨.inTime (.failed _), _⟩ | ⟨.late, _⟩ => none

/-- The worker's legal transitions. -/
inductive Step : Live → State → Type
  /-- Ask the test runner for run `q`. -/
  | test {j n e} (rev : Revision) : Step (.building j n e) (.testing j n rev)
  /-- The runner's report on `j.run rev`: evidence when it passed. -/
  | report {j n rev} (r : TestRunner.Report) : Step (.testing j n rev) (.building j n (evidence rev r))
  /-- Submit the revision the evidence names. -/
  | submit {j n rev} : Step (.building j n (some rev)) (.waiting j n (.submit rev))
  /-- Contest or block, with or without evidence. -/
  | move {j n e} (m : Move) (h : m.isSubmit = false) : Step (.building j n e) (.waiting j n m)
  | answer {j n m} (r : Reply m) : Step (.waiting j n m) (after j n m r)

/-- The states where the worker acts. -/
def Live.acts : Live → Bool
  | .building .. => true
  | .testing .. | .waiting .. => false

def Live.isStart : Live → Bool
  | .building _ 0 none => true
  | .building _ 0 (some _) | .building _ (_ + 1) _ | .testing .. | .waiting .. => false

/-- A submission carries evidence: the worker reaches `waiting` on a submit
only from a passing run of the run set on that revision. -/
theorem submit_evidenced (st : Step (.building j n e) (.waiting j n (.submit rev))) :
    e = some rev := by
  cases st with
  | submit => rfl
  | move _ h => simp [Move.isSubmit] at h

/-- While it waits, the worker's only step is the reply to its move. -/
theorem waiting_steps (st : Step (.waiting j n m) t) : ∃ r : Reply m, t = after j n m r := by
  cases st with
  | answer r => exact ⟨r, rfl⟩

/-- A send-back hands the worker its note and the checks that now fail. -/
theorem sentBack_kept (j : Job) (n : Nat) (rev note : Revision) (fl : List String) :
    after j n (.submit rev) (.sentBack note fl) =
      .building { j with failing := fl, notes := j.notes ++ [note] } (n + 1) := rfl

/-- A broken landing hands the worker what broke, and the `main` to build
on, in the same round. -/
theorem merged_kept (j : Job) (n : Nat) (rev main : Revision) (fl : List String)
    (k : Option Nat) :
    after j n (.submit rev) (.merged main fl k) =
      .building { j with base := main, failing := fl } n := rfl

def Live.round : Live → Nat
  | .building _ n _ | .testing _ n _ | .waiting _ n _ => n

def Live.job : Live → Job
  | .building j _ _ | .testing j _ _ | .waiting j _ _ => j

def State.round : State → Nat
  | .live s => s.round
  | .done _ => 0

def State.job? : State → Option Job
  | .live s => some s.job
  | .done _ => none

/-- The worker's map: it builds, tests on the runner until it holds
evidence, submits, waits on the hub's reply, and ends. -/
def map : Map where
  name := "worker"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [building]
  actors := modes% Live [building]
  edges := edges% Live End Step [
    test : building ⟶ testing,
    report : testing ⟶ building,
    submit : building ⟶ waiting,
    move : building ⟶ waiting,
    answer : waiting ⟶ building | accepted | dropped]
  peers := ["hub", "test runner"]

/-- The worker as a machine. -/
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
    | test | report | submit | move => simp [map, At.mode, Live.ctorIdx, Step.ctorIdx]
    | answer r => cases r <;> simp [map, after, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | building _ n e => cases n <;> cases e <;> simp_all [Live.isStart, map, Live.ctorIdx]
    | _ => simp_all [Live.isStart]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

/-- A submission and what follows it, from building with no evidence: a run
of the run set on `rev`, its passing report, the submit, then `r`. -/
def submitThen {j : Job} {n : Nat} {rev : Revision} {t : State}
    (r : machine.Run (State.waiting j n (.submit rev)) t) :
    Steps machine.Next (State.building j n) t :=
  .mk (Step.test rev)
    (.next (Step.report ⟨.inTime .passed, 0⟩) (.next (Step.submit (j := j) (n := n)) r))

/-- The round never goes back from one live state to the next. -/
theorem step_round (st : Step s t) : ∀ u, t = .live u → s.round ≤ u.round := by
  cases st with
  | test | report | submit | move => intro u h; cases h; exact Nat.le_refl _
  | answer r => cases r <;> intro u h <;> simp [after] at h <;> subst h <;> simp [Live.round]

/-- Along a run that ends live, the round never goes back. -/
theorem run_round (r : machine.Run s t) : ∀ u, t = .live u → State.round s ≤ u.round := by
  induction r with
  | stay => intro u h; subst h; exact Nat.le_refl _
  | next st r ih =>
    rename_i a b _
    intro u hu
    cases a with
    | done => exact st.elim
    | live a =>
      cases b with
      | done => cases r with
        | stay => cases hu
        | next st' _ => exact st'.elim
      | live b => exact Nat.le_trans (step_round st b rfl) (ih u hu)

end Worker
