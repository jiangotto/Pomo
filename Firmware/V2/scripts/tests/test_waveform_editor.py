"""MI editing, DTS upload parity, and standalone editor packaging."""
import base64
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPTS=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(SCRIPTS/"transport"))
from lut_upload import read_mi, records
from send_lut_dts import read_sequence

class EditorTests(unittest.TestCase):
    def test_edit_and_dts(self):
        data=bytes((i*73+i//9)%256 for i in range(4096))
        packets=records(data,30,packet_delay_ms=10)
        packets[1]=bytes((0x23,10,2,0x61,30))
        fixture={"data":list(data),"packets":list(b"".join(packets))}
        js=r"""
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
for(const n of [1,15,30,48,64]){
 const packets=W.packets(original,n);assert.equal(packets.length,259);
 assert.deepEqual(packets[1],[35,10,2,97,n]);
 assert.deepEqual(packets.at(-1),[35,50,2,99,0]);
 assert.ok(!packets.some(row=>row[0]===35 && row[3]===80),'export must not select a display mode');
 const unpack=[];for(const row of packets.slice(2,-1)){
  assert.equal(row[0],41);assert.equal(row[2],64);
  for(let i=3;i<row.length;i+=4){assert.deepEqual(row.slice(i,i+4),[row[i],row[i],row[i],row[i]]);unpack.push(row[i]);}
 }assert.deepEqual(unpack,f.data);
}
assert.deepEqual(W.packets(original,30).flat(),f.packets);
for(const delay of [0,1,10,255]){
 const rows=W.packets(original,30,delay);assert.equal(rows[0][1],50);assert.equal(rows[1][1],10);
 for(const row of rows.slice(2,-1))assert.equal(row[1],delay);
 assert.equal(rows.at(-1)[1],50);
 assert.match(W.encodeDTS(original,30,delay),new RegExp('29 '+W.hex(delay)+' 40'));
}
for(const delay of [-1,256,1.5,'',null])assert.throws(()=>W.encodeDTS(original,30,delay));
for(const n of ['',0,65,1.5,null])assert.throws(()=>W.encodeDTS(original,n));
assert.throws(()=>W.parseMI('#File_format=Hex\n00'));
assert.throws(()=>W.setDrive(original,64,0,0,0));assert.throws(()=>W.setDrive(original,0,0,0,4));
process.stdout.write(JSON.stringify({mi:W.encodeMI(original),dts:W.encodeDTS(original,30)}));
"""
        node=shutil.which("node");self.assertIsNotNone(node)
        run=subprocess.run([node,"-e",js,str(SCRIPTS/"waveform_editor/core.js")],input=json.dumps(fixture),capture_output=True,text=True)
        self.assertEqual(run.returncode,0,run.stderr)
        exports=json.loads(run.stdout)
        with tempfile.TemporaryDirectory() as directory:
            mi=Path(directory)/"test.mi";dts=Path(directory)/"test.dts"
            mi.write_text(exports["mi"],encoding="utf-8");dts.write_text(exports["dts"],encoding="utf-8")
            self.assertEqual(read_mi(mi),data)
            self.assertEqual(b"".join(read_sequence(dts)),bytes(fixture["packets"]))
    def test_standalone(self):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/"editor.html"
            mi=SCRIPTS/"waveforms/ED097TC2/WaveHack_GC16_24-27/gc16.mi"
            run=subprocess.run([sys.executable,str(SCRIPTS/"waveform_editor/build.py"),str(mi),"--frames","39","-o",str(path)],capture_output=True,text=True)
            self.assertEqual(run.returncode,0,run.stderr)
            html=path.read_text(encoding="utf-8")
            self.assertNotIn('src="core.js"',html);self.assertNotIn('src="editor.js"',html)
            initial=json.loads(base64.b64decode(re.search(r'INITIAL_B64="([^"]+)"',html).group(1)))
            self.assertEqual(initial["frames"],39);self.assertEqual(bytes(initial["bytes"]),read_mi(mi))

if __name__=="__main__":unittest.main()
