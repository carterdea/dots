import io
import json
import os
import sys
import tarfile
import tempfile
import unittest
from dataclasses import asdict, replace
from pathlib import Path
from unittest.mock import patch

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

    def test_audit_has_no_docker_side_effects(self):
        self.assertEqual(self.invoke(), 0)
        self.assertEqual(self.invoke("--sandboxes-only"), 0)
        self.assertFalse(self.store.exists())
        self.assertTrue(self.wt.exists())
        self.backup.assert_not_called()
        self.remove.assert_not_called()

    def test_archive_before_retirement_then_remove_only_after_git(self):
        self.backup.side_effect = lambda *_: self.assertTrue(self.wt.exists()) or self.store
        self.remove.side_effect = lambda *_: self.assertFalse(self.wt.exists())
        self.assertEqual(self.invoke("--apply"), 0)
        self.remove.assert_called_once_with(self.store, self.session)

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
            manifest = {"session": asdict(session), "diff": "", "sha256": archive.digest(target)}
            (folder / "manifest.json").write_text(json.dumps(manifest))
            target.write_bytes(b"broken")
            with self.assertRaises(ValueError):
                archive.remove(folder, session)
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
            archive.copy_changes(src, target, archive.changed_paths("A /tmp/data\nD /gone"))
            with tarfile.open(target) as saved:
                self.assertEqual(saved.getnames(), ["tmp/data"])
                self.assertEqual(saved.extractfile("tmp/data").read(), b"test")
            src.seek(0)
            with self.assertRaises(ValueError):
                archive.copy_changes(src, target, {"missing"})

    def test_invalid_diff_is_rejected(self):
        for diff in ["A /../escape", "x /tmp/file", "C //outside", "A /file\ninvalid"]:
            with self.assertRaises(ValueError):
                archive.changed_paths(diff)


if __name__ == "__main__":
    unittest.main()
