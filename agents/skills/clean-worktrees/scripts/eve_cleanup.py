from __future__ import annotations

import datetime as dt
import json
import os
import re
import subprocess
import tarfile
import tempfile
from dataclasses import asdict
from pathlib import Path

import sandbox_archive as archive
from worktree_git import git_worktrees


TERMINAL = {"completed", "cancelled", "failed"}
ERRORS = (OSError, ValueError, KeyError, TypeError, EOFError, tarfile.TarError, subprocess.SubprocessError)


def git(path: Path, *args: str) -> str:
    return subprocess.run(["git", "--no-optional-locks", "-C", str(path), *args], check=True,
                          capture_output=True, text=True, timeout=60).stdout.strip()


def merged(repo: Path, head: str) -> bool:
    if not re.fullmatch("[0-9a-f]{40}|[0-9a-f]{64}", head):
        return False
    return subprocess.run(["git", "--no-replace-objects", "-C", str(repo), "merge-base", "--is-ancestor",
                           head, "refs/remotes/origin/HEAD"], capture_output=True).returncode == 0


def eve_dirs(path: Path) -> list[Path]:
    agents = path / "agents"
    roots = [path]
    if agents.is_dir():
        roots.extend(agents.iterdir())
    return sorted(p / ".eve" for p in roots if (p / ".eve").is_dir())


def busy(dirs: list[Path]) -> bool:
    for directory in dirs:
        if directory.resolve() != directory:
            return True
        for intent in directory.glob("dev-cleanup-intent.*.json"):
            pid = json.loads(intent.read_bytes())["ownerPid"]
            if type(pid) is not int or pid <= 0:
                return True
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                continue
            return True
    return False


def finished(session: archive.Session, record: Path) -> bool:
    if not session.safe or record.resolve() != record:
        return False
    data = json.loads(record.read_bytes())
    return data["runId"] == session.run and data["status"] in TERMINAL


def old_enough(session: archive.Session) -> bool:
    timestamp = dt.datetime.fromisoformat(session.finished.replace("Z", "+00:00"))
    return dt.datetime.now(dt.timezone.utc) - timestamp >= dt.timedelta(hours=24)


