// Integration tests for the CLI's `status` output (src/render.rs + src/
// main.rs's `run_status`, step 8 of the migration plan). Builds a real hub
// through the player (plan two tasks, post and finish one via the worker
// clone with `NullSessions`, exactly like tests/player_worker.rs), then
// runs the actual `dashboard` binary against that home and checks the
// rendered text.

mod common;

use common::*;
use dashboard::git::Git;
use dashboard::init;
use dashboard::paths::{self, Home};
use dashboard::player::{NullSessions, Player};
use tempfile::TempDir;

// --------------------------------------------------------------------------
// Fixture helpers (trimmed copies of tests/player_worker.rs's, which are
// private to that test binary)
// --------------------------------------------------------------------------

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

/// Plans `task name` on a fresh `task/<task>` branch (no deps) and ticks.
fn plan(repo: &DirectorRepo, player: &mut Player<NullSessions>, task_name: &str) {
    director_commit_on_branch(
        repo.path(),
        &format!("task/{task_name}"),
        &format!("tasks/{task_name}/task.toml"),
        &format!("title = \"{task_name} title\"\nphase = \"p1\"\nmodules = [\"app\"]\n"),
        &format!("plan: {task_name}"),
    );
    let report = player.tick().expect("plan tick should succeed");
    assert!(
        report.rejected.is_empty(),
        "plan: {task_name} unexpectedly rejected: {report}"
    );
}

/// Posts `task name` with a task check that fails until `src/feature.txt` exists, and
/// ticks (which also launches the worker, via `NullSessions`).
fn post(repo: &DirectorRepo, player: &mut Player<NullSessions>, task_name: &str) {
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
            "title = \"{task_name} title\"\nphase = \"p1\"\nmodules = [\"app\"]\n"
        ),
    );
    write_file(
        repo.path(),
        &*tests_file(&task_name),
        &*task_suite_lean(&format!("[[check]]\nname = \"{task_name}-check\"\ncmd = \"test -f src/feature.txt\"\n")),
    );
    commit(repo.path(), &format!("post: {task_name}"));
    let report = player.tick().expect("post tick should succeed");
    assert_eq!(report.launched, vec![task_name.to_string()], "{report}");
    assert!(report.errors.is_empty(), "{report}");
}

/// Simulates the worker's finish commit directly in the clone the player
/// created (`paths::worker_clone`) — the player fetches from that clone
/// itself (spec's "provenance by fetch source"), no push needed.
fn finish(repo: &DirectorRepo, player: &mut Player<NullSessions>, task_name: &str) {
    let dir = paths::worker_clone(&repo.director_path(), task_name);
    let git = Git::new(&dir);
    git.run(&["config", "user.name", "Test Worker"])
        .expect("set user.name");
    git.run(&["config", "user.email", "worker@example.com"])
        .expect("set user.email");
    git.run(&["config", "commit.gpgsign", "false"])
        .expect("disable gpgsign");
    write_file(&dir, "src/feature.txt", "done\n");
    commit(&dir, "finish work");
    let report = player.tick().expect("finish tick should succeed");
    assert_eq!(report.imported.len(), 1, "{report}");
}

// --------------------------------------------------------------------------
// Happy path: plan two, post + finish one, render the result
// --------------------------------------------------------------------------

#[test]
fn status_renders_ready_and_tested_tasks_from_a_real_hub() {
    let repo = director_repo();
    let (_home_dir, home) = init_hub(&repo);
    let mut player = open_player(&home);

    plan(&repo, &mut player, "alpha");
    plan(&repo, &mut player, "beta");
    post(&repo, &mut player, "alpha");
    finish(&repo, &mut player, "alpha");

    let output = run_dashboard(
        &[
            "--home",
            home.root.to_str().unwrap(),
            "--no-color",
            "--width",
            "100",
        ],
        repo.path(),
    );
    assert!(
        output.status.success(),
        "stderr: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    let stdout = String::from_utf8_lossy(&output.stdout);

    // Header and overall progress: two live tasks, none accepted yet.
    assert!(stdout.contains("Test Project — Roadmap"), "{stdout}");
    assert!(stdout.contains("0/2 accepted (0%)"), "{stdout}");

    // `beta` is ready (planned, no unmet deps) and shows up in Ready.
    assert!(stdout.contains("▶ Ready (1)"), "{stdout}");
    assert!(stdout.contains("beta"), "{stdout}");

    // `alpha` finished successfully: tested, shown in the in-flight block
    // with its round, cached suite result and (dead, since NullSessions
    // never actually starts a session) tmux session.
    assert!(stdout.contains("In flight"), "{stdout}");
    assert!(stdout.contains("tested"), "{stdout}");
    assert!(stdout.contains("alpha"), "{stdout}");
    assert!(stdout.contains("r0/2"), "{stdout}");
    assert!(stdout.contains("alpha-check: pass"), "{stdout}");
    assert!(stdout.contains("dash-proj-alpha"), "{stdout}");

    // Empty sections still print, dimmed "(none)".
    assert!(stdout.contains("✗ Escalated (0)"), "{stdout}");
    assert!(stdout.contains("⊘ Orphaned (0)"), "{stdout}");
    assert!(stdout.contains("✝ Retired (0)"), "{stdout}");
}

// --------------------------------------------------------------------------
// No home configured: a clean error, not a panic
// --------------------------------------------------------------------------

#[test]
fn status_with_no_home_errors_cleanly() {
    let dir = TempDir::new().expect("tempdir");
    // A plain (non-git) directory: `--home` is omitted and there's no
    // `dashboard.home` to read from the (nonexistent) repo config.
    let output = run_dashboard(&["--no-color"], dir.path());
    assert!(!output.status.success(), "expected a non-zero exit");
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.contains("dashboard init"), "{stderr}");
}
