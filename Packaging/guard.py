"""Shared checks for the AstraCue distribution commands."""

from pathlib import Path
import hashlib
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
ICON = "3fbf9867e5353da41ce6cea6a6a44fb05c7d8b3341bee3afb081d1ceab2b7ae9"
ART = {
    "native/AstraCue/tests/Icon.swift": "c4da33a9a96ab8deef2efac1684fe5812c87b12d2e17f6435c9a1c475f2fd72e",
    "native/AstraCue/Michroma-Regular.ttf": "b62301163788bc5b7f8fcac0b74b184e34e1827e577b499ecb724da065098f87",
}


def require(value, message):
    if not value:
        raise SystemExit(message)


def guard_art():
    for name, expected in ART.items():
        path = ROOT / name
        require(
            path.is_file()
            and not path.is_symlink()
            and hashlib.sha256(path.read_bytes()).hexdigest() == expected,
            f"项目资产缺失或已变化，停止打包。请保留现场，禁止替换或重绘 {name}",
        )


def identity(source):
    def field(name, pattern):
        values = re.findall(rf"<key>{name}</key><string>({pattern})</string>", source)
        require(len(values) == 1, f"无法唯一确定 {name}")
        return values[0]

    return field("CFBundleShortVersionString", r"[0-9]+(?:\.[0-9]+){1,2}"), int(
        field("CFBundleVersion", "[0-9]+")
    )


def clean_head():
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()

    require(git("branch", "--show-current") == "main", "请在 main 发版")
    changes = git(
        "status", "--porcelain", "--untracked-files=all", "--ignore-submodules=none"
    )
    require(not changes, "工作区有未提交内容，停止发版\n" + changes)
    return git("rev-parse", "HEAD")