class Inventory:
    def __init__(self, repo: Path, worktrees: list[dict[str, str]], root: Path, *,
                 selected: set[Path] | None = None, orphans=False):
        self.repo = repo
        self.root = root
        paths = {Path(row["worktree"]) for row in worktrees}
        scope = paths if selected is None else selected
        self.dirs = {path: eve_dirs(path) for path in scope}
        self.owned = {path: [] for path in paths}
        self.unmatched = []
        self.blocked = set()
        if not any(self.dirs.values()) and not orphans:
            return
        self.dirs.update({path: eve_dirs(path) for path in paths - scope})
        for session in archive.sessions():
            if not re.fullmatch("wrun_[A-Z0-9]{26}", session.run):
                continue
            matches = []
            intents = set()
            for path, dirs in self.dirs.items():
                for directory in dirs:
                    record = directory / ".workflow-data/runs" / f"{session.run}.json"
                    if record.is_file():
                        matches.append((path, record))
                    if (directory / f"dev-cleanup-intent.{session.dev}.json").exists():
                        intents.add(path)
            if len(matches) == 1 and intents <= {matches[0][0]}:
                path, record = matches[0]
                self.owned[path].append((session, record))
            elif matches or intents:
                self.blocked.update(intents)
                self.blocked.update(path for path, _ in matches)
            else:
                self.unmatched.append(session)

    def reason(self, wt: Path, head: str) -> str:
        if wt == self.repo or wt in self.blocked:
            return "skip_uncertain_owner"
        if git(wt, "rev-parse", "HEAD") != head:
            return "skip_changed_worktree"
        if not self.dirs[wt]:
            return "" if merged(self.repo, head) else "skip_unmerged"
        if busy(self.dirs[wt]):
            return "skip_active_dev_server"
        for session, record in self.owned[wt]:
            if not finished(session, record):
                return "skip_active_or_unsafe_session"
        if git(wt, "status", "--porcelain", "--untracked-files=normal"):
            return "skip_changed_worktree"
        if not merged(self.repo, head):
            return "skip_unmerged"
        return ""

    def remember(self, wt: Path, head: str) -> None:
        archive.private_dir(self.root)
        for session, _ in self.owned[wt]:
            owner = {"repo": str(self.repo), "worktree": str(wt), "head": head, "session": asdict(session)}
            path = self.root / f"{session.id}.json"
            with tempfile.TemporaryDirectory(dir=self.root) as tmp:
                staged = Path(tmp) / path.name
                with staged.open("x") as out:
                    os.fchmod(out.fileno(), 0o600)
                    json.dump(owner, out)
                    out.flush()
                    os.fsync(out.fileno())
                staged.replace(path)

    def refresh(self) -> Inventory:
        return Inventory(self.repo, git_worktrees(self.repo), self.root, orphans=True)

    def check_unowned(self, wt: Path, head: str, session: archive.Session) -> None:
        fresh = self.refresh()
        if (wt.exists() or wt in fresh.dirs or session not in fresh.unmatched
                or not merged(self.repo, head)):
            raise ValueError("cannot confirm sandbox retirement")

    def check_owner(self, wt: Path, head: str, session: archive.Session) -> None:
        fresh = self.refresh()
        if (wt not in fresh.dirs or fresh.reason(wt, head)
                or not any(s == session for s, _ in fresh.owned[wt])):
            raise ValueError("sandbox owner changed")

    def prepare(self, wt: Path, head: str) -> list[tuple[Path, archive.Session]]:
        if self.reason(wt, head):
            raise ValueError("worktree no longer eligible")
        if not self.dirs[wt]:
            if eve_dirs(wt):
                raise ValueError("new sandbox directory appeared")
            return []
        saved = []
        for session, _ in self.owned[wt]:
            folder = archive.backup(self.root, session)
            saved.append((folder, session))
        fresh = self.refresh()
        if (fresh.dirs.get(wt) != self.dirs[wt] or fresh.reason(wt, head)
                or set(self.owned[wt]) != set(fresh.owned[wt])):
            raise ValueError("session ownership changed")
        if saved:
            self.remember(wt, head)
        return saved

    def retry_orphan(self, session: archive.Session, apply: bool) -> str:
        receipt = self.root / f"{session.id}.json"
        if not session.safe or not receipt.is_file():
            return "skip_unknown_owner"
        owner = json.loads(receipt.read_bytes())
        path = Path(owner["worktree"])
        if (owner["session"] != asdict(session) or owner["repo"] != str(self.repo)
                or path == self.repo or path in self.dirs
                or path.exists() or not merged(self.repo, owner["head"]) or not old_enough(session)):
            return "skip_unconfirmed_removal"
        if apply:
            folder = archive.backup(self.root, session)
            archive.remove(folder, session, lambda: self.check_unowned(path, owner["head"], session))
        return "removed" if apply else "eligible"


def daily(inventory: Inventory, worktrees: list[dict[str, str]], apply: bool) -> int:
    errors = 0
    for path in inventory.blocked:
        print(path.name, "skip_uncertain_owner")
    for row in worktrees:
        wt = Path(row["worktree"])
        group = inventory.owned[wt]
        if not group:
            continue
        ids = ",".join(session.id[:12] for session, _ in group)
        try:
            head = row["head"]
            reason = inventory.reason(wt, head)
            if not reason and not all(old_enough(s) for s, _ in group):
                reason = "skip_recent"
            if reason:
                if apply and reason in {"skip_recent", "skip_unmerged"}:
                    inventory.remember(wt, head)
                print(ids, reason)
                continue
            if apply:
                for folder, session in inventory.prepare(wt, head):
                    archive.remove(folder, session, lambda: inventory.check_owner(wt, head, session))
            print(ids, "removed" if apply else "eligible")
        except ERRORS as exc:
            print(ids, "kept or partially completed", type(exc).__name__)
            errors += 1
    for session in inventory.unmatched:
        try:
            print(session.id[:12], inventory.retry_orphan(session, apply))
        except ERRORS as exc:
            print(session.id[:12], "kept", type(exc).__name__)
            errors += 1
    return int(errors > 0)
