# /// script
# requires-python = ">=3.11"
# ///
"""Internal helpers for ./astracue-release."""

from guard import guard_art, clean_head, require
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
    guard_art()
    head = clean_head()
    require(notes.is_file() and notes.read_text().strip(), "缺少发布说明")
    receipt = folder / "source.json"
    require(
        not folder.is_symlink() and not folder.parent.is_symlink(),
        "正式目录不能使用符号链接",
    )
    if not folder.exists():
        print("构建正式候选", version, flush=True)
        folder.parent.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=folder.parent) as tmp:
            staging = Path(tmp) / "package"
            run("uv", "run", "--script", "Packaging/dmg.py", staging)
            guard_art()
            require(clean_head() == head, "构建期间源码发生变化")
            (staging / receipt.name).write_text(
                json.dumps({"head": head, "checksums": digest(staging / sums.name)})
            )
            staging.rename(folder)
    require(not any(f.is_symlink() for f in folder.iterdir()), "候选目录包含符号链接")
    require(
        receipt.is_file()
        and sums.is_file()
        and json.loads(receipt.read_text())
        == {"head": head, "checksums": digest(sums)},
        "已有产物缺少来源记录或不是当前提交，禁止复用或覆盖",
    )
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
    signed = json.dumps(
        dict(payload=encode(payload.read_bytes()), signature=encode(signature))
    )
    if feed.exists():
        require(feed.read_bytes() == signed.encode(), "已有清单不匹配，禁止覆盖")
    else:
        with feed.open("x") as writer:
            writer.write(signed)
    checker = compile_checker(work)
    target = work / "AstraCue.app"
    print("验证清单、原子升级和本地下载", flush=True)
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
    require(clean_head() == head, "验收期间源码发生变化")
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


def compile_checker(work):
    checker = work / "check"
    run(
        "xcrun",
        "swiftc",
        "-swift-version",
        "6",
        "-target",
        "arm64-apple-macos14.0",
        "-module-cache-path",
        root / "build/astracue-checkcache",
        "native/AstraCue/AppUpdate.swift",
        "native/AstraCue/tests/UpdateCheck.swift",
        "-o",
        checker,
    )
    return checker


def check_assets(meta, files, head):
    require(meta["targetCommitish"] == head, "GitHub 发布目标不匹配")
    hashes = {a["name"]: a["digest"] for a in meta["assets"]}
    require(
        hashes == {f.name: "sha256:" + digest(f) for f in files}, "GitHub 文件摘要不符"
    )


def worker_feed():
    return json.loads(
        output(
            "curl",
            "-fsS",
            "--max-time",
            "30",
            "--retry",
            "2",
            "https://astracue-updates.hamelin-wj.workers.dev/latest.json",
        )
    )


def verify_online(version, head, checker=None, *, local_head=None):
    tag = "v" + version
    require(
        output("gh", "api", f"repos/{repo}/commits/main", "--jq", ".sha") == head,
        "远端 main 与本次提交不一致",
    )
    meta = json.loads(
        output(
            "gh",
            "release",
            "view",
            tag,
            "-R",
            repo,
            "--json",
            "tagName,isDraft,isPrerelease,url,assets,targetCommitish",
        )
    )
    if meta["isDraft"]:
        print("GitHub 仍为草稿，检查已上传文件和 Worker", flush=True)
    folder = root / "dist" / version
    files = [folder / f"AstraCue-{version}-macOS-arm64.{ext}" for ext in ("dmg", "zip")]
    files.extend([folder / "SHA256SUMS.txt", folder / "latest.json"])
    require(
        all(f.is_file() for f in files),
        f"请保留或找回 {folder} 的四个正式产物再验收，禁止重新打包替代",
    )
    check_assets(meta, files, head)
    with tempfile.TemporaryDirectory(prefix="astracue-verify-") as tmp:
        run(checker or compile_checker(Path(tmp)), folder, "--live")
    require(not meta["isDraft"], "Worker 和附件已通过，GitHub 仍是草稿，发布未完成")
    require(
        output("gh", "api", f"repos/{repo}/commits/{tag}", "--jq", ".sha") == head,
        "远端标签不匹配",
    )
    require(
        not meta["isPrerelease"]
        and output(
            "gh", "release", "view", "-R", repo, "--json", "tagName", "--jq", ".tagName"
        )
        == tag,
        "GitHub 最新正式版不匹配",
    )
    guard_art()
    require(
        output("git", "rev-parse", "HEAD") == (local_head or head), "本地 HEAD 已变化"
    )
    run("git", "status", "-sb")
    print("远端 main、标签、正式版、四个附件和在线更新验证通过", head, meta["url"])
    print(
        "https://astracue-updates.hamelin-wj.workers.dev/",
        files[0],
        digest(files[0]),
    )


def restore_history(public, releases, version, files):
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


def check_draft(tag, files, head):
    meta = json.loads(
        output(
            "gh",
            "release",
            "view",
            tag,
            "-R",
            repo,
            "--json",
            "assets,targetCommitish,isDraft",
        )
    )
    require(meta["isDraft"], "GitHub 状态已变化")
    check_assets(meta, files, head)


def publish(version, work, files, checker, notes, *, expected, expected_live):
    tag = "v" + version
    head = clean_head()
    require(head == expected, "提交发生变化")
    guard_art()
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
    print("核对 GitHub 草稿", tag, flush=True)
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
    check_draft(tag, files, head)
    require(clean_head() == head, "部署前提交发生变化")
    feed = worker_feed()
    live = json.loads(base64.b64decode(feed["payload"]))
    if live["version"] == version:
        require(
            feed == json.loads(files[-1].read_text()), "线上同版本清单不同，禁止覆盖"
        )
        print("Worker 已上线，跳过部署，继续验收")
    else:
        require(
            live["build"]
            < json.loads(
                base64.b64decode(json.loads(files[-1].read_text())["payload"])
            )["build"],
            "线上版本已变化",
        )
        require(live == expected_live, "构建期间 Worker 已变化")
        print("准备 Worker 历史版本并部署", flush=True)
        public = work / "public"
        stage(public, version, files)
        restore_history(public, releases, version, files)
        require(
            clean_head() == head
            and worker_feed() == feed
            and output("gh", "api", f"repos/{repo}/commits/main", "--jq", ".sha")
            == head,
            "部署前源码或线上清单变化",
        )
        run(
            "wrangler",
            "deploy",
            "--config",
            "Packaging/wrangler.toml",
            "--assets",
            public,
        )
    for delay in (2, 5, 10, 20):
        time.sleep(delay)
        if not subprocess.call([checker, files[0].parent, "--live"]):
            break
    else:
        raise SystemExit("Check deployment before publishing the GitHub draft")
    require(
        clean_head() == head
        and output("gh", "api", f"repos/{repo}/commits/main", "--jq", ".sha") == head,
        "发布前 main 已变化",
    )
    check_draft(tag, files, head)
    print("公开草稿并回读双渠道", flush=True)
    run("gh", "release", "edit", tag, "-R", repo, "--draft=false", "--latest")
    verify_online(version, head, checker)


if __name__ == "__main__":
    raise SystemExit(
        "请使用 ./astracue-release package 或 ship 版本，详见 Packaging/Release.md"
    )
