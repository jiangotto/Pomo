#!/usr/bin/env python3
"""Validate/export a long-write LUT DTS sequence; native dsi_lut_upload sends it."""
import argparse
from pathlib import Path
import re


def read_sequence(path):
    text = Path(path).read_text(encoding="utf-8-sig")
    text = re.sub(r"//[^\n]*", "", text)
    match = re.fullmatch(r"\s*panel-init-sequence\s*=\s*\[([^\]]*)\]\s*;\s*", text)
    if not match:
        raise ValueError("expected a single panel-init-sequence property")
    tokens = match[1].split()
    if any(not re.fullmatch(r"[0-9a-fA-F]{2}", token) for token in tokens):
        raise ValueError("expected two-digit hexadecimal bytes")
    data = bytes(int(token, 16) for token in tokens)
    packets = []
    offset = 0
    while offset < len(data):
        if offset + 3 > len(data):
            raise ValueError("incomplete record header")
        end = offset + 3 + data[offset + 2]
        if end > len(data):
            raise ValueError("incomplete record payload")
        packets.append(data[offset:end])
        offset = end
    if len(packets) < 4 or packets[0][0:1] != b"\x23" or packets[0][2:] != b"\x02\x60\xa6":
        raise ValueError("expected long-upload BEGIN 23/60=A6; old A5/62 sequences are retired")
    if packets[1][0] != 0x23 or packets[1][2:4] != b"\x02\x61" or not 1 <= packets[1][4] <= 64:
        raise ValueError("invalid phase count")
    end = len(packets)
    if packets[-1][0] == 0x23 and packets[-1][2:] == b"\x02\x50\x0c":
        end -= 1
    if packets[end - 1][0] != 0x23 or packets[end - 1][2:] not in (b"\x02\x63\x00", b"\x02\x63\x0c"):
        raise ValueError("expected COMMIT 23/63=00 or 23/63=0C")
    image = bytearray()
    for packet in packets[2:end - 1]:
        if packet[0] != 0x29 or not 4 <= packet[2] <= 64 or packet[2] % 4:
            raise ValueError("expected DT=29, 4..64 payload bytes, multiple of 4")
        encoded = packet[3:]
        for index in range(0, len(encoded), 4):
            if len(set(encoded[index:index + 4])) != 1:
                raise ValueError("each MI byte must be encoded as four identical bytes")
            image.append(encoded[index])
    if len(image) != 4096:
        raise ValueError(f"expected 4096 LUT bytes, found {len(image)}")
    return packets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dts", type=Path)
    parser.add_argument("--dry-run", action="store_true", help="validate without sending commands")
    parser.add_argument("--write-binary", type=Path,
                        help="validate and export variable-length records without sending")
    args = parser.parse_args()
    try:
        packets = read_sequence(args.dts)
        print(f"{packets[1][4]} phases, 4096 LUT bytes, {len(packets)} DSI packets; "
              f"recorded delays total {sum(p[1] for p in packets) / 1000:.3f} s", flush=True)
        if args.write_binary:
            args.write_binary.write_bytes(b"".join(packets))
            print(f"Exported {args.write_binary}; no commands sent.")
            return
        if args.dry_run:
            print("Validated; no commands sent.")
            return
        raise ValueError("DT=29 needs the native tool: export with --write-binary, then run dsi_lut_upload")
    except (OSError, ValueError, RuntimeError, KeyboardInterrupt) as exc:
        parser.exit(1, f"Stopped: {exc}\nNo DSI commands were sent.\n")


if __name__ == "__main__":
    main()
