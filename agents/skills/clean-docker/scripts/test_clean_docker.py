import subprocess
import tempfile
import unittest
from pathlib import Path

import clean_docker as cd

NOW = cd.epoch("2026-12-19T00:00:00Z")
OLD = "2026-11-01T00:00:00.123456789Z"
NEW = "2026-12-18T23:00:00Z"


def container(cid="c1", status="exited", finished=OLD, labels=None, image="sha256:img", mounts=()):
    return {"Id": cid, "Name": f"/{cid}", "Created": OLD, "Image": image,
            "State": {"Status": status, "FinishedAt": finished},
            "Config": {"Labels": {cd.WORKING_DIR: "/wt", **(labels or {})}},
            "Mounts": [{"Type": "volume", "Name": m} for m in mounts]}


def image(iid="sha256:img", tags=("postgres:16",), created=OLD, labels=None):
    return {"Id": iid, "RepoTags": list(tags), "Created": created,
            "Metadata": {"LastTagTime": created}, "Config": {"Labels": labels}}


def volume(name="a" * 64, created=OLD, labels=None):
    return {"Name": name, "CreatedAt": created, "Labels": labels}


class DecisionTests(unittest.TestCase):
    def test_container_retires_only_with_its_checkout(self):
        for checkout, expected in [("gone", "checkout gone"), ("merged", "checkout merged"),
                                   ("active", ""), ("dirty", ""), ("primary", "")]:
            self.assertEqual(cd.stale_container(container(), lambda _: checkout, NOW), expected)

    def test_container_is_kept_while_running_recent_or_unowned(self):
        gone = lambda _: "gone"
        self.assertEqual(cd.stale_container(container(status="running"), gone, NOW), "")
        self.assertEqual(cd.stale_container(container(finished=NEW), gone, NOW), "")
        self.assertEqual(cd.stale_container(container(labels={"eve.session": "x"}), gone, NOW), "")
        unowned = container()
        unowned["Config"]["Labels"] = {}
        self.assertEqual(cd.stale_container(unowned, gone, NOW), "")

    def test_image_rules(self):
        self.assertEqual(cd.stale_image(image(), {"sha256:img"}, NOW), "")
        self.assertEqual(cd.stale_image(image(), set(), NOW), "unused pull")
        self.assertEqual(cd.stale_image(image(created="2026-12-10T00:00:00Z"), set(), NOW), "")
        self.assertEqual(cd.stale_image(image(tags=()), set(), NOW), "dangling")
        built = image(tags=("shop-web:latest",), created="2026-12-17T00:00:00Z",
                      labels={"com.docker.compose.project": "shop"})
        self.assertEqual(cd.stale_image(built, set(), NOW), "unused compose build")
        self.assertEqual(cd.stale_image(image(labels={"eve.sandbox": "1"}), set(), NOW), "")

    def test_only_old_unattached_anonymous_volumes(self):
        self.assertEqual(cd.stale_volume(volume(), set(), NOW), "anonymous orphan")
        self.assertEqual(cd.stale_volume(volume(), {"a" * 64}, NOW), "")
        self.assertEqual(cd.stale_volume(volume(created=NEW), set(), NOW), "")
        self.assertEqual(cd.stale_volume(volume(name="shop_db"), set(), NOW), "")
        self.assertEqual(cd.stale_volume(volume(labels={"com.docker.compose.project": "shop"}), set(), NOW), "")

    def test_plan_frees_what_retired_containers_held(self):
        doomed = container("c1", mounts=["a" * 64])
        live = container("c2", status="running", image="sha256:live", mounts=["b" * 64])
        result = cd.plan([doomed, live], [image(), image("sha256:live", ("redis:7",))],
                         [volume(), volume("b" * 64)], lambda _: "gone", NOW)
        self.assertEqual([c["Id"] for c, _ in result["container"]], ["c1"])
        self.assertEqual([i["Id"] for i, _ in result["image"]], ["sha256:img"])
        self.assertEqual([v["Name"] for v, _ in result["volume"]], ["a" * 64])


class CheckoutStateTests(unittest.TestCase):
    def test_states(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"

            def git(*args, cwd=repo):
                subprocess.run(["git", "-C", str(cwd), *args], check=True, capture_output=True)

            git("init", "-q", "-b", "main", str(repo), cwd=tmp)
            git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "a")
            git("update-ref", "refs/remotes/origin/HEAD", "HEAD")
            wt = Path(tmp) / "wt"
            git("worktree", "add", "-q", "-b", "feature", str(wt))
            self.assertEqual(cd.checkout_state(str(repo)), "primary")
            self.assertEqual(cd.checkout_state(str(wt)), "merged")
            git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "b", cwd=wt)
            self.assertEqual(cd.checkout_state(str(wt)), "active")
            (wt / "x").write_text("x")
            self.assertEqual(cd.checkout_state(str(wt)), "dirty")
            self.assertEqual(cd.checkout_state(str(Path(tmp) / "missing")), "gone")


if __name__ == "__main__":
    unittest.main()
