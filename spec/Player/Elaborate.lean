/-
Stage 6, `Staged.elaborate`, reads the two Lean packages of a tree. This is
how it reads them: the architecture and the plan at a commit come from two
oracles applied to its tree (`Oracles`, decisions 5, 7, 8), so the model
reads a manifest or a plan only through them. It imports the data of both
languages and none of their syntax, so their keywords stay free as names
here. A plan's task name is fresh against the hub's refs (§8.1).
-/
import Architect.Types
import Architect.Tests.Types
import Architect.Rules
import Planner.Types
import Player.Trace

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Fresh task names (§8.1, §9)
-- ---------------------------------------------------------------------------

/-- A task name is fresh when no task branch, retired or explored ref uses it
(§8.1, §9's plan row). -/
def fresh (refs : List Ref) (s : TaskName) : Bool :=
  refs.all fun
    | .task t | .retired t | .explored t => t != s
    | _ => true

-- ---------------------------------------------------------------------------
-- The two packages, as data, and their oracles (decisions 5, 7, 8)
-- ---------------------------------------------------------------------------

/-- The tasks package of a tree: the roadmap and every task it declares. -/
structure Plan where
  roadmap : Roadmap := {}
  tasks : List Task := []
  deriving Repr, DecidableEq, Inhabited

/-- Task `t` as the hub log plans it (`Kernel.Plan`), read from the tasks
package: its name, components and brief from its header, and the goal of
its roadmap phase. -/
def Plan.task? (p : Plan) (t : TaskName) : Option Kernel.Plan :=
  (p.tasks.find? (·.header.name == t)).map fun task =>
    let h := task.header
    { name := h.name, components := h.components, brief := h.brief,
      goal := ((p.roadmap.phases.find? (·.id == h.phase)).bind (·.goal)).getD "" }

/-- The oracles for elaborating a tree's packages and exporting them, with
their stated assumptions. `Staged.elaborate` reads them: a failure is a
`Staged.Malformed`, whose cost (`Staged.Rejection.cost`) is `ownership` for
`arch` and `plan` for `plan`. -/
structure Oracles where
  arch : Tree → Except String Manifest
  plan : Tree → Except String Plan
  /-- `arch` reads `architecture/` alone (Rust keys its cache on
  `HEAD:architecture`). -/
  arch_local : ∀ t, arch t = arch (t.restrict Path.inArch)
  /-- `plan` reads `architecture/` and the tasks package. -/
  plan_local : ∀ t, plan t = plan (t.restrict fun p => p.inArch || p.inTasks)
  /-- The tasks package requires the architecture package. -/
  plan_needs_arch : ∀ t e, arch t = .error e → ∃ e', plan t = .error e'

namespace Oracles
variable (o : Oracles)

/-- Equal trees give equal manifests: coherence by construction. -/
theorem arch_coherent {t t' : Tree} (e : t = t') : o.arch t = o.arch t' := by
  rw [e]

theorem arch_eq {t t' : Tree} (e : t.restrict Path.inArch = t'.restrict Path.inArch) :
    o.arch t = o.arch t' := by
  rw [o.arch_local t, o.arch_local t', e]

/-- A commit that changes files of the tasks package alone keeps the
manifest: plan and replan leave the architecture, its export and its run
sets as they were. -/
theorem arch_of_tasks_only {t t' : Tree}
    (e : t.restrict (fun p => !p.inTasks) = t'.restrict (fun p => !p.inTasks)) :
    o.arch t = o.arch t' := by
  have sub : ∀ p : Path, p.inArch → !p.inTasks := by
    intro p; cases p <;> simp [Path.inArch, Path.inTasks]
  apply o.arch_eq
  rw [← t.restrict_sub sub, ← t'.restrict_sub sub, e]

/-- A commit that changes neither package (a prompt, a review, module code)
keeps both the manifest and the plan. -/
theorem plan_of_rest {t t' : Tree}
    (e : t.restrict (fun p => p.inArch || p.inTasks) = t'.restrict (fun p => p.inArch || p.inTasks)) :
    o.arch t = o.arch t' ∧ o.plan t = o.plan t' := by
  have sub : ∀ p : Path, p.inArch → (p.inArch || p.inTasks) := by
    intro p h; simp [h]
  refine ⟨o.arch_eq ?_, by rw [o.plan_local t, o.plan_local t', e]⟩
  rw [← t.restrict_sub sub, ← t'.restrict_sub sub, e]

end Oracles

end Spec
