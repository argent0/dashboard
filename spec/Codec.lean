import Staged

/-!
# Codec: the hub log as git stores it

The hub of one goal is its log (`Agents/Hub.lean`). Git is how the hub
keeps it: the store (`Spec.Store`, `Player/Trace.lean`). `encode` writes a
log as a store, and `decode` reads the log back. The round trip holds on
keys, every ref read back from its segments (`Spec.Ref.decodeSegs_encodeSegs`),
and on whole logs in the examples (`Codec/Examples.lean`).

## Jargon

- store: the hub as git holds it: commits, refs, notes.
- goal's branch: where the goal's pushes go: `main` until the plan, then
  `refs/heads/task/<task>`, and `refs/retired/<task>` once retired.
- ledger: the numbered refs `refs/rejected/<owner>/<n>`, one per refused
  push, in the order the hub refused them.
- first-parent chain: a commit, its first parent, that one's first parent,
  and so on back.

## The layout

Each push is one git commit, `Push.rev`, authored by its role and sitting
on the goal's branch tip (`Status.head`); a resolution sits on the tip and
on the recorded `main`. Its message names the transition (`message`). A
marker keeps its parent's tree; a commit that carries work has its own
(`Files`).

| the push                 | what the store gains                                      |
|--------------------------|-----------------------------------------------------------|
| any                      | the commit, and `refs/incoming/<role>/<owner>` at it      |
| taken by the hub         | the goal's branch at it                                   |
| a marker on `main`, a design taken | `main` at it: `main` is the goal's branch then   |
| a landing                | the player's merge commit, and `main` at it               |
| a retire                 | the task's branch moved to `refs/retired/<task>`          |
| refused                  | the next `refs/rejected/<owner>/<n>` at it                |

Each fact is kept once: a rejection's reason, the work's base, the strikes
and the phase follow from the log through the oracles, so the store holds
no note.

`decode` walks the goal's branch by first parents from its tip back to the
goal's first `main`, puts each refused push after the commit it sat on, in
ledger order, and reads each commit with `Staged.recognize`; a plan's
contents come from the tasks package of its tree.
-/
namespace Codec
open Kernel HubLog

/-- The trees git holds for the revisions the log names: the agents' work,
the player's merges, and `main` at the goal's start. -/
abbrev Files := Revision → Spec.Tree

/-- The plan in play at phase `ph`, once the planner made one. -/
def _root_.HubLog.Phase.plan? : Phase → Option Plan
  | .toPlan | .designing _ | .abandoned _ => none
  | .posting p _ | .landed p | .dropped p .. => some p
  | .serving w | .asking w _ | .deciding w .. | .resolving w .. => some w.job.plan
  | .doubting a .. | .stopping a .. => some a.plan

/-- An empty commit: its tree is its parent's (spec §5 "Marker commits"). -/
def _root_.HubLog.Commit.marker : Commit → Bool
  | .ask _ | .abandon _ | .accept | .drop _ | .decline _ | .unsure _ | .recommend _
  | .contest .. | .block _ => true
  | .plan _ | .trim | .continue _ | .resolve | .propose | .post | .sendBack | .reply
  | .submit => false

/-- The ledger owner of commit `c` at phase `ph`: the task, from its plan
on; `_main` before (spec §10). -/
def owner (ph : Phase) (c : Commit) : Spec.Owner :=
  match c, ph.plan? with
  | .plan p, _ => .task p.name
  | _, some p => .task p.name
  | _, none => .main

/-- The branch an owner's taken pushes go to. -/
def branch : Spec.Owner → Spec.Ref
  | .main => .main
  | .task t => .task t

/-- A commit's message: the subject names the transition, and a marker's
text follows its `<marker>:`; a contest's why and the checks a
recommendation drops go in the body (`Staged.recognize` reads them back). -/
def message : Commit → String
  | .ask what => s!"ask: {what}"
  | .plan p => s!"plan: {p.name.text}"
  | .abandon why => s!"abandon: {why}"
  | .accept => "accept"
  | .trim => "trim"
  | .continue p => s!"continue: {p.name.text}"
  | .resolve => "resolve"
  | .drop why => s!"retire: {why}"
  | .propose => "propose"
  | .decline why => s!"decline: {why}"
  | .post => "post"
  | .unsure why => s!"unsure: {why}"
  | .sendBack => "send back"
  | .recommend t => "\n".intercalate ("recommend" :: "" :: t)
  | .reply => "reply"
  | .submit => "submit"
  | .contest t why => s!"contest: {t}\n\n{why}"
  | .block why => s!"block: {why}"

-- ---------------------------------------------------------------------------
-- encode: a log to a store
-- ---------------------------------------------------------------------------

section encode
variable (lim : Limits) (o : Oracles) (files : Files)

/-- The store before the goal: `main` at the hub log's base. -/
def start : Spec.Store :=
  { commits := [{ id := o.base, author := .player, tree := files o.base }],
    refs := [(.main, o.base)] }

