#!/usr/bin/env python3
"""Convert a Pomo 4096x8 MI image to Generic Long Write upload records.

Records: [DT, delay(ms), payload length, payload...], for panel-init-sequence.
Control packets use DT 23; DT 29 data uses D,D,D,D encoding (default 16 MI bytes / 64 wire bytes).
"""
import argparse
from pathlib import Path
import re


def read_mi(path):
    headers = {}
    values = []
    for number, raw in enumerate(Path(path).read_text(encoding="utf-8-sig").splitlines(), 1):
        line = raw.strip()
        if line.startswith("#"):
            if "=" in line:
                key, value = line[1:].split("=", 1)
                headers[key.strip()] = value.strip()
            continue
        line = line.split("//", 1)[0].strip()
        if not line:
            continue
        if not re.fullmatch(r"[0-9a-fA-F]{1,2}", line):
            raise ValueError(f"line {number}: expected one 8-bit hexadecimal byte")
        values.append(int(line, 16))
    for key, expected in (("File_format", "Hex"), ("Address_depth", "4096"), ("Data_width", "8")):
        if headers.get(key) != expected:
            raise ValueError(f"expected #{key}={expected}")
    if len(values) != 4096:
        raise ValueError(f"expected 4096 bytes, found {len(values)}")
    return bytes(values)


def records(image, frames, packet_delay_ms=1, chunk_bytes=16):
    if len(image) != 4096:
        raise ValueError("LUT image must contain exactly 4096 bytes")
    if not 1 <= frames <= 64:
        raise ValueError("frames must be between 1 and 64")
    if not 0 <= packet_delay_ms <= 255:
        raise ValueError("packet delay must be between 0 and 255 ms")
    if not 1 <= chunk_bytes <= 16:
        raise ValueError("chunk size must be between 1 and 16 MI bytes")
    def write(reg, value, delay=0):
        return bytes((0x23, delay, 2, reg, value))
    return [write(0x60, 0xA6, 50), write(0x61, frames)] + [
        bytes((0x29, packet_delay_ms, len(image[offset:offset + chunk_bytes]) * 4)) +
        bytes(value for value in image[offset:offset + chunk_bytes] for _ in range(4)) for offset in range(0, 4096, chunk_bytes)
    ] + [write(0x63, 0, 50)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mi", type=Path)
    parser.add_argument("--frames", type=int, required=True, help="actual phase count, 1..64")
    parser.add_argument("--packet-delay-ms", type=int, default=1, help="delay after each data packet")
    parser.add_argument("--chunk-bytes", type=int, default=16, help="1..16 MI bytes, each encoded as D,D,D,D")
    parser.add_argument("--format", choices=("dts", "binary"), default="dts")
    parser.add_argument("--select-autolut", action="store_true", help="select AUTO LUT as part of the final COMMIT (63=0C)")
    parser.add_argument("-o", "--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        image = read_mi(args.mi)
        packets = records(image, args.frames, args.packet_delay_ms, args.chunk_bytes)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    if args.select_autolut:
        packets[-1] = bytes((0x23, packets[-1][1], 2, 0x63, 0x0C))
    if args.format == "binary":
        args.output.write_bytes(b"".join(packets))
    else:
        text = "// LUT upload: DT, delay(ms), payload length, payload...; host selects HS or LP\n"
        text += "panel-init-sequence = [\n"
        text += "".join("    " + p.hex(" ") + "\n" for p in packets)
        args.output.write_text(text + "];\n", encoding="utf-8")
    print(f"{len(image)} MI bytes / {len(image) * 4} wire payload bytes, {args.frames} phases; "
          f"{len(packets)} packets (DT=29 data, CRC16 supplied by DSI host) -> {args.output}")


if __name__ == "__main__":
    main()
