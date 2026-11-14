import Agents.Machine
import TestRunner

/-!
The worker's work. One worker per task. It starts with something to do, a
job: the plan, the prompt and the checks that fail. While it builds, it
tests its work as it likes; that testing is part of `build`. When it thinks
the work is done, it submits the tip to the hub. The player mints a job
certification (a timely pass of the job's checks on that tip) into the hub
oracle; only then does the hub take the submission into review. A contest
raises a check to the foreman through the hub. Each commit it makes is a
request; the reply has a type fixed by that request. It ends when the task
is accepted or dropped.

## Jargon

- job checks: the checks the hub weighs a submission against, `Job.checks`.
- testing: what the worker does while it builds; it lives inside `build`,
  with no state or step of its own.
- submit: the worker's tip for review; admission needs the player's mint in
  the hub oracle (`Oracles.certification`).
- certification: a pass-by-construction token that the job's checks passed
  on a revision, `JobCertification`. The player mints it; the hub and
  foreman consume it.
-/
namespace Worker
open Kernel

/-- What the worker is handed. `base` is the `main` it builds on; `notes`
are the foreman's notes and contest replies, oldest first; `checks` names
the list the hub weighs its submission against (`Request.checks`). -/
structure Job where
  plan : Plan
  prompt : Revision
  base : Revision
  failing : List String
  notes : List Revision := []
  checks : List String := []

/-- The request the player asks the test runner when minting a certification
for this job on `rev`: the job's whole check list. -/
def Job.run (j : Job) (rev : Revision) : TestRunner.Request := ⟨rev, j.checks⟩

/-- Pass-by-construction: `checks` passed on `rev`. The player mints this
into the hub oracle from a timely pass of `Job.run` on that tip. -/
structure JobCertification where
  rev : Revision
  checks : List String
  deriving Repr, DecidableEq

/-- Always `.timely .passed`. -/
def JobCertification.result (_c : JobCertification) : Timely TestRunner.CheckResult :=
  .timely .passed

/-- The run a certification answers. -/
def JobCertification.request (c : JobCertification) : TestRunner.Request :=
  ⟨c.rev, c.checks⟩

/-- Mint a certification from a timely pass of the job's checks on `rev`.
Worker→player→hub admission only; the test runner never mints. -/
def mint (rev : Revision) (checks : List String)
    (_r : Timely TestRunner.CheckResult) (_h : _r = .timely .passed) : JobCertification :=
  ⟨rev, checks⟩

/-- A commit the worker makes: a request the hub answers. -/
inductive Move
  /-- The tip, for review. The hub admits it when the oracle holds a matching
  certification the player minted. -/
  | submit
  /-- Raise check `test` to the foreman, because `why`. -/
  | contest (test why : String)

/-- The hub's possible replies to each move. -/
inductive Reply : Move → Type
  /-- Back, with the foreman's note and the checks that now fail. -/
  | sentBack (note : Revision) (failing : List String) : Reply .submit
  /-- Refused: why, and strikes left. -/
  | refused (r : Reason) (strikesLeft : Nat) : Reply .submit
  | accepted : Reply .submit
  /-- Its landing onto `main` broke the checks `failing`: build again on
  `main`, in the same round. `some n` when the failure is the work's own,
  a suite strike with `n` left; `none` when `main` brought it in. -/
  | merged (main : Revision) (failing : List String) (strikesLeft : Option Nat) :
      Reply .submit
  | replied {t w} (reply : Revision) : Reply (.contest t w)
  /-- Go on with a revised job, in the same round. -/
  | restarted {m} (j : Job) : Reply m
  | dropped {m} (c : Cause) : Reply m

/-- The worker's live states. -/
inductive Live
  /-- Something to do: build job `j`, round `round`, testing as it likes.
  The start is round 0. -/
  | build (j : Job) (round : Nat)
  /-- Submitted the tip; under review: the worker awaits a revision request
  or the acceptance. -/
  | submit (j : Job) (round : Nat)
  /-- Contested check `test`, because `why`; the hub's reply is due. -/
  | contest (j : Job) (round : Nat) (test why : String)

/-- The live state that awaits the reply to move `m`. -/
def Live.awaiting (j : Job) (n : Nat) : Move → Live
  | .submit => .submit j n
  | .contest t w => .contest j n t w

/-- The worker's ends. -/
inductive End
  /-- The task was accepted. -/
  | accepted
  /-- The task was dropped. -/
  | dropped (c : Cause)

abbrev State := At Live End
@[match_pattern] abbrev State.build (j : Job) (round : Nat) : State :=
  .live (.build j round)
@[match_pattern] abbrev State.submit (j : Job) (round : Nat) : State :=
  .live (.submit j round)
@[match_pattern] abbrev State.contest (j : Job) (round : Nat) (test why : String) : State :=
  .live (.contest j round test why)
abbrev State.awaiting (j : Job) (round : Nat) (m : Move) : State := .live (.awaiting j round m)
@[match_pattern] abbrev State.accepted : State := .done .accepted
@[match_pattern] abbrev State.dropped (c : Cause) : State := .done (.dropped c)

/-- Where reply `r` to move `m` leaves the worker. -/
def after (j : Job) (n : Nat) : (m : Move) → Reply m → State
  | _, .sentBack note fl => .build { j with failing := fl, notes := j.notes ++ [note] } (n + 1)
  | _, .refused .. => .build j n
  | _, .accepted => .accepted
  | _, .merged main fl _ => .build { j with base := main, failing := fl } n
  | _, .replied r => .build { j with notes := j.notes ++ [r] } n
  | _, .restarted j' => .build j' n
  | _, .dropped c => .dropped c

/-- The worker's legal transitions. -/
inductive Step : Live → State → Type
  /-- Submit the tip for review. The hub takes it when the player's mint is
  in the oracle. -/
  | submit {j n} : Step (.build j n) (.submit j n)
  /-- Contest check `test`, because `why`. -/
  | contest {j n} (test why : String) : Step (.build j n) (.contest j n test why)
  /-- The review's outcome: a revision request, the acceptance, or the drop. -/
  | submitAnswer {j n} (r : Reply .submit) : Step (.submit j n) (after j n _ r)
  /-- The hub's reply to the contest. -/
  | contestAnswer {j n t w} (r : Reply (.contest t w)) :
      Step (.contest j n t w) (after j n _ r)

/-- The hub's reply `r` to move `m`, from the state that awaits it. -/
def Step.reply {j n} : {m : Move} → (r : Reply m) → Step (.awaiting j n m) (after j n m r)
  | .submit, r => .submitAnswer r
  | .contest .., r => .contestAnswer r

/-- The states where the worker acts. -/
def Live.acts : Live → Bool
  | .build .. => true
  | .submit .. | .contest .. => false

/-- The worker awaits each move's reply without acting. -/
@[simp] theorem Live.awaiting_acts (j : Job) (n : Nat) (m : Move) :
    (Live.awaiting j n m).acts = false := by
  cases m <;> rfl

def Live.isStart : Live → Bool
  | .build _ 0 => true
  | .build _ (_ + 1) | .submit .. | .contest .. => false

/-- While it waits on a submission, the worker's only step is the hub's
reply. -/
theorem submit_steps (st : Step (.submit j n) t) :
    ∃ r : Reply .submit, t = after j n _ r := by
  cases st with
  | submitAnswer r => exact ⟨r, rfl⟩

/-- A send-back hands the worker its note and the checks that now fail. -/
theorem sentBack_kept (j : Job) (n : Nat) (note : Revision) (fl : List String) :
    after j n .submit (.sentBack note fl) =
      .build { j with failing := fl, notes := j.notes ++ [note] } (n + 1) := rfl

/-- A broken landing hands the worker what broke, and the `main` to build
on, in the same round. -/
theorem merged_kept (j : Job) (n : Nat) (main : Revision)
    (fl : List String) (k : Option Nat) :
    after j n .submit (.merged main fl k) =
      .build { j with base := main, failing := fl } n := rfl

def Live.round : Live → Nat
  | .build _ n | .submit _ n | .contest _ n _ _ => n

def Live.job : Live → Job
  | .build j _ | .submit j _ | .contest j _ _ _ => j

def State.round : State → Nat
  | .live s => s.round
  | .done _ => 0

def State.job? : State → Option Job
  | .live s => some s.job
  | .done _ => none

/-- The worker's map: it builds; it submits or contests; it awaits the hub's
reply; and it ends. -/
def map : Map where
  name := "worker"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [build]
  actors := modes% Live [build]
  edges := edges% Live End Step [
    submit : build ⟶ submit,
    contest : build ⟶ contest,
    submitAnswer : submit ⟶ build | accepted | dropped,
    contestAnswer : contest ⟶ build | dropped]
  peers := ["hub"]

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
    | submit | contest =>
      simp [map, At.mode, Live.ctorIdx, Step.ctorIdx]
    | submitAnswer r | contestAnswer r => cases r <;> simp [map, after, At.mode, Live.ctorIdx, End.ctorIdx, Step.ctorIdx]
  startSound s h := by
    cases s with
    | build _ n => cases n <;> simp_all [Live.isStart, map, Live.ctorIdx]
    | _ => simp_all [Live.isStart]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

/-- The round never goes back from one live state to the next. -/
theorem step_round (st : Step s t) : ∀ u, t = .live u → s.round ≤ u.round := by
  cases st with
  | submit | contest => intro u h; cases h; exact Nat.le_refl _
  | submitAnswer r | contestAnswer r => cases r <;> intro u h <;> simp [after] at h <;> subst h <;> simp [Live.round]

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
