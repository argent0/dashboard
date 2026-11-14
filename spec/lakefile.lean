import Lake
open Lake DSL

/-
The spec package: the single source of truth for the loop and the
architecture, one library per domain. `Architect` and
`Planner` hold what a director writes with; `dashboard arch gen` vendors
`Architect`, `Architect.*` and `Planner.Types` into a project under these
same module names. `Player` is the model, importing their data alone.
`Staged` is the player's verification of a pushed commit, in eight stages:
its failures (`Staged.Rejection`) sit under the hub log (`Agents`), which
reads them, and its stages (`Staged`) over it. `Codec` writes the hub
log as the git layer stores it and reads it back, so it sits over both.
`TestRunner` is the machine that runs the suite and reports evidence to
its clients. `Data` holds small shared shapes (`Timely`, …).
-/
package spec

@[default_target]
lean_lib Data where
  globs := #[.submodules `Data]

@[default_target]
lean_lib Architect where
  globs := #[.andSubmodules `Architect]

@[default_target]
lean_lib Planner where
  globs := #[.submodules `Planner]

@[default_target]
lean_lib Player where
  globs := #[.andSubmodules `Player]

@[default_target]
lean_lib Agents where
  globs := #[.submodules `Agents]

@[default_target]
lean_lib Staged where
  globs := #[.andSubmodules `Staged]

@[default_target]
lean_lib TestRunner

@[default_target]
lean_lib Codec where
  globs := #[.andSubmodules `Codec]

@[default_target]
lean_lib Maps
