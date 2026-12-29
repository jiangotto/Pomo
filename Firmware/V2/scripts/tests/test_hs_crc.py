"""Compare HS data and headers against 062a5c5 and check the V2 RGB training CRC."""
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
    for crc, width, even in [(0, 0, 0), (1, 0, 0), (0, 1216, 1)] + [
            (1, w, e) for w in (800, 801, 802, 803, 1216, 1440) for e in (0, 1)]:
        label = f"crc{crc}-width{width}-even{even}"
        log = run("vsim", ["-c", "-onfinish", "exit", f"-gCRC_CHECK={crc}",
                            f"-gWIDTH={width}", f"-gEVEN_HEADERS={even}",
                            "work.test_hs_crc", "-do", "onbreak {quit -code 1}; run -all; quit -f"],
                  f"{label}.log")
        if "HS_CRC_EQ_PASS" not in log or "RGB_LINE_CRC_PASS" not in log or "** Fatal" in log:
            raise RuntimeError(log)
        print(f"HS_CRC_EQ_PASS RGB_LINE_CRC_PASS {label}", flush=True)


if __name__ == "__main__":
    main()
