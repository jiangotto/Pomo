"""Check the V2 CKV timing budget before synthesis or for a proposed link rate."""
import argparse
from pathlib import Path
import re


def check(src, lane_mbps=None):
    header = (src / "defines.vh").read_text(encoding="utf8")
    sdc = (src / "Pomo_2lane.sdc").read_text(encoding="utf8")
    gate = (src / "pomo.v").read_text(encoding="utf8")

    def one(text, pattern, name):
        matches = re.findall(pattern, text, re.M)
        if len(matches) != 1:
            raise ValueError(f"Expected one literal {name}")
        return matches[0]

    def param(name):
        token = one(header, r"^[ \t]*`define[ \t]+" + name + r"[ \t]+([^\s/]+)[ \t]*(?://.*)?$", name)
        literal = re.fullmatch(r"(?:(\d+)'d)?(\d+)", token)
        if not literal or (literal[1] and int(literal[2]).bit_length() > int(literal[1])):
            raise ValueError(f"Invalid or truncated {name} = {token}")
        return int(literal[2])

    pixel = param("EPD_PIXEL_MAX_KHZ")
    maximum = param("EPD_CKV_MAX_KHZ")
    quantum = int(one(gate, r"localparam integer GATE_QUANTUM\s*=\s*(\d+);", "GATE_QUANTUM"))
    if min(pixel, maximum, quantum) <= 0:
        raise ValueError("Pixel and gate frequencies and counter quantum must be positive")
    period = float(one(sdc, r"^create_clock\s+-name mipi_pixel_clk\s+-period ([\d.]+)",
                       "mipi_pixel_clk period"))
    # The SDC rounds nanoseconds to the nearest picosecond.
    if abs(period - 1e6 / pixel) > 0.000501:
        raise ValueError("EPD_PIXEL_MAX_KHZ must match mipi_pixel_clk in Pomo_2lane.sdc")
    if lane_mbps is not None and not (0 < lane_mbps * 1000 * 2 <= pixel * 24):
        raise ValueError("Lane rate outside the configured two-lane RGB888 pixel clock budget")

    def cycles(name):
        ns = param(name)
        numerator = (ns + param("EPD_CKV_MARGIN_NS")) * pixel
        unit = 1_000_000 * quantum
        if not ns or numerator + unit - 1 > 2**31 - 1:
            raise ValueError(f"Invalid {name} or overflow in gate_cycles()")
        return ((numerator + unit - 1) // unit) * quantum

    low, high = cycles("EPD_CKV_LOW_NS"), cycles("EPD_CKV_HIGH_NS")
    hact, hfp, sync, hbp = [param("DEFAULT_" + key) for key in ("HACT", "HFP", "HSYNC", "HBP")]
    total = hact + hfp + sync + hbp
    if re.search(r"(?m)^\s*`define\s+EPD_PIXEL_REORDER\b", header):
        if (total | hact) & 1:
            raise ValueError("Reorder requires even HACT and HTOTAL")
        total, sync = total // 2, sync // 2
        if total <= sync + hact // 2 + hfp + 4:
            raise ValueError("No physical HBP after pixel reorder")
    if not sync or total - sync < low + high:
        raise ValueError(f"CKV needs {low + high} clocks after HSYNC, only {total - sync} available")
    if total * maximum < pixel:
        raise ValueError("Physical line rate exceeds EPD_CKV_MAX_KHZ")
    if not param("DEFAULT_VFP") or not 1 <= param("EPD_STV_TO_G1_CKV") <= param("DEFAULT_VBP") + 1:
        raise ValueError("No full line for final gate shift or insufficient VBP for STV")
    return f"CKV at {pixel} kHz: LOW >= {low}, HIGH >= {high}, nominal line {total} clocks"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src", type=Path, default=Path(__file__).resolve().parents[2] / "src")
    parser.add_argument("--lane-mbps", type=float, help="Actual rate per lane, two-lane RGB888")
    args = parser.parse_args()
    try:
        print(check(args.src, args.lane_mbps))
    except ValueError as exc:
        parser.error(str(exc))
