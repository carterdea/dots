import io
import json
import os
import subprocess
import sys
import time
import tarfile
import tempfile
import unittest
from dataclasses import asdict, replace
from pathlib import Path
from unittest.mock import ANY, patch

import clean_worktrees as cw
import eve_cleanup as eve
import sandbox_archive as archive


class SandboxTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name).resolve()
        self.repo = self.home / "repo"
        self.repo.mkdir()
        self.wt = self.home / "linked"
        self.store = self.home / ".docker-sandbox-backups/eve"
        self.run_id = "wrun_" + "A" * 26
        self.session = archive.Session("a" * 64, self.run_id, "b" * 36, "2025-01-01T00:00:00Z", "exited", True)
        self.sessions = self.enterContext(patch.object(archive, "sessions", return_value=[self.session]))
        self.backup = self.enterContext(patch.object(archive, "backup", return_value=self.store / self.session.id))
        self.remove = self.enterContext(patch.object(archive, "remove"))
        self.remove.side_effect = lambda folder, session, check: check()
        self.enterContext(patch.object(Path, "home", return_value=self.home))
        self.enterContext(patch("sys.stdout", new_callable=io.StringIO))
        eve.git(self.repo, "init", "--initial-branch=main")
        self.commit(self.repo)
        eve.git(self.repo, "update-ref", "refs/remotes/origin/main", "HEAD")
        eve.git(self.repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        eve.git(self.repo, "worktree", "add", "--detach", str(self.wt), "HEAD")
        (self.repo / ".git/info/exclude").write_text(".eve/\n")
        self.eve = self.wt / "agents/fixture/.eve"
        self.record = self.eve / ".workflow-data/runs" / f"{self.run_id}.json"
        self.record.parent.mkdir(parents=True)
        self.record.write_text(json.dumps({"runId": self.run_id, "status": "completed"}))

    def commit(self, path):
        eve.git(path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", "fixture")

    def invoke(self, *args):
        argv = ["clean_worktrees.py", "--repo", str(self.repo), "--min-age-hours", "0",
                "--audit-dir", str(self.home / "audit"), *args]
        with patch.object(sys, "argv", argv):
            return cw.main()

    def test_non_eve_root_never_queries_docker_and_preserves_literal_git_paths(self):
        other = self.home / "scope" / "$USER"
        eve.git(self.repo, "worktree", "add", "--detach", str(other), "HEAD")
        self.sessions.side_effect = OSError("Docker stopped")
        with patch.dict(os.environ, ROOT=str(other.parent), USER="expanded"):
            self.assertEqual(self.invoke("--root", "$ROOT"), 0)
            report = next((self.home / "audit").glob("*/worktrees.json"))
            self.assertEqual(json.loads(report.read_bytes())[0]["worktree"], str(other))
            self.assertEqual(self.invoke("--root", "$ROOT", "--apply"), 0)
        self.assertFalse(other.exists())
        self.assertTrue(self.wt.exists())
        self.sessions.assert_not_called()

    def test_non_eve_requires_merge_and_rechecks_before_removal(self):
        other = self.home / "ordinary"
        eve.git(self.repo, "worktree", "add", "--detach", str(other), "HEAD")
        inv = eve.Inventory(self.repo, cw.git_worktrees(self.repo), self.store, selected={other})
        head = eve.git(other, "rev-parse", "HEAD")
        self.assertEqual(inv.reason(other, head), "")
        self.commit(other)
        with self.assertRaises(ValueError):
            inv.prepare(other, head)
        self.assertEqual(self.invoke("--root", str(other), "--apply"), 0)
        self.assertTrue(other.exists())
        self.sessions.assert_not_called()

    def test_submodules_require_separate_review(self):
        sub = self.home / "module"
        sub.mkdir()
        eve.git(sub, "init", "--initial-branch=main")
        self.commit(sub)
        eve.git(self.wt, "-c", "protocol.file.allow=always", "submodule", "add", str(sub), "lib")
        self.commit(self.wt)
        eve.git(self.repo, "update-ref", "refs/remotes/origin/main", eve.git(self.wt, "rev-parse", "HEAD"))
        self.assertEqual(self.invoke("--apply"), 0)
        report = next((self.home / "audit").glob("*/worktrees.json"))
        self.assertEqual(json.loads(report.read_bytes())[0]["reason"], "skip_submodules")
        self.assertTrue((self.wt / "lib").exists())
        self.backup.assert_not_called()

    def test_failed_receipt_write_leaves_original_intact(self):
        inv = eve.Inventory(self.repo, cw.git_worktrees(self.repo), self.store)
        inv.remember(self.wt, "original")
        receipt = self.store / f"{self.session.id}.json"
        with patch.object(os, "fsync", side_effect=OSError("write failed")), self.assertRaises(OSError):
            inv.remember(self.wt, "new")
        self.assertEqual(json.loads(receipt.read_bytes())["head"], "original")
        self.assertEqual(receipt.stat().st_mode & 0o777, 0o600)

    def register_copy(self, *_):
        other = self.home / "new-owner"
        eve.git(self.repo, "worktree", "add", "--detach", str(other), "HEAD")
        record = other / self.record.relative_to(self.wt)
        record.parent.mkdir(parents=True)
        record.write_text(json.dumps({"runId": self.run_id, "status": "completed"}))
        return self.store

    def test_root_filter_does_not_hide_other_owner(self):
        self.register_copy()
        self.assertEqual(self.invoke("--apply", "--root", str(self.wt)), 0)
        self.assertTrue(self.wt.exists())
        self.backup.assert_not_called()

    def test_worktree_registered_during_backup_blocks_retirement(self):
        self.backup.side_effect = self.register_copy
        self.assertEqual(self.invoke("--apply"), 1)
        self.assertTrue(self.wt.exists())
        self.remove.assert_not_called()

    def test_orphan_reclaimed_during_backup_blocks_removal(self):
        inventory = eve.Inventory(self.repo, cw.git_worktrees(self.repo), self.store)
        inventory.remember(self.wt, eve.git(self.wt, "rev-parse", "HEAD"))
        eve.git(self.repo, "worktree", "remove", str(self.wt))
        self.backup.side_effect = self.register_copy
        self.assertEqual(self.invoke("--sandboxes-only", "--apply"), 1)
        self.assertTrue((self.home / "new-owner").exists())

    def test_audit_has_no_docker_side_effects(self):
        self.assertEqual(self.invoke(), 0)
        self.assertEqual(self.invoke("--sandboxes-only"), 0)
        self.assertFalse(self.store.exists())
        self.assertTrue(self.wt.exists())
        self.backup.assert_not_called()
        self.remove.assert_not_called()

    def test_archive_before_retirement_then_remove_only_after_git(self):
        self.backup.side_effect = lambda *_: self.assertTrue(self.wt.exists()) or self.store
        self.remove.side_effect = lambda folder, session, check: self.assertFalse(self.wt.exists()) or check()
        self.assertEqual(self.invoke("--apply"), 0)
        self.remove.assert_called_once_with(self.store, self.session, ANY)

    def test_archive_failure_keeps_both(self):
        self.backup.side_effect = OSError("out of space")
        self.assertEqual(self.invoke("--apply"), 1)
        self.assertTrue(self.wt.exists())
        self.remove.assert_not_called()

    def test_git_failure_keeps_container(self):
        eve.git(self.repo, "worktree", "lock", str(self.wt))
        self.assertEqual(self.invoke("--apply"), 1)
        self.assertTrue(self.wt.exists())
        self.remove.assert_not_called()

    def test_active_workflow_and_dev_server_are_protected(self):
        self.record.write_text(json.dumps({"runId": self.run_id, "status": "running"}))
        self.assertEqual(self.invoke("--apply"), 0)
        self.record.write_text(json.dumps({"runId": self.run_id, "status": "failed"}))
        (self.eve / "dev-cleanup-intent.test.json").write_text(json.dumps({"ownerPid": os.getpid()}))
        self.assertEqual(self.invoke("--apply"), 0)
        self.assertTrue(self.wt.exists())
        self.backup.assert_not_called()

    def test_different_or_duplicate_owners_are_protected(self):
        self.record.write_text(json.dumps({"runId": "other", "status": "completed"}))
        self.assertEqual(self.invoke("--apply"), 0)
        other = self.repo / self.record.relative_to(self.wt)
        other.parent.mkdir(parents=True)
        self.record.write_text(json.dumps({"runId": self.run_id, "status": "completed"}))
        other.write_bytes(self.record.read_bytes())
        self.assertEqual(self.invoke("--apply"), 0)
        self.assertTrue(self.wt.exists())
        self.remove.assert_not_called()

    def test_unmerged_and_dirty_are_protected(self):
        (self.wt / "work").write_text("keep")
        self.assertEqual(self.invoke("--apply", "--include-dirty"), 0)
        eve.git(self.wt, "add", "work")
        self.commit(self.wt)
        self.assertEqual(self.invoke("--apply"), 0)
        self.assertTrue(self.wt.exists())
        self.remove.assert_not_called()

    def test_daily_only_removes_old_sessions_and_keeps_checkout(self):
        self.sessions.return_value = [replace(self.session, finished="2099-01-01T00:00:00Z")]
        self.assertEqual(self.invoke("--sandboxes-only", "--apply"), 0)
        self.backup.assert_not_called()
        self.sessions.return_value = [self.session]
        self.assertEqual(self.invoke("--sandboxes-only", "--apply"), 0)
        self.remove.assert_called_once()
        self.assertTrue(self.record.exists())

    def test_orphan_requires_prior_match_same_exit_and_exact_merge(self):
        self.commit(self.wt)
        head = eve.git(self.wt, "rev-parse", "HEAD")
        args = ("--sandboxes-only", "--apply")
        self.assertEqual(self.invoke(*args), 0)
        eve.git(self.repo, "worktree", "remove", str(self.wt))
        self.assertEqual(self.invoke(*args), 0)
        eve.git(self.repo, "update-ref", "refs/remotes/origin/main", head)
        self.sessions.return_value = [replace(self.session, finished="2025-02-01T00:00:00Z"),
                                      replace(self.session, id="f" * 64)]
        self.assertEqual(self.invoke(*args), 0)
        self.remove.assert_not_called()
        self.sessions.return_value = [self.session]
        self.assertEqual(self.invoke(*args), 0)
        self.remove.assert_called_once()

    def test_restarted_during_backup_is_kept(self):
        self.sessions.side_effect = [[self.session], [replace(self.session, safe=False, state="running")]]
        self.assertEqual(self.invoke("--apply"), 1)
        self.assertTrue(self.wt.exists())
        self.remove.assert_not_called()


class ArchiveTests(unittest.TestCase):
    def test_mounts_restart_policies_and_nonlocal_labels_block_removal(self):
        run = "wrun_" + "A" * 26
        info = {
            "Id": "a" * 64,
            "Config": {"Labels": {
                "eve.sandbox": "1", "eve.sandbox.role": "session",
                "eve.sandbox.tag.sessionId": run, "eve.sandbox.tag.agent": run,
                "eve.sandbox.tag.devRunId": "e0ce8499-6a6e-4e97-9fef-bedd740447c3",
            }},
            "HostConfig": {"RestartPolicy": {"Name": "no"}},
            "State": {"Running": False, "Status": "exited", "FinishedAt": "2025-01-01T00:00:00Z"},
            "Mounts": [],
        }
        with patch.object(archive, "output", return_value=json.dumps([info])):
            self.assertTrue(archive.inspect_session(info["Id"]).safe)
        for changes in [
            {"Mounts": [{"Type": "volume"}]},
            {"HostConfig": {"RestartPolicy": {"Name": "always"}}},
            {"Config": {"Labels": {}}},
            {"State": {**info["State"], "Running": True}},
        ]:
            with patch.object(archive, "output", return_value=json.dumps([{**info, **changes}])):
                self.assertFalse(archive.inspect_session(info["Id"]).safe)

    def test_corrupt_backup_never_reaches_docker_removal(self):
        session = archive.Session("a" * 64, "run", "dev", "time", "exited", True)
        with tempfile.TemporaryDirectory() as tmp, patch.object(archive, "output") as docker:
            folder = Path(tmp)
            target = folder / "changes.tar.gz"
            with tarfile.open(target, "w:gz"):
                pass
            manifest = {"session": asdict(session), "diff": {}, "sha256": archive.digest(io.BytesIO(target.read_bytes()))}
            (folder / "manifest.json").write_text(json.dumps(manifest))
            target.write_bytes(b"broken")
            with self.assertRaises(ValueError):
                archive.remove(folder, session, lambda: None)
            docker.assert_not_called()

    def test_overwrite_with_unchanged_diff_blocks_removal(self):
        def payload(content):
            stream = io.BytesIO()
            with tarfile.open(fileobj=stream, mode="w") as tar:
                entry = tarfile.TarInfo("tmp/file")
                entry.size = len(content)
                tar.addfile(entry, io.BytesIO(content))
            stream.seek(0)
            return stream

        session = archive.Session("a" * 64, "run", "dev", "time", "exited", True)
        with (tempfile.TemporaryDirectory() as tmp,
              patch.object(archive, "inspect_session", return_value=session),
              patch.object(archive, "changes", return_value={"/tmp/file": 1}),
              patch.object(archive, "export", side_effect=[payload(b"first"), payload(b"other")]),
              patch.object(archive, "output") as docker):
            folder = archive.backup(Path(tmp).resolve(), session)
            with self.assertRaisesRegex(ValueError, "contents changed"):
                archive.remove(folder, session, lambda: None)
            docker.assert_not_called()

    def test_archive_refuses_missing_files_and_omits_base_image(self):
        src = io.BytesIO()
        with tarfile.open(fileobj=src, mode="w") as tar:
            for path in ["base", "tmp/data"]:
                entry = tarfile.TarInfo(path)
                entry.size = 4
                tar.addfile(entry, io.BytesIO(b"test"))
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "changes.tar.gz"
            src.seek(0)
            archive.copy_changes(src, target, archive.changed_paths({"/tmp/data": 1, "/gone": 2}))
            with tarfile.open(target) as saved:
                self.assertEqual(saved.getnames(), ["tmp/data"])
                self.assertEqual(saved.extractfile("tmp/data").read(), b"test")
            src.seek(0)
            with self.assertRaises(ValueError):
                archive.copy_changes(src, target, {"missing"})

    def test_structured_changes_preserve_line_breaks(self):
        name = "/tmp/a\rb\nc"
        rows = [{"Path": name, "Kind": 1}, {"Path": "/gone", "Kind": 2}]
        with patch.object(archive, "local_socket"), patch.object(subprocess, "check_output", return_value=json.dumps(rows)):
            self.assertEqual(archive.changed_paths(archive.changes("test")), {name[1:]})

    def test_invalid_diff_is_rejected(self):
        for path in ["/../escape", "tmp/file", "//outside", "/file\0invalid"]:
            data = json.dumps([{"Path": path, "Kind": 1}])
            with patch.object(archive, "local_socket"), patch.object(subprocess, "check_output", return_value=data):
                with self.assertRaises(ValueError):
                    archive.changes("test")

    def test_export_reaps_stalled_children_and_parser_failures(self):
        for action in ["silent", "closed", "parse"]:
            cmd = [sys.executable, "-c", "import os,time; " +
                   ("os.close(1); " if action == "closed" else "") + "time.sleep(20)"]
            start = time.monotonic()
            with patch.object(archive, "docker", return_value=cmd), self.assertRaises(ValueError):
                with archive.export("test", timeout=0.3 if action != "parse" else 10) as stream:
                    if action == "parse":
                        raise ValueError("parser failed")
                    stream.read()
            self.assertTrue(stream.closed)
            self.assertLess(time.monotonic() - start, 3)


if __name__ == "__main__":
    unittest.main()
