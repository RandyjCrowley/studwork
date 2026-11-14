#!/usr/bin/env python3
"""Offline --ref scaffold and real guardrail regression (run by tools/test)."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

CORE = Path(__file__).resolve().parent.parent
ENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") and not k.startswith("STUDWORK_")}
ENV.update(GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")
BASE = Path(os.environ.get("GUARD_TEST_TMP") or os.environ.get("TMPDIR") or CORE / ".cache")
BASE.mkdir(parents=True, exist_ok=True)
WORK = Path(tempfile.mkdtemp(prefix="studwork-ref-", dir=BASE)).resolve()
LOGS = WORK / "logs"
LOGS.mkdir()
COUNT = 0


def run(label, args, cwd=CORE, ok=True, env=None, text=None, contains=None):
    global COUNT
    merged = dict(ENV)
    merged.update(env or {})
    result = subprocess.run([str(a) for a in args], cwd=cwd, env=merged, input=text,
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
    (LOGS / (label + ".log")).write_text(result.stdout)
    assert (result.returncode == 0) == ok, f"{label}: exit {result.returncode}\n{result.stdout[-4000:]}"
    if contains:
        assert contains in result.stdout, f"{label}: missing {contains!r}\n{result.stdout[-4000:]}"
    COUNT += 1
    print("PASS", label, flush=True)
    return result.stdout.strip()


def git(label, *args, cwd=CORE, **kw):
    return run(label, ["git", *args], cwd, **kw)


try:
    source = WORK / "source"
    run("snapshot", ["rsync", "-a", "--exclude=/.git", "--exclude=/.cache", "--exclude=/build",
                     "--exclude=/.worktrees", "--exclude=/.env", "--exclude=/games", str(CORE) + "/", source])
    git("source-init", "init", "-q", "-b", "main", cwd=source)
    git("source-name", "config", "user.name", "StudWork test", cwd=source)
    git("source-email", "config", "user.email", "test@studwork.invalid", cwd=source)
    git("source-hooks", "config", "core.hooksPath", ".githooks", cwd=source)
    # The established byte-compatibility spec reads this real immutable release, not a fake tag.
    git("source-release", "fetch", "--no-tags", str(CORE), "refs/tags/v1.3.1:refs/tags/v1.3.1", cwd=source)
    git("source-add", "add", "-A", cwd=source)
    run("source-commit", ["git", "commit", "-qm", "Tool fixture"], source,
        contains="pre-commit: tests  ... ok")
    sha = git("source-head", "rev-parse", "HEAD", cwd=source)
    git("source-feature-branch", "branch", "feature/tools", sha, cwd=source)
    target = WORK / "project"
    command = [CORE / "tools/new-project", target, "--name", "demo", "--url", "file://" + str(source),
               "--ref", "feature/tools", "--modules", "Items,Economy", "--no-install"]
    run("branch-ref", command, contains="pre-commit: tests  ... ok")
    # --no-install carries cached analysis metadata, not just Wally packages.
    defs = CORE / ".cache/globalTypes-1.70.1.d.luau"
    assert defs.is_file(), "seed the pinned Roblox definitions before the offline layout suite"
    for folder in [target / ".cache", target / "studwork/.cache"]:
        assert (folder / defs.name).read_bytes() == defs.read_bytes()
    run("cached-offline-typecheck", ["tools/typecheck", "--offline"], target, contains="typecheck: clean")
    # A fresh local clone may have packages but no ignored cache. Explicit seed is supported.
    explicit_defs = WORK / "roblox definitions.luau"
    shutil.copy2(defs, explicit_defs)
    seeded = WORK / "seeded"
    run("explicit-offline-definitions", [source / "tools/new-project", seeded, "--name", "demo", "--url", "file://" + str(source),
                                       "--ref", sha, "--modules", "Items,Economy", "--no-install", "--type-defs", "../roblox definitions.luau"],
        source, contains="pre-commit: tests  ... ok")
    for folder in [seeded / ".cache", seeded / "studwork/.cache"]:
        assert (folder / defs.name).read_bytes() == defs.read_bytes()
    run("explicit-offline-typecheck", ["tools/typecheck", "--offline"], seeded, contains="typecheck: clean")
    missing_seed = WORK / "missing-seed"
    run("missing-type-defs", [source / "tools/new-project", missing_seed, "--type-defs", "absent.luau"],
        source, ok=False, contains="--type-defs: file missing or empty")
    assert not missing_seed.exists()
    assert git("detached-head", "rev-parse", "HEAD", cwd=target / "studwork") == sha
    git("detached", "symbolic-ref", "-q", "HEAD", cwd=target / "studwork", ok=False)
    git("untagged-head", "describe", "--tags", "--exact-match", "HEAD", cwd=target / "studwork", ok=False)
    assert git("clean", "status", "--porcelain", cwd=target) == ""
    assert git("pin", "ls-files", "--stage", "--", "studwork", cwd=target) == f"160000 {sha} 0\tstudwork"
    output = (LOGS / "branch-ref.log").read_text()
    assert "then tools/dev\n" in output and "then tools/dev demo" not in output
    assert output.rstrip().endswith("&& tools/dev")
    assert "demo" in (target / "README.md").read_text()
    assert "is `demo`: `demo <command>`" in (target / "CLAUDE.md").read_text()
    assert 'name = "Demo"' in (target / "modules/demo/module.luau").read_text()
    for name, ref in [("full-sha", sha), ("missing", "no-such-branch"), ("old-ref", "unsupported")]:
        dest = WORK / name
        if name == "old-ref":
            # An actual older supported release commit is not needed: a real commit without
            # the capability exercises the same fail-closed contract, with no fabricated tag.
            old = WORK / "old"
            old.mkdir()
            git("old-init", "init", "-q", "-b", "unsupported", cwd=old)
            (old / "README.md").write_text("fixture\n")
            git("old-add", "add", "README.md", cwd=old)
            git("old-commit", "-c", "user.name=StudWork test", "-c", "user.email=test@studwork.invalid",
                "commit", "-qm", "Unsupported fixture", cwd=old)
            remote = old
        else:
            remote = source
        run(name, [CORE / "tools/new-project", dest, "--name", "demo", "--url", "file://" + str(remote),
                   "--ref", ref, "--modules", "Items,Economy", "--no-install"], ok=name == "full-sha",
            contains="pre-commit: tests  ... ok" if name == "full-sha" else
                     "does not support the initial --ref pin guard" if name == "old-ref" else "does not exist")
        if name != "full-sha":
            assert not dest.exists(), f"{name}: partial scaffold remains"
    # Ambiguity against an existing real immutable release tag, never a fabricated tag.
    git("ambiguous-branch", "branch", "v1.3.1", sha, cwd=source)
    ambiguous = WORK / "ambiguous"
    run("ambiguous-ref", [CORE / "tools/new-project", ambiguous, "--name", "demo", "--url", "file://" + str(source),
                          "--ref", "v1.3.1", "--no-install"], ok=False, contains="ambiguous ref")
    assert not ambiguous.exists()
    # Explicit branch spelling resolves the same commit, including inherited hook variables.
    explicit = WORK / "explicit"
    run("explicit-branch", [CORE / "tools/new-project", explicit, "--name", "demo", "--url", "file://" + str(source),
                            "--ref", "refs/heads/main", "--modules", "Items,Economy", "--no-install"],
        env={"GIT_DIR": str(CORE / ".git"), "GIT_WORK_TREE": str(CORE),
             "GIT_INDEX_FILE": str(WORK / "parent-index"), "GIT_COMMON_DIR": str(CORE / ".git"), "GIT_PREFIX": "ignored/"})
    for label, args in [("later-lint", ["tools/lint"]), ("later-publish", ["tools/publish", "--test", "--dry-run"]),
                        ("later-hook", ["git", "commit", "--allow-empty", "-m", "Later commit"])]:
        run(label, args, target, ok=False, env={"STUDWORK_SCAFFOLD_REF": sha}, contains="not at a release tag")
    initial = WORK / "initial"
    initial.mkdir()
    git("initial-init", "init", "-q", "-b", "main", cwd=initial)
    run("initial-files", ["rsync", "-a", "--exclude=/.git", "--exclude=/studwork", "--exclude=/.cache",
                          "--exclude=/build", str(target) + "/", initial])
    git("initial-core", "-c", "protocol.file.allow=always", "submodule", "add", "-q", "file://" + str(source), "studwork", cwd=initial)
    git("initial-add", "add", "-A", cwd=initial)
    refenv = {"STUDWORK_SCAFFOLD_REF": sha}
    run("allowed-initial", ["tools/lint"], initial, env=refenv)
    for name, value in [("wrong-sha", "b" * 40), ("missing-env", ""), ("short-sha", sha[:8])]:
        run(name, ["tools/lint"], initial, ok=False, env={"STUDWORK_SCAFFOLD_REF": value}, contains="not at a release tag")
    dirty = initial / "studwork/dirty.txt"
    dirty.write_text("dirty\n")
    run("dirty-core", ["tools/lint"], initial, ok=False, env=refenv, contains="local change")
    dirty.unlink()
    git("remove-pin", "update-index", "--force-remove", "studwork", cwd=initial)
    run("missing-pin", ["tools/lint"], initial, ok=False, env=refenv, contains="not at a release tag")
    blob = git("blob", "hash-object", "-w", "--stdin", cwd=initial, text="wrong mode\n")
    git("wrong-mode-index", "update-index", "--add", "--cacheinfo", f"100644,{blob},studwork", cwd=initial)
    run("wrong-mode", ["tools/lint"], initial, ok=False, env=refenv, contains="not at a release tag")
    git("conflict-index", "update-index", "--index-info", cwd=initial,
        text=f"0 {'0' * 40}\tstudwork\n160000 {sha} 1\tstudwork\n160000 {sha} 2\tstudwork\n")
    run("conflict", ["tools/lint"], initial, ok=False, env=refenv, contains="not at a release tag")
    git("restore-pin", "add", "studwork", cwd=initial)
    git("mismatch-index", "update-index", "--cacheinfo", f"160000,{'b' * 40},studwork", cwd=initial)
    run("staged-mismatch", ["tools/lint"], initial, ok=False, env=refenv, contains="not at a release tag")
    git("restore-mismatch", "add", "studwork", cwd=initial)
    git("orphan-ref", "fetch", "--no-tags", str(source), "main:refs/heads/old", cwd=initial)
    run("orphan-refs", ["tools/lint"], initial, ok=False, env=refenv, contains="not at a release tag")
    git("remove-orphan-ref", "update-ref", "-d", "refs/heads/old", cwd=initial)
    run("recovered-initial", ["tools/lint"], initial, env=refenv)
    missing_core = WORK / "missing-core"
    (initial / "studwork").rename(missing_core)
    run("missing-submodule", ["lune", "run", source / "tools/lune/guardrails"], initial, ok=False,
        env={**refenv, "STUDWORK_CORE_DIR": "studwork", "STUDWORK_LAYOUT": "single-game",
             "PATH": str(initial / ".cache/studwork-bin") + os.pathsep + ENV["PATH"]}, contains="not a git checkout")
    missing_core.rename(initial / "studwork")
    assert git("source-still-clean", "status", "--porcelain", cwd=source) == ""
    git("source-still-untagged", "describe", "--tags", "--exact-match", "HEAD", cwd=source, ok=False)
    print(f"test-project-ref: {COUNT} checks passed (logs: {LOGS})")
except BaseException:
    print(f"test-project-ref: FAILED (kept: {WORK})", flush=True)
    raise
else:
    shutil.rmtree(WORK)
