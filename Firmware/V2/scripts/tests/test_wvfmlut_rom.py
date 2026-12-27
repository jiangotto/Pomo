"""Verify the read-only wvfmlut ROM through its Gowin SDPB B port."""
import argparse
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--modelsim-bin", type=Path, default=Path("D:/modeltech64_2020.4/win64"))
parser.add_argument("--prim-sim", type=Path, default=Path(
    "D:/Gowin/Gowin_V1.9.12_x64/IDE/simlib/gw1n/prim_sim.v"))
args = parser.parse_args()

tests = Path(__file__).resolve().parent
src = tests.parents[1] / "src"
out = tests.parents[3] / "tmp/wvfmlut_rom_sim"
out.mkdir(parents=True, exist_ok=True)


def run(tool, *arguments):
    result = subprocess.run(
        [str(args.modelsim_bin.resolve() / (tool + ".exe")), *map(str, arguments)],
        cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, errors="replace",
    )
    (out / (tool + ".log")).write_text(result.stdout, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(result.stdout)
    return result.stdout


if not (out / "work").exists():
    run("vlib", "work")
run("vlog", "-sv", "+incdir+" + str(src), args.prim_sim.resolve(),
    src / "gowin_sdpb/gowin_sdpb_lut16.v",
    src / "wvfmlut.v",
    tests / "test_wvfmlut_rom.sv")
log = run("vsim", "-c", "-onfinish", "exit", "work.test_wvfmlut_rom",
          "-do", "run -all; quit -f")
if "WVFMLUT_ROM_PASS" not in log:
    raise RuntimeError(log)
print("WVFMLUT_ROM_PASS")
