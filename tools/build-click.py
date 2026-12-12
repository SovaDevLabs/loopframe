#!/usr/bin/env python3
"""Build a Click package in an ARM64 Ubuntu Touch 24.04 SDK."""
import argparse
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def check_arm64(path):
    with path.open("rb") as binary:
        header = binary.read(20)
    if header[:6] != b"\x7fELF\x02\x01" or int.from_bytes(header[18:20], "little") != 183:
        raise SystemExit(f"Expected a Linux AArch64 ELF in {path.name}")


def build(output, review):
    manifest = json.loads((ROOT / "app/manifest.json").read_text())
    if manifest["architecture"] != "arm64":
        raise SystemExit("This build requires an arm64 Click manifest")
    name = f"{manifest['name']}_{manifest['version']}_{manifest['architecture']}.click"
    output = output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if output.is_relative_to(ROOT / "app"):
        raise SystemExit("Use an output directory outside app/")
    compiler = shlex.split(os.environ.get("CC", "cc"))
    qmake = shlex.split(os.environ.get("QMAKE", "qmake"))
    with tempfile.TemporaryDirectory(prefix="loopframe-build-") as temp:
        work = Path(temp)
        # click may run packaging steps under the framework's build account.
        work.chmod(0o755)
        stage = work / "package"
        shutil.copytree(ROOT / "app", stage, ignore=shutil.ignore_patterns("__pycache__", "*.pyc", ".DS_Store", "._*"))
        launcher = stage / "lib/aarch64-linux-gnu/bin/loopframe"
        launcher.parent.mkdir(parents=True)
        subprocess.run(compiler + ["-std=c11", "-O2", "-Wall", "-Wextra", "-o", str(launcher),
                                   str(ROOT / "native/launcher.c")], check=True)
        check_arm64(launcher)

        source = ROOT / "native/player"
        module = stage / "qml/Loopframe/Player"
        module.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source / "qmldir", module / "qmldir")
        shadow = work / "player-build"
        shadow.mkdir()
        subprocess.run(qmake + [str(source / "player.pro"), "CONFIG+=release", f"DESTDIR={module}"],
                       cwd=shadow, check=True)
        subprocess.run(["make", "-j", str(min(4, os.cpu_count() or 1))], cwd=shadow, check=True)
        plugin = module / "libloopframeplayer.so"
        check_arm64(plugin)
        subprocess.run(["strip", "--strip-unneeded", str(launcher), str(plugin)], check=True)
        # Let Click run its default validation. With --review require click-review
        # on PATH and check its exit status before delivering the artifact.
        subprocess.run(["click", "build", str(stage)], cwd=work, check=True)
        if review:
            subprocess.run(["click-review", str(work / name)], check=True)
        shutil.copy2(work / name, output / name)
    print(output / name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", type=Path, default=Path.cwd())
    parser.add_argument("--review", action="store_true", help="Require a passing click-review report")
    args = parser.parse_args()
    build(args.output_dir, args.review)
