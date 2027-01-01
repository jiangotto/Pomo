"""Build the Pomo V2 Lane 0 LP drive variant. Never modify the vendor image."""
import argparse
from hashlib import sha256
from pathlib import Path
import re
import tempfile


# Gowin 1.9.12 build 82029, GW1NSR-4C-QFN48P, uncompressed with CRC.
# Main array and BSRAM placement follow the GW1NS-4 map. See also
# https://github.com/YosysHQ/apicula/blob/master/apycula/gowin_pack.py
PART = "GW1NSR-LV4CQN48PC7/I6"
DEVICE = "GW1NSR-4C"
TOOL = "V1.9.12 (64-bit)"
MAIN_FRAMES = 494
RAM_FRAMES = 256
DATA_BITS = 2296
PAD = b"\xff" * 6
# Match the command stream as well as the human-readable header. The only
# variable command field is the low 16 bits of the default UserCode.
PREFIX = (
    "ff" * 20, "ffff", "a5c3", "060000000100981b", "1000000000000000",
    "5100ffffffffffff", "0b000000", "d200ffff00000000", "12000000", "3b8002ee",
)
SUFFIX = ("ff" * 18 + "3473", "0a0000000000", "ff" * 8, "08000000", "ff" * 8, "ffff")

# IOT11 occupies four rows of 60 bits, counted from the right of the data.
# Require the complete original tile. The eight set bits were isolated with
# independent GPIO P/N reference builds. Never derive drive fields from UserCode.
TILE_OFFSET = 608
TILE_WIDTH = 60
TILE = slice(DATA_BITS - TILE_OFFSET - TILE_WIDTH, DATA_BITS - TILE_OFFSET)
ORIGINAL = (0x100500D0, 0x44410050300, 0x20103000040, 0x1000008)
ENHANCED = (0x100500D0, 0x44410150300, 0x20103000040, 0x200C8001054008)
FIELDS = {11: (20,), 13: (53, 43, 42, 39, 18, 16, 14)}


def crc16(data):
    """CRC-16/ARC in the two-byte order stored by Gowin."""
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0xa001 if crc & 1 else 0)
    return crc.to_bytes(2, "little")


