"""MI editing and standalone editor packaging."""
import base64
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS / "waveform_editor"))
from mi import read_mi


class EditorTests(unittest.TestCase):
    def test_edit_and_mi_roundtrip(self):
        data = bytes((i * 73 + i // 9) % 256 for i in range(4096))
        fixture = {"data": list(data)}
        js = r"""
const assert=require('node:assert/strict'),fs=require('node:fs');
const W=require(process.argv[1]),f=JSON.parse(fs.readFileSync(0,'utf8')),original=Uint8Array.from(f.data);
assert.deepEqual(W.parseMI(W.encodeMI(original)),original);
assert.equal(W.parseMI(W.encodeMI(new Uint8Array(4096).fill(255)))[4095],255);
// Every phase, source pair and target: modifying one code preserves adjacent pairs.
for(let p=0;p<64;p++)for(let t=0;t<16;t++)for(let s=0;s<16;s++)for(let v=0;v<4;v++){
 const d=original.slice(),a=p*64+t*4+(s>>2),shift=2*(s&3),expected=(d[a]&~(3<<shift))|(v<<shift);
 W.setDrive(d,p,t,s,v);assert.equal(W.drive(d,p,t,s),v);assert.equal(d[a],expected);
 assert.deepEqual(d.subarray(0,a),original.subarray(0,a));assert.deepEqual(d.subarray(a+1),original.subarray(a+1));
}
assert.throws(()=>W.parseMI('#File_format=Hex\n00'));
assert.throws(()=>W.setDrive(original,64,0,0,0));assert.throws(()=>W.setDrive(original,0,0,0,4));
for(const name of ['frames','packets','encodeDTS'])assert.equal(W[name],undefined);
process.stdout.write(JSON.stringify({mi:W.encodeMI(original)}));
"""
        node = shutil.which("node")
        self.assertIsNotNone(node)
        run = subprocess.run(
            [node, "-e", js, str(SCRIPTS / "waveform_editor/core.js")],
            input=json.dumps(fixture), capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stderr)
        exports = json.loads(run.stdout)
        with tempfile.TemporaryDirectory() as directory:
            mi = Path(directory) / "test.mi"
            mi.write_text(exports["mi"], encoding="utf-8")
            self.assertEqual(read_mi(mi), data)

    def test_standalone(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "editor.html"
            mi = SCRIPTS / "waveforms/ED097TC2/WaveHack_GC16_24-27/gc16.mi"
            run = subprocess.run(
                [sys.executable, str(SCRIPTS / "waveform_editor/build.py"), str(mi), "-o", str(path)],
                capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            html = path.read_text(encoding="utf-8")
            self.assertNotIn('src="core.js"', html)
            self.assertNotIn('src="editor.js"', html)
            initial = json.loads(base64.b64decode(re.search(r'INITIAL_B64="([^"]+)"', html).group(1)))
            self.assertEqual(bytes(initial["bytes"]), read_mi(mi))


if __name__ == "__main__":
    unittest.main()
