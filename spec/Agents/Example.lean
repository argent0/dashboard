import Agents.Views
import Agents.Bounded

/-!
Four goals, as logs. Each is a legal log by its `Goal` value; every role's
run along it comes from `Goal.worker`, `Goal.foreman`, `Goal.planner` and
`Goal.architect`, with nothing written by hand. The checks below read
where each role ends, and where `main` stands.
-/
namespace HubLog.Example
open Kernel

/-- The job's checks fail `t` at the post, and `u` at the merge `m1`. -/
def failing (rev : Revision) : List String :=
  if rev = "post" then ["t"] else if rev = "m1" then ["u"] else []

/-- `sub1` merges as `m1`; any other revision as `m2`. -/
def merge (_main rev : Revision) : Merge :=
  if rev = "sub1" then .onto "m1" else .onto "m2"

/-- The architecture refuses `d1`: it fails `arch check` (`elaborate`). -/
def archOk (rev : Revision) : Except Staged.Rejection Unit :=
  if rev = "d1" then .error (.malformed (.architecture "d1")) else .ok ()

/-- The designs sit on `ask`, the planner's question: a marker on `main`. -/
def parents (rev : Revision) : List Revision :=
  if rev = "d1" ∨ rev = "d2" then ["ask"] else []

/-- `out` leaves the pusher's paths: a file nobody writes (`confine`). For
the worker, a scope strike. -/
def owns (r : Role) (rev : Revision) : Option Staged.Trespass :=
  if rev = "out" then some (.writtenByNobody r [.other ["out"]]) else none

