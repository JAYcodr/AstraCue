"""Offline tests. Never use the real index or publish."""

from pathlib import Path
from unittest import TestCase, main
from unittest.mock import patch
import tempfile
import subprocess
import json

import flow
import guard
import release


class ReleaseTests(TestCase):
    def test_patch(self):
        self.assertEqual(flow.next_patch("0.8"), "0.8.1")
        self.assertEqual(flow.next_patch("0.8.9"), "0.8.10")
        for bad in ("v0.8", "../1", "0.08", "1.2.3.4"):
            with self.assertRaises(SystemExit):
                flow.numbers(bad)

    def test_asset_swap(self):
        guard.guard_art()
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(guard, "ROOT", Path(tmp)),
        ):
            (Path(tmp) / "native/AstraCue/tests").mkdir(parents=True)
            (Path(tmp) / "native/AstraCue/tests/Icon.swift").write_bytes(b"replacement")
            with self.assertRaisesRegex(SystemExit, "Icon.swift"):
                guard.guard_art()

    def test_same_version_never_bumps(self):
        version, _ = guard.identity(flow.plist.read_text())
        with self.assertRaisesRegex(SystemExit, "递增"):
            flow.prepare_commit(version, "test", "test")

    def test_wrong_origin(self):
        with patch.object(
            flow, "output", return_value="git@github.com:elsewhere/test.git"
        ):
            with self.assertRaisesRegex(SystemExit, "origin"):
                flow.remote_main("test")

    def test_stale_package(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(release, "root", Path(tmp)),
            patch.object(release, "clean_head", return_value="new"),
        ):
            folder = Path(tmp) / "dist/1.0"
            folder.mkdir(parents=True)
            (Path(tmp) / "Packaging").mkdir()
            (Path(tmp) / "Packaging/1.0.md").write_text("test")
            (folder / "source.json").write_text('{"head":"old"}')
            (folder / "SHA256SUMS.txt").write_text("test")
            with self.assertRaisesRegex(SystemExit, "禁止复用"):
                release.prepare("1.0", Path(tmp), None)

    def test_completed_retry_only_verifies(self):
        version, build = guard.identity(flow.plist.read_text())
        with (
            patch.object(flow, "clean_head", return_value="head"),
            patch.object(flow, "remote_main", return_value=("head", "url")),
            patch.object(
                flow, "online", return_value=("v" + version, [], {"build": build})
            ),
            patch.object(release, "verify_online") as verify,
            patch.object(flow, "run") as run,
        ):
            flow.ship(version)
            verify.assert_called_once_with(version, "head")
            run.assert_not_called()

    def test_ship_order(self):
        version, build = guard.identity(flow.plist.read_text())
        events = []
        with (
            patch.object(flow, "clean_head", return_value="head"),
            patch.object(flow, "remote_main", return_value=("old", "url")),
            patch.object(
                flow,
                "online",
                return_value=("v0.1", [], {"version": "0.1", "build": build - 1}),
            ),
            patch.object(flow, "output", return_value=""),
            patch.object(flow, "run"),
            patch.object(
                release,
                "prepare",
                side_effect=lambda *a: events.append("package") or (),
            ),
            patch.object(flow, "push", side_effect=lambda *a: events.append("push")),
            patch.object(
                release,
                "publish",
                side_effect=lambda *a, **kw: events.append("publish"),
            ),
        ):
            flow.ship(version)
        self.assertEqual(events, ["package", "push", "publish"])

    def test_attachment_mismatch(self):
        with self.assertRaisesRegex(SystemExit, "摘要"):
            release.check_assets(
                {"targetCommitish": "head", "assets": []}, [flow.readme], "head"
            )

    def simulate_publish(self, state):
        old = {"version": "0.1.0", "build": 1}
        new = {"version": "0.2.0", "build": 2}

        def envelope(payload):
            return {
                "payload": release.encode(json.dumps(payload).encode()),
                "signature": "ok",
            }

        live = envelope(old if state == "fresh" else new)
        if state == "conflict":
            live["signature"] = "different"
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            files = [
                work / name
                for name in ("app.dmg", "app.zip", "SHA256SUMS.txt", "latest.json")
            ]
            for file in files:
                file.write_text(json.dumps(envelope(new)))
            meta = {
                "isDraft": True,
                "targetCommitish": "head",
                "assets": [
                    {"name": f.name, "digest": "sha256:" + release.digest(f)}
                    for f in files
                ],
            }

            def output(*cmd):
                if cmd[1] == "api":
                    return "head"
                if cmd[2] == "list":
                    return json.dumps(
                        []
                        if state == "fresh"
                        else [{"tagName": "v0.2.0", "isDraft": True}]
                    )
                return json.dumps(meta)

            events = []
            with (
                patch.object(release, "clean_head", return_value="head"),
                patch.object(release, "worker_feed", return_value=live),
                patch.object(release, "output", side_effect=output),
                patch.object(
                    release,
                    "run",
                    side_effect=lambda *cmd: events.append(
                        cmd[2] if cmd[0] == "gh" else cmd[1]
                    ),
                ),
                patch.object(release.time, "sleep"),
                patch.object(
                    release.subprocess,
                    "call",
                    side_effect=lambda *a: events.append("download") or 0,
                ),
                patch.object(
                    release,
                    "verify_online",
                    side_effect=lambda *a: events.append("verify"),
                ),
            ):
                release.publish(
                    "0.2.0",
                    work,
                    files,
                    "check",
                    "notes",
                    expected="head",
                    expected_live=old,
                )
            return events

    def test_publish_order(self):
        self.assertEqual(
            self.simulate_publish("fresh"),
            ["create", "deploy", "download", "edit", "verify"],
        )

    def test_worker_already_live(self):
        self.assertEqual(
            self.simulate_publish("resume"), ["download", "edit", "verify"]
        )

    def test_conflicting_feed(self):
        with self.assertRaisesRegex(SystemExit, "禁止覆盖"):
            self.simulate_publish("conflict")

    def test_diverged_main(self):
        with (
            patch.object(
                flow,
                "output",
                side_effect=["https://github.com/JAYcodr/AstraCue.git", "remote"],
            ),
            patch.object(
                flow, "run", side_effect=subprocess.CalledProcessError(1, "git")
            ) as run,
        ):
            with self.assertRaises(subprocess.CalledProcessError):
                flow.remote_main("local")
            run.assert_called_once_with(
                "git", "merge-base", "--is-ancestor", "remote", "local"
            )


if __name__ == "__main__":
    main()
