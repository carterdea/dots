import datetime as dt
import gzip
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import tarfile
import tempfile
import time
from pathlib import Path

import sandbox_archive as archive

DAY = 86400
GIB = 1024 ** 3


def in_use(root: Path) -> bool:
    result = subprocess.run(["/usr/sbin/lsof", "-nP", "-Fn", "-u", str(os.getuid())],
                            capture_output=True, check=True, timeout=60)
    prefix = b"n" + os.fsencode(root)
    lines = result.stdout.splitlines()
    return bool(result.stderr) or not lines or any(
        line == prefix or line.startswith(prefix + b"/") for line in lines
    )


def children(path: Path):
    if not path.exists() and not path.is_symlink():
        return []
    if path.resolve() != path:
        raise ValueError("unexpected directory link")
    return list(path.iterdir())


def stale(path: Path, cutoff: float) -> bool:
    info = path.lstat()
    if info.st_mtime >= cutoff or info.st_uid != os.getuid() or path.name == ".git" and path.is_dir():
        return False
    if stat.S_ISDIR(info.st_mode):
        return not path.is_mount() and all(stale(p, cutoff) for p in path.iterdir())
    return stat.S_ISREG(info.st_mode) or stat.S_ISLNK(info.st_mode)


def history_ready(directory: Path) -> bool:
    history = directory / ".workflow-data"
    contents = children(history)
    if not contents:
        return True
    known = {"runs", "events", "steps", "streams", "hooks", "waits", ".locks", "version.txt"}
    if any(p.name not in known or p.is_symlink() for p in contents):
        return False
    records = children(history / "runs")
    if not records:
        return False
    cutoff = time.time() - 7 * DAY
    for record in records:
        if record.is_symlink() or not re.fullmatch(r"wrun_[A-Z0-9]{26}\.json", record.name):
            return False
        data = json.loads(record.read_bytes())
        if (data["runId"] != record.stem or data["status"] not in {"completed", "failed", "cancelled"}
                or not data.get("completedAt")):
            return False
        ended = dt.datetime.fromisoformat(data["completedAt"].replace("Z", "+00:00"))
        if ended.tzinfo is None or ended.timestamp() >= cutoff:
            return False
    return stale(history, cutoff)


class Digest:
    def __init__(self, output=None):
        self.output = output
        self.sha = hashlib.sha256()
        self.remaining = 0

    def write(self, data):
        self.sha.update(data)
        if self.output:
            self.remaining -= len(data)
            if self.remaining <= 0:
                if shutil.disk_usage(Path.home()).free < 2 * GIB:
                    raise OSError("low backup space")
                self.remaining = 64 * 1024 ** 2
            self.output.write(data)
        return len(data)


def pack(root: Path, paths: list[Path], output=None) -> str:
    sink = Digest(output)

    def validate(member):
        if not (member.isfile() or member.isdir() or member.issym() or member.islnk()):
            raise ValueError("special file in backup")
        return member

    with tarfile.open(fileobj=sink, mode="w|") as tar:
        for path in sorted(paths):
            tar.add(path, arcname=str(path.relative_to(root)), filter=validate)
    return sink.sha.hexdigest()


def backup(root: Path, paths: list[Path], store: Path) -> Path:
    archive.private_dir(store)
    if shutil.disk_usage(root).free < 2 * GIB:
        raise OSError("low backup space")
    with tempfile.TemporaryDirectory(dir=store) as tmp:
        staged = Path(tmp) / "history.tar.gz"
        with staged.open("xb") as out:
            os.fchmod(out.fileno(), 0o600)
            with gzip.GzipFile(fileobj=out, mode="wb", compresslevel=3) as stream:
                digest = pack(root, paths, stream)
            out.flush()
            os.fsync(out.fileno())
        with gzip.open(staged, "rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise ValueError("backup verification failed")
        if pack(root, paths) != digest:
            raise ValueError("source changed during backup")
        final = store / f"{root.name}-{digest}.tar.gz"
        staged.replace(final)
        return final


def disposable(folder: Path) -> bool:
    marker = folder / ".finished"
    if (not re.fullmatch(r"qa-[a-zA-Z0-9_-]{6,80}", folder.name)
            or folder.is_symlink() or not folder.is_dir() or marker.is_symlink()
            or not marker.is_file() or marker.stat().st_size != 0):
        return False
    if not stale(folder, time.time() - 3 * DAY):
        return False
    for path in folder.rglob("*"):
        if path.is_symlink() or path.name == ".git":
            return False
        if path.is_file() and path != marker:
            if path.suffix.lower() not in {".png", ".jpg", ".jpeg", ".webp", ".webm", ".mp4", ".log", ".html", ".txt", ".json", ".pdf"}:
                return False
            if path.stat().st_mtime_ns > marker.stat().st_mtime_ns:
                return False
    return not in_use(folder)


def qa(root: Path, apply: bool):
    for folder in children(root):
        if disposable(folder):
            if apply:
                if not disposable(folder):
                    continue
                shutil.rmtree(folder)
            print(folder.name, "QA removed" if apply else "QA eligible")
