import argparse
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import sandbox_archive as archive
from retention import GIB

LABEL = "com.dots.storage-watch"
TARGET = 30
ASSESS = 25
WARN = 15


def agent(repo):
    return {
        "Label": LABEL,
        "ProgramArguments": ["/opt/homebrew/bin/uv", "run", "--offline", "--no-project",
                             "--no-python-downloads", "python", "-B", str(Path(__file__).absolute()),
                             "--repo", str(repo)],
        "EnvironmentVariables": {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"},
        "StartInterval": 900,
        "RunAtLoad": True,
        "ProcessType": "Background",
    }


def assess(repo):
    cmd = [sys.executable, "-B", str(Path(__file__).with_name("nightly.py")), "--repo", str(repo)]
    try:
        result = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        return {"exit": result.returncode, "report": result.stdout[-16384:]}
    except subprocess.TimeoutExpired:
        return {"exit": 1, "report": "Assessment timed out"}


def warn(free):
    message = f"{free:.1f} GiB free on this Mac. Target {TARGET} GiB. Review the storage assessment."
    subprocess.run(["/usr/bin/osascript", "-e", f'display notification "{message}" with title "Low disk space"'],
                   check=True, timeout=15)


def check(repo, state, free, now):
    state.update(freeGiB=round(free, 2), checked=now, targetGiB=TARGET)
    if free >= WARN + 2:
        state["warned"] = False
    alert = free < WARN and not state.get("warned") and now - state.get("lastWarning", 0) >= 86400
    if alert:
        try:
            warn(free)
            state.update(warned=True, lastWarning=now)
            state.pop("notificationError", None)
        except (OSError, subprocess.SubprocessError) as exc:
            state["notificationError"] = type(exc).__name__
    if free < ASSESS and (not state.get("low") or now - state.get("assessed", 0) >= 21600
                          or (alert and state.get("lastWarning") == now)):
        state.update(assessment=assess(repo), assessed=now)
    state["low"] = free < ASSESS


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True, type=Path)
    parser.add_argument("--plist", action="store_true")
    args = parser.parse_args()
    if args.plist:
        sys.stdout.buffer.write(plistlib.dumps(agent(args.repo)))
        return
    os.umask(0o077)
    root = Path.home() / ".local/state/storage-watch"
    archive.private_dir(root)
    path = root / "status.json"
    state = json.loads(path.read_bytes()) if path.exists() else {}
    check(args.repo, state, shutil.disk_usage(Path.home()).free / GIB, time.time())
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        staged = Path(tmp) / path.name
        staged.write_text(json.dumps(state, indent=2))
        staged.replace(path)


if __name__ == "__main__":
    main()
