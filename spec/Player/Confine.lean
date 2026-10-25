/-
Stage 5, `Staged.confine`, reads who writes each path. This is what a
worker's commit keeps and what it may change (spec §8.3).
-/
import Player.Trace

namespace Spec
open Dashboard

-- ---------------------------------------------------------------------------
-- Pins and scope (§8.3)
-- ---------------------------------------------------------------------------

/-- The pinned files and their blobs at launch: a tree, the same map
`refs/dashboard/pins/<task>` yields. A worker commit keeps each present
and equal. The history rules (spec §5) compute it
from the manifest. -/
abbrev Pins := Tree

/-- What a worker's commits may change. The history rules (spec §5) compute it from the task's
`modules` in the manifest at `main`'s tip. -/
abbrev Scope := Path → Bool

end Spec
