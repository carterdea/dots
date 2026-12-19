import argparse
import datetime as dt
import json
import re
import subprocess
import sys
import time
from collections.abc import Callable
from pathlib import Path

DAY = 86400
PULL_AGE = 14 * DAY
VOLUME_AGE = 7 * DAY
WORKING_DIR = "com.docker.compose.project.working_dir"
ANONYMOUS = re.compile(r"[0-9a-f]{64}")
RETIRED = {"gone", "merged"}


def docker(*args: str) -> str:
    host = f"unix://{Path.home() / '.docker/run/docker.sock'}"
    return subprocess.run(["docker", "--host", host, *args], capture_output=True, text=True,
                          check=True, timeout=120).stdout


def inspect(kind: str, ids: list[str]) -> list[dict]:
    return json.loads(docker(kind, "inspect", *ids)) if ids else []


def epoch(stamp: str) -> float:
    clean = re.sub(r"\.\d+", "", stamp).replace("Z", "+00:00")
    return dt.datetime.fromisoformat(clean).timestamp()


def checkout_state(path: str) -> str:
    if not Path(path).is_dir():
        return "gone"

    def git(*args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(["git", "--no-optional-locks", "-C", path, *args],
                              capture_output=True, text=True, timeout=60)

    dirs = git("rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir").stdout.split()
    if len(dirs) != 2 or dirs[0] == dirs[1]:
        return "primary"
    if git("status", "--porcelain").stdout.strip():
        return "dirty"
    if git("merge-base", "--is-ancestor", "HEAD", "refs/remotes/origin/HEAD").returncode == 0:
        return "merged"
    return "active"


def owned_by_eve(labels: dict[str, str]) -> bool:
    return any(key.startswith("eve.") for key in labels)


def stale_container(c: dict, state: Callable[[str], str], now: float) -> str:
    labels = c["Config"].get("Labels") or {}
    status = c["State"]["Status"]
    working_dir = labels.get(WORKING_DIR)
    if status not in {"exited", "created", "dead"} or owned_by_eve(labels) or not working_dir:
        return ""
    if now - max(epoch(c["Created"]), epoch(c["State"]["FinishedAt"])) < DAY:
        return ""
    checkout = state(working_dir)
    return f"checkout {checkout}" if checkout in RETIRED else ""


def stale_image(image: dict, used: set[str], now: float) -> str:
    labels = image["Config"].get("Labels") or {}
    if image["Id"] in used or owned_by_eve(labels):
        return ""
    tagged = epoch(image.get("Metadata", {}).get("LastTagTime") or image["Created"])
    age = now - max(epoch(image["Created"]), tagged)
    if not image["RepoTags"]:
        return "dangling" if age >= DAY else ""
    if "com.docker.compose.project" in labels:
        return "unused compose build" if age >= DAY else ""
    return "unused pull" if age >= PULL_AGE else ""


def stale_volume(volume: dict, attached: set[str], now: float) -> str:
    labels = set(volume.get("Labels") or {}) - {"com.docker.volume.anonymous"}
    if volume["Name"] in attached or labels or not ANONYMOUS.fullmatch(volume["Name"]):
        return ""
    return "anonymous orphan" if now - epoch(volume["CreatedAt"]) >= VOLUME_AGE else ""


def plan(containers: list[dict], images: list[dict], volumes: list[dict],
         state: Callable[[str], str], now: float) -> dict[str, list[tuple[dict, str]]]:
    doomed = [(c, why) for c in containers if (why := stale_container(c, state, now))]
    gone = {c["Id"] for c, _ in doomed}
    kept = [c for c in containers if c["Id"] not in gone]
    used = {c["Image"] for c in kept}
    attached = {m["Name"] for c in kept for m in c.get("Mounts", []) if m.get("Type") == "volume"}
    return {
        "container": doomed,
        "image": [(i, why) for i in images if (why := stale_image(i, used, now))],
        "volume": [(v, why) for v in volumes if (why := stale_volume(v, attached, now))],
    }


def label(kind: str, item: dict) -> str:
    if kind == "container":
        return item["Name"].lstrip("/")
    if kind == "image":
        return ",".join(item["RepoTags"]) or item["Id"][7:19]
    return item["Name"][:12]


def snapshot() -> tuple[list[dict], list[dict], list[dict]]:
    return (inspect("container", docker("ps", "-aq", "--no-trunc").split()),
            inspect("image", sorted(set(docker("images", "-q", "--no-trunc").split()))),
            inspect("volume", docker("volume", "ls", "-q").split()))


def remove(kind: str, item: dict) -> None:
    if kind == "container":
        docker("container", "rm", item["Id"])
    elif kind == "image":
        docker("image", "rm", *(item["RepoTags"] or [item["Id"]]))
    else:
        docker("volume", "rm", item["Name"])


def run(apply: bool) -> int:
    cache: dict[str, str] = {}

    def state(path: str) -> str:
        return cache.setdefault(path, checkout_state(path))

    errors = 0
    for kind in ("container", "image", "volume"):
        for item, why in plan(*snapshot(), state, time.time())[kind]:
            if apply:
                try:
                    remove(kind, item)
                except subprocess.CalledProcessError as exc:
                    print(f"{kind}\t{label(kind, item)}\tkept\t{exc.stderr.strip()}")
                    errors = 1
                    continue
            print(f"{kind}\t{label(kind, item)}\t{why}\t{'removed' if apply else 'eligible'}")
    print(docker("system", "df").rstrip())
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Retire Docker leftovers from deleted or merged checkouts.")
    parser.add_argument("--apply", action="store_true")
    return run(parser.parse_args().apply)


if __name__ == "__main__":
    sys.exit(main())
