#!/usr/bin/env python3
"""Проверка непрерывного просмотра видео на разблокированном Redmi с запущенной лентой Loopframe."""
import argparse
import hashlib
import io
import json
import os
import re
from pathlib import Path
import shlex
import struct
import subprocess
import sys
import tarfile
import time
import zipfile
from urllib.parse import unquote

import capture


def native_frame(pid):
    # Only read markers from the current lifetime of this process in this boot.
    # /proc/<pid>/stat fields after the closing ')' start with field 3.
    stat = Path("/proc", str(pid), "stat").read_text().rsplit(")", 1)[1].split()
    start_us = int(stat[19]) * 1_000_000 // os.sysconf("SC_CLK_TCK")
    journal = subprocess.run(
        ["journalctl", "--user", "-b", "--no-pager", "-q", "-o", "json",
         "--output-fields=MESSAGE", "_PID=" + str(pid), "-g", "Loopframe (selection|frame) ", "-n", "32"],
        text=True, stdout=subprocess.PIPE, timeout=5)
    if journal.returncode not in (0, 1):
        raise RuntimeError("Не удалось прочитать состояние нативного видеовыхода.")
    selected, frame = None, ""
    # journalctl --grep --lines returns newest-first on some UT releases.
    events = (json.loads(line) for line in journal.stdout.splitlines())
    for event in sorted(events, key=lambda row: int(row["__MONOTONIC_TIMESTAMP"])):
        if int(event["__MONOTONIC_TIMESTAMP"]) < start_us:
            continue
        marker = re.search(r"\bLoopframe (selection|frame) (none|[0-9a-f]{32})(?: (\d+)x(\d+))?\s*$",
                           event.get("MESSAGE", ""))
        if not marker:
            continue
        kind, clip, width, height = marker.groups()
        if kind == "selection":
            selected, frame = clip, ""
        elif clip == selected and width and int(width) > 0 and int(height) > 0:
            frame = clip
    # None means an older build without markers. Empty means the current native
    # output has not decoded a frame, even if MPRIS still reports the last clip.
    return frame if selected is not None else None


def media(pid):
    def prop(name):
        return shlex.split(capture.run("busctl", "--user", "get-property",
                            "org.mpris.MediaPlayer2.MediaHub", "/org/mpris/MediaPlayer2",
                            "org.mpris.MediaPlayer2.Player", name))

    source = native_frame(pid)
    if source is None:
        version = Path(os.readlink("/proc/%s/cwd" % pid)).name.split(".")
        if all(v.isdigit() for v in version) and tuple(map(int, version)) >= (0, 4, 2):
            source = ""
    if source is None:
        metadata = prop("Metadata")
        art = metadata[metadata.index("mpris:artUrl") + 2] if "mpris:artUrl" in metadata else ""
        # Older builds can only verify media-hub artwork containing a native source.
        native = re.search(r"/loopframe\.sovadev/video-v[0-9]+/[0-9]+(?:-[\w.-]+)?\.mp4|https?://127\.0\.0\.1:[0-9]+/[\w-]+\.mp4", unquote(art))
        source = hashlib.sha256(art.encode()).hexdigest()[:16] if native else ""
    return {"source": source, "status": prop("PlaybackStatus")[1],
            "position_ms": int(prop("Position")[1]) // 1_000_000,
            "duration_ms": int(prop("Duration")[1]) // 1_000_000,
            "video": prop("IsVideoSource")[1] == "true"}


def require_source(pid, expected):
    capture.check_window(pid)
    now = media(pid)
    if not now["video"] or not expected or now["source"] != expected or now["status"] not in ("Playing", "Paused"):
        raise RuntimeError("Нативный плеер больше не показывает выбранный ролик.")


def touch(pid, expected, swipe=False):
    require_source(pid, expected)
    for entry in Path("/sys/class/input").glob("event*"):
        if (entry / "device/name").read_text().strip() == "NVTCapacitiveTouchScreen":
            path = Path("/dev/input") / entry.name
            break
    else:
        raise RuntimeError("Не найден сенсор Redmi Note 8 Pro.")
    with path.open("wb", buffering=0) as device:
        def event(kind, code, value):
            device.write(struct.pack("@llHHi", 0, 0, kind, code, value))

        event(3, 47, 0)     # ABS_MT_SLOT
        event(3, 57, 923)   # ABS_MT_TRACKING_ID
        try:
            event(3, 48, 10)
            event(3, 53, 540)
            event(3, 54, 1400 if swipe else 820)
            event(1, 330, 1)
            event(0, 0, 0)
            time.sleep(.04)
            if swipe:
                for step in range(1, 15):
                    event(3, 54, 1400 - 60 * step)
                    event(0, 0, 0)
                    time.sleep(.014)
        finally:
            event(3, 57, -1)
            event(1, 330, 0)
            event(0, 0, 0)


