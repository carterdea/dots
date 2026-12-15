from __future__ import annotations

import gzip
import hashlib
import json
import os
import re
import subprocess
import tarfile
import tempfile
import uuid
from collections.abc import Callable
from contextlib import contextmanager
from dataclasses import asdict, dataclass
from pathlib import Path
from threading import Timer


def local_socket() -> Path:
    socket = Path.home() / ".docker/run/docker.sock"
    if not socket.is_socket():
        raise OSError("Docker Desktop socket unavailable")
    return socket


def docker(*args: str) -> list[str]:
    return ["docker", "--host", f"unix://{local_socket()}", "container", *args]


def output(*args: str) -> str:
    return subprocess.run(docker(*args), capture_output=True, text=True, check=True, timeout=60).stdout


@dataclass(frozen=True)
class Session:
    id: str
    run: str
    dev: str
    finished: str
    state: str
    safe: bool


def inspect_session(cid: str) -> Session:
    if not re.fullmatch("[a-f0-9]{64}", cid):
        raise ValueError("invalid container ID")
    info, = json.loads(output("inspect", cid))
    tags = info["Config"]["Labels"]
    run = tags.get("eve.sandbox.tag.sessionId", "")
    dev = tags.get("eve.sandbox.tag.devRunId", "")
    state = info["State"]
    safe = (
        info["Id"] == cid
        and tags.get("eve.sandbox") == "1"
        and tags.get("eve.sandbox.role") == "session"
        and tags.get("eve.sandbox.tag.agent") == run
        and re.fullmatch("wrun_[A-Z0-9]{26}", run) is not None
        and re.fullmatch("[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}", dev) is not None
        and not info["Mounts"]
        and info["HostConfig"]["RestartPolicy"]["Name"] == "no"
        and state["Status"] == "exited"
        and not state["Running"]
    )
    return Session(cid, run, dev, state["FinishedAt"], state["Status"], safe)


def sessions() -> list[Session]:
    ids = output("ls", "-aq", "--no-trunc", "--filter", "label=eve.sandbox=1",
                 "--filter", "label=eve.sandbox.role=session")
    return [inspect_session(cid) for cid in ids.split()]


def check_session(session: Session) -> None:
    if not session.safe or inspect_session(session.id) != session:
        raise ValueError("session changed or unsafe")


def changes(cid: str) -> dict[str, int]:
    cmd = ["curl", "--disable", "--noproxy", "*", "--unix-socket", str(local_socket()),
           "--fail", "--silent", "--show-error", f"http://localhost/containers/{cid}/changes"]
    rows = json.loads(subprocess.check_output(cmd, timeout=60))
    if rows is None:
        return {}
    if not isinstance(rows, list):
        raise ValueError("invalid Docker changes")
    diff = {}
    for row in rows:
        path, kind = row["Path"], row["Kind"]
        if (not isinstance(path, str) or not path.startswith("/") or path in diff
                or "\0" in path or "\ufffd" in path or type(kind) is not int or kind not in (0, 1, 2)
                or any(part in ("", ".", "..") for part in path[1:].split("/"))):
            raise ValueError("invalid Docker change")
        diff[path] = kind
    return diff


def changed_paths(diff: dict[str, int]) -> set[str]:
    return {path[1:] for path, kind in diff.items() if kind != 2}


@contextmanager
def export(cid: str, timeout: float = 600):
    proc = subprocess.Popen(docker("export", cid), stdout=subprocess.PIPE)
    deadline = Timer(timeout, proc.kill)
    deadline.start()
    try:
        yield proc.stdout
        while proc.stdout.read(1024 * 1024):
            pass
        if proc.wait(timeout=timeout) != 0:
            raise ValueError("Docker export failed or timed out")
    finally:
        deadline.cancel()
        if proc.poll() is None:
            proc.kill()
        proc.stdout.close()
        proc.wait(timeout=5)
        deadline.join()


def copy_changes(stream, target: Path, paths: set[str]) -> None:
    pending = paths.copy()
    with tarfile.open(fileobj=stream, mode="r|") as src, tarfile.open(target, "w:gz", compresslevel=3) as dest:
        for member in src:
            name = member.name.removeprefix("./")
            if name not in pending:
                continue
            if member.islnk() and member.linkname.removeprefix("./") not in paths:
                raise ValueError("hard link outside backup")
            if not (member.isfile() or member.isdir() or member.issym() or member.islnk()):
                raise ValueError("unsupported archive entry")
            dest.addfile(member, src.extractfile(member) if member.isfile() else None)
            pending.remove(name)
    if pending:
        raise ValueError("incomplete sandbox archive")


def digest(stream) -> str:
    sha = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        sha.update(chunk)
    return sha.hexdigest()


def fingerprints(stream, paths: set[str] | None = None) -> dict:
    files = {}
    with tarfile.open(fileobj=stream, mode="r|") as tar:
        for entry in tar:
            name = entry.name.removeprefix("./")
            if paths is not None and name not in paths:
                continue
            if name in files:
                raise ValueError("duplicate archive entry")
            content = digest(tar.extractfile(entry)) if entry.isfile() else entry.linkname
            files[name] = (entry.type, entry.mode, entry.uid, entry.gid, content)
    return files


def verify(folder: Path, session: Session) -> tuple[dict[str, int], dict]:
    manifest = json.loads((folder / "manifest.json").read_bytes())
    archive = folder / "changes.tar.gz"
    with archive.open("rb") as source:
        if manifest["session"] != asdict(session) or digest(source) != manifest["sha256"]:
            raise ValueError("backup mismatch")
        source.seek(0)
        with gzip.GzipFile(fileobj=source, mode="rb") as data:
            files = fingerprints(data)
            while data.read(1024 * 1024):
                pass
    if files.keys() != changed_paths(manifest["diff"]):
        raise ValueError("backup entries differ from Docker diff")
    return manifest["diff"], files


def private_dir(root: Path) -> None:
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if root.resolve() != root or root.stat().st_mode & 0o077 or root.stat().st_uid != os.getuid():
        raise ValueError("backup directory must be private")


def backup(root: Path, session: Session) -> Path:
    check_session(session)
    private_dir(root)
    folder = root / session.id
    diff = changes(session.id)
    if folder.exists():
        folder = root / f"{session.id}-{uuid.uuid4().hex}"
    paths = changed_paths(diff)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        staging = Path(tmp)
        archive = staging / "changes.tar.gz"
        with export(session.id) as stream:
            copy_changes(stream, archive, paths)
        with archive.open("rb") as source:
            manifest = {"session": asdict(session), "diff": diff, "sha256": digest(source)}
        (staging / "manifest.json").write_text(json.dumps(manifest, indent=2))
        for file in staging.iterdir():
            file.chmod(0o600)
            with file.open("rb") as handle:
                os.fsync(handle.fileno())
        verify(staging, session)
        check_session(session)
        staging.rename(folder)
    return folder


def remove(folder: Path, session: Session, recheck_owner: Callable[[], None]) -> None:
    diff, files = verify(folder, session)
    check_session(session)
    if files:
        with export(session.id) as stream:
            if fingerprints(stream, set(files)) != files:
                raise ValueError("sandbox contents changed after backup")
    if changes(session.id) != diff:
        raise ValueError("sandbox paths changed after backup")
    recheck_owner()
    check_session(session)
    output("rm", session.id)
