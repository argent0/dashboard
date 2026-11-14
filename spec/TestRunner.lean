import Agents.Machine
import Data.Timely

/-!
# The test runner: a machine that runs checks and reports evidence

The one component that runs tests. Its own process. A sole client — the
player — asks for one run on one commit; the runner answers with a
`Timely CheckResult`. Wall-clock budget and load live in the dirty oracle
that produces that answer; the machine carries only the judged `Timely`.
Memory (`μ`) is the runner's alone.

Job certification (minting a pass token into the hub oracle) lives on the
worker→player→hub admission path, not here.

## Jargon

- request: one run on one commit — revision plus the checks to run.
- memory: the runner's private state across requests, `μ`.
- oracle: the stateful process that runs checks under load and yields a
  `Timely CheckResult` (timeout vs timely pass/fail).

-/
namespace TestRunner
open Kernel

/-- One run the player asks for: the checks `checks` at `rev`. A full suite
run is the same shape with `checks` filled to the suite. -/
structure Request where
  rev : Revision
  checks : List String
  deriving Repr, DecidableEq

/-- Pass or fail under `timely`. Open: whether failing names are evidence or
reference; the player hands them to the worker today (`Worker.Reply.sentBack`). -/
inductive CheckResult
  | passed
  | failed (failing : List String)
  deriving Repr, DecidableEq

/-- The runner's live states, over its memory `μ`. -/
inductive Live (μ : Type)
  /-- Waiting for a request. -/
  | idle (m : μ)
  /-- Running request `q`. -/
  | running (m : μ) (q : Request)
  /-- Ready for the player: `Timely CheckResult` (`timeout` | `timely`). -/
  | answered (m : μ) (q : Request) (r : Timely CheckResult)

/-- The runner's ends: it has none; it serves for as long as it runs. -/
inductive End

abbrev State (μ : Type) := At (Live μ) End

/-- The runner's legal transitions. From `running`, one step answers with the
oracle's `Timely CheckResult`: timeout, pass, or fail. -/
inductive Step {μ : Type} : Live μ → State μ → Type
  /-- The player asks for run `q`. -/
  | ask {m} (q : Request) : Step (.idle m) (.live (.running m q))
  /-- The oracle reported timeout. -/
  | overrun {m q} : Step (.running m q) (.live (.answered m q .timeout))
  /-- The oracle reported a timely pass. -/
  | pass {m q} : Step (.running m q) (.live (.answered m q (.timely .passed)))
  /-- The oracle reported a timely fail; `failing` is non-empty. -/
  | fail {m q} (failing : List String) (hf : failing ≠ []) :
      Step (.running m q) (.live (.answered m q (.timely (.failed failing))))
  /-- The player has the answer; the runner keeps what it chooses, `m'`. -/
  | done {m q a} (m' : μ) : Step (.answered m q a) (.live (.idle m'))

/-- The states where the runner acts: it is running a request. -/
def Live.acts {μ : Type} : Live μ → Bool
  | .running .. => true
  | .idle _ | .answered .. => false

def Live.isStart {μ : Type} : Live μ → Bool
  | .idle _ => true
  | .running .. | .answered .. => false

/-- The runner's map: wait, run, answer, wait. -/
def map : Map where
  name := "test runner"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [idle]
  actors := modes% Live [running]
  edges := edges% Live End Step [
    ask : idle ⟶ running,
    overrun : running ⟶ answered,
    pass : running ⟶ answered,
    fail : running ⟶ answered,
    done : answered ⟶ idle]
  peers := ["player"]

/-- The runner as a machine, with memory `μ`. -/
abbrev machine (μ : Type) : Machine where
  Live := Live μ
  End := End
  Step := Step
  mode := Live.ctorIdx
  ending := End.ctorIdx
  label := Step.ctorIdx
  start := Live.isStart
  acts := Live.acts
  map := map
  sound st := by cases st <;> simp [map, At.mode, Live.ctorIdx, Step.ctorIdx]
  startSound s h := by cases s <;> simp_all [Live.isStart, map, Live.ctorIdx]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

variable {μ : Type}

/-- Waiting, the runner's only step is a request. -/
theorem idle_steps {m : μ} {t : State μ} (st : Step (.idle m) t) :
    ∃ q, t = .live (.running m q) := by
  cases st with
  | ask q => exact ⟨q, rfl⟩

/-- A run answers in one step: timeout, or a timely `CheckResult`. -/
theorem running_steps {m : μ} {q : Request} {t : State μ} (st : Step (.running m q) t) :
    t = .live (.answered m q .timeout) ∨
      ∃ cr, t = .live (.answered m q (.timely cr)) := by
  cases st with
  | overrun => exact .inl rfl
  | pass => exact .inr ⟨.passed, rfl⟩
  | fail f _ => exact .inr ⟨.failed f, rfl⟩

/-- An answered request's only step is back to waiting. -/
theorem answered_steps {m : μ} {q : Request} {r : Timely CheckResult} {t : State μ}
    (st : Step (.answered m q r) t) : ∃ m', t = .live (.idle m') := by
  cases st with
  | done m' => exact ⟨m', rfl⟩

/-- One request served: from waiting, through result `r`, to waiting. -/
structure Served {μ : Type} (m m' : μ) where
  request : Request
  result : Timely CheckResult
  toAnswer : (machine μ).Run (.live (.idle m)) (.live (.answered m request result))
  back : Step (.answered m request result) (.live (.idle m'))

-- Examples: one run that fails, one that times out.

def alphaChecks : Request := { rev := "t9", checks := ["alpha-check"] }

/-- The oracle reports a timely fail of `alpha-check`. -/
def failedOnce : Served () () where
  request := alphaChecks
  result := .timely (.failed ["alpha-check"])
  toAnswer := .two (.ask _) (.fail ["alpha-check"] (by decide))
  back := .done ()

/-- The oracle reports timeout. -/
def lateOnce : Served () () where
  request := { rev := "m0", checks := ["suite-a", "suite-b"] }
  result := .timeout
  toAnswer := .two (.ask _) .overrun
  back := .done ()

end TestRunner
