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
from dataclasses import asdict, dataclass
from pathlib import Path


def docker(*args: str) -> list[str]:
    socket = Path.home() / ".docker/run/docker.sock"
    if not socket.is_socket():
        raise OSError("Docker Desktop socket unavailable")
    return ["docker", "--host", f"unix://{socket}", "container", *args]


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


def changed_paths(diff: str) -> set[str]:
    paths = set()
    for row in diff.splitlines():
        if row[:3] not in ("A /", "C /", "D /") or ".." in row.split("/") or row[3:4] in ("", "/"):
            raise ValueError("unexpected Docker diff")
        if row[0] != "D":
            paths.add(row[3:])
    return paths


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


def digest(path: Path) -> str:
    sha = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def verify(folder: Path, session: Session) -> str:
    manifest = json.loads((folder / "manifest.json").read_bytes())
    archive = folder / "changes.tar.gz"
    if manifest["session"] != asdict(session) or digest(archive) != manifest["sha256"]:
        raise ValueError("backup mismatch")
    with gzip.open(archive, "rb") as data:
        with tarfile.open(fileobj=data, mode="r|") as tar:
            names = {entry.name.removeprefix("./") for entry in tar}
        while data.read(1024 * 1024):
            pass
    if names != changed_paths(manifest["diff"]):
        raise ValueError("backup entries differ from Docker diff")
    return manifest["diff"]


def private_dir(root: Path) -> None:
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if root.resolve() != root or root.stat().st_mode & 0o077 or root.stat().st_uid != os.getuid():
        raise ValueError("backup directory must be private")


def backup(root: Path, session: Session) -> Path:
    check_session(session)
    private_dir(root)
    folder = root / session.id
    diff = output("diff", session.id)
    if folder.exists():
        folder = root / f"{session.id}-{uuid.uuid4().hex}"
    paths = changed_paths(diff)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        staging = Path(tmp)
        archive = staging / "changes.tar.gz"
        with subprocess.Popen(docker("export", session.id), stdout=subprocess.PIPE) as proc:
            try:
                copy_changes(proc.stdout, archive, paths)
                while proc.stdout.read(1024 * 1024):
                    pass
            finally:
                proc.stdout.close()
            if proc.wait() != 0:
                raise ValueError("Docker export failed")
        manifest = {"session": asdict(session), "diff": diff, "sha256": digest(archive)}
        (staging / "manifest.json").write_text(json.dumps(manifest, indent=2))
        for file in staging.iterdir():
            file.chmod(0o600)
            with file.open("rb") as handle:
                os.fsync(handle.fileno())
        verify(staging, session)
        check_session(session)
        staging.rename(folder)
    return folder


def remove(folder: Path, session: Session) -> None:
    if verify(folder, session) != output("diff", session.id):
        raise ValueError("sandbox changed after backup")
    check_session(session)
    output("rm", session.id)
