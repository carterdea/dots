import argparse
import fcntl
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

import clean_worktrees as cw
import eve_cleanup as eve
import retention
import sandbox_archive as archive
import templates
from worktree_git import git_worktrees, has_submodules


def reason(inv, row, settled):
    wt = Path(row["worktree"])
    root = Path.home() / ".t3/worktrees" / inv.repo.name
    if (wt == inv.repo or wt.parent != root or not re.fullmatch("t3-[a-z0-9-]+", wt.name)
            or not wt.is_dir() or not (wt / ".git").is_file()
            or "locked" in row or "prunable" in row):
        return "protected checkout"
    if not eve.merged(inv.repo, row["head"]):
        return "unmerged"
    if wt not in settled:
        return "needs settled thread"
    if cw.main_worktree(wt) != inv.repo or eve.git(wt, "rev-parse", "--show-toplevel") != str(wt):
        return "unknown Git owner"
    if inv.owned[wt] or wt in inv.blocked:
        return "sandbox retained"
    if inv.reason(wt, row["head"]) or eve.git(wt, "status", "--porcelain", "--untracked-files=normal"):
        return "changed or active"
    branch = cw.short_branch(row.get("branch_ref"))
    if branch in {"main", "master"} or has_submodules(wt):
        return "protected branch or submodules"
    tracked = eve.git(wt, "ls-files", "-v", "-z").split("\0")
    if any(item and (not item.startswith("H ") or ".eve" in Path(item[2:]).parts) for item in tracked):
        return "hidden changes or tracked Eve data"
    gitdir = Path(eve.git(wt, "rev-parse", "--absolute-git-dir"))
    for name in ("index.lock", "MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD", "sequencer", "BISECT_LOG"):
        if (gitdir / name).exists():
            return "Git operation"
    if retention.in_use(wt) or not all(retention.history_ready(d) for d in inv.dirs[wt]):
        return "busy or retained history"
    cutoff = time.time() - retention.DAY
    if (not retention.stale(wt, cutoff) or (gitdir / "HEAD").stat().st_mtime >= cutoff
            or (gitdir / "index").stat().st_mtime >= cutoff):
        return "recent"
    if cw.pr_lookup(inv.repo, branch) != []:
        return "open or unknown PR"
    return ""


def ignored_safe(repo, wt, dirs):
    raw = subprocess.check_output(["git", "-C", str(wt), "ls-files", "--others", "--ignored",
                                   "--exclude-standard", "--directory", "-z"], timeout=120)
    for name in raw.split(b"\0"):
        if not name:
            continue
        relative = Path(os.fsdecode(name))
        path = wt / relative
        if path in dirs:
            continue
        if path.is_symlink():
            return False
        if path.is_dir() and (relative == Path("node_modules") or
                              str(relative) in {".fallow", "apps/web/.react-router", "packages/db/generated"}):
            continue
        if path.is_file() and path.suffix == ".tsbuildinfo":
            continue
        if path.is_file() and path.name in {".env", ".env.local"}:
            original = repo / relative
            if original.is_file() and original.read_bytes() == path.read_bytes():
                continue
        return False
    return True


def retire(inv, row, settled, apply):
    wt = Path(row["worktree"])
    why = reason(inv, row, settled)
    if why:
        print(wt if why == "needs settled thread" else wt.name, why)
        return
    dirs = inv.dirs[wt]
    whole = ignored_safe(inv.repo, wt, dirs)
    history = [d / ".workflow-data" for d in dirs if retention.children(d / ".workflow-data")]
    if not whole and not history:
        print(wt.name, "protected ignored files")
        return
    action = "worktree" if whole else "completed history only"
    if not apply:
        print(wt.name, action, "eligible")
        return
    paths = dirs if whole else history
    if paths:
        print(wt.name, "verified", retention.backup(wt, paths, inv.root / "workflows"))
    rows = git_worktrees(inv.repo)
    fresh = eve.Inventory(inv.repo, rows, inv.root, orphans=True)
    if (row not in rows or fresh.dirs[wt] != dirs or reason(fresh, row, settled)
            or whole != ignored_safe(inv.repo, wt, dirs)):
        raise ValueError("checkout changed")
    if whole:
        eve.git(inv.repo, "worktree", "remove", str(wt))
    else:
        for path in history:
            if not retention.history_ready(path.parent) or retention.in_use(wt):
                raise ValueError("history in use")
            shutil.rmtree(path)
    print(wt.name, action, "removed")


def run(repo, settled, apply):
    home = Path.home()
    store = home / ".docker-sandbox-backups/eve"
    print(f"free={shutil.disk_usage(home).free / retention.GIB:.1f} GiB target=30 GiB",
          "apply" if apply else "assessment")
    retention.qa(home / ".cache/agent-qa", apply)
    rows = git_worktrees(repo)
    inv = eve.Inventory(repo, rows, store, orphans=True)
    allowed = []
    for row in rows:
        wt = Path(row["worktree"])
        if not inv.owned[wt]:
            continue
        if ("locked" in row or "prunable" in row or (apply and wt not in settled)
                or (eve.merged(repo, row["head"]) and retention.in_use(wt))):
            print(wt.name, "protected sandbox owner")
            continue
        allowed.append(row)
    errors = eve.daily(inv, allowed, apply)
    if apply:
        rows = git_worktrees(repo)
        inv = eve.Inventory(repo, rows, store, orphans=True)
    confirmed = {Path(row["worktree"]) for row in rows
                 if "locked" not in row and "prunable" not in row} & settled
    templates.sweep(inv, confirmed, apply)
    for row in rows:
        if Path(row["worktree"]) == repo:
            continue
        try:
            retire(inv, row, settled, apply)
        except eve.ERRORS as exc:
            print(row["worktree"], "kept or partially completed", type(exc).__name__)
            errors = 1
    return errors


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True, type=Path)
    parser.add_argument("--settled", action="append", type=Path, default=[])
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    repo = args.repo.resolve(strict=True)
    if repo != cw.main_worktree(repo) or not (repo / ".git").is_dir():
        parser.error("primary checkout required")
    os.umask(0o077)
    with Path(__file__).open("rb") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return run(repo, set(args.settled), args.apply)


if __name__ == "__main__":
    sys.exit(main())
