"""Regression tests for the synthesis hook. Does not need Gowin or a board."""
from pathlib import Path
import os
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "experiments/dae2"))
import ide_build as job


class BuildTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        base = Path(tmp.name)
        paths = {key: base / getattr(job, key).name
                 for key in ("RAW", "OUTPUT", "REPORT", "JOB", "LOG")}
        p = patch.multiple(job, **paths)
        p.start()
        self.addCleanup(p.stop)
        job.OUTPUT.write_bytes(b"stale")
        job.RAW.write_bytes(b"vendor")
        job.REPORT.write_bytes(b'Bitstream generation completed\nGenerate file "Pomo.tr.html" completed\n')
        os.utime(job.RAW, (1, 1))
        os.utime(job.REPORT, (1, 1))
        with patch.object(job.subprocess, "Popen"):
            job.arm()
        self.token = job.JOB.read_text(encoding="ascii")
        self.start = job.stamp(job.JOB)

    def test_cancelled_or_partial_build(self):
        self.assertFalse(job.OUTPUT.exists())
        self.assertFalse(job.complete(self.start))
        job.RAW.touch()
        self.assertFalse(job.complete(self.start))
        job.REPORT.write_bytes(b"Bitstream generation completed\n")
        self.assertFalse(job.complete(self.start))

    def test_unknown_layout(self):
        job.RAW.touch()
        job.REPORT.touch()
        self.assertTrue(job.complete(self.start))
        job.wait_for_build(self.token)
        self.assertFalse(job.OUTPUT.exists())
        self.assertEqual(job.RAW.read_bytes(), b"vendor")

    def test_superseded_build(self):
        job.RAW.touch()
        job.REPORT.touch()
        def convert(src, target):
            target.write_bytes(b"known")
            job.JOB.write_text("new", encoding="ascii")
        with patch.object(job, "convert", convert):
            job.wait_for_build(self.token)
        self.assertFalse(job.OUTPUT.exists())
        self.assertFalse(list(job.JOB.parent.glob("*.tmp")))


if __name__ == "__main__":
    unittest.main()
