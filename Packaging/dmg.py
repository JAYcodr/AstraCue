# /// script
# requires-python = ">=3.11"
# dependencies = ["dmgbuild==2.0.0","ds-store==1.3.4","mac-alias==2.2.4"]
# ///
"""Build the locally signed GitHub distribution. Does not notarize or publish."""

import hashlib
import sys
from guard import guard_art, ICON
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

import dmgbuild
from ds_store import DSStore

assets = Path(__file__).resolve().parent
root = assets.parent


def run(*args, **options):
    subprocess.run(args, check=True, **options)


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def verify(app):
    run("codesign", "--verify", "--deep", "--strict", app)
    run("codesign", "--verify", "--strict", app / "Contents/MacOS/astra-check")


def build(tmp, out):
    guard_art()
    out.mkdir(parents=True, exist_ok=True)
    require(not any(out.iterdir()), "Output must be empty")
    run(
        "bash",
        "native/AstraCue/build.sh",
        root / "data",
        tmp / "AstraCue.app",
        cwd=root,
    )
    app = tmp / "AstraCue.app"
    verify(app)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    require(info["CFBundleIconFile"] == "AstraCue.icns", "Unexpected icon")
    require(
        hashlib.sha256(
            (app / "Contents/Resources/AstraCue.icns").read_bytes()
        ).hexdigest()
        == ICON,
        "Generated icon changed",
    )
    run(
        "cmp",
        root / "native/AstraCue/Michroma-Regular.ttf",
        app / "Contents/Resources/Michroma-Regular.ttf",
    )
    run("lipo", app / "Contents/MacOS/astra-check", "-verify_arch", "arm64")
    run("lipo", app / "Contents/MacOS/AstraCue", "-verify_arch", "arm64")
    image = tmp / f"AstraCue-{version}-macOS-arm64.dmg"
    positions = {"AstraCue.app": (165, 206), "Applications": (495, 206)}
    dmgbuild.build_dmg(
        str(image),
        f"AstraCue {version}",
        settings=dict(
            format="UDZO",
            files=[str(app)],
            symlinks={"Applications": "/Applications"},
            icon=str(app / "Contents/Resources/AstraCue.icns"),
            background="#eaf3f8",
            icon_locations=positions,
            window_rect=((140, 120), (660, 420)),
            icon_size=120,
        ),
    )
    run("hdiutil", "verify", "-quiet", image)
    # Mount on the system volume even when the repository lives on an external disk.
    mount = Path(tempfile.mkdtemp(prefix="astracue-mount-"))
    run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image)
    installed = tmp / "installed/AstraCue.app"
    try:
        require(
            {f.name for f in mount.iterdir() if not f.name.startswith(".")}
            == set(positions),
            "Unexpected files",
        )
        require(os.readlink(mount / "Applications") == "/Applications", "Invalid link")
        run("cmp", app / "Contents/Resources/AstraCue.icns", mount / ".VolumeIcon.icns")
        with DSStore.open(str(mount / ".DS_Store"), "r") as db:
            for name, xy in positions.items():
                require(tuple(db[name]["Iloc"]) == xy, "Invalid layout")
            view = db["."]["icvp"]
            rgb = tuple(
                round(view["backgroundColor" + channel] * 255)
                for channel in ("Red", "Green", "Blue")
            )
            require(
                view["backgroundType"] == 1
                and rgb == (234, 243, 248)
                and view["iconSize"] == 120,
                "Unexpected background or icon size",
            )
        verify(mount / "AstraCue.app")
        run("ditto", mount / "AstraCue.app", installed)
    finally:
        run("hdiutil", "detach", mount)
        if mount.exists():
            mount.rmdir()
    verify(installed)
    run(
        "bash",
        "native/AstraCue/tests/verify.sh",
        root / "data",
        installed,
        tmp / "smoke",
        cwd=root,
    )
    guard_art()
    archive = image.with_suffix(".zip")
    run("ditto", "-c", "-k", "--keepParent", installed, archive)
    checksums = []
    for file in (image, archive):
        require(
            file.stat().st_size <= 25 * 1024**2,
            "Workers Static Assets file exceeds 25 MiB",
        )
        with file.open("rb") as f:
            digest = hashlib.file_digest(f, "sha256").hexdigest()
        checksums.append(f"{digest}  {file.name}\n")
    require(not (out / "SHA256SUMS.txt").exists(), "Output already exists")
    for file in (image, archive):
        os.link(file, out / file.name)
    (out / "SHA256SUMS.txt").write_text("".join(checksums))
    print(out / image.name)


if __name__ == "__main__":
    require(len(sys.argv) == 2, "Use ./astracue-release package")
    out = Path(sys.argv[1]).resolve()
    require(
        root / "build" in out.parents or root / "dist" in out.parents,
        "Invalid staging location",
    )
    (root / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root / "build") as folder:
        build(Path(folder), out)
