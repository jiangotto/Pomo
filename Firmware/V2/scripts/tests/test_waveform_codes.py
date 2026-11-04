"""Preserve the four physical voltage selections through waveform conversion."""
import importlib.util
from pathlib import Path
import unittest

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "converters"))
import epdiy_to_mi as epdiy
from wavehack_to_mi import convert

ROOT = Path(__file__).resolve().parent


class VoltageCodeTests(unittest.TestCase):
    def converters(self):
        yield epdiy
        path = ROOT.parents[2] / "V1/scripts/epdiy_to_mi.py"
        spec = importlib.util.spec_from_file_location("epdiy_v1", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        yield module

    def test_every_byte_and_position(self):
        # 00/01/10/11 at every packed source position, with nontrivial phases.
        source = bytes(range(256))
        for converter in self.converters():
            out = converter.convert_to_caster(source, 4)
            for phase in range(4):
                for target in range(16):
                    for src in range(16):
                        address = phase * 64 + target * 4 + src // 4
                        expected = (source[address] >> (6 - 2 * (src % 4))) & 3
                        actual = (out[address] >> (2 * (src % 4))) & 3
                        self.assertEqual(actual, expected)
            self.assertEqual(out[256:], bytes(4096 - 256))

    def test_endpoint_merge_does_not_or_high_z(self):
        # The unused sources of each table are all Hi-Z. OR would corrupt the
        # other table's selected endpoint to 11; select the endpoint explicitly.
        black, white = bytearray([255] * 64), bytearray([255] * 64)
        for t in range(16):
            black[t * 4] = (black[t * 4] & 0x3F) | 0x40  # source=0: 01
            white[t * 4 + 3] = (white[t * 4 + 3] & 0xFC) | 2  # source=15: 10
        for converter in self.converters():
            out = converter.convert_combined_wb(black, 1, white, 1)
            for t in range(16):
                for s in range(16):
                    expected = 1 if s == 0 else 2 if s == 15 else 0
                    self.assertEqual(converter.extract_drive_from_bram(out, 0, t, s), expected)
            # Selected endpoint Hi-Z must also survive, rather than becoming 00.
            out = converter.convert_combined_wb(bytes([255] * 64), 1, bytes([255] * 64), 1)
            self.assertEqual(converter.extract_drive_from_bram(out, 0, 0, 0), 3)
            self.assertEqual(converter.extract_drive_from_bram(out, 0, 0, 15), 3)

    def test_wavehack_high_z_phase(self):
        folder = ROOT.parent / "waveforms/ED097TC2/WaveHack_GC16_24-27"
        data, phases = convert(folder / "source_data.csv")
        self.assertEqual(phases, 39)
        self.assertEqual(data[38 * 64:39 * 64], bytes([255] * 64))
        self.assertEqual(data, bytes(epdiy.read_mi(folder / "gc16.mi")))


if __name__ == "__main__":
    unittest.main()
