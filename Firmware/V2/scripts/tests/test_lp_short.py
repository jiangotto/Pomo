"""Verify short-only self-clocked LP reception with ModelSim."""
from pathlib import Path
import subprocess
import argparse

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--netlist", type=Path, help="Use synthesized short-only LP receiver")
args = parser.parse_args()

scripts = Path(__file__).resolve().parent
repo = scripts.parents[3]
src = scripts.parents[1] / "src"
out = repo / "tmp/lp_short/sim"
out.mkdir(parents=True, exist_ok=True)
bin_dir = Path("D:/modeltech64_2020.4/win64")


def run(tool, *args):
    result = subprocess.run([str(bin_dir / (tool + ".exe")), *map(str, args)],
                            cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = result.stdout.decode("utf-8", errors="replace")
    (out / (tool + ".log")).write_text(log, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(log)
    return log


if not (out / "work").exists():
    run("vlib", "work")
receiver = src / "mipi_lpdt_rx.v"
if args.netlist:
    netlist = args.netlist.read_text(encoding="utf-8")
    start = netlist.index("module mipi_lpdt_rx (")
    end = netlist.index("endmodule", start) + len("endmodule")
    gate = netlist[start:end].replace("module mipi_lpdt_rx (", "module gate_lp_rx (", 1)
    wrapper = '''
module mipi_lpdt_rx(input clk,rst_n,input [1:0] lp_data0,
output sp_en,output [5:0] dt,output [15:0] wc);
gate_lp_rx dut(.sys_clk_d(clk),.n16_6(!rst_n),.por_cnt(rst_n),
.lp_data_out_bus(lp_data0),.lp_sp_en(sp_en),.lp_sp_dt(dt),.lp_sp_wc(wc));
endmodule
'''
    receiver = out / "gate_lp_rx.v"
    receiver.write_text(gate + wrapper, encoding="utf-8")
run("vlog", "-sv", "+incdir+" + str(src), receiver, src / "tcon_regs.v",
    "D:/Gowin/Gowin_V1.9.12_x64/IDE/simlib/gw1n/prim_sim.v", scripts / "test_lp_short.sv")
log = run("vsim", "-c", "-onfinish", "exit", "work.test_lp_short", "-do", "run -all; quit -f")
if "LP_SHORT_PASS" not in log:
    raise RuntimeError(log)
print(log)
