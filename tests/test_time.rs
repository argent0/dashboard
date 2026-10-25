// Integration tests for the test runner's two limits (`[test_time]` in
// roadmap.toml): a partial run that reaches `partial` is stopped, late, with
// a `tests_late` strike, and `total` limits total runs alone.

mod common;

use common::*;
use dashboard::config::Reason;
use dashboard::git::Git;
use dashboard::init;
use dashboard::paths::{self, Home};
use dashboard::player::{self, NullSessions, Player};
use dashboard::records::Transition;
use dashboard::state::{self, Status};
use std::path::Path;
use tempfile::TempDir;

/// A director repo whose suite has a `slow` check that sleeps 3s once a
/// worker adds `src/slow.flag`, under the given `[test_time]`.
fn test_time_repo(test_time: &str) -> DirectorRepo {
    let repo = director_repo();
    let roadmap = std::fs::read_to_string(repo.path().join("roadmap.toml")).unwrap();
    write_file(
        repo.path(),
        "roadmap.toml",
        &format!("{roadmap}\n[test_time]\n{test_time}\n"),
    );
    write_file(
        repo.path(),
        TESTS_LEAN,
        &*suite_lean("[[check]]\nname = \"slow\"\ncmd = \"if test -f src/slow.flag; then sleep 3; fi\"\n"),
    );
    commit(repo.path(), "test_time");
    repo
}

fn finish_slow(repo: &DirectorRepo, task_name: &str) {
    commit_multi_in_clone(
        repo,
        task_name,
        &[("src/feature.txt", "done\n"), ("src/slow.flag", "1\n")],
        "finish",
    );
}

fn init_hub(repo: &DirectorRepo) -> (TempDir, Home) {
    let home_dir = temp_home();
    let report = init::init(
        repo.path(),
        Some("proj"),
        Some(home_dir.path().join("home")),
    )
    .expect("init should succeed");
    (home_dir, Home { root: report.home })
}

fn open_player(home: &Home) -> Player<NullSessions> {
    Player::open(
        Home {
            root: home.root.clone(),
        },
        NullSessions::default(),
    )
    .expect("player open")
}

fn task_status(hub: &Git, task_name: &str) -> Status {
    let hub_state = state::derive(hub, &|_| false).expect("derive should succeed");
    hub_state
        .tasks
        .iter()
        .find(|t| t.task_name == task_name)
        .unwrap_or_else(|| panic!("no task state for {task_name:?}"))
        .status
}

/// Plans `task name` (no deps unless `task_toml` says otherwise) and ticks.
fn plan(repo: &DirectorRepo, player: &mut Player<NullSessions>, task_name: &str, task_toml: &str) {
    director_commit_on_branch(
        repo.path(),
        &format!("task/{task_name}"),
        &format!("tasks/{task_name}/task.toml"),
        task_toml,
        &format!("plan: {task_name}"),
    );
    let report = player.tick().expect("plan tick should succeed");
    assert!(
        report.rejected.is_empty(),
        "plan: {task_name} unexpectedly rejected: {report}"
    );
}

/// Posts `task name` (already planned and `ready`) with a task check
/// `test -f src/feature.txt` (fails until the "worker" creates that file) and
/// the matching check in `architecture/Tests/<task>.lean`. Ticks (which also launches the worker,
/// per step 6) and returns the report so callers can inspect `launched`/
/// `errors` too.
fn post(repo: &DirectorRepo, player: &mut Player<NullSessions>, task_name: &str) -> player::TickReport {
    checkout_branch(repo.path(), &format!("task/{task_name}"));
    write_file(
        repo.path(),
        &format!("tasks/{task_name}/prompt.md"),
        "do the thing\n",
    );
    write_file(
        repo.path(),
        &format!("tasks/{task_name}/task.toml"),
        &format!(
            "title = \"{task_name}\"\nphase = \"p1\"\nmodules = [\"app\"]\n"
        ),
    );
    write_file(
        repo.path(),
        &*tests_file(&task_name),
        &*task_suite_lean(&format!("[[check]]\nname = \"{task_name}-check\"\ncmd = \"test -f src/feature.txt\"\n")),
    );
    commit(repo.path(), &format!("post: {task_name}"));
    let report = player.tick().expect("post tick should succeed");
    assert_eq!(
        report.imported.len(),
        1,
        "post: {task_name} not imported: {report}"
    );
    assert_eq!(report.imported[0].2, Transition::Post);
    report
}

