import datetime as dt
import json
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path

import eve_cleanup as eve
import retention
import sandbox_archive as archive

PREFIX = "eve-sandbox-template:"
TAG = re.compile(r"[a-f0-9]{24}-[a-f0-9]{20}")


def image(*args):
    return subprocess.check_output(["docker", "--host", f"unix://{archive.local_socket()}",
                                    "image", *args], text=True, timeout=60)


def references(directory):
    refs = set()
    runtime = directory / "dev-runtime"
    snapshots = retention.children(runtime / "snapshots")
    pointer = runtime / "current.json"
    if pointer.exists() and Path(json.loads(pointer.read_bytes())["snapshotRoot"]) not in snapshots:
        raise ValueError("missing current snapshot")
    for root in [directory / "compile", *snapshots]:
        if not root.exists():
            continue
        if root.resolve() != root:
            raise ValueError("unexpected snapshot link")
        for base, dirs, files in os.walk(root, onerror=fail):
            dirs[:] = [name for name in dirs if name != "node_modules"]
            if any((Path(base) / name).is_symlink() for name in dirs):
                raise ValueError("unexpected snapshot link")
            if "sandbox-prepared-artifacts.json" in files:
                path = Path(base) / "sandbox-prepared-artifacts.json"
                data = json.loads(path.read_bytes())
                if path.is_symlink() or data["kind"] != "eve-sandbox-prepared-artifacts" or data["version"] != 2:
                    raise ValueError("unknown snapshot format")
                for entry in data["entries"]:
                    artifact = entry["artifact"]
                    if artifact.get("provider") == "docker":
                        refs.add(artifact["artifact"]["imageReference"])
                    if entry.get("providerName") == "docker":
                        refs.add(artifact["imageReference"])
    return refs


def fail(exc):
    raise exc


def inventory(inv):
    refs = set()
    markers = {}
    for wt, dirs in inv.dirs.items():
        for directory in dirs:
            refs.update(references(directory))
            for marker in retention.children(directory / "sandbox-cache/docker/templates"):
                if TAG.fullmatch(marker.name):
                    if marker.is_symlink() or not marker.is_file():
                        raise ValueError("invalid Eve marker")
                    markers.setdefault(PREFIX + marker.name, []).append((wt, directory, marker.stat().st_mtime))
    return refs, markers


def identify(ref):
    info, = json.loads(image("inspect", ref))
    labels = info["Config"]["Labels"]
    tag = ref.removeprefix(PREFIX)
    if (info["RepoTags"] != [ref] or not TAG.fullmatch(tag)
            or labels.get("eve.sandbox") != "1" or labels.get("eve.sandbox.role") != "template"
            or labels.get("eve.sandbox.template-key") != tag.split("-")[0]
            or not re.fullmatch(r"[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}", labels.get("eve.sandbox.tag.devRunId", ""))
            or not re.fullmatch("sha256:[a-f0-9]{64}", info["Id"])):
        return None
    created = dt.datetime.fromisoformat(info["Created"].replace("Z", "+00:00"))
    if created.tzinfo is None:
        return None
    return info["Id"], created.timestamp(), labels.get("desktop.docker.io/mounts/0/Source", "")


def candidate(inv, ref, state, settled, previous, now):
    refs, markers = state
    owners = markers.get(ref, [])
    if not previous and (len(owners) != 1 or owners[0][0] not in settled):
        return None
    identity = identify(ref)
    if not identity:
        return None
    iid, created, source = identity
    if owners:
        if len(owners) != 1:
            return None
        wt, directory, touched = owners[0]
        if (wt not in settled or wt == inv.repo or inv.owned[wt] or wt in inv.blocked
                or not source.startswith(str(directory / "sandbox-cache/default/resources") + "/")):
            return None
        head = eve.git(wt, "rev-parse", "HEAD")
        if (inv.reason(wt, head) or retention.in_use(wt)
                or not all(retention.history_ready(d) for d in inv.dirs[wt])):
            return None
        record = dict(id=iid, repo=str(inv.repo), path=str(wt), head=head, touched=touched)
    else:
        if not previous or previous["id"] != iid or previous["repo"] != str(inv.repo):
            return None
        path = Path(previous["path"])
        if path.exists() or path in inv.dirs or not eve.merged(inv.repo, previous["head"]):
            return None
        record = {k: v for k, v in previous.items() if k != "since"}
    if ref in refs or archive.output("ls", "-aq", "--filter", "ancestor=" + iid).strip():
        return dict(record, since=None)
    since = now
    if previous and all(previous.get(k) == v for k, v in record.items()):
        since = previous.get("since") or now
    return dict(record, since=max(created, record["touched"], since))


def sweep(inv, settled, apply):
    path = inv.root / "templates.json"
    previous = json.loads(path.read_bytes()) if path.exists() else {}
    refs = image("ls", "--filter", "label=eve.sandbox.role=template", "--format",
                 "{{.Repository}}:{{.Tag}}").splitlines()
    if not settled and not previous:
        print(f"templates={len(refs)} no verified retiring owners")
        return
    state = inventory(inv)
    pending = {}
    removed = 0
    for ref in refs:
        if not ref.startswith(PREFIX) or not TAG.fullmatch(ref[len(PREFIX):]):
            continue
        now = time.time()
        record = candidate(inv, ref, state, settled, previous.get(ref), now)
        if not record:
            continue
        if record["since"] is None or now - record["since"] < 2 * retention.DAY:
            pending[ref] = record
            continue
        if apply:
            fresh = inv.refresh()
            if candidate(fresh, ref, inventory(fresh), settled, record, time.time()) != record:
                continue
            image("rm", "--no-prune", record["id"])
            removed += 1
        print(ref, "removed" if apply else "eligible")
    if apply:
        archive.private_dir(inv.root)
        with tempfile.TemporaryDirectory(dir=inv.root) as tmp:
            staged = Path(tmp) / path.name
            staged.write_text(json.dumps(pending))
            staged.replace(path)
    aging = sum(record["since"] is not None for record in pending.values())
    print(f"templates={len(refs)} aging={aging} removed={removed}")
