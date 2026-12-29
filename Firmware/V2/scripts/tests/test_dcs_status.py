"""Check short LP requests and the complete status response with ModelSim."""
from pathlib import Path
import argparse
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--modelsim", type=Path, default=Path("D:/modeltech64_2020.4/win64"))
args = parser.parse_args()
tests = Path(__file__).resolve().parent
src = tests.parents[1] / "src"


def run(tool, *arguments):
    result = subprocess.run([str(args.modelsim.resolve() / (tool + ".exe")), *map(str, arguments)],
                            cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, errors="replace")
    if result.returncode or "** Fatal" in result.stdout:
        raise RuntimeError(result.stdout)
    return result.stdout


with tempfile.TemporaryDirectory(prefix="pomo-dcs-") as work:
    run("vlib", "work")
    run("vlog", "-sv", src / "mipi_lpdt_rx.v", src / "mipi_status_cdc.v",
        src / "mipi_lp_readback.v", tests / "test_dcs_request.sv", tests / "test_dcs_response.sv")
    for top, check in (("rxcheck", "DCS_RX_PASS"), ("test_dcs_response", "DCS_RESPONSE_PASS")):
        log = run("vsim", "-c", "-onfinish", "exit", "work." + top,
                  "-do", "onbreak {quit -code 1}; run -all; quit -f")
        if check not in log:
            raise RuntimeError(log)
        print(check)