def payload(row):
    return int(row[:DATA_BITS], 2).to_bytes(DATA_BITS // 8, "big")


def crc_bits(row):
    # Modified rows follow another frame, whose trailing six bytes seed the CRC.
    return format(int.from_bytes(crc16(PAD + payload(row)), "big"), "016b")


def checksum(rows):
    # The primary fabric has an odd number of bytes per frame. Do not reset
    # the word alignment at row boundaries or include BSRAM/CRC/padding.
    data = b"".join(payload(row) for row in rows[len(PREFIX):len(PREFIX) + MAIN_FRAMES])
    return (sum(data[::2]) * 256 + sum(data[1::2])) & 0xffff


def validate(header, rows, tile):
    if len(rows) != len(PREFIX) + MAIN_FRAMES + RAM_FRAMES + len(SUFFIX):
        raise ValueError("Unexpected number of configuration records")
    if any(not re.fullmatch("[01]+", row) for row in rows):
        raise ValueError("Malformed binary record")
    if any(len(row) != DATA_BITS + 64 for row in rows[len(PREFIX):-len(SUFFIX)]):
        raise ValueError("Unexpected configuration frame width")
    code = checksum(rows)
    expected = {
        "Device": DEVICE, "Part Number": PART, "Device-package": DEVICE + "-QFN48P",
        "Tool Version": TOOL + " (82029)", "CRCCheck": "ON", "Compress": "OFF",
        "Encryption": "OFF", "JTAGAsRegularIO": "OFF", "SecureMode": "OFF",
        "CheckSum": f"0x{code:04X}", "UserCode": f"0x{code:08X}",
    }
    for key, value in expected.items():
        tag = f"//{key}:"
        if [line for line in header if line.startswith(tag)] != [f"{tag} {value}"]:
            raise ValueError(f"Unsupported or inconsistent {key}, expected {value}")

    suffix = list(SUFFIX)
    suffix[1] += f"{code:04x}"
    for record, hex_data in zip(rows[:len(PREFIX)] + rows[-len(SUFFIX):], (*PREFIX, *suffix)):
        if len(record) != len(hex_data) * 4 or int(record, 2) != int(hex_data, 16):
            raise ValueError("Unexpected Gowin command or UserCode record")
    if tuple(int(row[TILE], 2) for row in rows[len(PREFIX):len(PREFIX)+4]) != tile:
        raise ValueError("IOT11 configuration changed or drive already applied")

    # First CRC includes the device/options commands except SPI address.
    prefix = bytes.fromhex("".join(PREFIX[3:7] + PREFIX[8:]))
    for index, row in enumerate(rows[len(PREFIX):-len(SUFFIX)]):
        check = crc16(prefix + payload(row)) + PAD
        if int(row[-64:], 2) != int.from_bytes(check, "big"):
            raise ValueError(f"CRC or padding mismatch in frame {index}")
        prefix = PAD
    return code


def verify_reports(src):
    """Require the actual routed differential pair and clean setup/hold."""
    pnr = src.with_suffix(".rpt.txt")
    sta = src.with_name(src.stem + "_tr_content.html")
    report = pnr.read_text(encoding="utf8", errors="replace")
    timing = sta.read_text(encoding="utf8", errors="replace")
    for key, value in (("Tool Version", TOOL), ("Part Number", PART), ("Device", DEVICE)):
        if f"<{key}>: {value}" not in report or f"<td>{value}</td>" not in timing:
            raise ValueError(f"Unexpected {key} in build reports")
    # Pin names alone are insufficient. Check both directions, physical sites,
    # MIPI IO type, pull, termination and bank voltage after place and route.
    pair = "mipi_lane0_p mipi_lane0_n 48,47/1 Y io IOT11 MO/D6"
    pos = "48/1 mipi_lane0_p io IOT11[A] MO/D6"
    neg = "47/1 mipi_lane0_n io IOT11[B] MI/D7"
    expected = [tuple((line + " MIPI NA NONE NA NA NA NA NA OFF 1.2").split())
                for line in (pair, pos, neg)]
    actual = [tuple(item.strip() for item in line.split("|")) for line in report.splitlines()
              if "|" in line and re.search(r"\bmipi_lane0_[pn]\b", line)]
    if sorted(actual) != sorted(expected):
        raise ValueError("Lane 0 must be MIPI IOT11[A/B], pins 48/47, bank 1 at 1.2 V")
    for kind in ("Setup", "Hold"):
        values = re.findall(rf"Numbers of {kind} Violated Endpoints</td>\s*<td>(\d+)</td>", timing)
        if values != ["0"]:
            raise ValueError(f"Missing or failing {kind} timing report")


def convert(src, dest):
    src, dest = Path(src), Path(dest)
    if src.resolve() == dest.resolve() or (dest.exists() and src.samefile(dest)):
        raise ValueError("Keep the vendor output intact")
    lines = src.read_text(encoding="ascii").splitlines()
    first = next((i for i, line in enumerate(lines) if not line.startswith("//")), len(lines))
    header, rows = lines[:first], lines[first:]
    before = validate(header, rows, ORIGINAL)
    verify_reports(src)

    for i, fields in FIELDS.items():
        bits = list(rows[i])
        for pos in fields:
            bits[TILE.stop - 1 - pos] = "1"
        row = "".join(bits)
        rows[i] = row[:-64] + crc_bits(row) + row[-48:]

    after = checksum(rows)
    rows[-5] = rows[-5][:-16] + format(after, "016b")
    header[header.index(f"//CheckSum: 0x{before:04X}")] = f"//CheckSum: 0x{after:04X}"
    header[header.index(f"//UserCode: 0x{before:08X}")] = f"//UserCode: 0x{after:08X}"
    validate(header, rows, ENHANCED)
    image = ("\r\n".join(header + rows) + "\r\n").encode("ascii")
    tmp = tempfile.NamedTemporaryFile(dir=dest.parent, suffix=".tmp", delete=False)
    path = Path(tmp.name)
    try:
        with tmp:
            tmp.write(image)
        path.replace(dest)
    finally:
        path.unlink(missing_ok=True)
    print(f"Lane 0 LP, UserCode {before:04X} -> {after:04X}, SHA256 {sha256(image).hexdigest()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="Pomo.fs alongside Gowin PNR and STA reports")
    parser.add_argument("output", type=Path, help="Separate LP image")
    args = parser.parse_args()
    try:
        convert(args.input, args.output)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
