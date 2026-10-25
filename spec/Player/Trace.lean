/-
Stage 2, `Staged.trace`, reads the commit graph. This is what it reads: who
wrote a commit, its parents, its tree of files, and the hub as a map from
ref to commit (spec §2, §4, §5, §8.2). Git is abstract here: a commit is
parents plus a tree, a tree a snapshot of files. The changed files `trace`
passes on are `Path`s, the values the later stages compare.
-/
import Player.Identify

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Authors (§2, §4)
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

-- ---------------------------------------------------------------------------
-- Commits and the hub (§4, §5)
-- ---------------------------------------------------------------------------

/-- A commit: who made it, its parents, its tree and its message (markers,
§5, are read from the subject; the player's merge carries `Task: <task>`). -/
structure Commit where
  id : String
  author : Author
  parents : List String := []
  tree : Tree := {}
  message : String := ""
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

namespace Author

/-- The author name on a commit. -/
def encode : Author → String
  | .agent r => r.encode
  | .player => "player"

def decode? (s : String) : Option Author :=
  if s == "player" then some .player else (Kernel.Role.decode? s).map .agent

end Author

end Spec
