#!/usr/bin/env python3
"""Simulate generic LP packets isolated from LUT, and retained HS LUT uploads."""
import argparse
from pathlib import Path
import shutil
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--modelsim", type=Path, default=Path("D:/modeltech64_2020.4/win64"))
    parser.add_argument("--lp-symbol-ns", type=float, default=25.0, help="LP Mark/Space duration; independent of sys_clk")
    parser.add_argument("--lp-jitter", action="store_true", help="Vary symbol duration and pause in Space")
    args = parser.parse_args()
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[3]
    src = scripts.parents[1] / "src"
    out = repo / "tmp/lut_lp/sim"
    out.mkdir(parents=True, exist_ok=True)
    vin = (src / "vin_mipi.v").read_text(encoding="utf-8")
    start = vin.index("        wire hs_start =")
    end = vin.index("    end else begin : g_no_lut_upload", start)
    inline = "assign v_lut_clk = clk_byte_out;\n" + vin[start:end]
    wrapper = """module lp_transport_under_test(
input wire clk, clk_byte_out, rst_n,
input wire lp_lut_valid, input wire [2:0] lp_lut_type, input wire [7:0] lp_lut_rx_data,
input wire hs_lut_command_valid, input wire [1:0] hs_lut_command, input wire [7:0] hs_lut_value,
input wire o_long_start, long_packet_done, payload_crc_ok,
input wire [5:0] o_dt, input wire [15:0] o_wc,
input wire [31:0] o_payload, input wire [3:0] o_payload_dv,
output wire v_lut_clk, v_lut_cmd_valid, v_lut_start, v_lut_done, v_lut_crc_ok,
output wire [1:0] v_lut_cmd, output wire [7:0] v_lut_value,
output wire [15:0] v_lut_length, output wire [31:0] v_lut_payload,
output wire [3:0] v_lut_payload_dv);
""" + inline + "\nendmodule\n"
    (out / "inline_transport.sv").write_text(wrapper, encoding="utf-8")
    lp_sources = [src / "mipi_lpdt_rx.v"]
    def run(tool, arguments, log):
        exe = args.modelsim / (tool + ".exe")
        command = [str(exe if exe.exists() else shutil.which(tool) or tool), *map(str, arguments)]
        with (out / log).open("w", encoding="utf-8") as stream:
            result = subprocess.run(command, cwd=out, stdout=stream, stderr=subprocess.STDOUT)
        if result.returncode:
            raise RuntimeError((out / log).read_text(encoding="utf-8", errors="replace"))

    if not (out / "work").exists():
        run("vlib", ["work"], "vlib.log")
    run("vlog", ["-sv", "+incdir+" + str(src), *lp_sources, src / "tcon_regs.v", src / "lut_loader.v", src / "mipi_b2p_custom.v",
                 src / "wvfmlut.v", src / "gowin_sdpb/gowin_sdpb_lut16.v", src / "fifo_hs/fifo_hs_mipi.vo",
                 "D:/Gowin/Gowin_V1.9.12_x64/IDE/simlib/gw1n/prim_sim.v",
                 out / "inline_transport.sv", scripts / "test_lp_lut.sv"], "compile.log")
    for top, marker in (("test_lp_lut", "LP_GENERIC_HS_LUT_PASS"), ("test_lut_pixel_fifo", "PIXEL_FIFO_PASS")):
        logfile = top + ".log"
        run("vsim", ["-c", "-onfinish", "exit", *(["-gLP_SYMBOL_NS=" + str(args.lp_symbol_ns), "-gLP_TIMING_STRESS=" + str(int(args.lp_jitter))] if top == "test_lp_lut" else []), "work." + top, "-do", "run -all; quit -f"], logfile)
        log = (out / logfile).read_text(encoding="utf-8", errors="replace")
        if marker not in log:
            raise RuntimeError(log)
        print(log)



if __name__ == "__main__":
    main()
