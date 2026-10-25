# The Rust player beside the Lean spec (handover §2 A)

A read of `src/fsm.rs`, `src/player.rs`, `src/report.rs` and `records::foreman_scope_at`
against `spec/` at `110e995`. Each row names the Rust function, the Lean declaration that
covers it, and a verdict. The divergence list at the end is the work that makes Rust follow
Lean. This file is a working document for B and for that work; it goes once both land.

## Jargon

- **Verdict** (in the tables):
  - **agrees**: Rust does what the Lean declaration says.
  - **diverges**: both sides cover it and they differ; the row says how, and the number
    points into the divergence list.
  - **Rust only**: Lean holds no counterpart yet; the row says which stage or decision
    brings one.
  - **oracle**: Lean leaves it outside the model on purpose (tmux, files on disk, git
    plumbing); Lean reads its outcome through an oracle parameter.
- **Status** (Rust): `state::Status`, the task status `state::derive_task` reads off the
  hub. **Phase** (Lean): `HubLog.Phase`, where the goal stands.
- **Gate**: `fsm::decide`, the status check the import paths ask before reading content.

## 1. Statuses beside phases

| Rust `Status` | Lean `HubLog.Phase` | Verdict |
|---|---|---|
| `pending`, `orphaned` | none: one goal, one task, no dependencies | Rust only (B: many goals) |
| `ready`, `staged` (`stage:`/`unstage:`) | `posting` covers `staged` | Rust only: the release step (D1) |
| `posted`, `in_progress`, `in_revision` | `serving w` (round in `Spent.rounds`) | agrees; liveness is an oracle |
| `tested`, before the foreman's report | `asking w (.review ..)` | agrees |
| `tested`, after an `accept` report | `deciding w trim tip sub` | diverges (D2) |
| `contested` | `asking w (.contest ..)` | agrees |
| `conflicted` | `resolving w paths sub tip onto` | agrees |
| `escalated` | `stopping a prompt cause worker` | agrees in shape; clearing diverges (D11) |
| `accepted` | `landed` | agrees |
| `retired` | `dropped` | agrees |
| `explored` (spike) | none | Rust only (D12) |
| none | `toPlan`, `designing`, `abandoned` | Lean only (D3) |
| none | `doubting` (the foreman's `unsure`) | Lean only (D4) |

## 2. `src/fsm.rs`

| Rust | Lean | Verdict |
|---|---|---|
| `Move` | `Staged.Transition` = `HubLog.Commit` | diverges: Rust adds `Stage`, `Unstage`, `Conclude`, `Replan`; Lean adds `ask`, `abandon`, `propose`, `decline`, `unsure`, `recommend`, `continue` (D1, D3, D4, D12) |
| `Move::Other` | `Staged.Unrecognized` | agrees |
| `Actor` (`Director`, `Foreman`, `Worker`, `Player`) | `Kernel.Role` + `Spec.Author.player` | diverges: `Director` splits into architect and planner (D-007, handover §3) |
| `Ctx` | `Staged.Standing` | diverges: Rust reads `managed`, `spike`, `foreman`; Lean reads the phase and open dependencies |
| `Verdict::Allow` | `admit` gives `.ok` | agrees |
| `Verdict::Reject(r)` | `admit`'s `OutOfTurn` through `Rejection.cost` | diverges per reason (D5) |
| `Verdict::Ignore` | `OutOfTurn.othersTurn` → `Cost.ignore` | diverges: Rust ignores only the director on retired/explored and the worker off its statuses (D5) |
| `Verdict::Hold` | none | Rust only: a foreman's post after a replan (D6) |
| `may_plan` | `Spec.fresh` in `elaborate` | diverges: Rust checks the branch alone, Lean every task, retired and explored ref; `validate_plan` covers the rest |
| `pending_family` | none | Rust only (B) |
| `decide`, worker arm | `admit` + `phaseTakes` (`serving` takes `submit`, `contest`, `block`) | agrees, cost aside: Rust strikes `ownership` for a worker's other moves, Lean ignores (`othersTurn`) or strikes `ownership` (`outOfOrder`) |
| `decide`, foreman arm | `phaseTakes` (`posting`, `asking`) | diverges: wrong status strikes `ownership` in Rust, ignored in Lean (D5) |
| `decide`, director arm | `admit` (accept, trim, drop, resolve, post) | diverges (D2, D5, D7, D8) |
| tests `who_may_do_what_where`, `nothing_is_allowed_that_a_flag_forbids`, `finished_tasks_take_nothing` | `phaseTakes_of_allowed`, `Allowed.turn`, `Phase.final` | agrees in intent; the Rust table encodes the Rust gate |
| test `gate_failures_use_the_moves_own_reason` | `Rejection.cost`, `everyRejection` `#guard`s | diverges with D5 |

## 3. `src/report.rs`

| Rust | Lean | Verdict |
|---|---|---|
| `Verdict::Accept` (with `--suite`) | `HubLog.Commit.recommend trim` | diverges: a report file in Rust, a marker commit in Lean whose body names the checks (D4) |
| `Verdict::Unsure` | `HubLog.Commit.unsure`, `Foreman.Response.unsure` | diverges: a report in Rust, a commit that moves the phase to `doubting` in Lean (D4) |
| `Verdict::Posted`, `SentBack`, `Replied` | `Foreman.Step.post`, `Response.sentBack`, `Response.replied` | diverges: Lean's commit is the response; Rust asks a report on top (D4) |
| `Verdict::Answer`, `set_question`, `Owed::question` | none | Rust only: interrupts, open point of §2 |
| `Owed`, `Owed::asked` | `Foreman.Ask`, `State.owing` | agrees |
| `Owed.verdicts` per step (`review`: accept, unsure; `contest`: unsure) | `Foreman.Response : Ask → Type` | agrees: the typing matches, with the commit responses arriving by import |
| `check`, `submit`, `take` | `Foreman.Step.respond` | agrees in shape; the file protocol is an oracle |
| `render`, `why_of`, `write_atomic`, `read_owed`, `write_owed`, `set_step`, `pending` | none | oracle |

## 4. `records::foreman_scope_at`

| Rust | Lean | Verdict |
|---|---|---|
| tests file, `tasks/<task>/` | `Foreman.writable`: `testsFile s`, `tasks/<s>` | agrees |
| run set's check files: `impacted_at` over modules widened by `fixture_widening` | `(impacted m.checks cs).flatMap (·.files)` | diverges: Lean leaves out the fixture widening (D9) |
| empty `modules`: every check, every fixture | `impacted m.checks []`, fixtures filtered by `cs` | diverges (D9) |
| APIs with both ends in the modules, their file and paths | `apis.flatMap (apiFile a :: a.paths)` | agrees |
| frame files, `gen_dir` | `frameFile`, `Frame.genDir` | agrees |
| fixtures of the modules | `m.fixtures.filter (·.users.any (names cs))` | agrees |
| `test_paths`, `lock_files` from `roadmap.toml` | `m.suite.test_paths ++ lockFiles` | agrees; `roadmap.toml` becomes `tasks/Roadmap.lean` (D-008) |
| `Player::foreman_paths_ok`: new files under declared `files`, `task.toml` refused | `Foreman.inBounds`, `taskFile_pinned` | agrees |
| `foreman_paths_ok`: hole starters, dropped holes, skeleton | none | Rust only (stage 6, frames) |

## 5. `src/player.rs`

### The tick

| Rust | Lean | Verdict |
|---|---|---|
| `tick` | `HubLog.Status.next` folded by `status`; `Staged.judge` per push | diverges: Rust walks every task each tick in a fixed order; Lean takes one push at a time on one goal (B) |
| `fetch`, `import_*` fetches | `Staged.identify` over `Spec.Ref.incoming` | diverges: refspecs follow `Ref.encode` (handover §1, items 3–4) |
| `TickReport`, `Display`, `short`, `first_line` | none | oracle (the player's log) |
| `emit_events`, `status_event`, `report_death`, `report_idle`, `watch_pane`, `pane_hash`, `duration_text`, `PlayerState`, `load_player_state`, `save_player_state`, `PaneSeen` | none | Rust only (stage 5, §12 status) |

### `main`

| Rust | Lean | Verdict |
|---|---|---|
| `import_main` | `Allowed.propose` (`parents rev = [m]`), `Push.main?` | diverges: Rust walks each new commit and strikes `_main`; Lean judges one design per push, refused designs count `Spent.refusals` (D3) |
| `validate_main_commit`: `path_allowed`, `scaffold::admit` | `Staged.writers (.main ..)` with `docsPaths`, `rideAlong` | agrees in rule; the owner splits with D-007 |
| `validate_main_commit`: roadmap, lock files, arch, suite load, prompts | `elaborate` (`Malformed.architecture`, `.tasks`) via `archOk` | agrees for arch and tasks; roadmap, lock files and prompts checks are Rust only (stage 3) |
| `validate_main_commit`: suite run on the candidate | none | Rust only (stage 5: "every commit on `main` passes the suite") |
| `main_raises` | none | Rust only (stage 3: the budget raise rule) |
| `ensure_arch`, `arch_source`, `suite_at` | `Spec.Oracles.arch` | oracle |
| `path_allowed` | `writers (.main m)` `#guard`s | agrees |
| `verify_main`, `report_main`, `bad_on_main`, `held_reason`, `held_by_main` | `CheckResults.failingOnMain`, `Counterevidence.mainFailsToo` → `Cost.wait` | diverges: Rust also holds a late run while `main` is late; Lean strikes `testsLate` (D10) |
| `release_held` | none | Rust only: the end of a wait (D10) |
| `check_sandbox` | none | Rust only (stage 6, §20) |
| `unblock_merges` | none: `main` holds still within one goal (`Ok.base`) | Rust only (B) |

### Task branches, the planner's side

| Rust | Lean | Verdict |
|---|---|---|
| `import_task_branches`, `order_incoming_task_branches`, `import_task_branch`, `process_task_commits` | `trace` (rewritten, agent merges), then `recognize` | agrees on history; dependency order is Rust only (B) |
| `try_plan`, `validate_plan`, `validate_task_config`, `creates_cycle`, `valid_task_name` | `recognize` → `.plan`; `elaborate` (`fresh`, `Malformed.tasks`); `Spec.validTaskName` | agrees; `task.toml` becomes `Task.lean` (D-008) |
| `try_existing` | `recognize` + `admit` | diverges: Rust picks the move from the status and the diff, Lean from the marker and the paths (D5) |
| `try_marker`, `marker_gate` | `recognize`, empty branch | diverges: Rust markers `accept`, `retire`, `conclude`, `stage`, `unstage`; Lean `ask`, `abandon`, `accept`, `retire`, and the foreman's `unsure`, `recommend` (D1, D3, D4, D12) |
| `try_stage` | none | Rust only (D1) |
| `try_replan`, `validate_replan` | `HubLog.Commit.continue` from `doubting` | diverges (D7) |
| `try_trim` | `Allowed.trim`, `Staged.Claim.trimmedRunSetPasses` | diverges: Rust trims at `tested` with no recommendation, any number of times, stray paths strike `accept` (D2, D8) |
| `try_accept` | `Allowed.accept` at `deciding` | diverges: Rust accepts at `tested` with no recommendation (D2) |
| `try_retire` | `Allowed.drop` (`awaitsPlanner`), `OutOfTurn.retiresLiveTask` | diverges (D8) |
| `try_resolve` | `Allowed.resolve` (`parents = [hd, onto]`), `confine` on `TaskBranch.conflict` | agrees on the wrong `main` and stray paths (`ownership`); diverges at other statuses: Rust strikes `history`, Lean ignores (`othersTurn`) (D5) |
| `land`, `landing_set`, `accept_marker_body` | `HubLog.land`, `Spent.land`, `Staged.land`, `Landing` | diverges (D11) |
| `reject`, `reject_by`, `reject_and_relay` | `Commit.refusal`, `Spent.add`, the rejected ledger | agrees; relaying is an oracle |
| `fsm_ctx` | `Standing` | see `Ctx` |
| `roadmap_at`, `task_config_at`, `test_side_at` | `Spec.Oracles.plan` | oracle |
| `fixture_guard`, `fixture_only_commit` | none | Rust only (stage 6) |
| `is_trim` | `recognize` → `.trim` | diverges: handover §1 lists it (a planner commit leaving `tasks/<task>/` alone) |
| `is_review_filename` | `Path.decode` → `.review` | agrees |

### The foreman's side

| Rust | Lean | Verdict |
|---|---|---|
| `import_foremen`, `import_foreman` | `trace` | diverges: a hub branch moved under the foreman asks a rebase with no strike; Lean's branch moves by pushes alone (B) |
| `try_foreman_commit` | `recognize` (foreman: post, sendBack, reply), `admit`, `confine` | diverges: Rust refuses every empty foreman commit (D4); a commit at another status strikes `ownership` (D5); paths run before the gate, Lean admits first |
| `try_post`, `validate_post` | `Commit.rejection .post`: `owns`, then `failing rev = []` → `post`; `OutOfTurn.dependenciesOpen` → `post` | agrees on both; the own-file and `covers` rules are Rust only (stage 6) |
| `try_send_back` | `Commit.rejection .sendBack`, the round limit in `Phase.next` | diverges (D13) |
| `try_contest_reply` | `Commit.rejection .reply` (`owns` alone) | agrees on paths (`ownership`); the `c<N>` name rule is Rust only; fixture strikes `review` |
| `foreman_scope`, `foreman_paths_ok` | `Foreman.writable`, `inBounds`, `Staged.foremanBounds` | see §4 |
| `run_foremen`, `launch_foreman`, `write_foreman_prompt`, `foreman_step_text`, `foreman_step_name`, `ForemanStep` | `Phase.foreman` view, `Foreman.State` (`toPost`, `owing`) | agrees in shape; launching is an oracle |
| `collect_foreman_report` | see §3 | diverges (D4) |
| `relaunch_foreman`, `ask` | none | Rust only (D-009, interrupts) |

### The worker's side

| Rust | Lean | Verdict |
|---|---|---|
| `launch_workers`, `try_launch`, `hold_launch`, `create_worker_clone`, `add_worktree`, `git_dir`, `write_prompt_file`, `worker_tree_kind`, `worker_patterns`, `TreeKind`, `pinned_block` | `Phase.worker` → `Worker.State.building` | oracle (sessions, clones, sparse trees: stage 6, §21) |
| `pin` | `Spec.Pins`, `TaskBranch.pins` | diverges in timing: Rust pins at launch, send-back, trim, contest reply, resolve and a broken landing; Lean's docstring names launch and send-back |
| `import_workers`, `import_worker` | `trace` | agrees: diverged and merges strike `history` |
| `validate_finish_claim`, empty commit | `recognize` (worker markers) | diverges (D14) |
| `validate_finish_claim`, pins and scope | `confine`: `writtenByOthers .worker` → `pins`, `writtenByNobody .worker`, `coversOtherModule` → `scope` | agrees; Rust checks scope for `TaskKind::Task` alone |
| `validate_finish_claim`, run set | `weigh` `.runSetPasses`: `late` → `testsLate`, `fails` → `suite`, `mainFailsToo` → wait | agrees, D10 aside |
| `suite_failure_reason` | `Rejection.cost` for `.late` and `.fails` | agrees |
| `hold_finish` | `Cost.wait` | agrees |
| `try_contest` | `Phase.next (.serving w, .contest ..)`, `contestRounds` | agrees on the limit; diverges on a contest with changes (D14) and on spikes (D12) |
| `note_ledgers` | `LedgerKind.impure` | Rust only (stage 6, §20) |
| `relaunch`, `check_relaunch_limit`, `reset_relaunch`, `launch_id`, `record_launch` | none | Rust only (D-009: `max_relaunches`) |
| `end_task_sessions`, `cleanup_worker_clone`, `remove_worktree` | `Worker.State.accepted`, `.dropped` | oracle |

### Spikes

| Rust | Lean | Verdict |
|---|---|---|
| `validate_spike_post`, `finish_spike`, `try_spike_send_back`, `try_conclude` | `Claim.claimsHold`, `Counterevidence.claimFails` → `claims` | Rust only beyond the claim (D12) |

### Sessions and plumbing

| Rust | Lean | Verdict |
|---|---|---|
| `Sessions`, `Remains`, `NullSessions`, `LaunchCall`, `TmuxSessions`, `screen_tail`, `shell_quote` | none | oracle |
| `Stop`, `read_stop`, `clear_stop`, `stop_marker`, `install_stop_hook`, `hide_from_git` | none | oracle |
| `TreeSync`, `sync_tree`, `sync_text`, `relay`, `launch_session`, `session_git_dir`, `owes_work` | none | oracle |
| `Player::open`, `sessions`, `sessions_mut`, `set_clock`, `now`, `unix_now`, `prompts`, `agent_cmd_at_main`, `path_str` | none | oracle |
| `queued`, `serve_queue` | `TestRunner` | diverges: the runner as its own process (D-006) |
| `run_set_for`, `run_task_set` | `Oracles.failing`, `TestRunner.PartialRun` | oracle; the run set is stage 6 |

## 6. Lean with no Rust yet

- The architect and the planner as two roles, and the hub log's `ask`, `abandon`,
  `propose`, `decline` (D3).
- The foreman's `unsure` and `recommend` as commits, and the `doubting` phase (D4).
- `continue` after a doubt (D7).
- `Limits.conflicts` and `Limits.continues`: Rust lands any number of conflicts and
  replans; `Limits.needs` and `Limits.proposals`.
- `HubLog.Hub.bounded`: every goal ends within `fuel .toPlan {}` pushes. Rust's bound
  rests on the same counters once D3, D4, D7 and the two limits above are in.
- `Status.one_acts`: one role acts per phase. Rust lets the director retire a
  `contested` task while the foreman owes its reply (D8).
- `Codec`: Rust's records follow its layout (handover §1, "Rust follows the codec's
  layout").

## 7. Divergences

Each item is a change to Rust, or an operator decision where Lean has an `Open:` line.

- **D1. Release step.** Rust holds a planned task at `ready` until the director's
  `stage:`, and `unstage:` takes it back. Lean posts straight from the plan. Either Lean
  gains a release, or Rust drops `stage`/`unstage`.
- **D2. Accept and trim wait for the recommendation.** Lean: `accept` and `trim` at
  `deciding` alone (`decidesBeforeRecommendation`, an `accept` strike). Rust: at `tested`,
  report or no report. Comes with D4.
- **D3. The architect.** Rust's director commits on `main` with every new commit judged,
  strikes on `_main`, and a full suite run. Lean: the architect proposes one design per
  question, a refusal counts `Spent.refusals`, the planner's `ask`, `abandon` and the
  architect's `decline` are markers on `main`. Handover §3 (D-007).
- **D4. The foreman's verdicts as commits.** Lean: `recommend` (body names the checks to
  drop) and `unsure` are marker commits; `post`, `sendBack`, `reply` are their own
  responses. Rust: the verdicts are report files and a `dashboard-foreman-reports` note,
  and a foreman's empty commit strikes `ownership`. Handover §1 lists the layout.
- **D5. The cost of a commit out of turn.** Lean: `othersTurn` costs nothing, `outOfOrder`
  strikes `ownership`, `mergesOtherMain` `ownership`. Rust: a foreman at another status
  strikes `ownership`, a director merge outside `conflicted` strikes `history`, a worker's
  director-move strikes `ownership`. `Staged/Rejection.lean` holds the `Open:` line.
- **D6. Hold.** Rust holds a foreman's post when a replan took the task off `staged`.
  Lean has no replan before the post; D7 decides it.
- **D7. Replan.** Rust: the director rewrites `task.toml` any time before the post (and
  before the foreman exists). Lean: `continue` after the foreman's doubt, within
  `Limits.continues`, from `posting` again.
- **D8. Retire.** Rust retires at `pending`, `ready`, `staged`, `orphaned`, `conflicted`,
  `contested`, `escalated` and a tested spike. Lean drops at `deciding`, `doubting`,
  `stopping`, `resolving`, and strikes `retire` elsewhere. Rust refuses a retire on a
  `tested` task; Lean takes it once the recommendation is in. Trim: Rust strikes `accept`
  for stray paths, Lean `ownership` (an `Open:` line).
- **D9. The foreman's scope.** Rust widens the run set by fixtures and gives a task with
  no modules every check and every fixture. Lean's `Foreman.writable` gains both, or Rust
  drops them.
- **D10. Waiting on `main`.** Rust holds a late run while `main`'s total run is late, and
  releases held work once `main` is clean (`release_held`, a sync merge, a re-pin). Lean
  strikes `testsLate` for every late run and has no release.
- **D11. Landing.** Rust: a broken landing with `main` unmoved rejects the `accept:`
  marker with an `accept` strike and the task stays `tested`; Lean strikes `suite` and
  sends the work back to the worker (`Open:` line on `HubLog.land`). Rust: a landing
  failing only where `main` fails is held; Lean's `land` has no wait. Rust: lock-file
  conflicts the roadmap regenerates are resolved by the player (`regen_locks`, handover
  §1 open point). Rust: no conflict limit. Rust: escalations clear
  (`escalation-cleared`, `reset_relaunch`); Lean's `stopping` takes `drop` alone.
- **D12. Spikes.** Rust: posts, finishes, send-backs and `conclude:` for spikes, and the
  `explored` end. Lean: the claim alone. Either Lean gains spikes (stage 7) or Rust
  drops them.
- **D13. Send-back.** Rust: paths outside the foreman's scope strike `review`, Lean
  `ownership`; a review file missing strikes `ownership`, a wrong round `review`; a late
  run, a run failing only where `main` fails, and an impure run strike `review`, where
  Lean's `weigh` reads `runSetFailing` alone; the round limit escalates before the run,
  Lean refuses first.
- **D14. Worker markers.** Rust: an empty commit with no marker strikes `suite` (Lean
  `ownership`, an `Open:` line); a `block:` or `contest:` commit that changes files
  strikes `history`, where Lean reads it as a submission; a contest's text is subject and
  body together, Lean splits test and why.
