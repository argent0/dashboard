/-
Stage 1, `Staged.identify`, reads a ref name. This is what the name means:
every ref the player writes or reads in the hub, who owns a ledger entry,
and the spelling of each in git (spec §4, §8.1). The task name grammar sits
here too, since a ref is the first place a task name is read.
-/
import Agents.Kernel
import Std.Data.String.ToNat

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Owners (§10)
-- ---------------------------------------------------------------------------

/-- What a ledger entry belongs to: a task, or a commit to `main` by the
architect or the planner (spelled `_main`), which is shown and never counted
(§10). -/
inductive Owner
  | main
  | task (s : TaskName)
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

-- ---------------------------------------------------------------------------
-- Spellings: git names to the model's values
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

-- ---------------------------------------------------------------------------
-- The round trip on keys
-- ---------------------------------------------------------------------------

/-- A numeral reads back as its number. -/
theorem canonNat?_repr (n : Nat) : canonNat? (Nat.repr n) = some n := by
  simp [canonNat?, Option.filter, show toString n = Nat.repr n from rfl, Nat.toNat?_repr]

/-- A task name in the grammar reads back as itself. -/
theorem taskName?_text {s : TaskName} (h : validTaskName s.text = true) :
    taskName? s.text = some s := by
  simp [taskName?, h]

/-- A ref whose every task name keeps the grammar and whose run id is
nonempty: the refs the player writes. -/
def Ref.wellNamed : Ref → Bool
  | .main => true
  | .task s | .retired s | .explored s | .dashboard _ s => validTaskName s.text
  | .escalationCleared s _ => validTaskName s.text
  | .ledger _ (.task s) _ | .incoming ⟨_, .task s⟩ => validTaskName s.text
  | .ledger _ .main _ | .incoming ⟨_, .main⟩ => true
  | .test id | .queue id => !id.isEmpty
  | .note _ => true

/-- The round trip on keys: every well-named ref reads back from its
segments. The string spelling joins them with `/`, which no segment holds
for a task name; examples check it on whole stores (`Codec.lean`). -/
theorem Ref.decodeSegs_encodeSegs (r : Ref) (h : r.wellNamed = true) :
    Ref.decodeSegs r.encodeSegs = .ok r := by
  cases r with
  | main => rfl
  | task s | retired s | explored s =>
    simp only [encodeSegs, decodeSegs, taskNameE, taskName?_text (by simpa [wellNamed] using h)] <;> rfl
  | ledger k o n =>
    cases o with
    | main => cases k <;> simp [encodeSegs, decodeSegs, LedgerKind.encode, LedgerKind.all,
        Owner.encode, Owner.decode?, canonNat?_repr]
    | task s =>
      have hv : validTaskName s.text = true := by simpa [wellNamed] using h
      have hne : s.text ≠ "_main" := fun e => by rw [e] at hv; exact absurd hv (by decide)
      cases k <;> simp [encodeSegs, decodeSegs, LedgerKind.encode, LedgerKind.all,
        Owner.encode, Owner.decode?, canonNat?_repr, taskName?_text hv, hne]
  | incoming i =>
    obtain ⟨role, o⟩ := i
    cases o with
    | main => cases role <;> simp [encodeSegs, decodeSegs, Owner.encode, Owner.decode?,
        Kernel.Role.encode, Kernel.Role.decode?, Kernel.Role.all]
    | task s =>
      have hv : validTaskName s.text = true := by simpa [wellNamed] using h
      have hne : s.text ≠ "_main" := fun e => by rw [e] at hv; exact absurd hv (by decide)
      cases role <;> simp [encodeSegs, decodeSegs, Owner.encode, Owner.decode?,
        Kernel.Role.encode, Kernel.Role.decode?, Kernel.Role.all, taskName?_text hv, hne]
  | dashboard k s =>
    have hv : validTaskName s.text = true := by simpa [wellNamed] using h
    cases k <;> simp [encodeSegs, decodeSegs, DashKind.encode, DashKind.all, taskNameE,
      taskName?_text hv] <;> rfl
  | escalationCleared s n =>
    have hv : validTaskName s.text = true := by simpa [wellNamed] using h
    simp [encodeSegs, decodeSegs, taskNameE, taskName?_text hv, canonNat?_repr]; rfl
  | test id | queue id =>
    have hv : id.isEmpty = false := by simpa [wellNamed] using h
    simp [encodeSegs, decodeSegs, hv]
  | note k => cases k <;> simp [encodeSegs, decodeSegs, NoteKind.encode, NoteKind.all]

end Spec
