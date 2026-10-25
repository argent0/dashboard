import Lean
import Agents.Kernel

/-!
The machine model. A machine has two types of states, live states and ends,
and an indexed type of steps `Step : Live → At Live End → Type`: every
step leaves a live state, so an end has no step out by construction
(`Machine.final`). Its map is a finite graph of the constructors of `Live`
and `End` (modes) and of `Step` (edges). Each machine proves its map sound:
every step it can take is an edge of its map, from the mode of its source
to the mode of its target. So the map is the machine at a coarser zoom.

The map holds constructor indices alone; the names, fields and docstrings
of modes and edges stay in the inductives, where the map exporter reads
them. `modes%` and `edges%` write a map in constructor names and check
each one against its inductive.

## Jargon

- live state: a state with steps out; an end: a state with none.
- mode: a constructor of `Live` or of `End`, the state with its fields
  forgotten.
- edge: a constructor of `Step`, from a live mode to a mode.
- map: a machine's modes and edges, with its start and acting modes and the
  machines it talks to (its peers).
-/
namespace Kernel
open Lean Elab Term Meta

/-- A machine's state: live, or at an end. -/
inductive At (Live End : Type)
  | live (s : Live)
  | done (e : End)
  deriving Repr, DecidableEq, Inhabited

/-- The steps between any two states: a live state's steps, and none out of
an end. -/
@[reducible] def At.Next {Live End : Type} (Step : Live → At Live End → Type) :
    At Live End → At Live End → Type
  | .live s, t => Step s t
  | .done _, _ => Empty

/-- The mode of a state, by constructor index. -/
def At.mode {Live End : Type} (live : Live → Nat) (ending : End → Nat) : At Live End → At Nat Nat
  | .live s => .live (live s)
  | .done e => .done (ending e)

/-- The states where a machine whose live states act by `acts` acts; it
acts at no end. -/
def At.acting {Live End : Type} (acts : Live → Bool) : At Live End → Bool
  | .live s => acts s
  | .done _ => false

/-- One step constructor, from live mode `src` to mode `dst`, by
constructor index. -/
structure Edge where
  step : Nat
  src : Nat
  dst : At Nat Nat
  deriving Repr, DecidableEq, Inhabited

/-- A machine's map: its live, end and step inductives by name, the live
modes it starts in, the live modes where it acts, its edges, and the
machines it talks to. -/
structure Map where
  name : String
  live : Name
  ends : Name
  step : Name
  starts : List Nat
  actors : List Nat
  edges : List Edge
  peers : List String := []
  deriving Repr, Inhabited

/-- A machine: its states and steps, the projection of each onto its map,
and the proofs that the map covers them. -/
structure Machine where
  Live : Type
  End : Type
  Step : Live → At Live End → Type
  mode : Live → Nat
  ending : End → Nat
  label : {s : Live} → {t : At Live End} → Step s t → Nat
  start : Live → Bool
  acts : Live → Bool
  map : Map
  sound : ∀ {s t} (st : Step s t), ⟨label st, mode s, t.mode mode ending⟩ ∈ map.edges
  startSound : ∀ s, start s = true → mode s ∈ map.starts
  actsSound : ∀ s, acts s = map.actors.contains (mode s)

namespace Machine
variable (M : Machine)

abbrev State := At M.Live M.End

/-- The machine's steps between any two of its states. -/
abbrev Next : M.State → M.State → Type := At.Next M.Step

/-- A path of the machine's steps. -/
abbrev Run := Kernel.Run M.Next

def isStart : M.State → Bool
  | .live s => M.start s
  | .done _ => false

/-- An end has no step out. -/
theorem final {e : M.End} {t : M.State} : M.Next (.done e) t → False := nofun

/-- The states where the machine acts; it acts at no end. -/
abbrev acting : M.State → Bool := At.acting M.acts

/-- The machine's part in one commit, between two moments: it starts in a
start state, or it moves. Absent before and after, it takes no part:
`Empty`. -/
def Side : Option M.State → Option M.State → Type
  | none, none => Empty
  | none, some s => PLift (M.isStart s = true)
  | some s, some t => Steps M.Next s t
  | some _, none => Empty

/-- A machine that may be absent, at one commit: it takes part (`Side`), or
it waits as it is. -/
abbrev Peer (w w' : Option M.State) : Type := M.Side w w' ⊕ PLift (w' = w)

/-- A machine that always exists, at one commit: it moves, or it waits as
it is. -/
abbrev Present (w w' : M.State) : Type := Steps M.Next w w' ⊕ PLift (w' = w)

end Machine

-- Writing a map in constructor names --------------------------------------

instance : ToExpr Edge where
  toExpr e :=
    let dst := match e.dst with
      | .live i => mkApp3 (mkConst ``At.live) (mkConst ``Nat) (mkConst ``Nat) (toExpr i)
      | .done i => mkApp3 (mkConst ``At.done) (mkConst ``Nat) (mkConst ``Nat) (toExpr i)
    mkApp3 (mkConst ``Edge.mk) (toExpr e.step) (toExpr e.src) dst
  toTypeExpr := mkConst ``Edge

/-- The index of constructor `c` of inductive `ty`, if it is one. -/
def ctorIdx? (ty : Name) (c : Ident) : TermElabM (Option Nat) := do
  match (← getEnv).find? (ty ++ c.getId) with
  | some (.ctorInfo v) =>
    addConstInfo c (ty ++ c.getId)
    pure (some v.cidx)
  | _ => pure none

/-- The index of constructor `c` of inductive `ty`. -/
def ctorIdx (ty : Name) (c : Ident) : TermElabM Nat := do
  match ← ctorIdx? ty c with
  | some i => pure i
  | none => throwErrorAt c "{c.getId} is not a constructor of {ty}"

def inductiveName (i : Ident) : TermElabM Name := do
  let n ← realizeGlobalConstNoOverloadWithInfo i
  unless (← getEnv).find? n matches some (.inductInfo _) do
    throwErrorAt i "{n} is not an inductive"
  pure n

/-- `modes% Live [a, b]`: the indices of `Live.a` and `Live.b`. -/
syntax "modes% " ident " [" ident,* "]" : term
/-- `edges% Live End Step [move : a ⟶ b, answer : b ⟶ a | c]`: one `Edge`
per step constructor and target mode, each name checked against its
inductive; a target is a constructor of `Live` or of `End`. -/
syntax edgeSpec := ident " : " ident " ⟶ " sepBy1(ident, " | ")
syntax "edges% " ident ident ident " [" edgeSpec,* "]" : term

elab_rules : term
  | `(modes% $l [$cs,*]) => do
    let ty ← inductiveName l
    let is ← cs.getElems.mapM (ctorIdx ty)
    pure (toExpr is.toList)
  | `(edges% $l $e $sp [$es,*]) => do
    let lty ← inductiveName l
    let ety ← inductiveName e
    let pty ← inductiveName sp
    let mut out : Array Edge := #[]
    for spec in es.getElems do
      match spec with
      | `(edgeSpec| $st : $s ⟶ $ts|*) =>
        let step ← ctorIdx pty st
        let src ← ctorIdx lty s
        for t in ts.getElems do
          let dst ← match ← ctorIdx? lty t with
            | some i => pure (At.live i)
            | none => match ← ctorIdx? ety t with
              | some i => pure (At.done i)
              | none => throwErrorAt t "{t.getId} is a constructor of neither {lty} nor {ety}"
          out := out.push ⟨step, src, dst⟩
      | _ => throwUnsupportedSyntax
    pure (toExpr out.toList)

end Kernel
