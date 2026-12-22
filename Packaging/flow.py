# /// script
# requires-python = ">=3.11"
# ///
"""AstraCue distribution entry point. Only push and ship write to remotes."""

import argparse
import fcntl
import base64
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

import release
from guard import ROOT, clean_head, guard_art, identity, require
from release import run, output, repo

plist = Path("native/AstraCue/Info.plist")
readme = Path("README.md")


def numbers(version):
    require(
        re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){1,2}", version),
        "版本格式应为 0.8.8 或 0.9",
    )
    return tuple(map(int, version.split("."))) + (0,) * (2 - version.count("."))


def next_patch(version):
    major, minor, patch = numbers(version)
    return f"{major}.{minor}.{patch + 1}"


def prepare_commit(version, title, notes):
    source = plist.read_text()
    old, build = identity(source)
    require(
        numbers(version) > numbers(old), "版本必须递增。已提交时直接用 ship 原版本续跑"
    )
    require(
        title.strip() and len(title.splitlines()) == 1 and notes.strip(),
        "标题和说明不能为空",
    )
    require(output("git", "branch", "--show-current") == "main", "只在 main 准备发版")
    require(not output("git", "diff", "--name-only"), "有未暂存修改，请先核对范围")
    require(
        not output("git", "ls-files", "--others", "--exclude-standard"),
        "有未跟踪文件，请先核对范围",
    )
    run("git", "diff", "--cached", "--check")
    require(
        identity(output("git", "show", "HEAD:native/AstraCue/Info.plist"))
        == (old, build),
        "版本已被手改",
    )
    path = Path(f"Packaging/{version}.md")
    marker = f"## {old}（构建 {build}）· "
    doc = readme.read_text()
    require(
        doc.count(marker) == 1 and f"## {version}（" not in doc and not path.exists(),
        "README 或发布说明冲突",
    )
    for key, before, after in [
        ("CFBundleShortVersionString", old, version),
        ("CFBundleVersion", build, build + 1),
    ]:
        prefix = f"<key>{key}</key><string>"
        source = source.replace(f"{prefix}{before}<", f"{prefix}{after}<")
    require(identity(source) == (version, build + 1), "版本替换失败")
    body = (
        title.strip()
        + "\n\n"
        + notes.strip()
        + "\n\n适用于 Apple Silicon Mac，macOS 14 或更高版本。应用采用本地签名，未经 Apple 公证。\n"
    )
    require(len(body.encode()) < 90000, "发布说明过长")
    with path.open("x") as file:
        file.write(body)
    plist.write_text(source)
    readme.write_text(
        doc.replace(
            marker,
            f"## {version}（构建 {build + 1}）· {title}\n\n{notes.strip()}\n\n{marker}",
        )
    )
    run("git", "add", "--", path, plist, readme)
    run("git", "diff", "--cached", "--check")
    run("git", "diff", "--cached", "--stat")
    run("git", "commit", "-m", f"发布AstraCue {version}：{title}")
    print("本地提交", clean_head(), "尚未推送")


def remote_main(head):
    urls = output("git", "remote", "get-url", "--push", "--all", "origin")
    require(
        urls.removesuffix(".git")
        in (f"https://github.com/{repo}", f"git@github.com:{repo}"),
        "origin 推送地址不符",
    )
    remote = output("gh", "api", f"repos/{repo}/commits/main", "--jq", ".sha")
    run("git", "merge-base", "--is-ancestor", remote, head)
    return remote, urls


def push(head):
    require(clean_head() == head, "提交发生变化")
    run(
        "git",
        "-c",
        "push.followTags=false",
        "push",
        "origin",
        f"{head}:refs/heads/main",
    )
    require(remote_main(head)[0] == head, "推送后 main 不符")
    print("main 已核实", head)


