"""Compare all HS parser outputs against commit 062a5c5, cycle by cycle."""
import argparse
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--modelsim", type=Path, default=Path("D:/modeltech64_2020.4/win64"))
    args = parser.parse_args()
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[3]
    src = scripts.parents[1] / "src"
    out = repo / "tmp/hs_crc_reduction/sim"
    out.mkdir(parents=True, exist_ok=True)
    reference = subprocess.check_output(
        ["git", "show", "062a5c5:Firmware/V2/src/mipi_dsi_rx_custom.v"], cwd=repo
    ).decode("utf-8").replace("module mipi_dsi_rx_custom #(", "module parser_reference #(", 1)
    (out / "reference.v").write_text(reference, encoding="utf-8")

    def run(tool, arguments, logfile):
        result = subprocess.run([str(args.modelsim / (tool + ".exe")), *map(str, arguments)],
                                cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log = result.stdout.decode("utf-8", errors="replace")
        (out / logfile).write_text(log, encoding="utf-8")
        if result.returncode:
            raise RuntimeError(log)
        return log

    if not (out / "work").exists():
        run("vlib", ["work"], "vlib.log")
    run("vlog", ["-sv", out / "reference.v", src / "mipi_dsi_rx_custom.v",
                 scripts / "test_hs_crc.sv"], "compile.log")
    for lanes in (1, 2, 4):
        for crc in (0, 1):
            log = run("vsim", ["-c", "-onfinish", "exit", f"-gN={lanes}", f"-gCRC_CHECK={crc}",
                               "work.test_hs_crc", "-do", "onbreak {quit -code 1}; run -all; quit -f"],
                      f"lanes{lanes}-crc{crc}.log")
            if "HS_CRC_EQ_PASS" not in log or "** Fatal" in log:
                raise RuntimeError(log)
            print(f"HS_CRC_EQ_PASS lanes={lanes} CRC_CHECK={crc}", flush=True)


if __name__ == "__main__":
    main()
