"""Produce the board-specific LP output variant of one verified Pomo bitstream."""
from hashlib import sha256
from pathlib import Path
import sys

RAW = '78f59ada2cfabf715aee102cd50ee5bc5c48d26aa643ac70051222b5f3611579'
RESULT = '47ec1ca0b59b7b0c9a456e3d7875e4fd1f8d4170715c90d9d15554b594736ad1'
# IOT11 coordinates found by independent GPIO P/N builds (4 vs 8 mA).
# These are the eight asserted bits, not a general IO configuration recipe.
FIELDS = {11: (20,), 13: (53, 43, 42, 39, 18, 16, 14)}

def digest(rows):
    return sha256(''.join(rows).encode('ascii')).hexdigest()

def crc_bits(row):
    data = int(row[:2296], 2).to_bytes(287, 'big')
    crc = 0
    for byte in b'\xff' * 6 + data:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0xa001 if crc & 1 else 0)
    return ''.join(f'{b:08b}' for b in crc.to_bytes(2, 'little'))

def convert(src, dest):
    lines = src.read_text(encoding='ascii').splitlines()
    rows = [line for line in lines if line.startswith(('0', '1'))]
    if digest(rows) != RAW or '//Device-package: GW1NSR-4C-QFN48P' not in lines:
        raise ValueError('Unknown build. Revalidate device, routing and drive fields first.')
    if src.resolve() == dest.resolve():
        raise ValueError('Keep the vendor output intact')
    for i, fields in FIELDS.items():
        row = rows[i]
        if len(row) != 2360 or crc_bits(row) != row[-64:-48]:
            raise ValueError('Unexpected row format')
        data = list(row)
        for j in fields:
            data[2295 - 608 - j] = '1'
        row = ''.join(data)
        rows[i] = row[:-64] + crc_bits(row) + row[-48:]
    # Verified additive checksum for this exact reference body only.
    rows[-5] = rows[-5][:-16] + format(0xdae2, '016b')
    if digest(rows) != RESULT:
        raise ValueError('SRAM image does not match the tested configuration')
    header = [line.replace('8E2D', 'DAE2') for line in lines if line.startswith('//')]
    dest.write_bytes(('\r\n'.join(header + rows) + '\r\n').encode('ascii'))
    print('DAE2 configuration verified', sha256(dest.read_bytes()).hexdigest())

if __name__ == '__main__':
    convert(Path(sys.argv[1]), Path(sys.argv[2]))
