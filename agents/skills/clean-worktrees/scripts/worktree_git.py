from __future__ import annotations

import os
import subprocess
from pathlib import Path


def git_worktrees(repo: Path) -> list[dict[str, str]]:
    raw = subprocess.check_output(["git", "-C", str(repo), "worktree", "list", "--porcelain", "-z"], timeout=60)
    rows = []
    for record in raw.split(b"\0\0"):
        if not record:
            continue
        fields = dict(field.split(b" ", 1) for field in record.split(b"\0") if b" " in field)
        row = {"worktree": str(Path(os.fsdecode(fields[b"worktree"])).resolve())}
        for flag in ("locked", "prunable"):
            if any(field.split(b" ", 1)[0] == flag.encode() for field in record.split(b"\0")):
                row[flag] = "true"
        if b"HEAD" in fields:
            row["head"] = fields[b"HEAD"].decode("ascii")
        if b"branch" in fields:
            row["branch_ref"] = os.fsdecode(fields[b"branch"])
        rows.append(row)
    return rows


def has_submodules(wt: Path) -> bool:
    cmd = ["git", "-C", str(wt)]
    modules = subprocess.check_output([*cmd, "rev-parse", "--git-path", "modules"], timeout=60)
    if (wt / os.fsdecode(modules.removesuffix(b"\n"))).is_dir():
        return True
    index = subprocess.check_output([*cmd, "ls-files", "--stage", "-z"], timeout=60)
    return any(entry.startswith(b"160000 ") for entry in index.split(b"\0"))
