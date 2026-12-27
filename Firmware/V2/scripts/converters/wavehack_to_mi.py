#!/usr/bin/env python3
"""Convert WaveHack Start,End,Cycle,Bit 1,Bit 0 CSV to Pomo LUT files.

Start is the source grayscale; End is the target grayscale (0 black, 15 white).
00 selects common voltage, 01 drives black, 10 drives white, and 11 is Hi-Z.
Preserve all four codes and every transition, including source == target.
"""

import argparse
import csv
from pathlib import Path

from epdiy_to_mi import BRAM_DEPTH, write_csv, write_mi


def convert(source):
    """Validate a complete capture and return (4096-byte LUT, phase count)."""
    entries = {}
    with Path(source).open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != ["Start", "End", "Cycle", "Bit 1", "Bit 0"]:
            raise ValueError("expected columns: Start,End,Cycle,Bit 1,Bit 0")
        for line, row in enumerate(reader, start=2):
            try:
                if None in row:
                    raise ValueError("extra columns")
                src, tgt, phase, bit1, bit0 = (
                    int(row[name]) for name in reader.fieldnames
                )
            except (TypeError, ValueError) as exc:
                raise ValueError(f"line {line}: invalid integer row") from exc
            if not (0 <= src < 16 and 0 <= tgt < 16 and 0 <= phase < 64):
                raise ValueError(f"line {line}: grayscale/phase outside LUT bounds")
            if bit1 not in (0, 1) or bit0 not in (0, 1):
                raise ValueError(f"line {line}: drive bits must be 0 or 1")
            key = (phase, tgt, src)
            if key in entries:
                raise ValueError(f"line {line}: duplicate transition {key}")
            raw = (bit1 << 1) | bit0
            entries[key] = raw

    if not entries:
        raise ValueError("capture is empty")
    phases = max(key[0] for key in entries) + 1
    if len(entries) != phases * 256:
        raise ValueError("each contiguous cycle must contain all 256 transitions")

    bram = bytearray(BRAM_DEPTH)
    for (phase, tgt, src), drive in entries.items():
        address = (phase << 6) | (tgt << 2) | (src >> 2)
        bram[address] |= drive << (2 * (src & 3))
    return bram, phases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="WaveHack source_data.csv")
    parser.add_argument("-o", "--output", type=Path, required=True,
                        help="output directory for gc16.mi and gc16.csv")
    args = parser.parse_args()
    try:
        bram, phases = convert(args.input)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"ERROR: {exc}\n")
    args.output.mkdir(parents=True, exist_ok=True)
    write_mi(bram, args.output / "gc16.mi",
             f"WaveHack GC16, {phases} phases; all four drive codes preserved; "
             "source=Start, target=End")
    write_csv(bram, args.output / "gc16.csv", phases)
    print(f"Converted {phases} phases, {phases * 256} transitions. "
          f"Set LUT_FRAMES to {phases} (7'd{phases}) when selecting this LUT.")


if __name__ == "__main__":
    main()
