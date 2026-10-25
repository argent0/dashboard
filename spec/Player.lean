/-
The git layer: the hub as git stores it, under the hub log (`Agents/`). The
hub is the hub log; the store (`Store`, in `Player/Trace.lean`) is how git
keeps it, and the codec (`Codec.lean`) writes a log as a store and reads it
back. One file per stage of `Staged` that reads it, in stage order, each
importing the one before:

| stage            | file                       | what it reads                          |
|------------------|----------------------------|----------------------------------------|
| 1 `identify`     | `Player/Identify.lean`     | refs, owners, task names, spellings    |
| 2 `trace`        | `Player/Trace.lean`        | authors, paths, trees, commits, the store |
| 5 `confine`      | `Player/Confine.lean`      | pins and scope                         |
| 6 `elaborate`    | `Player/Elaborate.lean`    | the two packages through their oracles |
| the cost         | `Player/Cost.lean`         | strike reasons and their limits        |

Stages 3 `recognize`, 4 `admit`, 7 `weigh` and 8 `land` read values the
stages before them already hold, or the hub log.
-/
import Player.Identify
import Player.Trace
import Player.Confine
import Player.Elaborate
import Player.Cost
