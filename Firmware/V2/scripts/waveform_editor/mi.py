"""Read the strict 4096x8 Hex MI format used by the waveform editor."""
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
