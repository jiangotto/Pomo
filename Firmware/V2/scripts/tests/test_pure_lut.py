"""Check Auto LUT scheduling and Pure LUT phase boundaries with ModelSim."""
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
out = tests.parents[3] / "tmp/pure_lut_sim"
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
    src / "pomo.v", src / "pixel_processing.v", src / "delay.v", src / "wvfmlut.v",
    src / "blue_noise_dithering.v", src / "gowin_sdpb/gowin_sdpb_lut16.v",
    src / "gowin_prom/gowin_prom_noise.v", tests / "test_pure_lut.sv")
log = run("vsim", "-c", "-onfinish", "exit", "work.test_pure_lut", "-do", "run -all; quit -f")
if "PURE_LUT_PASS" not in log or "AUTO_LUT_PASS" not in log:
    raise RuntimeError(log)
print("AUTO_LUT_PASS")
print("PURE_LUT_PASS")
