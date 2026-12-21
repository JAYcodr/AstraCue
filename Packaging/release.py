# /// script
# requires-python = ">=3.11"
# ///
"""Prepare locally by default. --publish deploys the same files to GitHub and Workers."""

import argparse
import base64
import hashlib
import json
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import time
import zipfile

root = Path(__file__).resolve().parents[1]
os.chdir(root)
repo = "JAYcodr/AstraCue"
key = Path.home() / ".config/astracue-release/ed25519.pem"
openssl = "/opt/homebrew/bin/openssl"


def run(*args):
    subprocess.run(args, check=True)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def require(value, message):
    if not value:
        raise SystemExit(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def encode(data):
    return base64.b64encode(data).decode()


def prepare(version, work, previous):
    folder = root / "dist" / version
    name = f"AstraCue-{version}-macOS-arm64"
    archive, image = folder / (name + ".zip"), folder / (name + ".dmg")
    sums = folder / "SHA256SUMS.txt"
    notes = root / "Packaging" / (version + ".md")
    if not sums.exists():
        run("uv", "run", "--script", "Packaging/dmg.py")
    require(
        sums.read_text()
        == "".join(f"{digest(f)}  {f.name}\n" for f in (image, archive)),
        "Package checksums changed",
    )
    with zipfile.ZipFile(archive) as z:
        info = plistlib.loads(z.read("AstraCue.app/Contents/Info.plist"))
    source = plistlib.loads(Path("native/AstraCue/Info.plist").read_bytes())
    require(info["CFBundleVersion"] == source["CFBundleVersion"], "Build mismatch")
    require(info["CFBundleShortVersionString"] == version, "Version mismatch")
    require(
        all(f.stat().st_size <= 25 * 1024**2 for f in [archive, image]),
        "File too large for Workers",
    )
    require(notes.stat().st_size < 90000, "Release notes too long")
    build = int(info["CFBundleVersion"])
    require(
        key.is_file() and not key.stat().st_mode & 0o077,
        "Missing or insecure signing key",
    )
    data = dict(
        version=version,
        build=build,
        bundle=info["CFBundleIdentifier"],
        minimumMacOS=int(info["LSMinimumSystemVersion"].split(".")[0]),
        notes=notes.read_text().strip(),
        size=archive.stat().st_size,
        sha256=digest(archive),
        dmgSHA256=digest(image),
    )
    payload = work / "payload"
    payload.write_text(json.dumps(data, ensure_ascii=False, sort_keys=True))
    signature = subprocess.check_output(
        [openssl, "pkeyutl", "-sign", "-rawin", "-inkey", key, "-in", payload]
    )
    feed = folder / "latest.json"
    feed.write_text(
        json.dumps(
            dict(payload=encode(payload.read_bytes()), signature=encode(signature))
        )
    )
    checker = work / "check"
    run(
        "xcrun",
        "swiftc",
        "-swift-version", "6", "-target", "arm64-apple-macos14.0",
        "-module-cache-path",
        root / "build/astracue-checkcache",
        "native/AstraCue/AppUpdate.swift",
        "native/AstraCue/tests/UpdateCheck.swift",
        "-o",
        checker,
    )
    target = work / "AstraCue.app"
    if previous:
        run("ditto", previous, target)
    else:
        run("ditto", "-x", "-k", archive, work)
        run(
            "plutil",
            "-replace",
            "CFBundleVersion",
            "-string",
            str(build - 1),
            target / "Contents/Info.plist",
        )
        run("codesign", "--force", "--sign", "-", target)
    run(checker, folder, target)
    run("codesign", "--verify", "--deep", "--strict", target)
    files = [image, archive, sums, feed]
    site = work / "local"
    stage(site, version, files)
    handler = partial(SimpleHTTPRequestHandler, directory=str(site))
    with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            run(checker, folder, "--local", str(server.server_port))
        finally:
            server.shutdown()
            thread.join()
    return files, checker, notes


def stage(public, version, files):
    assets = public / "releases" / version
    assets.mkdir(parents=True)
    for f in files:
        (assets / f.name).write_bytes(f.read_bytes())
    (public / "latest.json").write_bytes(files[-1].read_bytes())
    (public / "index.html").write_text(
        '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
        "<title>AstraCue · Mac 版</title><style>body{font:18px system-ui;margin:12vh auto;max-width:38em;"
        "padding:1em;background:#08131f;color:white}a{color:#76e3da}</style>"
        f"<h1>AstraCue {version}</h1><p>macOS 14+ · Apple Silicon</p>"
        f'<a href="/releases/{version}/{files[0].name}">下载AstraCue（DMG）</a>'
        "<p>退出旧版后，将 AstraCue 拖入「应用程序」。应用采用本地签名，未经 Apple 公证。</p>"
    )
    (public / "_headers").write_text(
        "/latest.json\n  Cache-Control: no-store\n/releases/*\n  Cache-Control: public, max-age=31536000, immutable\n"
    )


def publish(version, work, files, checker, notes):
    tag = "v" + version
    head = output("git", "rev-parse", "HEAD")
    require(
        not output(
            "git",
            "status",
            "--porcelain",
            "--",
            ".",
        ),
        "Commit release inputs first",
    )
    require(
        output("gh", "api", "repos/" + repo + "/commits/main", "--jq", ".sha") == head,
        "Push main first",
    )
    releases = json.loads(
        output(
            "gh",
            "release",
            "list",
            "-R",
            repo,
            "--limit",
            "100",
            "--json",
            "tagName,isDraft",
        )
    )
    existing = next((r for r in releases if r["tagName"] == tag), None)
    require(not existing or existing["isDraft"], "Already published")
    public = work / "public"
    stage(public, version, files)
    # Each deployment is a complete snapshot. Restore the last five signed releases
    # from private GitHub assets, never from the general-purpose dist directory.
    retained = 0
    for r in releases:
        old = r["tagName"]
        if r["isDraft"] or not re.fullmatch(r"v\d+\.\d+(?:\.\d+)?", old):
            continue
        require(
            tuple(map(int, old[1:].split("."))) < tuple(map(int, version.split("."))),
            "Version must increase",
        )
        if retained >= 5:
            continue
        metadata = json.loads(
            output("gh", "release", "view", old, "-R", repo, "--json", "assets")
        )
        if not any(a["name"] == "latest.json" for a in metadata["assets"]):
            continue
        dest = public / "releases" / old[1:]
        for name in [
            "latest.json",
            "SHA256SUMS.txt",
            f"AstraCue-{old[1:]}-macOS-arm64.zip",
            f"AstraCue-{old[1:]}-macOS-arm64.dmg",
        ]:
            run("gh", "release", "download", old, "-R", repo, "-D", dest, "-p", name)
        prior = json.loads(
            base64.b64decode(json.loads((dest / "latest.json").read_text())["payload"])
        )
        current = json.loads(
            base64.b64decode(json.loads(files[-1].read_text())["payload"])
        )
        require(prior["build"] < current["build"], "Build number must increase")
        retained += 1
    if not existing:
        run(
            "gh",
            "release",
            "create",
            tag,
            "-R",
            repo,
            "--draft",
            "--target",
            head,
            "--title",
            f"AstraCue {version}",
            "--notes-file",
            notes,
            *files,
        )
    meta = json.loads(
        output(
            "gh", "release", "view", tag, "-R", repo, "--json", "assets,targetCommitish"
        )
    )
    require(meta["targetCommitish"] == head, "Draft commit mismatch")
    hashes = {a["name"]: a["digest"] for a in meta["assets"]}
    require(
        all(hashes.get(f.name) == "sha256:" + digest(f) for f in files),
        "GitHub digest mismatch",
    )
    run("wrangler", "deploy", "--config", "Packaging/wrangler.toml", "--assets", public)
    for delay in (2, 5, 10, 20):
        time.sleep(delay)
        if not subprocess.call([checker, files[0].parent, "--live"]):
            break
    else:
        raise SystemExit("Check deployment before publishing the GitHub draft")
    run("gh", "release", "edit", tag, "-R", repo, "--draft=false", "--latest")
    print(
        output(
            "gh", "release", "view", tag, "-R", repo, "--json", "url", "--jq", ".url"
        )
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--publish", action="store_true")
    parser.add_argument(
        "--previous",
        type=Path,
        help="An earlier AstraCue.app to copy into the isolated upgrade test",
    )
    args = parser.parse_args()
    info = plistlib.loads(Path("native/AstraCue/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    require(re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,2}", version), "Invalid version")
    with tempfile.TemporaryDirectory(prefix="astracue-release-") as temp:
        work = Path(temp)
        result = prepare(version, work, args.previous)
        if args.publish:
            publish(version, work, *result)
