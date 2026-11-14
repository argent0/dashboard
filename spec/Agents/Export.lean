import Lean
import Agents.Machine

/-!
The map exporter: walks the environment for every `Kernel.Map` and writes
one JSON document a map viewer draws (`dashboardpp --spec`). Names, fields and
docstrings come from the inductives a map names, so the document says what
the types say:

- a machine: its name, the docstring of its map, its module, its peers;
- a mode: a constructor of `Live` or `End`, with its fields, its docstring,
  and whether the machine starts or acts there;
- a step: a constructor of `Step`, with its explicit fields, its docstring,
  and its edges, from a live mode to a mode;
- a type: a structure or inductive reachable from those fields, so the viewer
  can open a field's type (Enter on `build` reaches `Worker.Job`).

A mode's id is `live.<name>` or `end.<name>`. A field carries `ref` when its
type's head is a constant; the viewer opens that name in `types`.
-/
namespace Kernel
open Lean Meta

/-- The constants of type `Kernel.Map`, in import order, then source
position. -/
def mapDecls : MetaM (Array Name) := do
  let env ← getEnv
  let mut out : Array (Nat × Nat × Name) := #[]
  for (n, c) in env.constants.toList do
    if c.type.isConstOf ``Map && !n.isInternal && !(`Kernel).isPrefixOf n then
      let modIdx := ((env.getModuleIdxFor? n).map (·.toNat)).getD 0
      let line := match ← findDeclarationRanges? n with
        | some r => r.range.pos.line
        | none => 0
      out := out.push (modIdx, line, n)
  let sorted := out.qsort fun (a, b, _) (c, d, _) => a < c || (a == c && b < d)
  return sorted.map (·.2.2)

unsafe def evalMap (n : Name) : MetaM Map := do
  match (← getEnv).evalConst Map {} n with
  | .ok v => pure v
  | .error e => throwError "{n}: {e}"

@[implemented_by evalMap]
opaque evalMapSafe (n : Name) : MetaM Map

def docOf (n : Name) : MetaM String := do
  return ((← findDocString? (← getEnv) n).getD "").trimAscii.toString

/-- The constant at the head of `e`, when there is one. -/
def refOf (e : Expr) : Option Name :=
  match e.consumeMData.getAppFn with
  | .const n _ => some n
  | _ => none

def moduleOf (n : Name) : MetaM String := do
  let env ← getEnv
  match env.getModuleIdxFor? n with
  | some i => pure ((env.header.moduleNames[i.toNat]?.map toString).getD "")
  | none => pure ""

/-- Types from the prelude and the toolchain stay out of the viewer's map. -/
def exportableType (n : Name) : MetaM Bool := do
  if n.isInternal then return false
  let mod ← moduleOf n
  return !(mod.startsWith "Init" || mod.startsWith "Lean" || mod.startsWith "Std"
    || mod.startsWith "Lake" || mod.startsWith "Batteries")

/-- The explicit fields of constructor `c` past its inductive's parameters,
as name, pretty type, and `ref` when the type's head is a constant. -/
def fieldsOf (c : Name) : MetaM (Array Json × Array Name) := do
  let some (.ctorInfo v) := (← getEnv).find? c | return (#[], #[])
  forallTelescope v.type fun xs _ => do
    let mut out := #[]
    let mut refs := #[]
    for x in xs[v.numParams:] do
      let d ← x.fvarId!.getDecl
      if d.binderInfo.isExplicit then
        let ty ← ppExpr d.type
        let mut obj := [("name", Json.str d.userName.eraseMacroScopes.toString),
          ("type", Json.str (toString ty))]
        if let some n := refOf d.type then
          obj := obj ++ [("ref", Json.str n.toString)]
          refs := refs.push n
        out := out.push (Json.mkObj obj)
    return (out, refs)

def ctorsOf (ty : Name) : MetaM (List Name) := do
  match (← getEnv).find? ty with
  | some (.inductInfo v) => pure v.ctors
  | _ => throwError "{ty} is not an inductive"

def modeId (kind : String) (c : Name) : String := s!"{kind}.{c.getString!}"

/-- A structure or inductive as JSON, with the names it points at. -/
def typeToJson? (n : Name) : MetaM (Option (Json × Array Name)) := do
  let env ← getEnv
  match env.find? n with
  | some (.inductInfo v) =>
    let mut refs : Array Name := #[]
    if isStructure env n then
      let some c := v.ctors[0]? | return none
      let (fields, rs) ← fieldsOf c
      refs := rs
      let j := Json.mkObj [("name", n.toString), ("kind", "structure"),
        ("doc", ← docOf n), ("module", ← moduleOf n), ("fields", Json.arr fields)]
      return some (j, refs)
    else
      let mut ctors := #[]
      for c in v.ctors do
        let (fields, rs) ← fieldsOf c
        refs := refs ++ rs
        ctors := ctors.push (Json.mkObj [("name", c.getString!), ("doc", ← docOf c),
          ("fields", Json.arr fields)])
      let j := Json.mkObj [("name", n.toString), ("kind", "inductive"),
        ("doc", ← docOf n), ("module", ← moduleOf n), ("ctors", Json.arr ctors)]
      return some (j, refs)
  | _ => return none

/-- Every exportable type reachable from `seed`, each once. -/
def collectTypes (seed : Array Name) : MetaM (Array Json) := do
  let mut seen : NameSet := {}
  let mut queue : Array Name := seed
  let mut out : Array Json := #[]
  let mut i := 0
  while i < queue.size do
    let n := queue[i]!
    i := i + 1
    if seen.contains n then continue
    if !(← exportableType n) then continue
    seen := seen.insert n
    match ← typeToJson? n with
    | none => pure ()
    | some (j, refs) =>
      out := out.push j
      for r in refs do
        if !seen.contains r then queue := queue.push r
  return out

/-- One machine's map as JSON, and the type names its fields mention. -/
def Map.toJson (decl : Name) (m : Map) : MetaM (Json × Array Name) := do
  let env ← getEnv
  let lives ← ctorsOf m.live
  let ends ← ctorsOf m.ends
  let steps ← ctorsOf m.step
  let mut refs : Array Name := #[]
  let mut modes := #[]
  for (c, i) in lives.zipIdx do
    let (fields, rs) ← fieldsOf c
    refs := refs ++ rs
    modes := modes.push (Json.mkObj [("id", modeId "live" c), ("name", c.getString!),
      ("kind", "live"), ("doc", ← docOf c), ("fields", Json.arr fields),
      ("start", m.starts.contains i), ("acts", m.actors.contains i)])
  for c in ends do
    let (fields, rs) ← fieldsOf c
    refs := refs ++ rs
    modes := modes.push (Json.mkObj [("id", modeId "end" c), ("name", c.getString!),
      ("kind", "end"), ("doc", ← docOf c), ("fields", Json.arr fields),
      ("start", false), ("acts", false)])
  let target : At Nat Nat → String
    | .live i => (lives[i]?.map (modeId "live")).getD "?"
    | .done i => (ends[i]?.map (modeId "end")).getD "?"
  let mut stepsJ := #[]
  for (c, i) in steps.zipIdx do
    let (fields, rs) ← fieldsOf c
    refs := refs ++ rs
    let edges := m.edges.filter (·.step == i) |>.map fun e =>
      Json.mkObj [("src", (lives[e.src]?.map (modeId "live")).getD "?"), ("dst", target e.dst)]
    stepsJ := stepsJ.push (Json.mkObj [("name", c.getString!), ("doc", ← docOf c),
      ("fields", Json.arr fields), ("edges", Json.arr edges.toArray)])
  let module := match env.getModuleIdxFor? decl with
    | some i => (env.header.moduleNames[i.toNat]?.map toString).getD ""
    | none => ""
  let j := Json.mkObj [("name", m.name), ("decl", decl.toString), ("module", module),
    ("doc", ← docOf decl), ("live", m.live.toString), ("ends", m.ends.toString),
    ("step", m.step.toString), ("peers", Json.arr (m.peers.toArray.map Json.str)),
    ("modes", Json.arr modes), ("steps", Json.arr stepsJ)]
  return (j, refs)

/-- Every map the environment holds, with the types their fields reach. -/
def exportMaps : MetaM Json := do
  let mut machines := #[]
  let mut refs : Array Name := #[]
  for n in ← mapDecls do
    let (j, rs) ← (← evalMapSafe n).toJson n
    machines := machines.push j
    refs := refs ++ rs
  let types ← collectTypes refs
  return Json.mkObj [("machines", Json.arr machines), ("types", Json.arr types)]

/-- Writes the export to `path`, or to stdout for `-`. -/
def exportMapsTo (path : String) : MetaM Unit := do
  let j := (← exportMaps).pretty
  if path == "-" then IO.println j else IO.FS.writeFile path (j ++ "\n")

end Kernel