/// plan -> post, asserting the launch succeeded (clone + pins + a launch
/// call, no errors). Returns the post report.
fn plan_and_post(
    repo: &DirectorRepo,
    player: &mut Player<NullSessions>,
    task_name: &str,
) -> player::TickReport {
    plan(
        repo,
        player,
        task_name,
        &format!("title = \"{task_name}\"\nphase = \"p1\"\nmodules = [\"app\"]\n"),
    );
    let report = post(repo, player, task_name);
    assert_eq!(report.launched, vec![task_name.to_string()], "{report}");
    assert!(report.errors.is_empty(), "{report}");
    report
}

/// Sets a throwaway committer identity (and disables gpg signing) on a
/// worker clone — needed because `git clone` doesn't inherit the source
/// repo's local `user.name`/`user.email`.
fn ensure_identity(dir: &Path) {
    let git = Git::new(dir);
    git.run(&["config", "user.name", "Test Worker"])
        .expect("set user.name");
    git.run(&["config", "user.email", "worker@example.com"])
        .expect("set user.email");
    git.run(&["config", "commit.gpgsign", "false"])
        .expect("disable gpgsign");
}

/// Writes every `(rel, content)` pair into `task name`'s clone and commits them
/// together — simulating the worker's own commit, made directly in the
/// clone the player created (`paths::worker_clone`), never pushed
/// anywhere: the player fetches from this clone itself (spec's "provenance
/// by fetch source").
fn commit_multi_in_clone(
    repo: &DirectorRepo,
    task_name: &str,
    files: &[(&str, &str)],
    msg: &str,
) -> String {
    let dir = paths::worker_clone(&repo.director_path(), task_name);
    ensure_identity(&dir);
    for (rel, content) in files {
        write_file(&dir, rel, content);
    }
    commit(&dir, msg)
}

#[test]
fn a_partial_run_past_its_limit_is_late_with_a_tests_late_strike() {
    let repo = test_time_repo("partial = 1");
    let (_h, home) = init_hub(&repo);
    let hub = Git::new(home.hub());
    let mut player = open_player(&home);
    plan_and_post(&repo, &mut player, "t");
    finish_slow(&repo, "t");

    let report = player.tick().expect("tick");
    assert_eq!(report.rejected.len(), 1, "{report}");
    assert_eq!(report.rejected[0].reason, Reason::TestsLate);
    let msg = &report.rejected[0].message;
    assert!(msg.contains("[test_time] partial") && msg.contains("stopped in \"slow\""), "{msg}");
    assert_ne!(task_status(&hub, "t"), Status::Tested);
}

#[test]
fn the_total_limit_leaves_a_partial_run_alone() {
    let repo = test_time_repo("total = 1");
    let (_h, home) = init_hub(&repo);
    let hub = Git::new(home.hub());
    let mut player = open_player(&home);
    plan_and_post(&repo, &mut player, "w");
    finish_slow(&repo, "w");

    let report = player.tick().expect("tick");
    assert!(report.rejected.is_empty(), "{report}");
    assert_eq!(report.imported.len(), 1, "{report}");
    assert_eq!(report.imported[0].2, Transition::Finish);
    assert_eq!(task_status(&hub, "w"), Status::Tested);
}

#[test]
fn no_test_time_means_no_limits() {
    let repo = test_time_repo("");
    let (_h, home) = init_hub(&repo);
    let mut player = open_player(&home);
    plan_and_post(&repo, &mut player, "n");
    finish_slow(&repo, "n");

    let report = player.tick().expect("tick");
    assert!(report.rejected.is_empty(), "{report}");
}
