"""Verify HS 50/51/52 controls and rejection of retired upload controls."""
import argparse
from pathlib import Path
import subprocess


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--modelsim", type=Path, default=Path("D:/modeltech64_2020.4/win64"))
parser.add_argument(
    "--legacy-tcon",
    type=Path,
    help="compile pre-removal tcon_regs.v; this regression must reject it",
)
args = parser.parse_args()

tests = Path(__file__).resolve().parent
repo = tests.parents[3]
src = tests.parents[1] / "src"
out = repo / "tmp/hs_commands/sim"
out.mkdir(parents=True, exist_ok=True)


def run(tool, *arguments):
    result = subprocess.run(
        [str(args.modelsim.resolve() / (tool + ".exe")), *map(str, arguments)],
        cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, errors="replace",
    )
    (out / (tool + ".log")).write_text(result.stdout, encoding="utf-8")
    return result.returncode, result.stdout


if not (out / "work").exists():
    code, log = run("vlib", "work")
    if code:
        raise RuntimeError(log)

compile_args = ["-sv", "+incdir+" + str(src)]
if args.legacy_tcon:
    compile_args.append("+define+TEST_TCON_LEGACY_PORTS")
    tcon = args.legacy_tcon.resolve()
else:
    tcon = src / "tcon_regs.v"
code, log = run("vlog", *compile_args, tcon, tests / "test_hs_commands.sv")
if code:
    raise RuntimeError(log)

code, log = run(
    "vsim", "-c", "-onfinish", "exit", "work.test_hs_commands",
    "-do", "onbreak {quit -code 1}; run -all; quit -f",
)
if args.legacy_tcon:
    if "** Fatal" not in log or "Retired upload command produced legacy output" not in log:
        raise RuntimeError(f"legacy tcon_regs was not rejected:\n{log}")
    print("HS_COMMANDS_REJECTS_LEGACY")
else:
    if code or "HS_COMMANDS_PASS" not in log or "** Fatal" in log:
        raise RuntimeError(log)
    print("HS_COMMANDS_PASS")
