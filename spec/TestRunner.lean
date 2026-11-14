import Agents.Machine
import Data.Timely

/-!
# The test runner: a machine that runs checks and reports evidence

The one component that runs tests. Its own process. A sole client — the
player — asks for one run on one commit; the runner answers with a
`Timely CheckResult`. Wall-clock budget and load live in the dirty oracle
that produces that answer; the machine carries only the judged `Timely`.
Memory (`μ`) is the runner's alone; `Memory` laws let it reuse a prior
answer for the same `Request` and skip the oracle. `ask` requires a miss
(`lookup = none`); a hit takes only `reuse`. Invalidating a cached key
(so a later `ask` is legal again) is an open neighbor.

Job certification (minting a pass token into the hub oracle) lives on the
worker→player→hub admission path, not here.

## Jargon

- request: one run on one commit — revision plus the checks to run.
- memory: the runner's private state across requests, `μ`.
- reuse: idle → answered from `lookup`, without `running` (Lean reserves
  `recall` as a command name).
- ask: idle → running when `lookup` misses; exclusive with `reuse` for
  that key.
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

/-- How opaque `μ` stores prior answers. Full `Timely`, including timeout.
Invalidate of a key is a parked neighbor. -/
structure Memory (μ : Type) where
  lookup : μ → Request → Option (Timely CheckResult)
  remember : μ → Request → Timely CheckResult → μ
  /-- Remembering `q` yields that answer at `q`. -/
  lookup_remember_same :
    ∀ m q a, lookup (remember m q a) q = some a
  /-- Remembering `q` leaves every other key alone. -/
  lookup_remember_other :
    ∀ m q q' a, q ≠ q' → lookup (remember m q a) q' = lookup m q'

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

/-- The runner's legal transitions. From `idle`, `ask` runs the oracle on
a miss, or `reuse` serves a cached `Timely` on a hit. From `running`, one
step answers with the oracle's `Timely CheckResult`. `done` writes that
answer into `μ`. -/
inductive Step {μ : Type} (M : Memory μ) : Live μ → State μ → Type
  /-- Miss: run `q` on the oracle. -/
  | ask {m q} (h : M.lookup m q = none) :
      Step M (.idle m) (.live (.running m q))
  /-- Hit: cached answer for `q`; skip the oracle. -/
  | reuse {m q r} (h : M.lookup m q = some r) :
      Step M (.idle m) (.live (.answered m q r))
  /-- The oracle reported timeout. -/
  | overrun {m q} : Step M (.running m q) (.live (.answered m q .timeout))
  /-- The oracle reported a timely pass. -/
  | pass {m q} : Step M (.running m q) (.live (.answered m q (.timely .passed)))
  /-- The oracle reported a timely fail; `failing` is non-empty. -/
  | fail {m q} (failing : List String) (hf : failing ≠ []) :
      Step M (.running m q) (.live (.answered m q (.timely (.failed failing))))
  /-- The player has the answer; the runner remembers `(q, a)`. -/
  | done {m q a} :
      Step M (.answered m q a) (.live (.idle (M.remember m q a)))

/-- The states where the runner acts: it is running a request. -/
def Live.acts {μ : Type} : Live μ → Bool
  | .running .. => true
  | .idle _ | .answered .. => false

def Live.isStart {μ : Type} : Live μ → Bool
  | .idle _ => true
  | .running .. | .answered .. => false

/-- The runner's map: wait, run or reuse, answer, wait. -/
def map : Map where
  name := "test runner"
  live := ``Live
  ends := ``End
  step := ``Step
  starts := modes% Live [idle]
  actors := modes% Live [running]
  edges := edges% Live End Step [
    ask : idle ⟶ running,
    reuse : idle ⟶ answered,
    overrun : running ⟶ answered,
    pass : running ⟶ answered,
    fail : running ⟶ answered,
    done : answered ⟶ idle]
  peers := ["player"]

/-- The runner as a machine, with memory `μ` and its `Memory` laws. -/
abbrev machine (μ : Type) (M : Memory μ) : Machine where
  Live := Live μ
  End := End
  Step := Step M
  mode := Live.ctorIdx
  ending := End.ctorIdx
  label := Step.ctorIdx
  start := Live.isStart
  acts := Live.acts
  map := map
  sound st := by cases st <;> simp [map, At.mode, Live.ctorIdx, Step.ctorIdx]
  startSound s h := by cases s <;> simp_all [Live.isStart, map, Live.ctorIdx]
  actsSound s := by cases s <;> simp [Live.acts, map, Live.ctorIdx]

variable {μ : Type} {M : Memory μ}

/-- Waiting, miss asks and hit reuses — a partition on `lookup`. -/
theorem idle_steps {m : μ} {t : State μ} (st : Step M (.idle m) t) :
    (∃ q, M.lookup m q = none ∧ t = .live (.running m q)) ∨
      ∃ q r, M.lookup m q = some r ∧ t = .live (.answered m q r) := by
  cases st with
  | ask h => exact .inl ⟨_, h, rfl⟩
  | reuse h => exact .inr ⟨_, _, h, rfl⟩

