import Codec
import Agents.Example

/-!
The round trip on whole logs: each example log of `Agents/Example.lean`,
and three more that reach a contest, a trim and a retire, written as a
store and read back as the same log. Every ref the stores hold reads back
from its git spelling.
-/
namespace Codec.Examples
open Kernel HubLog HubLog.Example

def b (s : String) : Spec.Blob := ⟨s⟩

/-- The files of each revision the examples name: the plan declares task
`a`, the post adds its prompt, the foreman's reply a contest file, the trim
drops a check, the designs change the architecture. -/
def files : Files := fun rev =>
  let decl := (Spec.Path.taskDecl "a", b "decl")
  let prompt := (Spec.Path.prompt "a", b "prompt")
  match rev with
  | "plan" => ⟨[decl]⟩
  | "post" => ⟨[prompt, decl]⟩
  | "rep" => ⟨[(.taskFile "a" ["contests", "c1.md"], b "reply"), prompt, decl]⟩
  | "trim" => ⟨[prompt, decl]⟩
  | "note" => ⟨[(.review "a" 1, b "note"), (.other ["src", "a.rs"], b "sub"), (.tests "a", b "check"),
      prompt, decl]⟩
  | "d1" => ⟨[(.arch ["Architecture.lean"], b "bad")]⟩
  | "d2" => ⟨[(.arch ["Architecture.lean"], b "good")]⟩
  | "main0" => {}
  | sub => ⟨[(.other ["src", "a.rs"], b sub), (.tests "a", b "check"), prompt, decl]⟩

/-- The tasks package of every tree: task `a`, in a phase with no goal. -/
def tasks (_ : Spec.Tree) : Except String Spec.Plan :=
  .ok { tasks := [.task { name := "a", title := "a", phase := "one" }] }

/-- The example oracles, with the trim sitting on the recommendation. -/
def o' : Oracles := { o with parents := fun r => if r = "trim" then ["rec"] else o.parents r }

/-- Whether `l` reads back from its store. -/
def roundTrips (o : Oracles) (l : Log) : Bool :=
  match decode tasks "main0" (encode lim o files l) with
  | .ok l' => l' == l
  | .error _ => false

/-- Whether every ref of `l`'s store is well named and reads back from its
git spelling. -/
def keysRoundTrip (o : Oracles) (l : Log) : Bool :=
  (encode lim o files l).refs.all fun (r, _) =>
    r.wellNamed && match Spec.Ref.decode r.encode with
      | .ok r' => r' == r
      | .error _ => false

/-- The refs of `l`'s store, as git spells them. -/
def refs (o : Oracles) (l : Log) : List (String × String) :=
  (encode lim o files l).refs.map fun (r, id) => (r.encode, id)

-- The logs of `Agents/Example.lean` ---------------------------------------------

#guard [loopLog, brokenLog, scopeLog, designLog].all fun l => roundTrips o l && keysRoundTrip o l

-- An accepted task: `main` at the player's merge, the task's branch at the
-- accept marker.
#guard refs o loopLog ==
  [("refs/heads/main", "m2"), ("refs/incoming/planner/_main", "ask"),
   ("refs/incoming/architect/_main", "fit"), ("refs/incoming/planner/a", "acc"),
   ("refs/heads/task/a", "acc"), ("refs/incoming/foreman/a", "rec"),
   ("refs/incoming/worker/a", "sub")]

-- The landing merges the accepted tip onto the `main` the goal started
-- at.
#guard ((encode lim o files loopLog).commit? "m2").map (·.parents) == some ["fit", "sub"]

-- A submission outside the scope sits on the post in the ledger, and the
-- task's branch stays at the post.
#guard refs o scopeLog ==
  [("refs/heads/main", "fit"), ("refs/incoming/planner/_main", "ask"),
   ("refs/incoming/architect/_main", "fit"), ("refs/incoming/planner/a", "plan"),
   ("refs/heads/task/a", "post"), ("refs/incoming/foreman/a", "post"),
   ("refs/incoming/worker/a", "out"), ("refs/rejected/a/0", "out")]
#guard ((encode lim o files scopeLog).commit? "out").map (·.parents) == some ["post"]

-- The design question: the marker `ask` on `main`, the refused `d1` in
-- `main`'s ledger, and `d2` on `main`.
#guard refs o designLog ==
  [("refs/heads/main", "d2"), ("refs/incoming/planner/_main", "ask"),
   ("refs/incoming/architect/_main", "d2"), ("refs/rejected/_main/0", "d1")]

-- A contest, a trim, a landing of the trim -------------------------------------

/-- The worker contests `t`, the foreman replies, the worker submits, the
foreman recommends dropping `t`, the planner trims it and accepts. -/
def contestLog : Log :=
  honest [("acc", .accept), ("trim", .trim), ("rec", .recommend ["t"]), ("sub", .submit),
    ("rep", .reply), ("con", .contest "t" "t asks for more than the brief"), ("post", .post),
    ("plan", .plan p), ("fit", .same), ("ask", .ask "fit")]

def contest : Goal lim o' contestLog :=
  .commit (.commit (.commit (.commit (.commit (.commit (.commit (.commit (.commit (.commit .empty
    (.ask "ask" "fit" (by decide))) (.same "fit"))
    (.plan "plan" p .here)) (.post "post")) (.contest "con" "t" "t asks for more than the brief"))
    (.reply "rep")) (.submit "sub" rfl rfl rfl)) (.recommend "rec" ["t"]))
    (.trim "trim" (by decide) rfl rfl rfl)) (.accept "acc")

/-- The landing merges the trim. -/
example : (status lim o' contestLog).main = "m2" := rfl
#guard roundTrips o' contestLog && keysRoundTrip o' contestLog
#guard ((encode lim o' files contestLog).commit? "m2").map (·.parents) == some ["fit", "trim"]
#guard ((encode lim o' files contestLog).commit? "con").map (·.message) ==
  some "contest: t\n\nt asks for more than the brief"

-- A retire ------------------------------------------------------------------------

/-- The foreman doubts the plan, and the planner retires the task. -/
def retireLog : Log :=
  honest [("ret", .drop "out of scope"), ("doubt", .unsure "too wide"),
    ("plan", .plan p), ("fit", .same), ("ask", .ask "fit")]

def retire : Goal lim o retireLog :=
  .commit (.commit (.commit (.commit (.commit .empty (.ask "ask" "fit" (by decide)))
    (.same "fit")) (.plan "plan" p .here)) (.postUnsure "doubt" "too wide"))
    (.drop "ret" "out of scope" rfl)

#guard roundTrips o retireLog && keysRoundTrip o retireLog
-- The task's branch is now its retired ref.
#guard refs o retireLog ==
  [("refs/heads/main", "fit"), ("refs/incoming/planner/_main", "ask"),
   ("refs/incoming/architect/_main", "fit"), ("refs/incoming/planner/a", "ret"),
   ("refs/incoming/foreman/a", "doubt"), ("refs/retired/a", "ret")]

-- A refused send-back -----------------------------------------------------------

/-- The foreman's note `note` passes the checks: refused, a review strike,
in the task's ledger after the submission. -/
def sendBackLog : Log :=
  honest [("note", .sendBack), ("sub", .submit), ("post", .post),
    ("plan", .plan p), ("fit", .same), ("ask", .ask "fit")]

#guard roundTrips o sendBackLog && keysRoundTrip o sendBackLog
#guard (encode lim o files sendBackLog).ref? (.ledger .rejected (.task "a") 0) == some "note"

end Codec.Examples
