"""Verify RGB packed-line FIFO timing with the MIPI video path."""
from pathlib import Path
import argparse
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--modelsim", type=Path, default=Path("D:/modeltech64_2020.4/win64"))
args = parser.parse_args()
tests = Path(__file__).resolve().parent
repo = tests.parents[3]
src = tests.parents[1] / "src"
out = repo / "tmp/mipi_pixel_fifo_sim"
out.mkdir(parents=True, exist_ok=True)

def run(tool, *arguments):
    result = subprocess.run(
        [str(args.modelsim / (tool + ".exe")), *map(str, arguments)],
        cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, errors="replace")
    (out / (tool + ".log")).write_text(result.stdout, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(result.stdout)
    return result.stdout

if not (out / "work").exists():
    run("vlib", "work")
run("vlog", "-sv", "+incdir+" + str(src), src / "mipi_b2p_custom.v",
    "D:/Gowin/Gowin_V1.9.12_x64/IDE/simlib/gw1n/prim_sim.v",
    tests / "test_mipi_pixel_fifo.sv")
log = run("vsim", "-c", "-onfinish", "exit", "work.test_mipi_pixel_fifo", "-do", "run -all; quit -f")
if "PIXEL_FIFO_PASS" not in log:
    raise RuntimeError(log)
print("MIPI_PIXEL_FIFO_PASS")
