import Agents.Machine
import Data.Timely

/-!
# The test runner: a machine that runs the suite and reports evidence

The one component that runs tests (operator, 2026-10-25). Its own process;
the player and every role are its clients. A client asks for one run on one
commit; the runner answers with evidence, in two questions asked in order:

1. Did we get an answer in time? — `Timely` (`timeout` | `timely …`)
2. What was the answer? — `CheckResult` (`passed` | `failed`), under `timely`

There are two kinds of run, each with its own limit:

- A total suite run asks: does the whole suite, on this commit, complete
  within `Limits.totalMs`, and does it pass? Evidence on the code as
  one unit (spec §6.2).
- A partial suite run asks: do these checks, on this commit, complete
  within `Limits.partialMs`, and do they pass? Its limit holds for
  the run as a whole, whatever its size (spec §6.6). A partial run holding
  every check stays partial.

The runner's memory (`μ`) is its own: it decides alone whether to run a check
or answer from what it holds, deterministically. A check answer says what this
run did, on this request, with the memory the runner had at that moment.
Clients read check answers alone. Wall-clock duration is used only to choose
`timeout` vs `timely` on a step; it is absent from the answer.

## Jargon

- client: the player or an agent in one role, asking for a run.
- request: one run on one commit, total or partial.
- check result: pass or fail (with failing check names) for a timely finish.
- check answer: `Timely CheckResult` — both questions, in order.
- memory: the runner's private state across requests, `μ`.
- job certification: a pass-by-construction token that a job's run set passed
  on a revision, `JobCertification`.

Replaces: spec §6.2 "The project suite", §6.6 "Scoped runs", §16 retries
(gone: one run decides), §15 flaky-test fixes (gone with them), §15.1
test-speedups (gone with them).
-/
namespace TestRunner
open Kernel

/-- Who asks for a run: the player, or an agent in one role. -/
inductive Client
  | player
  | role (r : Role)
  deriving Repr, DecidableEq

/-- A total suite run: every check of the suite at `rev`, as one unit (spec
§6.2). -/
structure TotalRun where
  rev : Revision
  deriving Repr, DecidableEq

/-- A partial suite run: the checks `checks` of the suite at `rev` (spec
§6.6). -/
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

/-- The second question: what was the answer, given a timely finish.

Open: whether the failing checks' names are evidence or reference; the
player hands them to the worker today (`Worker.Reply.sentBack`). -/
inductive CheckResult
  | passed
  | failed (failing : List String)
  deriving Repr, DecidableEq

/-- Both questions, in order: did it finish in time? If yes, passed or failed?
Duration stays on the step that chose the arm; it is absent here. -/
abbrev CheckAnswer := Timely CheckResult

/-- A job's certification: the run set `runSet` passed on `rev`. Pass by
construction — the token *is* a pass; recover the answer as
`.timely .passed`. The worker attaches it to its submission; the hub stores
it; the foreman reviews it. -/
structure JobCertification where
  rev : Revision
  runSet : List String
  deriving Repr, DecidableEq

/-- The check answer a certification stands for. -/
def JobCertification.answer (_c : JobCertification) : CheckAnswer :=
  .timely .passed

/-- The run a certification answers: the partial run of `runSet` on `rev`. -/
def JobCertification.request (c : JobCertification) : Request := .part ⟨c.rev, c.runSet⟩

/-- The runner's live states, over its memory `μ`. -/
inductive Live (μ : Type)
  /-- Waiting for a request. -/
  | idle (m : μ)
  /-- Running request `q`. -/
  | running (m : μ) (q : Request)
  /-- `q` finished within its limit; the check result is next. -/
  | completed (m : μ) (q : Request)
  /-- The check answer on `q` is ready for its client. -/
  | answered (m : μ) (q : Request) (a : CheckAnswer)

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
theorem completed_timely {m m' : μ} {q q' : Request} {a : CheckAnswer}
    (st : Step l (.completed m q) (.live (.answered m' q' a))) :
    ∃ r, a = .timely r := by
  cases st with
  | pass => exact ⟨_, rfl⟩
  | fail f _ => exact ⟨_, rfl⟩

/-- An answered request's only step is back to waiting. -/
theorem answered_steps {m : μ} {q : Request} {a : CheckAnswer} {t : State μ}
    (st : Step l (.answered m q a) t) : ∃ m', t = .live (.idle m') := by
  cases st with
  | done m' => exact ⟨m', rfl⟩

/-- One request served: from waiting, through the answer `a`, to waiting. -/
structure Served (l : Limits) {μ : Type} (m m' : μ) where
  request : Request
  answer : CheckAnswer
  toAnswer : (machine l μ).Run (.live (.idle m)) (.live (.answered m request answer))
  back : Step l (.answered m request answer) (.live (.idle m'))

-- Examples: one partial run that fails, one total run that times out.

def limits : Limits := { totalMs := 600000, partialMs := 60000 }
example : limits.ok = true := rfl

def alphaChecks : Request := .part { rev := "t9", checks := ["alpha-check"] }

/-- A partial run finishes within its limit and fails `alpha-check`. -/
def failedOnce : Served limits () () where
  request := alphaChecks
  answer := .timely (.failed ["alpha-check"])
  toAnswer := .next (.ask _) (.next (.complete 1200 (by decide))
    (.one (.fail ["alpha-check"] (by decide))))
  back := .done ()

/-- A total run hit its limit: timeout, with no check result. -/
def lateTotal : Served limits () () where
  request := .total { rev := "m0" }
  answer := .timeout
  toAnswer := .two (.ask _) .overrun
  back := .done ()

end TestRunner
