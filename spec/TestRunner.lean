import Agents.Machine
import Data.Timely

/-!
# The test runner: a machine that runs the suite and reports evidence

The one component that runs tests. Its own process; the player and every role
are its clients. A client asks for one run on one commit; the runner answers
with evidence, in two questions asked in order: in time?, then pass or fail.
Wall-clock duration chooses the arm on a step and is absent from the value.
Memory (`μ`) is the runner's alone.

## Jargon

- client: the player or an agent in one role, asking for a run.
- request: one run on one commit, total or partial.
- memory: the runner's private state across requests, `μ`.
- job certification: a pass-by-construction token that a job's run set passed
  on a revision, `JobCertification`.

-/
namespace TestRunner
open Kernel

/-- Who asks for a run: the player, or an agent in one role. -/
inductive Client
  | player
  | role (r : Role)
  deriving Repr, DecidableEq

/-- A total suite run: every check of the suite at `rev`, as one unit. -/
structure TotalRun where
  rev : Revision
  deriving Repr, DecidableEq

/-- A partial suite run: the checks `checks` of the suite at `rev`. -/
structure PartialRun where
  rev : Revision
  checks : List String
  deriving Repr, DecidableEq

/-- One run a client asks for. -/
inductive Request
  | total (r : TotalRun)
  | part (r : PartialRun)
  deriving Repr, DecidableEq

/-- The two limits, in milliseconds: `totalMs` for a total run, `partialMs`
for a partial run, with `partialMs < totalMs`. The roadmap sets them in
seconds as `[test_time] total` and `partial` (`Dashboard.TestTime`). -/
structure Limits where
  totalMs : Nat
  partialMs : Nat
  deriving Repr, DecidableEq

/-- The limits are well formed: a partial run's limit lies under the total
run's. -/
def Limits.ok (l : Limits) : Bool := l.partialMs < l.totalMs

/-- The limit a request runs under. -/
def Limits.of (l : Limits) : Request → Nat
  | .total _ => l.totalMs
  | .part _ => l.partialMs

/-- Pass or fail under `timely`. Open: whether failing names are evidence or
reference; the player hands them to the worker today (`Worker.Reply.sentBack`). -/
inductive CheckResult
  | passed
  | failed (failing : List String)
  deriving Repr, DecidableEq

/-- Pass-by-construction: `runSet` passed on `rev`. -/
structure JobCertification where
  rev : Revision
  runSet : List String
  deriving Repr, DecidableEq

/-- Always `.timely .passed`. -/
def JobCertification.result (_c : JobCertification) : Timely CheckResult :=
  .timely .passed

/-- The run a certification answers: the partial run of `runSet` on `rev`. -/
def JobCertification.request (c : JobCertification) : Request := .part ⟨c.rev, c.runSet⟩

/-- The runner's live states, over its memory `μ`. -/
inductive Live (μ : Type)
  /-- Waiting for a request. -/
  | idle (m : μ)
  /-- Running request `q`. -/
  | running (m : μ) (q : Request)
  /-- `q` finished within its limit; pass or fail is next. -/
  | completed (m : μ) (q : Request)
  /-- Ready for the client: `Timely CheckResult` (`timeout` | `timely`). -/
  | answered (m : μ) (q : Request) (r : Timely CheckResult)

/-- The runner's ends: it has none; it serves for as long as it runs. -/
inductive End

abbrev State (μ : Type) := At (Live μ) End

/-- The runner's legal transitions, under limits `l`. The order of the two
questions is the order of the states: `pass` and `fail` leave `completed`
alone, and only `complete` reaches it, within the limit. Duration `ms` is
local to `complete`'s premise. -/
inductive Step (l : Limits) {μ : Type} : Live μ → State μ → Type
  /-- A client asks for run `q`. -/
  | ask {m} (q : Request) : Step l (.idle m) (.live (.running m q))
  /-- The run hit its limit: timeout. -/
  | overrun {m q} : Step l (.running m q) (.live (.answered m q .timeout))
  /-- The run finished in `ms`, within its limit. -/
  | complete {m q} (ms : Nat) (h : ms ≤ l.of q) :
      Step l (.running m q) (.live (.completed m q))
  | pass {m q} : Step l (.completed m q) (.live (.answered m q (.timely .passed)))
  /-- Some checks failed: `failing`, at least one. -/
  | fail {m q} (failing : List String) (h : failing ≠ []) :
      Step l (.completed m q) (.live (.answered m q (.timely (.failed failing))))
  /-- The client has the answer; the runner keeps what it chooses, `m'`. -/
  | done {m q a} (m' : μ) : Step l (.answered m q a) (.live (.idle m'))

