import Agents.Machine
import TestRunner

/-!
The worker's work. One worker per task. It starts with something to do, a
job: the plan, the prompt and the checks that fail. While it builds, it
tests its work as it likes, the test runner among its tools; that testing
is part of `build`. When it thinks the work is done, it asks the test
runner to certify a revision: a passing run submits that revision, and a
failing or late one ends the worker; whether the task goes on is the
foreman's call. A submission thus always follows a certification. Each
commit it makes is a request; the reply has a type fixed by that request.
It ends when the task is accepted or dropped, or on a non-certified run.

## Jargon

- run set: the checks the hub weighs a submission against,
  `Job.runSet`.
- testing: what the worker does while it builds; it lives inside
  `build`, with no state or step of its own.
- certify: the worker's request to the test runner for a run of the job's
  whole run set on the revision it thinks done, `Job.run`.
- certification: a pass-by-construction token that the job's run set passed
  on a revision, `JobCertification`. The submission carries it to the hub
  and the foreman.
-/
namespace Worker
open Kernel
open TestRunner (JobCertification)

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
  /-- The work, for review, with its certification. -/
  | submit (c : JobCertification)
  | contest (test why : String)
  | block (why : String)

/-- The hub's possible replies to each move. -/
inductive Reply : Move → Type
  /-- Back, with the foreman's note and the checks that now fail. -/
  | sentBack {c} (note : Revision) (failing : List String) : Reply (.submit c)
  /-- Refused: why, and strikes left. -/
  | refused {c} (r : Reason) (strikesLeft : Nat) : Reply (.submit c)
  | accepted {c} : Reply (.submit c)
  /-- Its landing onto `main` broke the checks `failing`: build again on
  `main`, in the same round. `some n` when the failure is the work's own,
  a suite strike with `n` left; `none` when `main` brought it in. -/
  | merged {c} (main : Revision) (failing : List String) (strikesLeft : Option Nat) :
      Reply (.submit c)
  | replied {t w} (reply : Revision) : Reply (.contest t w)
  /-- Go on with a revised job, in the same round. -/
  | restarted {m} (j : Job) : Reply m
  | dropped {m} (c : Cause) : Reply m

/-- The worker's live states. -/
inductive Live
  /-- Something to do: build job `j`, round `round`, testing as it likes.
  The start is round 0. -/
  | build (j : Job) (round : Nat)
  /-- Asked the test runner to certify `rev`; its report is due. -/
  | certify (j : Job) (round : Nat) (rev : Revision)
  /-- Submitted the work certified by `c`, under review: the worker awaits
  a revision request or the acceptance. -/
  | submit (j : Job) (round : Nat) (c : JobCertification)
  /-- Contested check `test`, because `why`; the hub's reply is due. -/
  | contest (j : Job) (round : Nat) (test why : String)
  /-- Blocked, because `why`; the hub's reply is due. -/
  | block (j : Job) (round : Nat) (why : String)

/-- The live state that awaits the reply to move `m`. -/
def Live.awaiting (j : Job) (n : Nat) : Move → Live
  | .submit c => .submit j n c
  | .contest t w => .contest j n t w
  | .block w => .block j n w

/-- The worker's ends. -/
inductive End
  /-- The task was accepted. -/
  | accepted
  /-- The task was dropped. -/
  | dropped (c : Cause)
  /-- The runner's report on the certification run read a failing or late
  run. -/
  | nonCertified

abbrev State := At Live End
@[match_pattern] abbrev State.build (j : Job) (round : Nat) : State :=
  .live (.build j round)
@[match_pattern] abbrev State.certify (j : Job) (round : Nat) (rev : Revision) : State :=
  .live (.certify j round rev)
@[match_pattern] abbrev State.submit (j : Job) (round : Nat) (c : JobCertification) : State :=
  .live (.submit j round c)
@[match_pattern] abbrev State.contest (j : Job) (round : Nat) (test why : String) : State :=
  .live (.contest j round test why)
@[match_pattern] abbrev State.block (j : Job) (round : Nat) (why : String) : State :=
  .live (.block j round why)
abbrev State.awaiting (j : Job) (round : Nat) (m : Move) : State := .live (.awaiting j round m)
@[match_pattern] abbrev State.accepted : State := .done .accepted
@[match_pattern] abbrev State.dropped (c : Cause) : State := .done (.dropped c)
@[match_pattern] abbrev State.nonCertified : State := .done .nonCertified

/-- Where reply `r` to move `m` leaves the worker. -/
def after (j : Job) (n : Nat) : (m : Move) → Reply m → State
  | _, .sentBack note fl => .build { j with failing := fl, notes := j.notes ++ [note] } (n + 1)
  | _, .refused .. => .build j n
  | _, .accepted => .accepted
  | _, .merged main fl _ => .build { j with base := main, failing := fl } n
  | _, .replied r => .build { j with notes := j.notes ++ [r] } n
  | _, .restarted j' => .build j' n
  | _, .dropped c => .dropped c

/-- The certification request on `rev`: the job's whole run set. -/
def Job.run (j : Job) (rev : Revision) : TestRunner.Request := .part ⟨rev, j.runSet⟩

