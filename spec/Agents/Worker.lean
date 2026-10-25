import Agents.Machine
import TestRunner

/-!
The worker's work. One worker per task. It starts with something to do, a
job: the plan, the prompt and the checks that fail. While it builds, it
tests its work as it likes, the test runner among its tools; that testing
is part of `building`. When it thinks the work is done, it asks the test
runner to certify a revision: a passing run submits that revision, and a
failing or late one sends it back to building. A submission thus always
follows a certification. Each commit it makes is a request; the reply has a
type fixed by that request. It ends when the task is accepted or dropped.

## Jargon

- run set: the checks the hub weighs a submission against (spec §6.6),
  `Job.runSet`.
- testing: what the worker does while it builds; it lives inside
  `building`, with no state or step of its own.
- certifying: the worker's request to the test runner for a run of the job's
  whole run set on the revision it thinks done, `Job.run`.
- certification: the runner's report on that run reading `inTime passed`,
  `passed`.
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

/-- The submit move, the one a certification makes. -/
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
  /-- Something to do: build job `j`, round `round`, testing as it likes.
  The start is round 0. -/
  | building (j : Job) (round : Nat)
  /-- Asked the test runner to certify `rev`; its report is due. -/
  | certifying (j : Job) (round : Nat) (rev : Revision)
  /-- Made move `m`; its reply is due. -/
  | waiting (j : Job) (round : Nat) (m : Move)

/-- The worker's ends. -/
inductive End
  /-- The task was accepted. -/
  | accepted
  /-- The task was dropped. -/
  | dropped (c : Cause)

abbrev State := At Live End
@[match_pattern] abbrev State.building (j : Job) (round : Nat) : State :=
  .live (.building j round)
@[match_pattern] abbrev State.certifying (j : Job) (round : Nat) (rev : Revision) : State :=
  .live (.certifying j round rev)
@[match_pattern] abbrev State.waiting (j : Job) (round : Nat) (m : Move) : State :=
  .live (.waiting j round m)
@[match_pattern] abbrev State.accepted : State := .done .accepted
@[match_pattern] abbrev State.dropped (c : Cause) : State := .done (.dropped c)

/-- Where reply `r` to move `m` leaves the worker. -/
def after (j : Job) (n : Nat) : (m : Move) → Reply m → State
  | _, .sentBack note fl => .building { j with failing := fl, notes := j.notes ++ [note] } (n + 1)
  | _, .refused .. => .building j n
  | _, .accepted => .accepted
  | _, .merged main fl _ => .building { j with base := main, failing := fl } n
  | _, .replied r => .building { j with notes := j.notes ++ [r] } n
  | _, .restarted j' => .building j' n
  | _, .dropped c => .dropped c

/-- The certification request on `rev`: the job's whole run set. -/
def Job.run (j : Job) (rev : Revision) : TestRunner.Request := .part ⟨rev, j.runSet⟩

/-- The report certifies: the run set passed in time. -/
def passed : TestRunner.Report → Bool
  | ⟨.inTime .passed, _⟩ => true
  | ⟨.inTime (.failed _), _⟩ | ⟨.late, _⟩ => false

/-- The worker's legal transitions. -/
inductive Step : Live → State → Type
  /-- The work looks done: ask the test runner to certify `rev`, by run
  `j.run rev`. -/
  | certify {j n} (rev : Revision) : Step (.building j n) (.certifying j n rev)
  /-- The runner's report `r` on `j.run rev` certifies: submit `rev`. -/
  | certified {j n rev} (r : TestRunner.Report) (h : passed r = true) :
      Step (.certifying j n rev) (.waiting j n (.submit rev))
  /-- The runner's report `r` on `j.run rev` reads a failing or late run:
  build again. -/
  | nonCertified {j n rev} (r : TestRunner.Report) (h : passed r = false) :
      Step (.certifying j n rev) (.building j n)
  /-- Contest or block, from building. -/
  | move {j n} (m : Move) (h : m.isSubmit = false) : Step (.building j n) (.waiting j n m)
  | answer {j n m} (r : Reply m) : Step (.waiting j n m) (after j n m r)

/-- The states where the worker acts. -/
def Live.acts : Live → Bool
  | .building .. => true
  | .certifying .. | .waiting .. => false

def Live.isStart : Live → Bool
  | .building _ 0 => true
  | .building _ (_ + 1) | .certifying .. | .waiting .. => false

/-- From building, the worker's moves are contests and blocks: a submit
comes only from a certification, by `Step.certified`. -/
theorem building_submits_none (st : Step (.building j n) (.waiting j n m)) :
    m.isSubmit = false := by
  cases st with
  | move _ h => exact h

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
  | .building _ n | .certifying _ n _ | .waiting _ n _ => n

def Live.job : Live → Job
  | .building j _ | .certifying j _ _ | .waiting j _ _ => j

def State.round : State → Nat
  | .live s => s.round
  | .done _ => 0

def State.job? : State → Option Job
  | .live s => some s.job
  | .done _ => none

/-- The worker's map: it builds, asks the runner to certify, submits on a
certification, waits on the hub's reply, and ends. -/
def map : Map where
  name := "worker"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [building]
  actors := modes% Live [building]
  edges := edges% Live End Step [
    certify : building ⟶ certifying,
    certified : certifying ⟶ waiting,
    nonCertified : certifying ⟶ building,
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
    | certify | certified | nonCertified | move => simp [map, At.mode, Live.ctorIdx, Step.ctorIdx]
    | answer r => cases r <;> simp [map, after, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | building _ n => cases n <;> simp_all [Live.isStart, map, Live.ctorIdx]
    | _ => simp_all [Live.isStart]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

/-- A submission and what follows it, from building: the certification of
`rev`, its submit, then `r`. -/
def submitThen {j : Job} {n : Nat} {rev : Revision} {t : State}
    (r : machine.Run (State.waiting j n (.submit rev)) t) :
    Steps machine.Next (State.building j n) t :=
  .mk (Step.certify rev) (.next (Step.certified (j := j) (n := n) ⟨.inTime .passed, 0⟩ rfl) r)

/-- The round never goes back from one live state to the next. -/
theorem step_round (st : Step s t) : ∀ u, t = .live u → s.round ≤ u.round := by
  cases st with
  | certify | certified | nonCertified | move => intro u h; cases h; exact Nat.le_refl _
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