/-- What push `p` writes into store `s` at status `st`. -/
def write (st : Status) (s : Spec.Store) (p : Push) : Spec.Store :=
  let own := owner st.phase p.commit
  let parents := match p.commit, st.phase with
    | .resolve, .resolving _ _ _ _ onto => [st.head, onto]
    | _, _ => [st.head]
  let tree := if p.commit.marker then s.tree st.head else files p.rev
  let c : Spec.Commit :=
    { id := p.rev, author := .agent p.role, parents := parents, tree := tree,
      message := message p.commit }
  let s := (s.add c).set (.incoming ⟨p.role, own⟩) p.rev
  if !p.taken o then s.set (.ledger .rejected own (s.nextIn .rejected own)) p.rev
  else
    let s := match p.commit, own with
      | .drop _, .task t => (s.delete (.task t)).set (.retired t) p.rev
      | _, _ => s.set (branch own) p.rev
    match p.main? o st.phase st.main with
    | some m' =>
      if m' == p.rev then s
      else
        let merge : Spec.Commit :=
          { id := m', author := .player, parents := [st.main, st.phase.landing p.rev],
            tree := files m', message := s!"land {own.encode}" }
        (s.add merge).set .main m'
    | none => s

/-- The status and the store of a log, oldest push first. -/
def encodeWith : Log → Status × Spec.Store
  | [] => (status lim o [], start o files)
  | p :: l =>
    let (st, s) := encodeWith l
    (st.next lim o p, write o files st s p)

/-- The store of a log. -/
def encode (l : Log) : Spec.Store := (encodeWith lim o files l).2

/-- `encode` writes each push at the status the hub log gives it. -/
theorem encodeWith_status (l : Log) : (encodeWith lim o files l).1 = status lim o l := by
  induction l with
  | nil => rfl
  | cons p l ih => simp only [encodeWith, status, ih]

end encode

-- ---------------------------------------------------------------------------
-- decode: a store to a log
-- ---------------------------------------------------------------------------

/-- The goal's branch tip: the task's branch or its retired ref, else
`main`. -/
def goalTip (s : Spec.Store) : Option String :=
  ((s.refs.find? fun (r, _) => r matches .task _ | .retired _).map (·.2)) <|> s.ref? .main

/-- The refused pushes, in ledger order. -/
def refused (s : Spec.Store) : List String :=
  let entries := s.refs.filterMap fun
    | (.ledger .rejected _ n, id) => some (n, id)
    | _ => none
  (entries.mergeSort fun a b => decide (a.1 ≤ b.1)).map (·.2)

/-- The goal's commits in the order the hub received them: the goal's
branch from `base` by first parents, each refused push right after the
commit it sat on. -/
def order (s : Spec.Store) (base : String) : Except String (List Spec.Commit) := do
  let some tip := goalTip s | throw "no goal's branch"
  let chain := s.firstParents base s.commits.length tip
  let refusedAll ← (refused s).mapM fun id =>
    match s.commit? id with
    | some c => pure c
    | none => throw s!"no commit {id}"
  let after (x : String) := refusedAll.filter (·.parents.head? == some x)
  pure (((base :: chain.map (·.id)).zip (chain.map some ++ [none])).flatMap fun (x, c?) =>
    after x ++ c?.toList)

/-- Commit `c` of store `s` read as a push: its author's role, and the
transition `Staged.recognize` finds against its first parent. A plan's
contents come from `tasks`, the tasks package of its tree
(`Spec.Oracles.plan`). -/
def read (tasks : Spec.Tree → Except String Spec.Plan) (s : Spec.Store)
    (owner : Spec.Owner) (c : Spec.Commit) : Except String Push := do
  let role ← match c.author with
    | .agent r => pure r
    | .player => throw s!"{c.id}: the player's commit on the goal's branch"
  let hubTip := c.parents.headD ""
  let work : Staged.NewWork := ⟨⟨role, owner⟩, hubTip, c, (s.tree hubTip).changed c.tree⟩
  let r ← (Staged.recognize work).mapError fun _ => s!"{c.id}: unrecognized"
  let declared (p : Plan) := (((tasks c.tree).toOption).bind (·.task? p.name)).getD p
  pure ⟨role, c.id, match r.transition with
    | .plan p => .plan (declared p)
    | .continue p => .continue (declared p)
    | t => t⟩

/-- The log a store holds, newest first, for the goal that started at
`main` `base`. -/
def decode (tasks : Spec.Tree → Except String Spec.Plan) (base : String) (s : Spec.Store) :
    Except String Log := do
  let cs ← order s base
  let (_, log) ← cs.foldlM (init := ((Spec.Owner.main : Spec.Owner), ([] : Log)))
    fun (own, log) c => do
      let p ← read tasks s own c
      let own := match p.commit with
        | .plan pl => .task pl.name
        | _ => own
      pure (own, p :: log)
  pure log

end Codec