/-- The worker's legal transitions. -/
inductive Step : Live → State → Type
  /-- The work looks done: ask the test runner to certify `rev`, by run
  `j.run rev`. -/
  | certify {j n} (rev : Revision) : Step (.build j n) (.certify j n rev)
  /-- The runner's `Timely CheckResult` `r` on `j.run rev` is a timely pass:
  submit `rev` with the job certification that pass makes. -/
  | certified {j n rev} (r : Timely TestRunner.CheckResult) (h : r = .timely .passed) :
      Step (.certify j n rev) (.submit j n ⟨rev, j.runSet⟩)
  /-- The runner's `Timely CheckResult` `r` on `j.run rev` is a timeout or a
  timely fail: the worker ends. -/
  | nonCertified {j n rev} (r : Timely TestRunner.CheckResult) (h : r ≠ .timely .passed) :
      Step (.certify j n rev) .nonCertified
  /-- Contest check `test`, because `why`. -/
  | contest {j n} (test why : String) : Step (.build j n) (.contest j n test why)
  /-- Block, because `why`. -/
  | block {j n} (why : String) : Step (.build j n) (.block j n why)
  /-- The review's outcome: a revision request, the acceptance, or the drop. -/
  | submitAnswer {j n c} (r : Reply (.submit c)) : Step (.submit j n c) (after j n _ r)
  /-- The hub's reply to the contest. -/
  | contestAnswer {j n t w} (r : Reply (.contest t w)) :
      Step (.contest j n t w) (after j n _ r)
  /-- The hub's reply to the block. -/
  | blockAnswer {j n w} (r : Reply (.block w)) : Step (.block j n w) (after j n _ r)

/-- The hub's reply `r` to move `m`, from the state that awaits it. -/
def Step.reply {j n} : {m : Move} → (r : Reply m) → Step (.awaiting j n m) (after j n m r)
  | .submit _, r => .submitAnswer r
  | .contest .., r => .contestAnswer r
  | .block _, r => .blockAnswer r

/-- The states where the worker acts. -/
def Live.acts : Live → Bool
  | .build .. => true
  | .certify .. | .submit .. | .contest .. | .block .. => false

/-- The worker awaits each move's reply without acting. -/
@[simp] theorem Live.awaiting_acts (j : Job) (n : Nat) (m : Move) :
    (Live.awaiting j n m).acts = false := by
  cases m <;> rfl

def Live.isStart : Live → Bool
  | .build _ 0 => true
  | .build _ (_ + 1) | .certify .. | .submit .. | .contest .. | .block .. => false

/-- A submission follows a certification: the one step into `submit` with
certification `c` is `certified`, from `certify` on `c.rev`, and `c` is
on the job's run set. -/
theorem submit_certified (st : Step s t) (h : t = .submit j n c) :
    s = .certify j n c.rev ∧ c.runSet = j.runSet := by
  cases st with
  | certified => cases h; exact ⟨rfl, rfl⟩
  | certify | nonCertified | contest | block => cases h
  | submitAnswer r | contestAnswer r | blockAnswer r => cases r <;> simp [after] at h

/-- While it waits on a submission, the worker's only step is the hub's
reply. -/
theorem submit_steps (st : Step (.submit j n c) t) :
    ∃ r : Reply (.submit c), t = after j n _ r := by
  cases st with
  | submitAnswer r => exact ⟨r, rfl⟩

/-- A send-back hands the worker its note and the checks that now fail. -/
theorem sentBack_kept (j : Job) (n : Nat) (c : JobCertification) (note : Revision)
    (fl : List String) :
    after j n (.submit c) (.sentBack note fl) =
      .build { j with failing := fl, notes := j.notes ++ [note] } (n + 1) := rfl

/-- A broken landing hands the worker what broke, and the `main` to build
on, in the same round. -/
theorem merged_kept (j : Job) (n : Nat) (c : JobCertification) (main : Revision)
    (fl : List String) (k : Option Nat) :
    after j n (.submit c) (.merged main fl k) =
      .build { j with base := main, failing := fl } n := rfl

def Live.round : Live → Nat
  | .build _ n | .certify _ n _ | .submit _ n _ | .contest _ n _ _
  | .block _ n _ => n

def Live.job : Live → Job
  | .build j _ | .certify j _ _ | .submit j _ _ | .contest j _ _ _
  | .block j _ _ => j

def State.round : State → Nat
  | .live s => s.round
  | .done _ => 0

def State.job? : State → Option Job
  | .live s => some s.job
  | .done _ => none

/-- The worker's map: it builds; it submits through a certification, or
contests, or blocks; it awaits the hub's reply; and it ends. -/
def map : Map where
  name := "worker"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [build]
  actors := modes% Live [build]
  edges := edges% Live End Step [
    certify : build ⟶ certify,
    certified : certify ⟶ submit,
    nonCertified : certify ⟶ nonCertified,
    contest : build ⟶ contest,
    block : build ⟶ block,
    submitAnswer : submit ⟶ build | accepted | dropped,
    contestAnswer : contest ⟶ build | dropped,
    blockAnswer : block ⟶ build | dropped]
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
    | certify | certified | nonCertified | contest | block =>
      simp [map, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
    | submitAnswer r | contestAnswer r | blockAnswer r => cases r <;> simp [map, after, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | build _ n => cases n <;> simp_all [Live.isStart, map, Live.ctorIdx]
    | _ => simp_all [Live.isStart]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

/-- A submission and what follows it, from `build`: the certification `c`
on the job's run set, its submit, then `r`. -/
def submitThen {j : Job} {n : Nat} {t : State} (c : JobCertification)
    (hs : c.runSet = j.runSet) (r : machine.Run (State.submit j n c) t) :
    Steps machine.Next (State.build j n) t :=
  match c, hs with
  | ⟨rev, _⟩, rfl =>
    .mk (Step.certify rev) (.next (Step.certified (.timely .passed) rfl) r)

/-- The round never goes back from one live state to the next. -/
theorem step_round (st : Step s t) : ∀ u, t = .live u → s.round ≤ u.round := by
  cases st with
  | certify | certified | contest | block => intro u h; cases h; exact Nat.le_refl _
  | nonCertified => intro u h; cases h
  | submitAnswer r | contestAnswer r | blockAnswer r => cases r <;> intro u h <;> simp [after] at h <;> subst h <;> simp [Live.round]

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
