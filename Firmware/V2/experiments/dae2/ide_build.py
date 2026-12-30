"""One bounded post-processor per Gowin synthesis. Never programs hardware."""
from pathlib import Path
import os
import subprocess
import sys
import time
import uuid

from apply_drive import convert

IMPL = Path(__file__).resolve().parents[2] / "impl"
RAW = IMPL / "pnr/Pomo.fs"
OUTPUT = RAW.with_name("Pomo-DAE2.fs")
REPORT = RAW.with_name("Pomo.log")
JOB = IMPL / ".pomo-dae2-job"
LOG = IMPL / "Pomo-DAE2.log"


def stamp(path):
    try:
        return path.stat().st_mtime_ns
    except FileNotFoundError:
        return 0


def complete(start):
    if min(stamp(RAW), stamp(REPORT)) < start:
        return False
    log = REPORT.read_bytes()
    return (b"Bitstream generation completed" in log and
            b'Pomo.tr.html" completed' in log and b"ERROR" not in log)


def current(token):
    return JOB.is_file() and JOB.read_text(encoding="ascii") == token


def publish(token, start):
    # Leave the previous vendor file alone. Only publish a whole, verified copy.
    temp = OUTPUT.with_suffix("." + token + ".tmp")
    try:
        convert(RAW, temp)
        if current(token) and complete(start):
            temp.replace(OUTPUT)
            print("Ready:", OUTPUT)
    finally:
        temp.unlink(missing_ok=True)


def wait_for_build(token):
    start = stamp(JOB)
    deadline = time.monotonic() + 240
    while current(token):
        if complete(start):
            try:
                publish(token, start)
            except ValueError as exc:
                print("Skipped DAE2:", exc)
            return
        if time.monotonic() >= deadline:
            print("No completed PNR in this build. No DAE2 output.")
            return
        time.sleep(0.5)


def arm():
    token = uuid.uuid4().hex
    JOB.write_text(token, encoding="ascii")
    OUTPUT.unlink(missing_ok=True)
    with LOG.open("w", encoding="utf-8") as log:
        subprocess.Popen(
            [sys.executable, "-E", "-s", "-B", "-u", str(Path(__file__).resolve()),
             "--wait", token],
            cwd=IMPL.parent, stdin=subprocess.DEVNULL, stdout=log,
            stderr=subprocess.STDOUT, close_fds=True,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    print("Pomo: DAE2 build check armed. See impl/Pomo-DAE2.log")


if __name__ == "__main__":
    if sys.argv[1:] == ["--arm"]:
        arm()
    elif len(sys.argv) == 3 and sys.argv[1] == "--wait":
        wait_for_build(uuid.UUID(sys.argv[2]).hex)
    else:
        sys.exit("Use the project synthesis hook or run apply_drive.py directly.")
