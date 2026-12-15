#!/usr/bin/env python3
"""Audit and optionally clean agent-created Git worktrees.

Works across any agent that creates worktrees (Codex, Claude Code, OpenCode, Pi, or
plain `git worktree add`). By default scans every registered worktree for the repo
except the primary checkout. Use --root (repeatable) to restrict scanning to specific
root directories.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import shutil
import subprocess
import sys
import tarfile
import time
from pathlib import Path

import eve_cleanup
import sandbox_archive


def run(cmd: list[str], cwd: Path | None = None, check: bool = False) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=cwd, text=True, capture_output=True, check=check)


def expand(path: str) -> Path:
    return Path(os.path.expandvars(os.path.expanduser(path))).resolve()


def git_worktrees(repo: Path) -> list[dict[str, str]]:
    proc = run(["git", "-C", str(repo), "worktree", "list", "--porcelain"], check=True)
    rows: list[dict[str, str]] = []
    current: dict[str, str] = {}
    for line in proc.stdout.splitlines():
        if line.startswith("worktree "):
            if current:
                rows.append(current)
            current = {"worktree": line[len("worktree ") :]}
        elif line.startswith("HEAD "):
            current["head"] = line[len("HEAD ") :]
        elif line.startswith("branch "):
            current["branch_ref"] = line[len("branch ") :]
    if current:
        rows.append(current)
    return rows


def main_worktree(repo: Path) -> Path:
    """Resolve the repo's primary checkout.

    `git worktree list` returns the same set from any worktree in the repo, so a
    --repo pointing at a *linked* worktree would otherwise leave the real primary
    checkout looking like just another removable row. Anchor on git's own answer.
    """
    proc = run(["git", "-C", str(repo), "rev-parse", "--path-format=absolute", "--git-common-dir"])
    common = proc.stdout.strip()
    if proc.returncode != 0 or not common:
        return repo
    return Path(common).parent.resolve()


def short_branch(branch_ref: str | None) -> str:
    return (branch_ref or "").removeprefix("refs/heads/")


def du_kb(path: Path) -> int:
    proc = run(["du", "-sk", str(path)])
    if proc.returncode != 0 or not proc.stdout.strip():
        return 0
    return int(proc.stdout.split()[0])


def dirty_count(path: Path) -> int:
    proc = run(["git", "-C", str(path), "status", "--porcelain"])
    if proc.returncode != 0:
        return -1
    return len([line for line in proc.stdout.splitlines() if line])


def is_recent(path: Path, min_age_hours: float) -> bool:
    if min_age_hours <= 0:
        return False
    cutoff = time.time() - min_age_hours * 3600
    try:
        if path.stat().st_mtime >= cutoff:
            return True
    except OSError:
        return False
    checked = 0
    for root, dirs, files in os.walk(path):
        dirs[:] = [d for d in dirs if d not in {".git", "node_modules", "target", ".venv"}]
        for name in files[:20]:
            checked += 1
            try:
                if (Path(root) / name).stat().st_mtime >= cutoff:
                    return True
            except OSError:
                pass
            if checked >= 500:
                return False
    return False


def pr_lookup(repo: Path, branch: str) -> list[dict[str, object]]:
    if not branch or shutil.which("gh") is None:
        return []
    # gh has no -C flag; it resolves the repo from the working directory.
    proc = run([
        "gh", "pr", "list", "--head", branch,
        "--json", "number,title,url,state,headRefName,baseRefName",
    ], cwd=repo)
    if proc.returncode != 0 or not proc.stdout.strip():
        return []
    try:
        data = json.loads(proc.stdout)
    except json.JSONDecodeError:
        return []
    return data if isinstance(data, list) else []


def backup_dirty(worktree: Path, backup_dir: Path, label: str) -> None:
    backup_dir.mkdir(parents=True, exist_ok=True)
    (backup_dir / f"{label}.status.txt").write_text(run(["git", "-C", str(worktree), "status", "--porcelain"]).stdout)
    (backup_dir / f"{label}.diff").write_text(run(["git", "-C", str(worktree), "diff", "HEAD", "--binary"]).stdout)
    untracked = run(["git", "-C", str(worktree), "ls-files", "--others", "--exclude-standard", "-z"]).stdout
    names = [name for name in untracked.split("\0") if name]
    if names:
        with tarfile.open(backup_dir / f"{label}.untracked.tgz", "w:gz") as tar:
            for name in names:
                path = worktree / name
                if path.exists():
                    tar.add(path, arcname=name)


def under_any_root(wt: Path, roots: list[Path]) -> bool:
    if not roots:
        return True
    return any(root in wt.parents or wt == root for root in roots)


def may_hold_worktree(path: Path) -> bool:
    try:
        return (path / ".git").exists() or any((child / ".git").exists() for child in path.iterdir() if child.is_dir())
    except OSError:
        return True


def move_leftovers(roots: list[Path], audit_dir: Path, trash_base: Path, apply: bool, registered: set[Path]) -> int:
    leftovers: list[Path] = []
    for root in roots:
        if not root.exists():
            continue
        for p in root.iterdir():
            if p.is_dir() and p.resolve() not in registered and not may_hold_worktree(p):
                leftovers.append(p)
    with (audit_dir / "leftover-directories.tsv").open("w") as out:
        for p in leftovers:
            out.write(f"{du_kb(p)}\t{p}\n")
    if not apply or not leftovers:
        return len(leftovers)
    trash = trash_base / dt.datetime.now().strftime("%Y%m%d-%H%M%S-worktrees")
    trash.mkdir(parents=True, exist_ok=True)
    for p in leftovers:
        target = trash / p.name
        if target.exists():
            target = trash / f"{p.name}-{os.getpid()}"
        shutil.move(str(p), str(target))
    return len(leftovers)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, help="Source Git repository that owns registered worktrees.")
    parser.add_argument("--root", action="append", default=[], help="Restrict to worktrees under this root. Repeatable. Omit to scan all registered worktrees.")
    parser.add_argument("--audit-dir", default="~/.worktree-cleanup-audit")
    parser.add_argument("--trash-dir", default="~/.Trash/worktrees", help="Base directory leftover worktree dirs are moved into.")
    parser.add_argument("--apply", action="store_true", help="Remove eligible registered worktrees and move leftovers to Trash.")
    parser.add_argument("--sandboxes-only", action="store_true", help="Only check Eve containers. Never remove worktrees or branches.")
    parser.add_argument("--include-dirty", action="store_true", help="Remove dirty eligible worktrees after backing them up.")
    parser.add_argument("--force-pr-backed", action="store_true", help="Allow removal of named branch worktrees with open PRs.")
    parser.add_argument("--min-age-hours", type=float, default=24.0, help="Skip worktrees modified more recently than this many hours. Use 0 to disable.")
    args = parser.parse_args()

    repo = main_worktree(expand(args.repo))
    worktrees = git_worktrees(repo)
    backup_root = Path.home() / ".docker-sandbox-backups" / "eve"
    try:
        inventory = eve_cleanup.Inventory(repo, worktrees, backup_root, orphans=args.sandboxes_only)
    except eve_cleanup.ERRORS as exc:
        print(f"Cannot verify local sandbox ownership ({type(exc).__name__}). Nothing removed.", file=sys.stderr)
        return 1
    if args.sandboxes_only:
        if args.root:
            parser.error("--sandboxes-only checks the entire specified repository. Omit --root.")
        return eve_cleanup.daily(inventory, worktrees, args.apply)
    roots = [expand(r) for r in args.root]
    audit_dir = expand(args.audit_dir) / dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    audit_dir.mkdir(parents=True, exist_ok=True)
    backup_dir = audit_dir / "dirty-backups"
    trash_base = expand(args.trash_dir)

    rows = []
    registered: set[Path] = set()
    removed = 0
    skipped = 0
    errors = 0
    for meta in worktrees:
        wt = expand(meta["worktree"])
        if wt == repo:
            continue
        if not under_any_root(wt, roots):
            continue
        registered.add(wt)
        branch = short_branch(meta.get("branch_ref"))
        prs = pr_lookup(repo, branch) if branch else []
        dirty = dirty_count(wt) if wt.exists() else -1
        size = du_kb(wt) if wt.exists() else 0
        recent = is_recent(wt, args.min_age_hours) if wt.exists() else False
        eligible = (not prs or args.force_pr_backed) and dirty >= 0 and (dirty == 0 or args.include_dirty) and not recent
        reason = "eligible"
        if recent:
            reason = "skip_recent"
        elif prs and not args.force_pr_backed:
            reason = "skip_pr_backed"
        elif dirty > 0 and not args.include_dirty:
            reason = "skip_dirty"
        elif dirty < 0:
            reason = "skip_unreadable"
        elif eligible:
            try:
                reason = inventory.reason(wt, meta["head"]) or reason
            except eve_cleanup.ERRORS:
                reason = "skip_unverifiable_session"
                errors += 1
            eligible = reason == "eligible"
        rows.append({
            "worktree": str(wt), "size_kb": size, "branch": branch or "detached",
            "sandboxes": [s.id for s, _ in inventory.owned[wt]],
            "dirty_count": dirty, "prs": prs,
            "action": "remove" if args.apply and eligible else "keep", "reason": reason,
        })
        if args.apply and eligible:
            try:
                saved = inventory.prepare(wt, meta["head"])
            except eve_cleanup.ERRORS as exc:
                rows[-1].update(action="keep", reason=f"backup or recheck failed ({type(exc).__name__})")
                skipped += 1
                errors += 1
                continue
            if dirty > 0:
                label = str(wt).strip("/").replace("/", "_")
                backup_dirty(wt, backup_dir, label)
            flags = ["--force"] if dirty else []
            proc = run(["git", "-C", str(repo), "worktree", "remove", *flags, str(wt)])
            if proc.returncode == 0:
                removed += 1
                for folder, session in saved:
                    try:
                        sandbox_archive.remove(folder, session)
                        print(session.id[:12], "removed", folder)
                    except eve_cleanup.ERRORS as exc:
                        print(session.id[:12], "cleanup failed", type(exc).__name__, file=sys.stderr)
                        errors += 1
            else:
                skipped += 1
                errors += 1
                rows[-1]["action"] = "failed"
                rows[-1]["reason"] = proc.stderr.strip()
        else:
            skipped += 1

    (audit_dir / "worktrees.json").write_text(json.dumps(rows, indent=2))
    with (audit_dir / "worktrees.tsv").open("w") as out:
        out.write("size_kb\tbranch\tdirty_count\tpr_count\taction\treason\tworktree\n")
        for row in sorted(rows, key=lambda r: int(r["size_kb"]), reverse=True):
            out.write(f"{row['size_kb']}\t{row['branch']}\t{row['dirty_count']}\t{len(row['prs'])}\t{row['action']}\t{row['reason']}\t{row['worktree']}\n")

    if args.apply:
        run(["git", "-C", str(repo), "worktree", "prune"])
    leftovers = move_leftovers(roots, audit_dir, trash_base, args.apply, registered)
    total_gb = sum(int(row["size_kb"]) for row in rows) / 1024 / 1024
    print(f"audit_dir={audit_dir}")
    print(f"registered={len(rows)} size={total_gb:.1f}G removed={removed} skipped={skipped}")
    print(f"leftover_dirs={leftovers} {'moved_to_trash' if args.apply else 'audited_only'}")
    return int(errors > 0)


if __name__ == "__main__":
    sys.exit(main())