/-- A run answers in one step: timeout, or a timely `CheckResult`. -/
theorem running_steps {m : μ} {q : Request} {t : State μ} (st : Step M (.running m q) t) :
    t = .live (.answered m q .timeout) ∨
      ∃ cr, t = .live (.answered m q (.timely cr)) := by
  cases st with
  | overrun => exact .inl rfl
  | pass => exact .inr ⟨.passed, rfl⟩
  | fail f _ => exact .inr ⟨.failed f, rfl⟩

/-- An answered request's only step is back to waiting with that answer remembered. -/
theorem answered_steps {m : μ} {q : Request} {r : Timely CheckResult} {t : State μ}
    (st : Step M (.answered m q r) t) :
    t = .live (.idle (M.remember m q r)) := by
  cases st with
  | done => rfl

/-- One request served: from waiting, through result `r`, to waiting with
`r` remembered. -/
structure Served {μ : Type} (M : Memory μ) (m : μ) where
  request : Request
  result : Timely CheckResult
  toAnswer : (machine μ M).Run (.live (.idle m)) (.live (.answered m request result))
  back : Step M (.answered m request result) (.live (.idle (M.remember m request result)))

-- Store example: association list; newest write wins at a key.

abbrev Store := List (Request × Timely CheckResult)

def Store.lookup : Store → Request → Option (Timely CheckResult)
  | [], _ => none
  | (q', r) :: rest, q => if q = q' then some r else lookup rest q

def Store.erase : Store → Request → Store
  | [], _ => []
  | (q', r) :: rest, q => if q = q' then erase rest q else (q', r) :: erase rest q

def Store.remember (m : Store) (q : Request) (a : Timely CheckResult) : Store :=
  (q, a) :: erase m q

theorem Store.lookup_erase_same (m : Store) (q : Request) :
    Store.lookup (Store.erase m q) q = none := by
  induction m with
  | nil => rfl
  | cons p ps ih =>
    rcases p with ⟨qp, rp⟩
    by_cases h : q = qp
    · simp [Store.erase, h]; simpa [h] using ih
    · simp [Store.erase, Store.lookup, h, ih]

theorem Store.lookup_erase_other (m : Store) (q q' : Request) (hne : q ≠ q') :
    Store.lookup (Store.erase m q) q' = Store.lookup m q' := by
  induction m with
  | nil => rfl
  | cons p ps ih =>
    rcases p with ⟨qp, rp⟩
    by_cases hqp : q = qp
    · by_cases hqp' : q' = qp
      · exact (hne (hqp.trans hqp'.symm)).elim
      · simp [Store.erase, Store.lookup, hqp, hqp']
        simpa [hqp] using ih
    · by_cases hqp' : q' = qp
      · simp [Store.erase, Store.lookup, hqp, hqp']
      · simp [Store.erase, Store.lookup, hqp, hqp', ih]

theorem Store.lookup_remember_same (m : Store) (q : Request) (a : Timely CheckResult) :
    Store.lookup (Store.remember m q a) q = some a := by
  simp [Store.remember, Store.lookup]

theorem Store.lookup_remember_other (m : Store) (q q' : Request) (a : Timely CheckResult)
    (hne : q ≠ q') :
    Store.lookup (Store.remember m q a) q' = Store.lookup m q' := by
  simp [Store.remember, Store.lookup, Ne.symm hne,
    Store.lookup_erase_other m q q' hne]

def storeMemory : Memory Store where
  lookup := Store.lookup
  remember := Store.remember
  lookup_remember_same := Store.lookup_remember_same
  lookup_remember_other := Store.lookup_remember_other

def alphaChecks : Request := { rev := "t9", checks := ["alpha-check"] }

/-- The oracle reports a timely fail of `alpha-check`. -/
def failedOnce : Served storeMemory [] where
  request := alphaChecks
  result := .timely (.failed ["alpha-check"])
  toAnswer := .two (.ask (by simp [storeMemory, Store.lookup]))
    (.fail ["alpha-check"] (by decide))
  back := .done

/-- The oracle reports timeout. -/
def lateOnce : Served storeMemory [] where
  request := { rev := "m0", checks := ["suite-a", "suite-b"] }
  result := .timeout
  toAnswer := .two (.ask (by simp [storeMemory, Store.lookup])) .overrun
  back := .done

/-- After `failedOnce`, the same key is served from memory. -/
def afterFail : Store :=
  storeMemory.remember [] alphaChecks (.timely (.failed ["alpha-check"]))

def reusedOnce : Served storeMemory afterFail where
  request := alphaChecks
  result := .timely (.failed ["alpha-check"])
  toAnswer := .one <| .reuse (by
    simp [afterFail, storeMemory, Store.lookup, Store.remember, Store.erase, alphaChecks])
  back := .done

end TestRunner
