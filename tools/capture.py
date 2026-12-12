#!/usr/bin/env python3
"""Снимок окна Loopframe на Ubuntu Touch с помощью штатного сочетания клавиш Lomiri."""
import argparse
import os
from pathlib import Path
import struct
import subprocess
import sys
import time

PNG_HEADER = b"\x89PNG\r\n\x1a\n"
PNG_END = b"\x00\x00\x00\x00IEND\xaeB\x60\x82"


def run(*args):
    return subprocess.check_output(args, text=True, timeout=5).strip()


def app_pid():
    units = run("systemctl", "--user", "list-units", "--plain", "--no-legend",
                "--state=running", "lomiri-app-launch--application-click--loopframe.sovadev_loopframe_*.service")
    if not units:
        raise RuntimeError("Откройте Loopframe на телефоне.")
    for unit in units.splitlines():
        pid = run("systemctl", "--user", "show", "-p", "MainPID", "--value", unit.split()[0])
        if is_focused(pid):
            return pid
    raise RuntimeError("Выведите Loopframe на передний план.")


def is_focused(pid):
    return run("busctl", "--user", "call", "com.lomiri.Shell.FocusInfo",
               "/com/lomiri/Shell/FocusInfo", "com.lomiri.Shell.FocusInfo",
               "isPidFocused", "u", str(pid)) == "b true"


def check_window(pid):
    locked = run("busctl", "--user", "call", "com.lomiri.Shell",
                 "/com/lomiri/Shell/Session", "com.lomiri.Shell.Session", "IsLocked")
    greeter = run("busctl", "--user", "get-property", "com.lomiri.LomiriGreeter",
                  "/com/lomiri/LomiriGreeter", "com.lomiri.LomiriGreeter", "IsActive")
    if locked != "b false" or greeter != "b false" or not is_focused(pid):
        raise RuntimeError("Разблокируйте телефон и откройте нужное окно.")


def volume_keyboard():
    word_digits = struct.calcsize("@l") * 2
    both_volume_keys = (1 << 114) | (1 << 115)
    for entry in sorted(Path("/sys/class/input").glob("event*")):
        words = (entry / "device/capabilities/key").read_text().split()
        keys = int("".join(word.zfill(word_digits) for word in words) or "0", 16)
        device = Path("/dev/input") / entry.name
        if keys & both_volume_keys == both_volume_keys and os.access(device, os.W_OK):
            return device
    raise RuntimeError("Не найден доступный драйвер клавиш громкости.")


def take_screenshot(pid):
    pid = pid or app_pid()
    directory = Path(run("xdg-user-dir", "PICTURES")) / "Screenshots"
    existing = set(directory.glob("*.png"))
    check_window(pid)
    with volume_keyboard().open("wb", buffering=0) as keyboard:
        def key(code, value):
            event = struct.pack("@llHHi", 0, 0, 1, code, value)
            sync = struct.pack("@llHHi", 0, 0, 0, 0, 0)
            keyboard.write(event + sync)

        try:
            key(114, 1)
            time.sleep(0.04)
            key(115, 1)
            time.sleep(0.06)
        finally:
            key(115, 0)
            key(114, 0)

    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        time.sleep(0.15)
        created = set(directory.glob("*.png")) - existing
        if not created:
            continue
        if len(created) != 1:
            raise RuntimeError("Появилось несколько снимков одновременно. Повторите захват.")
        data = created.pop().read_bytes()
        if data.startswith(PNG_HEADER) and data.endswith(PNG_END):
            check_window(pid)
            return data
    raise RuntimeError("Lomiri не сохранила снимок. Проверьте, включён ли экран.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=(
        "Пример: capture.py phablet@redmi.local screen.png. "
        "Снимок также сохраняется в галерее телефона."))
    parser.add_argument("device", help="SSH-адрес Ubuntu Touch")
    parser.add_argument("output", type=Path, help="имя локального PNG")
    parser.add_argument("--pid", type=int, help="PID тестового окна вместо установленного Loopframe")
    args = parser.parse_args()
    if args.pid is not None and args.pid <= 0:
        parser.error("PID должен быть положительным")
    # Transfer this script over stdin. No tools need to be installed on the phone.
    proc = subprocess.run(
        ["ssh", "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
         "-o", "ConnectTimeout=5", "--", args.device,
         "python3", "-", "--on-device", str(args.pid or 0)],
        input=Path(__file__).read_bytes(), stdout=subprocess.PIPE, timeout=25)
    if proc.returncode:
        raise SystemExit(proc.returncode)
    if not proc.stdout.startswith(PNG_HEADER) or not proc.stdout.endswith(PNG_END):
        raise RuntimeError("Телефон вернул неполный PNG.")
    args.output.write_bytes(proc.stdout)
    print(args.output.resolve())


if __name__ == "__main__":
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "--on-device":
            sys.stdout.buffer.write(take_screenshot(int(sys.argv[2])))
        else:
            main()
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
