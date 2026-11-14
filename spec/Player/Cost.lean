/-
What a rejection costs (`Staged.Rejection.cost`): a strike on one `Reason`,
each with its own counter per task and its limit in the roadmap,
spelled as Rust's `config::Reason` spells it.
-/
import Planner.Types

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Rejections and limits
-- ---------------------------------------------------------------------------

/-- A rejection reason; each has its own strike counter per task. -/
inductive Reason
  /-- Rebase, amend, force push, merge commit. -/
  | history
  /-- A commit that fits no transition, or touches paths it may not. -/
  | ownership
  /-- A finish that changed a pinned file. -/
  | pins
  /-- A finish outside the task's scope. -/
  | scope
  /-- A finish whose run set fails. -/
  | suite
  /-- An invalid plan or replan: bad task name, bad dependency, cycle. -/
  | plan
  /-- A post whose task check passes, or whose dependencies are unmet. -/
  | post
  /-- A send-back whose run set still passes. -/
  | review
  /-- An accept or trim while the task is other than `tested`. -/
  | accept
  /-- A retire of a task in flight and unescalated. -/
  | retire
  /-- A spike's finish whose findings or claims fail to validate. -/
  | claims
  /-- A test run past its `[test_time]` limit (`Timely.timeout`). -/
  | testsLate
  deriving Repr, DecidableEq, Inhabited

def Reason.all : List Reason :=
  [.history, .ownership, .pins, .scope, .suite, .plan, .post, .review, .accept,
   .retire, .claims, .testsLate]

def _root_.Dashboard.StrikeLimits.limit (l : StrikeLimits) : Reason → Nat
  | .history => l.history
  | .ownership => l.ownership
  | .pins => l.pins
  | .scope => l.scope
  | .suite => l.suite
  | .plan => l.plan
  | .post => l.post
  | .review => l.review
  | .accept => l.accept
  | .retire => l.retire
  | .claims => l.claims
  | .testsLate => l.tests_late

def Reason.encode : Reason → String
  | .history => "history" | .ownership => "ownership" | .pins => "pins"
  | .scope => "scope" | .suite => "suite" | .plan => "plan" | .post => "post"
  | .review => "review" | .accept => "accept" | .retire => "retire"
  | .claims => "claims" | .testsLate => "tests_late"

def Reason.decode? (s : String) : Option Reason := Reason.all.find? (·.encode == s)

end Spec
