import hashlib
import io
import json
import os
import tarfile
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

import eve_cleanup as eve
import nightly
import retention
import sandbox_archive as archive
import templates
import watch_storage


def age(folder, days=8):
    when = time.time() - days * retention.DAY
    for path in [folder, *folder.rglob("*")]:
        os.utime(path, (when, when), follow_symlinks=False)


class Fixture(unittest.TestCase):
    def setUp(self):
        self.home = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.enterContext(patch.object(Path, "home", return_value=self.home))
        self.enterContext(patch("sys.stdout", new_callable=io.StringIO))
        self.enterContext(patch.object(archive, "sessions", return_value=[]))
        self.repo = self.home / "repo"
        self.repo.mkdir()
        self.wt = self.home / ".t3/worktrees/repo/t3-example"
        self.store = self.home / "private"
        eve.git(self.repo, "init", "--initial-branch=main")
        (self.repo / ".gitignore").write_text(".eve/\n.env\n")
        (self.repo / "source").write_text("tracked")
        eve.git(self.repo, "add", ".gitignore", "source")
        eve.git(self.repo, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                "-c", "commit.gpgsign=false", "commit", "-m", "fixture")
        eve.git(self.repo, "update-ref", "refs/remotes/origin/main", "HEAD")
        eve.git(self.repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        eve.git(self.repo, "worktree", "add", "--detach", str(self.wt), "HEAD")
        self.directory = self.wt / ".eve"
        self.history = self.directory / ".workflow-data"
        self.record = self.history / "runs" / ("wrun_" + "A" * 26 + ".json")
        self.record.parent.mkdir(parents=True)
        self.record.write_text(json.dumps(dict(status="completed", runId=self.record.stem,
                                               completedAt="2025-01-01T00:00:00Z")))
        age(self.wt)
        age(Path(eve.git(self.wt, "rev-parse", "--absolute-git-dir")))
        self.rows = eve.git_worktrees(self.repo)
        self.inv = eve.Inventory(self.repo, self.rows, self.store)
        self.row = self.rows[1]
        self.settled = {self.wt}

    def retire(self, apply=True):
        nightly.retire(self.inv, self.row, self.settled, apply)

    def test_removes_only_after_verified_backup(self):
        self.retire(False)
        self.assertFalse(self.store.exists())
        original = self.record.read_bytes()
        self.retire()
        self.assertFalse(self.wt.exists())
        self.assertTrue(self.repo.exists())
        backup, = (self.store / "workflows").iterdir()
        self.assertEqual(backup.stat().st_mode & 0o777, 0o600)
        with tarfile.open(backup) as tar:
            self.assertEqual(tar.extractfile(str(self.record.relative_to(self.wt))).read(), original)

    def test_nightly_requires_explicit_settled_path_and_defaults_to_read_only(self):
        with patch.object(templates, "image", return_value="") as image:
            self.assertEqual(nightly.run(self.repo, set(), False), 0)
            self.assertIn(f"{self.wt} needs settled thread", nightly.sys.stdout.getvalue())
            self.assertEqual(nightly.run(self.repo, set(), True), 0)
            self.assertTrue(self.record.exists())
            self.assertEqual(nightly.run(self.repo, self.settled, True), 0)
            self.assertFalse(self.wt.exists())
            self.assertTrue(all(c.args[0] == "ls" for c in image.call_args_list))

    def test_protects_unsettled_locked_dirty_active_recent(self):
        self.assertTrue(nightly.reason(self.inv, self.row, set()))
        self.assertTrue(nightly.reason(self.inv, dict(self.row, locked="true"), self.settled))
        with patch.object(retention, "in_use", return_value=True):
            self.retire()
        self.assertTrue(self.record.exists())
        self.record.touch()
        self.retire()
        self.assertTrue(self.record.exists())
        self.record.write_text(json.dumps(dict(status="running", runId=self.record.stem)))
        age(self.wt)
        self.retire()
        self.assertTrue(self.record.exists())
        (self.wt / "source").write_text("changed")
        self.assertEqual(nightly.reason(self.inv, self.row, self.settled), "changed or active")

    def test_unknown_or_open_pr_and_hidden_changes(self):
        row = dict(self.row, branch_ref="refs/heads/test")
        for result in (None, [{"number": 1}]):
            with patch.object(nightly.cw, "pr_lookup", return_value=result):
                self.assertEqual(nightly.reason(self.inv, row, self.settled), "open or unknown PR")
        eve.git(self.wt, "update-index", "--assume-unchanged", "source")
        (self.wt / "source").write_text("private")
        self.retire()
        self.assertTrue(self.wt.exists())

    def test_history_only_keeps_unique_ignored_file(self):
        env = self.wt / ".env"
        env.write_text("private")
        age(self.wt)
        self.retire()
        self.assertEqual(env.read_text(), "private")
        self.assertFalse(self.history.exists())
        self.assertTrue(list((self.store / "workflows").glob("*.tar.gz")))

    def test_corruption_or_source_change_blocks_cleanup(self):
        with patch.object(hashlib, "file_digest", return_value=hashlib.sha256()):
            with self.assertRaisesRegex(ValueError, "verification"):
                self.retire()
        original = retention.pack

        def pack(*args):
            result = original(*args)
            self.record.write_text("changed")
            return result

        with patch.object(retention, "pack", side_effect=pack):
            with self.assertRaisesRegex(ValueError, "source changed"):
                self.retire()
        self.assertTrue(self.record.exists())

    def test_template_refs_and_revalidation(self):
        tag = "a" * 24 + "-" + "b" * 20
        ref = templates.PREFIX + tag
        marker = self.directory / "sandbox-cache/docker/templates" / tag
        marker.parent.mkdir(parents=True)
        marker.touch()
        snap = self.directory / "dev-runtime/snapshots/old/source/.eve/compile/sandbox-prepared-artifacts.json"
        snap.parent.mkdir(parents=True)
        data = dict(kind="eve-sandbox-prepared-artifacts", version=2,
                    entries=[dict(artifact=dict(provider="docker", artifact=dict(imageReference=ref)))])
        snap.write_text(json.dumps(data))
        age(self.directory)
        iid = "sha256:" + "c" * 64
        source = str(self.directory / "sandbox-cache/default/resources/hash")
        image = self.enterContext(patch.object(templates, "image", return_value=ref))
        self.enterContext(patch.object(templates, "identify", return_value=(iid, 0, source)))
        containers = self.enterContext(patch.object(archive, "output", return_value=""))
        state = self.store / "templates.json"

        def sweep():
            templates.sweep(self.inv, self.settled, True)
            return json.loads(state.read_bytes()).get(ref)

        self.assertIsNone(sweep()["since"])
        snap.unlink()
        self.assertIsNotNone(sweep()["since"])
        containers.return_value = "stopped"
        self.assertIsNone(sweep()["since"])
        containers.return_value = ""
        self.assertIsNotNone(sweep()["since"])
        now = time.time()
        with patch.object(time, "time", return_value=now + 3 * retention.DAY):
            containers.side_effect = ["", "new"]
            self.assertIsNone(sweep())
        self.assertFalse(any(c.args[0] == "rm" for c in image.call_args_list))
        containers.side_effect = None
        sweep()
        with patch.object(time, "time", return_value=now + 4 * retention.DAY):
            self.assertIsNone(sweep())
        image.assert_called_with("rm", "--no-prune", iid)


class Housekeeping(unittest.TestCase):
    def test_only_completed_private_qa_is_disposable(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        for name in ("qa-finished", "qa-newfiles", "qa-database", "qa-symlink", "qa-pending", "other"):
            folder = root / name
            folder.mkdir()
            (folder / "capture.png").touch()
            if name != "qa-pending":
                (folder / ".finished").touch()
        (root / "qa-database/db.sqlite").touch()
        (root / "qa-symlink/link").symlink_to(root / "other")
        age(root, 4)
        (root / "qa-newfiles/capture.png").touch()
        retention.qa(root, False)
        self.assertTrue((root / "qa-finished").exists())
        retention.qa(root, True)
        self.assertFalse((root / "qa-finished").exists())
        self.assertEqual(len(list(root.iterdir())), 5)

    def test_warning_hysteresis_and_cooldown(self):
        state = {}
        assess = self.enterContext(patch.object(watch_storage, "assess"))
        warn = self.enterContext(patch.object(watch_storage, "warn"))
        start = 10 * retention.DAY
        for minute, free in enumerate([30, 25, 24, 23, 15, 14, 13, 16, 14]):
            watch_storage.check(None, state, free, start + minute * 60)
        self.assertEqual(assess.call_count, 2)
        warn.assert_called_once_with(14)
        watch_storage.check(None, state, 18, start + 3600)
        watch_storage.check(None, state, 13, start + 7200)
        self.assertEqual(warn.call_count, 1)
        watch_storage.check(None, state, 13, start + 90000)
        self.assertEqual(warn.call_count, 2)
