"""One bounded post-processor per Gowin synthesis. Never programs hardware."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

from apply_drive import convert

IMPL = Path(__file__).resolve().parents[2] / "impl"
RAW = IMPL / "pnr/Pomo.fs"
OUTPUT = RAW.with_name("Pomo-LP.fs")
REPORT = RAW.with_name("Pomo.log")
JOB = IMPL / ".pomo-dae2-job"
LOG = IMPL / "Pomo-LP.log"
ERROR = re.compile(rb"(?m)^\s*ERROR(?:\s|:)")


def stamp(path):
    try:
        return path.stat().st_mtime_ns
    except FileNotFoundError:
        return 0


def inputs():
    return (RAW, REPORT, RAW.with_suffix(".rpt.txt"), RAW.with_name(RAW.stem + "_tr_content.html"))


def revision():
    return tuple(stamp(path) for path in inputs())


def build_log(start):
    try:
        return REPORT.read_bytes() if stamp(REPORT) >= start else b""
    except (FileNotFoundError, PermissionError):
        # The IDE may be replacing the report on Windows.
        return b""


def complete(start):
    if min(revision()) < start:
        return False
    log = build_log(start)
    return (b"Bitstream generation completed" in log and
            b'Pomo.tr.html" completed' in log and not ERROR.search(log))


def current(token):
    try:
        return JOB.read_text(encoding="ascii") == token
    except FileNotFoundError:
        return False


def publish(token, start):
    # Leave the previous vendor file alone. Only publish a whole, verified copy.
    temp = OUTPUT.with_suffix("." + token + ".tmp")
    try:
        snapshot = revision()
        convert(RAW, temp)
        if current(token) and complete(start) and snapshot == revision():
            temp.replace(OUTPUT)
            print("Ready:", OUTPUT)
        else:
            print("Discarded LP output because the build changed during conversion.")
    finally:
        temp.unlink(missing_ok=True)


def wait_for_build(token):
    start = stamp(JOB)
    deadline = time.monotonic() + 240
    while current(token):
        if complete(start):
            try:
                publish(token, start)
            except (ValueError, OSError) as exc:
                print("Skipped LP:", exc)
            return
        if ERROR.search(build_log(start)):
            print("Skipped LP: Gowin reported a PNR error. See impl/pnr/Pomo.log")
            return
        if time.monotonic() >= deadline:
            print("No completed PNR in this build. No LP output.")
            return
        time.sleep(0.5)


def run_job(token):
    # Don't leave the log open for the duration of PNR. A new synthesis
    # must be able to invalidate a cancelled job on Windows.
    messages = StringIO()
    try:
        with redirect_stdout(messages):
            wait_for_build(token)
    except OSError as exc:
        print("LP build check failed:", exc, file=messages)
    if current(token):
        LOG.write_text(messages.getvalue(), encoding="utf-8")


def arm():
    token = uuid.uuid4().hex
    JOB.write_text(token, encoding="ascii")
    OUTPUT.unlink(missing_ok=True)
    OUTPUT.with_name("Pomo-DAE2.fs").unlink(missing_ok=True)
    LOG.write_text("Waiting for a complete Gowin build.\n", encoding="utf-8")
    subprocess.Popen(
        [sys.executable, "-E", "-s", "-B", "-u", str(Path(__file__).resolve()),
         "--wait", token],
        cwd=IMPL.parent, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
        stderr=subprocess.STDOUT, close_fds=True,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    print("Pomo: LP build check armed. See impl/Pomo-LP.log")


if __name__ == "__main__":
    if sys.argv[1:] == ["--arm"]:
        arm()
    elif len(sys.argv) == 3 and sys.argv[1] == "--wait":
        run_job(uuid.UUID(sys.argv[2]).hex)
    else:
        sys.exit("Use the project synthesis hook or run apply_drive.py directly.")