def online():
    latest = output(
        "gh", "release", "view", "-R", repo, "--json", "tagName", "--jq", ".tagName"
    )
    drafts = json.loads(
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
    pending = [r["tagName"] for r in drafts if r["isDraft"]]
    feed = release.worker_feed()
    live = json.loads(base64.b64decode(feed["payload"]))
    print(
        "GitHub 正式版",
        latest,
        "草稿",
        pending,
        "Worker 清单声明",
        live["version"],
        live["build"],
    )
    return latest, pending, live


def ship(version, previous=None):
    head = clean_head()
    current, build = identity(plist.read_text())
    require(version == current, "请使用当前提交的准确版本")
    remote, urls = remote_main(head)
    tag = "v" + version
    latest, pending, live = online()
    if latest == tag:
        if remote != head:
            print("该版本已经上线，仅验证远端发布，不推送其他提交")
            return release.verify_online(version, remote, local_head=head)
        return release.verify_online(version, head)
    require(numbers(latest.removeprefix("v")) < numbers(version), "线上已有更新版本")
    require(
        not output("git", "ls-remote", "--tags", urls, "refs/tags/" + tag),
        "同名远端标签已存在，请核对发布状态",
    )
    require(not set(pending) - {tag}, "另有未完成的 GitHub 草稿，请先核对")
    if tag in pending:
        require(
            remote == head and Path(f"dist/{version}/source.json").is_file(),
            "草稿与本地提交或来源记录无法对应，停止重打",
        )
    require(
        (live["version"] == version and tag in pending and live["build"] == build)
        or (latest == "v" + live["version"] and live["build"] < build),
        "线上版本或构建号不符，停止部署",
    )
    if live["version"] != version:
        run("wrangler", "whoami")
    with tempfile.TemporaryDirectory(prefix="astracue-release-") as tmp:
        work = Path(tmp)
        result = release.prepare(version, work, previous)
        require(clean_head() == head, "构建期间提交发生变化")
        if remote != head:
            push(head)
        release.publish(version, work, *result, expected=head, expected_live=live)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    actions.add_parser("status").add_argument("--online", action="store_true")
    actions.add_parser("push")
    actions.add_parser("package")
    prep = actions.add_parser("prepare")
    prep.add_argument("version")
    prep.add_argument("title")
    prep.add_argument("notes")
    candidate = actions.add_parser("candidate")
    candidate.add_argument("version")
    candidate.add_argument("--previous", type=Path)
    shipping = actions.add_parser("ship")
    shipping.add_argument("version")
    shipping.add_argument("--previous", type=Path)
    actions.add_parser("verify").add_argument("version")
    args = parser.parse_args()
    guard_art()
    current, build = identity(plist.read_text())
    print(f"AstraCue {current} ({build}) · 品牌资产校验通过", flush=True)
    numbers(current)
    if args.action == "status":
        run("git", "status", "-sb")
        run("git", "log", "-1", "--oneline")
        if args.online:
            print(
                "远端 main",
                output("gh", "api", f"repos/{repo}/commits/main", "--jq", ".sha"),
            )
            latest, pending, live = online()
            if (
                pending
                or latest != "v" + current
                or live["version"] != current
                or live["build"] != build
            ):
                print("版本未对齐，请先核对未完成的发布，不要再次升版")
                return
        print(f"下一补丁候选 {next_patch(current)} ({build + 1})，中断续跑请沿用原版本")
    elif args.action == "package":
        (ROOT / "build").mkdir(exist_ok=True)
        out = tempfile.mkdtemp(prefix=f"test-{current}-", dir=ROOT / "build")
        try:
            run("uv", "run", "--script", "Packaging/dmg.py", out)
        finally:
            if not any(Path(out).iterdir()):
                Path(out).rmdir()
        guard_art()
        print("仅本地测试包", out)
    elif args.action == "prepare":
        if "origin" in output("git", "remote").splitlines():
            latest, pending, live = online()
            require(
                not pending
                and latest == "v" + current
                and (live["version"], live["build"]) == (current, build),
                "当前版本尚未完成发布，请核对 status --online，禁止重复升版",
            )
        prepare_commit(args.version, args.title, args.notes)
    elif args.action == "candidate":
        require(args.version == current, "版本与当前提交不符")
        with tempfile.TemporaryDirectory(prefix="astracue-release-") as tmp:
            files, _, _ = release.prepare(current, Path(tmp), args.previous)
            print("仅本地验收", files[0])
    elif args.action == "ship":
        try:
            ship(args.version, args.previous)
        except (Exception, SystemExit, KeyboardInterrupt):
            print(
                f"保留原产物，核对 ./astracue-release status --online 后续跑 ./astracue-release ship {current}",
                flush=True,
            )
            raise
    elif args.action == "push":
        head = clean_head()
        remote_main(head)
        push(head)
    else:
        require(args.version == current, "请在对应版本提交上验证")
        local = output("git", "rev-parse", "HEAD")
        remote, _ = remote_main(local)
        if remote != local:
            print("本地另有未推送提交，仅核对已发布的远端 main", remote, flush=True)
        release.verify_online(current, remote, local_head=local)


if __name__ == "__main__":
    # Lock the directory without creating tracked state.
    lock = os.open(ROOT / "Packaging", os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        main()
    except BlockingIOError:
        raise SystemExit("另一个发版任务正在运行")
    except subprocess.CalledProcessError as error:
        raise SystemExit(
            f"{error.cmd[0]} 失败 ({error.returncode})，请检查上方输出，保留原版本和资产"
        )
