/-
What a rejection costs (`Staged.Rejection.cost`): a strike on one `Reason`,
each with its own counter per task and its limit in the roadmap (spec §10),
spelled as Rust's `config::Reason` spells it.
-/
import Planner.Types

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Rejections and limits (§10)
-- ---------------------------------------------------------------------------

/-- A rejection reason; each has its own strike counter per task. -/
inductive Reason
  /-- Rebase, amend, force push, merge commit (§5). -/
  | history
  /-- A commit that fits no transition, or touches paths it may not. -/
  | ownership
  /-- A finish that changed a pinned file (§8.3). -/
  | pins
  /-- A finish outside the task's scope (§8.3). -/
  | scope
  /-- A finish whose run set fails (§6.6). -/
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
  /-- A spike's finish whose findings or claims fail to validate (§14). -/
  | claims
  /-- A flaky-test-fix post whose evidence shows no flake (§15). -/
  | evidence
  /-- A suite past its `[budget]` (architect-v3 budgets). -/
  | budget
  deriving Repr, DecidableEq, Inhabited

def Reason.all : List Reason :=
  [.history, .ownership, .pins, .scope, .suite, .plan, .post, .review, .accept,
   .retire, .claims, .evidence, .budget]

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
  | .evidence => l.evidence
  | .budget => l.budget

def Reason.encode : Reason → String
  | .history => "history" | .ownership => "ownership" | .pins => "pins"
  | .scope => "scope" | .suite => "suite" | .plan => "plan" | .post => "post"
  | .review => "review" | .accept => "accept" | .retire => "retire"
  | .claims => "claims" | .evidence => "evidence" | .budget => "budget"

def Reason.decode? (s : String) : Option Reason := Reason.all.find? (·.encode == s)

end Spec
