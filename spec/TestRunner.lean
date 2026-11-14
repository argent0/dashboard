import Agents.Machine

/-!
# The test runner: a machine that runs the suite and reports evidence

The one component that runs tests (operator, 2026-10-25). Its own process;
the player and every role are its clients. A client asks for one run on one
commit; the runner answers with evidence, in two questions asked in order:

1. Timing: did the run complete within its limit?
2. Passing: given it completed, does it pass? A late run has no answer here.

There are two kinds of run, each with its own limit:

- A total suite run asks: does the whole suite, on this commit, complete
  within `Limits.totalMs`, and does it pass? Evidence on the code as
  one unit (spec §6.2).
- A partial suite run asks: do these checks, on this commit, complete
  within `Limits.partialMs`, and do they pass? Its limit holds for
  the run as a whole, whatever its size (spec §6.6). A partial run holding
  every check stays partial.

The runner's memory (`μ`) is its own: it decides alone whether to run a check
or answer from what it holds, deterministically. A report says what this
run did, on this request, with the memory the runner had at that moment.
Clients read reports alone.

## Jargon

- client: the player or an agent in one role, asking for a run.
- request: one run on one commit, total or partial.
- report: the runner's answer: the timing, then the passing, and the run's
  wall time for reference.
- memory: the runner's private state across requests, `μ`.
- job certification: a passing report on a job's whole run set, with its
  proof, `JobCertification`.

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

/-- The second question, asked of a run that completed in time.

Open: whether the failing checks' names are evidence or reference; the
player hands them to the worker today (`Worker.Reply.sentBack`). -/
inductive Passing
  | passed
  | failed (failing : List String)
  deriving Repr, DecidableEq

/-- The first question. Passing exists only under `inTime`, so a late run
has no passing by its type. -/
inductive Timing
  | late
  | inTime (p : Passing)
  deriving Repr, DecidableEq

/-- What a client reads: the evidence, and the run's wall time for
reference. -/
structure Report where
  timing : Timing
  ms : Nat
  deriving Repr, DecidableEq

/-- The report reads a pass: the run completed in time and passed. -/
def Report.passed : Report → Bool
  | ⟨.inTime .passed, _⟩ => true
  | ⟨.inTime (.failed _), _⟩ | ⟨.late, _⟩ => false

/-- A job's certification: the runner's proof that the run set `runSet`
passed on `rev`, in time. The worker attaches it to its submission; the hub
stores it; the foreman reviews it. -/
structure JobCertification where
  rev : Revision
  runSet : List String
  report : Report
  passed : report.passed = true
  deriving Repr, DecidableEq

/-- The run a certification answers: the partial run of `runSet` on `rev`. -/
def JobCertification.request (c : JobCertification) : Request := .part ⟨c.rev, c.runSet⟩

/-- The runner's live states, over its memory `μ`. -/
inductive Live (μ : Type)
  /-- Waiting for a request. -/
  | idle (m : μ)
  /-- Running request `q`. -/
  | running (m : μ) (q : Request)
  /-- `q` completed in `ms`, within its limit; passing is next. -/
  | completed (m : μ) (q : Request) (ms : Nat)
  /-- The report on `q` is ready for its client. -/
  | answered (m : μ) (q : Request) (r : Report)

/-- The runner's ends: it has none; it serves for as long as it runs. -/
inductive End

abbrev State (μ : Type) := At (Live μ) End

/-- The runner's legal transitions, under limits `l`. The order of the two
questions is the order of the states: `pass` and `fail` leave `completed`
alone, and only `complete` reaches it, within the limit. -/
inductive Step (l : Limits) {μ : Type} : Live μ → State μ → Type
  /-- A client asks for run `q`. -/
  | ask {m} (q : Request) : Step l (.idle m) (.live (.running m q))
  /-- The run hit its limit: late, stopped at the limit. -/
  | overrun {m q} : Step l (.running m q) (.live (.answered m q ⟨.late, l.of q⟩))
  /-- The run completed in `ms`, within its limit. -/
  | complete {m q} (ms : Nat) (h : ms ≤ l.of q) :
      Step l (.running m q) (.live (.completed m q ms))
  | pass {m q ms} : Step l (.completed m q ms) (.live (.answered m q ⟨.inTime .passed, ms⟩))
  /-- Some checks failed: `failing`, at least one. -/
  | fail {m q ms} (failing : List String) (h : failing ≠ []) :
      Step l (.completed m q ms) (.live (.answered m q ⟨.inTime (.failed failing), ms⟩))
  /-- The client has the report; the runner keeps what it chooses, `m'`. -/
  | done {m q r} (m' : μ) : Step l (.answered m q r) (.live (.idle m'))

/-- The states where the runner acts: it runs, then weighs what ran. -/
def Live.acts {μ : Type} : Live μ → Bool
  | .running .. | .completed .. => true
  | .idle _ | .answered .. => false

def Live.isStart {μ : Type} : Live μ → Bool
  | .idle _ => true
  | .running .. | .completed .. | .answered .. => false

/-- The runner's map: a cycle from waiting, through timing and passing, to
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

/-- A run goes one of two ways: late, or completed within its limit. -/
theorem running_steps {m : μ} {q : Request} {t : State μ} (st : Step l (.running m q) t) :
    t = .live (.answered m q ⟨.late, l.of q⟩) ∨ ∃ ms, ms ≤ l.of q ∧ t = .live (.completed m q ms) := by
  cases st with
  | overrun => exact .inl rfl
  | complete ms h => exact .inr ⟨ms, h, rfl⟩

/-- A completed run is answered in time: passing follows timing. -/
theorem completed_inTime {m m' : μ} {q q' : Request} {ms : Nat} {r : Report}
    (st : Step l (.completed m q ms) (.live (.answered m' q' r))) :
    ∃ p, r = ⟨.inTime p, ms⟩ := by
  cases st with
  | pass => exact ⟨_, rfl⟩
  | fail f _ => exact ⟨_, rfl⟩

/-- An answered request's only step is back to waiting. -/
theorem answered_steps {m : μ} {q : Request} {r : Report} {t : State μ}
    (st : Step l (.answered m q r) t) : ∃ m', t = .live (.idle m') := by
  cases st with
  | done m' => exact ⟨m', rfl⟩

/-- One request served: from waiting, through the report `r`, to waiting. -/
structure Served (l : Limits) {μ : Type} (m m' : μ) where
  request : Request
  report : Report
  toAnswer : (machine l μ).Run (.live (.idle m)) (.live (.answered m request report))
  back : Step l (.answered m request report) (.live (.idle m'))

-- Examples: one partial run that fails, one total run that is late.

def limits : Limits := { totalMs := 600000, partialMs := 60000 }
example : limits.ok = true := rfl

def alphaChecks : Request := .part { rev := "t9", checks := ["alpha-check"] }

/-- A partial run completes in 1.2 s and fails `alpha-check`. -/
def failedOnce : Served limits () () where
  request := alphaChecks
  report := ⟨.inTime (.failed ["alpha-check"]), 1200⟩
  toAnswer := .next (.ask _) (.next (.complete 1200 (by decide))
    (.one (.fail ["alpha-check"] (by decide))))
  back := .done ()

/-- A total run stopped at its limit: late, with no passing. -/
def lateTotal : Served limits () () where
  request := .total { rev := "m0" }
  report := ⟨.late, 600000⟩
  toAnswer := .two (.ask _) .overrun
  back := .done ()

end TestRunner
