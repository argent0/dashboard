/-
The vocabulary (spec §2, §4, §8, §10): what the hub holds and who writes to
it. Git is abstract here: a commit is parents plus a tree, a tree a snapshot
of files, the hub a map from ref to commit. The model compares task names, refs
and paths; their git spelling lives in the decoders at the end.

The architecture and the plan at a commit come from two oracles applied to
its tree (`Oracles`): the model reads a manifest or a plan only through them.
It imports the data of both languages and none of their syntax, so their
keywords stay free as names here.
-/
import Architect.Types
import Architect.Tests.Types
import Architect.Rules
import Planner.Types
import Agents.Kernel

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Authors (§2, §4) and owners
-- ---------------------------------------------------------------------------

/-- Who wrote a commit: an agent, in its role's clone, or the player itself
(merges, syncs). The player sets it from the clone it fetched the commit from
(§4: provenance by fetch source); git spells it as the author name. The
player writes every ref.

- agent: a session acting in one role, in that role's own clone.
- clone: a role's private repository; the player fetches its branches.
- player: the process that checks each commit, merges, and moves every ref.
- fetch: the player copies a clone's branch into the hub's `refs/incoming/`. -/
inductive Author
  | agent (r : Kernel.Role)
  | player
  deriving Repr, DecidableEq, Inhabited

instance : Coe Kernel.Role Author := ⟨.agent⟩

/-- What a ledger entry belongs to: a task, or a commit to `main` by the
architect or the planner (spelled `_main`), which is shown and never counted
(§10). -/
inductive Owner
  | main
  | task (s : TaskName)
  deriving Repr, DecidableEq, Inhabited

-- ---------------------------------------------------------------------------
-- Files (§8.2)
-- ---------------------------------------------------------------------------

/-- A file of a tree, named by the role the hub gives it. `rel` is a path as
segments, so rules compare prefixes with `List.isPrefixOf` and `decide`
reaches them. -/
inductive Path
  /-- `tasks/Roadmap.lean`: phases, limits, `docs_paths` (decision 6). -/
  | roadmap
  /-- `prompts.kdl`: every prompt the player sends (§19). -/
  | prompts
  /-- `tasks/<task>/Task.lean`: the task's declaration. -/
  | taskDecl (s : TaskName)
  /-- `tasks/<task>/prompt.md`: the foreman's instructions to the worker. -/
  | prompt (s : TaskName)
  /-- `tasks/<task>/reviews/r<round>.md`: a send-back's note. -/
  | review (s : TaskName) (round : Nat)
  /-- Any other file under `tasks/<task>/`: a spike's questions, baselines,
  claims and findings (§14), a contest (§18). -/
  | taskFile (s : TaskName) (rel : List String)
  /-- `architecture/Tests/<task>.lean`: the checks a task's post adds (§6.3). -/
  | tests (s : TaskName)
  /-- `architecture/Tests/<task>.worker.lean`: the checks its worker adds. -/
  | workerTests (s : TaskName)
  /-- Any other file under `architecture/`. -/
  | arch (rel : List String)
  /-- Module sources, docs, test files: everything else, by its full path. -/
  | other (rel : List String)
  deriving Repr, DecidableEq, Inhabited

/-- The task a file under `tasks/<task>/` belongs to. -/
def Path.task? : Path → Option TaskName
  | .taskDecl s | .prompt s | .review s _ | .taskFile s _ => some s
  | _ => none

/-- A file of the architecture package: what the manifest oracle reads. -/
def Path.inArch : Path → Bool
  | .arch _ | .tests _ | .workerTests _ => true
  | _ => false

/-- A file of the tasks package that the plan oracle reads beyond
`architecture/`: the roadmap and the task declarations. -/
def Path.inTasks : Path → Bool
  | .roadmap | .taskDecl _ => true
  | _ => false

/-- A file's contents, named by git's blob hash. -/
structure Blob where
  id : String
  deriving Repr, DecidableEq, Inhabited

