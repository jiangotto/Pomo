"""Copy the V2 project inputs into a fresh directory for a reproducible Gowin build."""
from pathlib import Path
import argparse
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET


def stage(out, size=None, explicit_mux=False, place=0):
    base = Path(__file__).resolve().parents[2]
    project = ET.parse(base / "Pomo.gprj")
    files = ["Pomo.gprj", "impl/Pomo_process_config.json",
             "scripts/build/pomo_pre.tcl", "scripts/build/check_gate.py", "experiments/dae2/ide_build.py",
             "experiments/dae2/apply_drive.py"]
    files.extend(node.attrib["path"] for node in project.findall(".//File"))
    out.mkdir(parents=True, exist_ok=False)
    for name in files:
        dest = out / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(base / name, dest)
    if size:
        config = out / "src/defines.vh"
        source = config.read_text(encoding="utf-8")
        for name, value in zip(("DEFAULT_HACT", "DEFAULT_VACT"), size):
            if not 0 < value < 4096:
                raise ValueError(f"{name} must fit the 12-bit geometry")
            source, hits = re.subn(r"(?m)^`define +" + name + r" +[^\n]+",
                                   f"`define {name} 12'd{value}", source)
            if hits != 1:
                raise ValueError(f"Expected a single {name} definition")
        config.write_text(source, encoding="utf-8")
    if explicit_mux:
        phy = out / "src/mipi_dphy_rx_custom.v"
        data = phy.read_bytes()
        if not re.search(rb"(?m)^`define +POMO_EXPLICIT_MUX\b", data):
            phy.write_bytes(b"`define POMO_EXPLICIT_MUX\n" + data)
    subprocess.run([sys.executable, str(out / "scripts/build/check_gate.py")], check=True)
    (out / "build.tcl").write_text(
        "open_project {" + (out / "Pomo.gprj").as_posix() + "}\n"
        f"set_option -place_option {place}\nset_option -route_option 1\nrun all\nexit\n",
        encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--size", type=int, nargs=2, metavar=("WIDTH", "HEIGHT"),
                        help="Override active pixels in the copy. Check panel timing separately.")
    parser.add_argument("--explicit-mux", action="store_true",
                        help="Map lane selectors directly to Gowin LUT3 primitives")
    parser.add_argument("--place", type=int, choices=(0, 1, 2), default=0)
    args = parser.parse_args()
    stage(args.output.resolve(), args.size, args.explicit_mux, args.place)