/-- The states where the runner acts: it runs, then weighs what ran. -/
def Live.acts {μ : Type} : Live μ → Bool
  | .running .. | .completed .. => true
  | .idle _ | .answered .. => false

def Live.isStart {μ : Type} : Live μ → Bool
  | .idle _ => true
  | .running .. | .completed .. | .answered .. => false

/-- The runner's map: a cycle from waiting, through the two questions, to
waiting. -/
def map : Map where
  name := "test runner"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [idle]
  actors := modes% Live [running, completed]
  edges := edges% Live End Step [
    ask : idle ⟶ running,
    overrun : running ⟶ answered,
    complete : running ⟶ completed,
    pass : completed ⟶ answered,
    fail : completed ⟶ answered,
    done : answered ⟶ idle]
  peers := ["player", "architect", "planner", "foreman", "worker"]

/-- The runner as a machine, under limits `l`, with memory `μ`. -/
abbrev machine (l : Limits) (μ : Type) : Machine where
  Live := Live μ
  End := End
  Step := Step l
  mode := Live.ctorIdx
  ending := End.ctorIdx
  label := Step.ctorIdx
  start := Live.isStart
  acts := Live.acts
  map := map
  sound st := by cases st <;> simp [map, At.mode, Live.ctorIdx, Step.ctorIdx]
  startSound s h := by cases s <;> simp_all [Live.isStart, map, Live.ctorIdx]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

variable {l : Limits} {μ : Type}

/-- Waiting, the runner's only step is a request. -/
theorem idle_steps {m : μ} {t : State μ} (st : Step l (.idle m) t) :
    ∃ q, t = .live (.running m q) := by
  cases st with
  | ask q => exact ⟨q, rfl⟩

/-- A run goes one of two ways: timeout, or completed within its limit. -/
theorem running_steps {m : μ} {q : Request} {t : State μ} (st : Step l (.running m q) t) :
    t = .live (.answered m q .timeout) ∨
      ∃ ms, ms ≤ l.of q ∧ t = .live (.completed m q) := by
  cases st with
  | overrun => exact .inl rfl
  | complete ms h => exact .inr ⟨ms, h, rfl⟩

/-- A completed run is answered timely: a `CheckResult` under `timely`. -/
theorem completed_timely {m m' : μ} {q q' : Request} {r : Timely CheckResult}
    (st : Step l (.completed m q) (.live (.answered m' q' r))) :
    ∃ cr, r = .timely cr := by
  cases st with
  | pass => exact ⟨_, rfl⟩
  | fail f _ => exact ⟨_, rfl⟩

/-- An answered request's only step is back to waiting. -/
theorem answered_steps {m : μ} {q : Request} {r : Timely CheckResult} {t : State μ}
    (st : Step l (.answered m q r) t) : ∃ m', t = .live (.idle m') := by
  cases st with
  | done m' => exact ⟨m', rfl⟩

/-- One request served: from waiting, through result `r`, to waiting. -/
structure Served (l : Limits) {μ : Type} (m m' : μ) where
  request : Request
  result : Timely CheckResult
  toAnswer : (machine l μ).Run (.live (.idle m)) (.live (.answered m request result))
  back : Step l (.answered m request result) (.live (.idle m'))

-- Examples: one partial run that fails, one total run that times out.

def limits : Limits := { totalMs := 600000, partialMs := 60000 }
example : limits.ok = true := rfl

def alphaChecks : Request := .part { rev := "t9", checks := ["alpha-check"] }

/-- A partial run finishes within its limit and fails `alpha-check`. -/
def failedOnce : Served limits () () where
  request := alphaChecks
  result := .timely (.failed ["alpha-check"])
  toAnswer := .next (.ask _) (.next (.complete 1200 (by decide))
    (.one (.fail ["alpha-check"] (by decide))))
  back := .done ()

/-- A total run hit its limit: timeout, with no check result. -/
def lateTotal : Served limits () () where
  request := .total { rev := "m0" }
  result := .timeout
  toAnswer := .two (.ask _) .overrun
  back := .done ()

end TestRunner