/-- A snapshot of files, one entry per path. Built by `Tree.ofList` in the
decoder's order, so equal snapshots are equal values. Directories and modes
stay outside. -/
structure Tree where
  files : List (Path × Blob) := []
  deriving Repr, DecidableEq, Inhabited

def Tree.get (t : Tree) (p : Path) : Option Blob :=
  (t.files.find? (·.1 == p)).map (·.2)

/-- The files of `t` that `keep` holds for. -/
def Tree.restrict (t : Tree) (keep : Path → Bool) : Tree :=
  ⟨t.files.filter (keep ·.1)⟩

theorem Tree.restrict_restrict (t : Tree) (p q : Path → Bool) :
    (t.restrict p).restrict q = t.restrict (fun x => p x && q x) := by
  simp [Tree.restrict, List.filter_filter, Bool.and_comm]

/-- Restricting to `q` after `p` is restricting to `q` alone, when `q`
implies `p`. -/
theorem Tree.restrict_sub (t : Tree) {p q : Path → Bool} (h : ∀ x, q x → p x) :
    (t.restrict p).restrict q = t.restrict q := by
  rw [Tree.restrict_restrict]
  congr 2
  funext x
  cases hq : q x <;> simp [h x, hq]

/-- A commit: who made it, its parents, its tree and its message (markers,
§5, are read from the subject; the player's merge carries `Task: <task>`). -/
structure Commit where
  id : String
  author : Author
  parents : List String := []
  tree : Tree := {}
  message : String := ""
  deriving Repr, DecidableEq, Inhabited

-- ---------------------------------------------------------------------------
-- Refs (§4, §8.1)
-- ---------------------------------------------------------------------------

/-- A numbered ledger per owner: `refs/<kind>/<owner>/<n>`. -/
inductive LedgerKind
  /-- A rejected commit, kept as evidence (§5). -/
  | rejected
  /-- A commit whose check wrote outside its view (§20). -/
  | impure
  /-- A check that passed only on retry (§16). -/
  | flakes
  deriving Repr, DecidableEq, Inhabited

/-- The player's per-task records: `refs/dashboard/<kind>/<task>`. -/
inductive DashKind
  /-- The commit the pins were taken from (§8.3). -/
  | pins
  /-- A finish held while the hub moved (§20). -/
  | held
  | escalated
  | released
  /-- The `main` commit a task branch last saw (§11). -/
  | base
  /-- The foreman's last commit, and the step it was asked (§17). -/
  | foremanTip
  | foremanAsked
  deriving Repr, DecidableEq, Inhabited

/-- A notes ref, one per record kind: `refs/notes/dashboard[-<kind>]`. -/
inductive NoteKind
  /-- `refs/notes/dashboard`: check results per commit (§9). -/
  | checks
  /-- Check results per view tree (§9, §20). -/
  | views
  | speedups
  | runsets
  | relaunches
  | rejections
  | impurities
  | imports
  | flakes
  | explorations
  | escalations
  | escalationsCleared
  | conflicts
  | budgetRaises
  | arch
  | foremanReports
  deriving Repr, DecidableEq, Inhabited

/-- An agent's branch, fetched from its role's clone before import:
`refs/incoming/<role>/<owner>` (§4). Its owner is `_main` for the branch onto
`main`, or the task the branch builds; its commits are the role's.

- import: the player moves `main` or a task branch onto the commits it accepts. -/
structure Incoming where
  role : Kernel.Role
  owner : Owner
  deriving Repr, DecidableEq, Inhabited

/-- Every ref the player writes or reads in the hub. -/
inductive Ref
  /-- `refs/heads/main`. -/
  | main
  /-- `refs/heads/task/<task>`: one per task, created at plan (§8.1). -/
  | task (s : TaskName)
  /-- `refs/retired/<task>`: a retired task's branch; its name stays used. -/
  | retired (s : TaskName)
  /-- `refs/explored/<task>`: a concluded spike's branch (§14). -/
  | explored (s : TaskName)
  | ledger (k : LedgerKind) (o : Owner) (n : Nat)
  | incoming (i : Incoming)
  | dashboard (k : DashKind) (s : TaskName)
  /-- `refs/dashboard/escalation-cleared/<task>/<n>`. -/
  | escalationCleared (s : TaskName) (n : Nat)
  /-- `refs/dashboard/test/<id>`, `refs/dashboard/queue/<id>`: a run's
  snapshot, deleted after the run. -/
  | test (id : String)
  | queue (id : String)
  /-- A notes ref; `Hub.notes` holds what it annotates. -/
  | note (k : NoteKind)
  deriving Repr, DecidableEq, Inhabited

/-- The hub: every commit it holds, the refs that point at them, and the
notes, as (kind, annotated commit, note). Only the player changes it. -/
structure Hub where
  commits : List Commit := []
  refs : List (Ref × String) := []
  notes : List (NoteKind × String × Blob) := []
  deriving Repr, DecidableEq, Inhabited

def Hub.commit? (h : Hub) (id : String) : Option Commit :=
  h.commits.find? (·.id == id)

def Hub.ref? (h : Hub) (r : Ref) : Option String :=
  (h.refs.find? (·.1 == r)).map (·.2)

def Hub.tip? (h : Hub) (r : Ref) : Option Commit :=
  h.ref? r >>= h.commit?

/-- A task name is fresh when no task branch, retired or explored ref uses it
(§8.1, §9's plan row). -/
def fresh (refs : List Ref) (s : TaskName) : Bool :=
  refs.all fun
    | .task t | .retired t | .explored t => t != s
    | _ => true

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

-- ---------------------------------------------------------------------------
-- Pins and scope (§8.3)
-- ---------------------------------------------------------------------------

/-- The pinned files and their blobs at launch: a tree, the same map
`refs/dashboard/pins/<task>` yields. A worker commit keeps each present
and equal. Stage 3 computes it from the manifest. -/
abbrev Pins := Tree

/-- What a worker's commits may change. Stage 3 computes it from the task's
`modules` in the manifest at `main`'s tip. -/
abbrev Scope := Path → Bool

-- ---------------------------------------------------------------------------
-- The two packages, as data, and their oracles (decisions 5, 7, 8)
-- ---------------------------------------------------------------------------

/-- The tasks package of a tree: the roadmap and every task it declares. -/
structure Plan where
  roadmap : Roadmap := {}
  tasks : List Task := []
  deriving Repr, DecidableEq, Inhabited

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

-- ---------------------------------------------------------------------------
-- The decoder: git names to the model's values
-- ---------------------------------------------------------------------------

/-- The task name grammar (§8.1): a lowercase letter or digit, then lowercase
letters, digits and `-`. Its alphabet holds no `.` and no `/`, so every
decode below is unambiguous. -/
def validTaskName (s : String) : Bool :=
  match s.toList with
  | c :: cs => (c.isLower || c.isDigit) && cs.all fun c => c.isLower || c.isDigit || c == '-'
  | [] => false

/-- A numeral without a leading zero, so `toString` gives back the text. -/
def canonNat? (s : String) : Option Nat :=
  s.toNat?.filter (toString · == s)

def taskName? (s : String) : Option TaskName :=
  if validTaskName s then some ⟨s⟩ else none

namespace Path

def encodeSegs : Path → List String
  | .roadmap => ["tasks", "Roadmap.lean"]
  | .prompts => ["prompts.kdl"]
  | .taskDecl s => ["tasks", s.text, "Task.lean"]
  | .prompt s => ["tasks", s.text, "prompt.md"]
  | .review s n => ["tasks", s.text, "reviews", s!"r{n}.md"]
  | .taskFile s rel => "tasks" :: s.text :: rel
  | .tests s => ["architecture", "Tests", s.text ++ ".lean"]
  | .workerTests s => ["architecture", "Tests", s.text ++ ".worker.lean"]
  | .arch rel => "architecture" :: rel
  | .other rel => rel

def encode (p : Path) : String := "/".intercalate p.encodeSegs

/-- A review note's round, from `r<N>.md`. -/
def reviewRound? (f : String) : Option Nat :=
  if f.startsWith "r" && f.endsWith ".md" then canonNat? ((f.drop 1).dropEnd 3).toString
  else none

/-- `x.lean` or `x.worker.lean` under `architecture/Tests/`. -/
def testsFile? (f : String) : Option Path :=
  if f.endsWith ".worker.lean" then (taskName? (f.dropEnd 12).toString).map .workerTests
  else if f.endsWith ".lean" then (taskName? (f.dropEnd 5).toString).map .tests
  else none

/-- Total: a path outside every role is `.other`, a malformed name under
`tasks/` or `architecture/Tests/` falls to `.other` or `.arch`. -/
def decodeSegs : List String → Path
  | ["tasks", "Roadmap.lean"] => .roadmap
  | ["prompts.kdl"] => .prompts
  | "tasks" :: s :: rel@(_ :: _) =>
    match taskName? s, rel with
    | some s, ["Task.lean"] => .taskDecl s
    | some s, ["prompt.md"] => .prompt s
    | some s, ["reviews", f] => match reviewRound? f with
      | some n => .review s n
      | none => .taskFile s rel
    | some s, _ => .taskFile s rel
    | none, _ => .other ("tasks" :: s :: rel)
  | ["architecture", "Tests", f] => (testsFile? f).getD (.arch ["Tests", f])
  | "architecture" :: rel@(_ :: _) => .arch rel
  | rel => .other rel

def decode (s : String) : Path := decodeSegs (s.splitOn "/")

end Path

/-- Builds the canonical tree of a list of files: sorted by path, the last
entry for a path kept. -/
def Tree.ofList (fs : List (Path × Blob)) : Tree :=
  let sorted := fs.mergeSort fun a b => decide (a.1.encode ≤ b.1.encode)
  ⟨sorted.foldr (fun f acc => if acc.any (·.1 == f.1) then acc else f :: acc) []⟩

/-- Why a ref name stays outside the model (§8.1). -/
inductive NameError
  /-- A task branch, or the planner's fetched one, whose name breaks the
  grammar (§8.1): `Staged.identify` reads it as `Staged.Misnamed`, whose cost
  is §10's `plan` strike. -/
  | malformed (name : String)
  /-- A ref the player neither writes nor reads. -/
  | foreign
  deriving Repr, DecidableEq, Inhabited

namespace Owner

def encode : Owner → String
  | .main => "_main"
  | .task s => s.text

def decode? (s : String) : Option Owner :=
  if s == "_main" then some .main else (taskName? s).map .task

end Owner

/-- A role's spelling: a clone's author name and a ref segment. -/
def _root_.Kernel.Role.encode : Kernel.Role → String
  | .architect => "architect" | .planner => "planner" | .foreman => "foreman"
  | .worker => "worker"

def _root_.Kernel.Role.all : List Kernel.Role := [.architect, .planner, .foreman, .worker]

def _root_.Kernel.Role.decode? (s : String) : Option Kernel.Role :=
  Kernel.Role.all.find? (·.encode == s)

namespace Author

/-- The author name on a commit. -/
def encode : Author → String
  | .agent r => r.encode
  | .player => "player"

def decode? (s : String) : Option Author :=
  if s == "player" then some .player else (Kernel.Role.decode? s).map .agent

end Author

def LedgerKind.encode : LedgerKind → String
  | .rejected => "rejected" | .impure => "impure" | .flakes => "flakes"

def DashKind.encode : DashKind → String
  | .pins => "pins" | .held => "held" | .escalated => "escalated"
  | .released => "released" | .base => "base" | .foremanTip => "foreman-tip"
  | .foremanAsked => "foreman-asked"

def NoteKind.encode : NoteKind → String
  | .checks => "dashboard" | .views => "dashboard-views"
  | .speedups => "dashboard-speedups" | .runsets => "dashboard-runsets"
  | .relaunches => "dashboard-relaunches" | .rejections => "dashboard-rejections"
  | .impurities => "dashboard-impurities" | .imports => "dashboard-imports"
  | .flakes => "dashboard-flakes" | .explorations => "dashboard-explorations"
  | .escalations => "dashboard-escalations"
  | .escalationsCleared => "dashboard-escalations-cleared"
  | .conflicts => "dashboard-conflicts" | .budgetRaises => "dashboard-budget-raises"
  | .arch => "dashboard-arch" | .foremanReports => "dashboard-foreman-reports"

def LedgerKind.all : List LedgerKind := [.rejected, .impure, .flakes]
def DashKind.all : List DashKind :=
  [.pins, .held, .escalated, .released, .base, .foremanTip, .foremanAsked]
def NoteKind.all : List NoteKind :=
  [.checks, .views, .speedups, .runsets, .relaunches, .rejections, .impurities,
   .imports, .flakes, .explorations, .escalations, .escalationsCleared, .conflicts,
   .budgetRaises, .arch, .foremanReports]

namespace Ref

def encodeSegs : Ref → List String
  | .main => ["refs", "heads", "main"]
  | .task s => ["refs", "heads", "task", s.text]
  | .retired s => ["refs", "retired", s.text]
  | .explored s => ["refs", "explored", s.text]
  | .ledger k o n => ["refs", k.encode, o.encode, toString n]
  | .incoming i => ["refs", "incoming", i.role.encode, i.owner.encode]
  | .dashboard k s => ["refs", "dashboard", k.encode, s.text]
  | .escalationCleared s n => ["refs", "dashboard", "escalation-cleared", s.text, toString n]
  | .test id => ["refs", "dashboard", "test", id]
  | .queue id => ["refs", "dashboard", "queue", id]
  | .note k => ["refs", "notes", k.encode]

def encode (r : Ref) : String := "/".intercalate r.encodeSegs

/-- A task name where the hub holds only well-formed ones. -/
def taskNameE (s : String) : Except NameError TaskName :=
  match taskName? s with
  | some s => .ok s
  | none => .error .foreign

def decodeSegs : List String → Except NameError Ref
  | ["refs", "heads", "main"] => .ok .main
  | ["refs", "heads", "task", s] => match taskName? s with
    | some s => .ok (.task s)
    | none => .error (.malformed s)
  | ["refs", "retired", s] => .retired <$> taskNameE s
  | ["refs", "explored", s] => .explored <$> taskNameE s
  | ["refs", "incoming", r, o] => match Kernel.Role.decode? r, Owner.decode? o with
    | some r, some o => .ok (.incoming ⟨r, o⟩)
    | some .planner, none => .error (.malformed o)
    | _, _ => .error .foreign
  | ["refs", "dashboard", "escalation-cleared", s, n] => match canonNat? n with
    | some n => (.escalationCleared · n) <$> taskNameE s
    | none => .error .foreign
  | ["refs", "dashboard", "test", id] => if id.isEmpty then .error .foreign else .ok (.test id)
  | ["refs", "dashboard", "queue", id] => if id.isEmpty then .error .foreign else .ok (.queue id)
  | ["refs", "dashboard", k, s] => match DashKind.all.find? (·.encode == k) with
    | some k => .dashboard k <$> taskNameE s
    | none => .error .foreign
  | ["refs", "notes", k] => match NoteKind.all.find? (·.encode == k) with
    | some k => .ok (.note k)
    | none => .error .foreign
  | ["refs", k, o, n] => match LedgerKind.all.find? (·.encode == k), Owner.decode? o, canonNat? n with
    | some k, some o, some n => .ok (.ledger k o n)
    | _, _, _ => .error .foreign
  | _ => .error .foreign

def decode (s : String) : Except NameError Ref := decodeSegs (s.splitOn "/")

end Ref

def Reason.encode : Reason → String
  | .history => "history" | .ownership => "ownership" | .pins => "pins"
  | .scope => "scope" | .suite => "suite" | .plan => "plan" | .post => "post"
  | .review => "review" | .accept => "accept" | .retire => "retire"
  | .claims => "claims" | .evidence => "evidence" | .budget => "budget"

def Reason.decode? (s : String) : Option Reason := Reason.all.find? (·.encode == s)

end Spec