def wait_playing(pid, seen):
    end = time.monotonic() + 35
    while time.monotonic() < end:
        capture.check_window(pid)
        first = media(pid)
        if (first["source"] and first["source"] not in seen and first["video"]
                and first["status"] == "Playing" and first["duration_ms"] > 0):
            time.sleep(.5)
            latest = media(pid)
            if (latest["status"] == "Playing" and latest["source"] == first["source"]
                    and latest["position_ms"] > first["position_ms"] + 100):
                return {"from": first, "to": latest}
        time.sleep(.25)
    raise RuntimeError("За 35 секунд новый ролик не начал воспроизводиться.")


def add_bytes(archive, name, data):
    member = tarfile.TarInfo(name)
    member.size = len(data)
    archive.addfile(member, io.BytesIO(data))


def verify(count):
    pid = capture.app_pid()
    capture.check_window(pid)
    seen, report = set(), []
    with tarfile.open(fileobj=sys.stdout.buffer, mode="w|") as archive:
        for index in range(count):
            if index:
                touch(pid, report[-1]["to"]["source"], swipe=True)
            started = time.monotonic()
            result = wait_playing(pid, seen)
            result["wait_s"] = round(time.monotonic() - started, 2)
            print("Видео %d/%d · %.1f с" % (index+1, count, result["wait_s"]), file=sys.stderr, flush=True)
            seen.add(result["to"]["source"])
            report.append(result)
            require_source(pid, result["to"]["source"])
            if index < 3:
                add_bytes(archive, f"clip-{index + 1}.png", capture.take_screenshot(pid))
            if index == 0:
                touch(pid, result["to"]["source"])
                time.sleep(.5)
                paused = media(pid)
                time.sleep(.8)
                still = media(pid)
                if (still["source"] != paused["source"] or paused["source"] != result["to"]["source"]
                        or paused["status"] != "Paused" or still["status"] != "Paused"
                        or abs(still["position_ms"] - paused["position_ms"]) > 40):
                    raise RuntimeError("Тап не остановил воспроизведение.")
                result["paused"] = [paused, still]
                require_source(pid, still["source"])
                add_bytes(archive, "paused.png", capture.take_screenshot(pid))
        add_bytes(archive, "playback.json", json.dumps(report, indent=2).encode())


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=(
        "Сохраняет три кадра, кадр паузы и playback.json. На телефоне тест "
        "оставляет открытым последний проверенный ролик."))
    parser.add_argument("device", help="SSH-адрес Ubuntu Touch")
    parser.add_argument("directory", type=Path, help="каталог для снимков и результатов")
    parser.add_argument("--count", type=int, default=3, metavar="N",
                        help="сколько разных роликов проверить (3–100)")
    args = parser.parse_args()
    if not 3 <= args.count <= 100:
        parser.error("--count должен быть от 3 до 100")
    args.directory.mkdir(parents=True, exist_ok=True)
    # Both Python files execute from an ephemeral zipapp on the phone.
    program = io.BytesIO()
    with zipfile.ZipFile(program, "w", compression=zipfile.ZIP_DEFLATED) as bundle:
        bundle.write(__file__, "__main__.py")
        bundle.write(Path(__file__).with_name("capture.py"), "capture.py")
    remote = '''set -eu
pkg=$(mktemp /tmp/loopframe-check.XXXXXXXX)
trap 'rm -f -- "$pkg"' EXIT
cat > "$pkg"
python3 "$pkg" --on-device COUNT'''.replace("COUNT", str(args.count))
    result = subprocess.run(["ssh", "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
                            "-o", "ConnectTimeout=5", "--", args.device, remote],
                            input=program.getvalue(), stdout=subprocess.PIPE, timeout=60 + args.count * 42)
    if result.returncode:
        raise SystemExit(result.returncode)
    expected = {"clip-1.png", "clip-2.png", "clip-3.png", "paused.png", "playback.json"}
    with tarfile.open(fileobj=io.BytesIO(result.stdout)) as archive:
        members = archive.getmembers()
        if {m.name for m in members} != expected or not all(m.isfile() for m in members):
            raise RuntimeError("Неполный комплект снимков.")
        for member in members:
            (args.directory / member.name).write_bytes(archive.extractfile(member).read())
    print((args.directory / "playback.json").resolve())


if __name__ == "__main__":
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "--on-device" and 3 <= int(sys.argv[2]) <= 100:
            verify(int(sys.argv[2]))
        else:
            main()
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError, tarfile.TarError) as error:
        sys.exit(str(error))
