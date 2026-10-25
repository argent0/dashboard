import Lean
import Agents.Machine

/-!
The map exporter: walks the environment for every `Kernel.Map` and writes
one JSON document a map viewer draws (`dashboardpp fsm`). Names, fields and
docstrings come from the inductives a map names, so the document says what
the types say:

- a machine: its name, the docstring of its map, its module, its peers;
- a mode: a constructor of `Live` or `End`, with its fields, its docstring,
  and whether the machine starts or acts there;
- a step: a constructor of `Step`, with its explicit fields, its docstring,
  and its edges, from a live mode to a mode.

A mode's id is `live.<name>` or `end.<name>`.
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

/-- The explicit fields of constructor `c` past its inductive's parameters,
as name and type. -/
def fieldsOf (c : Name) : MetaM (Array Json) := do
  let some (.ctorInfo v) := (← getEnv).find? c | return #[]
  forallTelescope v.type fun xs _ => do
    let mut out := #[]
    for x in xs[v.numParams:] do
      let d ← x.fvarId!.getDecl
      if d.binderInfo.isExplicit then
        let ty ← ppExpr d.type
        out := out.push (Json.mkObj [("name", d.userName.eraseMacroScopes.toString), ("type", toString ty)])
    return out

def ctorsOf (ty : Name) : MetaM (List Name) := do
  match (← getEnv).find? ty with
  | some (.inductInfo v) => pure v.ctors
  | _ => throwError "{ty} is not an inductive"

def modeId (kind : String) (c : Name) : String := s!"{kind}.{c.getString!}"

/-- One machine's map as JSON. -/
def Map.toJson (decl : Name) (m : Map) : MetaM Json := do
  let env ← getEnv
  let lives ← ctorsOf m.live
  let ends ← ctorsOf m.ends
  let steps ← ctorsOf m.step
  let mut modes := #[]
  for (c, i) in lives.zipIdx do
    modes := modes.push (Json.mkObj [("id", modeId "live" c), ("name", c.getString!),
      ("kind", "live"), ("doc", ← docOf c), ("fields", Json.arr (← fieldsOf c)),
      ("start", m.starts.contains i), ("acts", m.actors.contains i)])
  for c in ends do
    modes := modes.push (Json.mkObj [("id", modeId "end" c), ("name", c.getString!),
      ("kind", "end"), ("doc", ← docOf c), ("fields", Json.arr (← fieldsOf c)),
      ("start", false), ("acts", false)])
  let target : At Nat Nat → String
    | .live i => (lives[i]?.map (modeId "live")).getD "?"
    | .done i => (ends[i]?.map (modeId "end")).getD "?"
  let mut stepsJ := #[]
  for (c, i) in steps.zipIdx do
    let edges := m.edges.filter (·.step == i) |>.map fun e =>
      Json.mkObj [("src", (lives[e.src]?.map (modeId "live")).getD "?"), ("dst", target e.dst)]
    stepsJ := stepsJ.push (Json.mkObj [("name", c.getString!), ("doc", ← docOf c),
      ("fields", Json.arr (← fieldsOf c)), ("edges", Json.arr edges.toArray)])
  let module := match env.getModuleIdxFor? decl with
    | some i => (env.header.moduleNames[i.toNat]?.map toString).getD ""
    | none => ""
  return Json.mkObj [("name", m.name), ("decl", decl.toString), ("module", module),
    ("doc", ← docOf decl), ("live", m.live.toString), ("ends", m.ends.toString),
    ("step", m.step.toString), ("peers", Json.arr (m.peers.toArray.map Json.str)),
    ("modes", Json.arr modes), ("steps", Json.arr stepsJ)]

/-- Every map the environment holds. -/
def exportMaps : MetaM Json := do
  let mut out := #[]
  for n in ← mapDecls do
    out := out.push (← (← evalMapSafe n).toJson n)
  return Json.mkObj [("machines", Json.arr out)]

/-- Writes the export to `path`, or to stdout for `-`. -/
def exportMapsTo (path : String) : MetaM Unit := do
  let j := (← exportMaps).pretty
  if path == "-" then IO.println j else IO.FS.writeFile path (j ++ "\n")

end Kernel