/-- Every revision carries a player-minted job certification of a passing
run on the empty check list (the job's `checks` in these examples). -/
def certification (rev : Revision) : Option Worker.JobCertification :=
  some ⟨rev, []⟩

def o : Oracles := ⟨"main0", parents, failing, merge, archOk, owns, fun _ => [], certification⟩
def lim : Limits := {}
def p : Plan := { name := ⟨"a"⟩ }
def g : Planner.Goal := .fromOperator "ship a"

/-- Each commit pushed by its author, as the git commit named beside it. -/
def honest (cs : List (Revision × Commit)) : Log := cs.map fun (r, c) => ⟨c.author, r, c⟩

theorem post_fails : failing "post" ≠ [] := by decide

-- An accepted task, start to land ---------------------------------------------

/-- Ask, same (arch stays), plan, post, submit, recommend, accept: it lands. -/
def loopLog : Log :=
  honest [("acc", .accept), ("rec", .recommend []), ("sub", .submit), ("post", .post),
    ("plan", .plan p), ("fit", .same), ("ask", .ask "fit")]

def loop : Goal lim o loopLog :=
  .commit (.commit (.commit (.commit (.commit (.commit (.commit .empty
    (.ask "ask" "fit" (by decide))) (.same "fit"))
    (.plan "plan" p .here)) (.post "post"))
    (.submit "sub" rfl rfl rfl)) (.recommend "rec" [])) (.accept "acc")

example : workerView lim o loopLog = some .accepted := rfl
example : foremanView lim o loopLog = some .accepted := rfl
example : plannerView lim o g loopLog = .landed p := rfl
/-- The landing's merge is `main`. -/
example : (status lim o loopLog).main = "m2" := rfl
/-- The task's branch is at the accept marker, the last push the hub took. -/
example : (status lim o loopLog).head = "acc" := rfl

-- A merge that breaks the checks --------------------------------------------

/-- The first landing, `m1`, breaks the checks: a suite strike, since
`main` held still, and the worker builds again on `main0`, against `u`, the
check the merge broke; its next submission lands as `m2`. -/
def brokenLog : Log :=
  honest [("acc2", .accept), ("rec2", .recommend []), ("sub", .submit), ("acc1", .accept),
    ("rec1", .recommend []), ("sub1", .submit), ("post", .post), ("plan", .plan p),
    ("fit", .same), ("ask", .ask "fit")]

def brokenLoop : Goal lim o brokenLog :=
  .commit (.commit (.commit (.commit (.commit (.commit (.commit (.commit (.commit (.commit .empty
    (.ask "ask" "fit" (by decide))) (.same "fit"))
    (.plan "plan" p .here)) (.post "post")) (.submit "sub1" rfl rfl rfl)) (.recommend "rec1" []))
    (.accept "acc1")) (.submit "sub" rfl rfl rfl)) (.recommend "rec2" [])) (.accept "acc2")

/-- After `m1`, the worker builds again, in the same round, against what
broke, and `main` stays. -/
example : workerView lim o (brokenLog.drop 3) =
    some (.build ⟨p, "post", "fit", ["u"], [], []⟩ 0) := rfl
example : (status lim o (brokenLog.drop 3)).main = "fit" := rfl
example : (status lim o brokenLog).spent.strikes.suite = 1 := rfl
example : workerView lim o brokenLog = some .accepted := rfl
example : plannerView lim o g brokenLog = .landed p := rfl

-- A submission outside the scope -----------------------------------------------

/-- The worker's `out` leaves its scope: a scope strike, and it builds
again. -/
def scopeLog : Log :=
  honest [("out", .submit), ("post", .post), ("plan", .plan p), ("fit", .same), ("ask", .ask "fit")]

def scope : Goal lim o scopeLog :=
  .commit (.commit (.commit (.commit (.commit .empty (.ask "ask" "fit" (by decide)))
    (.same "fit")) (.plan "plan" p .here)) (.post "post")) (.submit "out" rfl rfl rfl)

example : workerView lim o scopeLog = some (.build ⟨p, "post", "fit", ["t"], [], []⟩ 0) := rfl
example : (status lim o scopeLog).spent.strikes.scope = 1 := rfl

/-- After the break, the worker is the one role that acts. -/
example : (status lim o (brokenLog.drop 3)).phase.turn = some .worker := rfl

-- A design question ------------------------------------------------------------

/-- The planner asks for `api` with the marker `ask`, which `main` moves to;
the hub refuses `d1`, which fails `arch check`, and takes `d2`, which
becomes `main`. -/
def designLog : Log := honest [("d2", .propose), ("d1", .propose), ("ask", .ask "api")]

def design : Goal lim o designLog :=
  .commit (.commit (.commit .empty (.ask "ask" "api" (by decide))) (.propose "d1" rfl))
    (.propose "d2" rfl)

/-- The question is a marker on `main`. -/
example : (status lim o (designLog.drop 2)).main = "ask" := rfl
/-- The refused design leaves `main` and the goal's branch where they were. -/
example : (status lim o (designLog.drop 1)).head = "ask" := rfl

/-- After the refusal, the architect designs again. -/
example : architectView lim o 0 (designLog.drop 1) = some (.asked (.need "api") 1) := rfl
/-- The architect's revision is on `main`, and the planner holds it. -/
example : architectView lim o 0 designLog = some (.changed (.need "api") "d2") := rfl
example : (status lim o designLog).main = "d2" := rfl
example : plannerView lim o g designLog = .toPlan g [.done "api" (.changed "d2")] := rfl

/-- Every role's run along the design, from the log alone. -/
def designRuns :=
  (Goal.planner lim o g design, Goal.architect lim o 0 design, Goal.worker lim o design)

-- Rejected -------------------------------------------------------------------

/-
Each of these fails to build; the error follows each.

(i) A refused design heard as designed. The planner's view is a function of
the log, and `d1` is refused, so the planner still designs.

    example : plannerView lim o g (honest [("d1", .propose), ("ask", .ask "api")]) =
        .toPlan g [.designed "api" "d1"] := rfl

    error: Type mismatch
      rfl
    has type
      ?m.14 = ?m.14
    but is expected to have type
      plannerView lim o g (honest [("d1", Commit.propose), ("ask", Commit.ask "api")]) =
        Planner.State.toPlan g [Planner.Answer.designed "api" "d1"]

(i') The planner plans before the hub has judged a design.

    example : Goal lim o (honest [("plan", .plan p), ("ask", .ask "api")]) :=
      .commit (.commit .empty (.ask "ask" "api" (by decide))) (.plan "plan" p)

    error: Application type mismatch: The argument
      Allowed.plan "plan" p
    has type
      Allowed ?m.21 ?m.22 Phase.toPlan ?m.23 ?m.24 ?m.25
        { role := Role.planner, rev := "plan", commit := Commit.plan p }
    but is expected to have type
      Legal lim o (List.map (fun x => …) [("ask", Commit.ask "api")])
        ((fun x => …) ("plan", Commit.plan p))

(ii) The worker accepted while the merge breaks.

    example : workerView lim o (brokenLog.drop 3) = some .accepted := rfl

    error: Type mismatch
      rfl
    has type
      ?m.8 = ?m.8
    but is expected to have type
      workerView lim o (List.drop 3 brokenLog) = some Worker.State.accepted

(iii) Worker: a push that answers the worker, passed off as a wait.

    example : Worker.machine.Peer
        (workerView lim o (loopLog.drop 1)) (workerView lim o loopLog) := .inr ⟨rfl⟩

    error: Application type mismatch: The argument
      rfl
    has type
      ?m.9 = ?m.9
    but is expected to have type
      workerView lim o loopLog = workerView lim o (List.drop 1 loopLog)

(iii) Foreman: it accepts while the submission waits for its review.

    example : Foreman.machine.Peer
        (foremanView lim o (loopLog.drop 3)) (foremanView lim o (loopLog.drop 2)) :=
      .inl (Steps.one .accept)

    error: Application type mismatch: The argument
      Foreman.Step.accept
    has type
      Foreman.Step (Foreman.State.posted ?m.14 ?m.15) Foreman.State.accepted
    but is expected to have type
      Foreman.Step (Foreman.State.posted …) (Foreman.State.owing … (Foreman.Ask.review … "sub"))

(iii) Planner: it lands while the merge breaks the checks.

    example : Planner.machine.Present
        (plannerView lim o g (brokenLog.drop 4)) (plannerView lim o g (brokenLog.drop 3)) :=
      .inl (Steps.two (.decide .accept) .land)

    error: Application type mismatch: The argument
      Planner.Step.land
    has type
      Planner.Step (Planner.State.landing ?m.19 ?m.20) (Planner.State.landed ?m.20)
    but is expected to have type
      Planner.Step (Planner.after g … (Planner.Advice.recommend []) Planner.Decision.accept)
        (plannerView lim o g (List.drop 3 brokenLog))

(iii) Architect: it counts a refused proposal as designed.

    example : (Architect.machine lim.proposals).Peer
        (architectView lim o 0 (honest [("ask", .ask "api")]))
        (architectView lim o 0 (honest [("d1", .propose), ("ask", .ask "api")])) :=
      .inl (Steps.two (.propose "d1") .accepted)

    error: Application type mismatch: The argument
      Architect.Step.accepted
    has type
      Architect.Step ?m.27 (Architect.State.proposing ?m.28 ?m.29 ?m.30) (Architect.State.designed ?m.28 ?m.30)
    but is expected to have type
      Architect.Step lim.proposals
        (Architect.State.proposing (Architect.Question.need "api") … "d1")
        (Architect.State.asked (Architect.Question.need "api") …)

(iv) The worker pushes the accept: the planner's alone.

    example : Goal lim o (⟨.worker, "acc", .accept⟩ :: loopLog.drop 1) :=
      .commit (.commit (.commit (.commit (.commit .empty (.plan "plan" p)) (.post "post"))
        (.submit "sub" rfl rfl rfl)) (.recommend "rec" [])) (.accept "acc")

    error: Application type mismatch: The argument
      Allowed.accept "acc"
    has type
      Allowed ?m.48 ?m.49 (Phase.deciding ?m.50 ?m.51 ?m.52 ?m.53) ?m.54 ?m.55 ?m.56
        { role := Role.planner, rev := "acc", commit := Commit.accept }
    but is expected to have type
      Legal lim o (List.drop 1 loopLog) { role := Role.worker, rev := "acc", commit := Commit.accept }

(v) A design off `main`: `d3` sits on no commit, and `main` is at the
marker `ask`.

    example : Goal lim o (honest [("d3", .propose), ("ask", .ask "api")]) :=
      .commit (.commit .empty (.ask "ask" "api" (by decide))) (.propose "d3" rfl)

    error: Application type mismatch: The argument
      rfl
    has type
      ?m.28 = ?m.28
    but is expected to have type
      o.parents "d3" = [(status lim o (List.map (fun x => …) [("ask", Commit.ask "api")])).main]

(vi) A doubt continued as another task.

    example : Goal lim o
        (honest [("cont", .continue { name := ⟨"b"⟩ }), ("doubt", .unsure "?"), ("plan", .plan p)]) :=
      .commit (.commit (.commit .empty (.plan "plan" p)) (.postUnsure "doubt" "?"))
        (.continue "cont" _ rfl (by decide))

    error: Application type mismatch: The argument
      rfl
    has type
      ?m.46 = ?m.46
    but is expected to have type
      { name := { text := "b" } }.name = { plan := p, round := … }.plan.name

(vii) A trim off the goal's branch: `x` sits on no commit, and the branch
is at the recommendation `rec`.

    example : Goal lim o
        (honest [("x", .trim), ("rec", .recommend ["t"]), ("sub", .submit), ("post", .post),
          ("plan", .plan p)]) :=
      .commit (.commit (.commit (.commit (.commit .empty (.plan "plan" p)) (.post "post"))
        (.submit "sub" rfl rfl rfl)) (.recommend "rec" ["t"])) (.trim "x" (by decide) rfl rfl rfl)

    error: Application type mismatch: The argument
      rfl
    has type
      ?m.76 = ?m.76
    but is expected to have type
      o.parents "x" = [(status lim o (List.map (fun x => …) [("rec", Commit.recommend ["t"]), …])).head]

(viii) After the break, the worker builds against the post's `t`.

    example : workerView lim o (brokenLog.drop 3) =
        some (.build ⟨p, "post", "main0", ["t"], [], []⟩ 0) := rfl

    error: Type mismatch
      rfl
    has type
      ?m.13 = ?m.13
    but is expected to have type
      workerView lim o (List.drop 3 brokenLog) =
        some (Worker.State.build { plan := p, prompt := "post", base := "main0", failing := ["t"] } 0)
-/

end HubLog.Example
