"""Export pinned MindReset static and runtime tables to Pomo 4096x8 MI.

Requires GCC. Upstream C is compiled and run unchanged; tiny host-only type
declarations replace ESP-IDF headers. No display firmware is modified.
"""
from pathlib import Path
import sys, subprocess, hashlib, json, shutil

HERE = Path(__file__).resolve().parent
ROOT = next(p for p in HERE.parents if (p / '.git').exists())
BUILD = ROOT / '.mipi-research/mindreset_waveforms/export'
BUILD.mkdir(parents=True, exist_ok=True)
sys.path.insert(0, str(HERE.parents[1]))
from epdiy_to_mi import convert_to_caster, write_mi, write_csv, read_mi

types = '''#pragma once
#include <stdint.h>
#include <stddef.h>
typedef struct { int phases; const int *phase_times; const uint8_t *luts; } EpdWaveformPhases;
typedef struct { int type; int temp_ranges; const EpdWaveformPhases **range_data; } EpdWaveformMode;
typedef struct { int min; int max; } EpdWaveformTempInterval;
typedef struct { int num_modes; int num_temp_ranges; const EpdWaveformMode **mode_data; const EpdWaveformTempInterval *temp_intervals; } EpdWaveform;
'''
(BUILD / 'epd_waveform.h').write_text(types)
for name in ('epd_internals.h', 'epdiy.h'):
    (BUILD / name).write_text('#include "epd_waveform.h"\n')
src = HERE / 'upstream'
program = '''#include <stdio.h>
#include "e0470_epaper_waveform.c"
static void dump(const char *name, const EpdWaveformPhases *p) {
 printf("%s %d\\n", name, p->phases);
 for(int i=0;i<p->phases*64;i++) printf("%02x",p->luts[i]);
 printf("\\n");
}
static void family(const char *name, const EpdWaveform *w) {
 const char *names[] = {"du", "gc16", "gl16"};
 int modes[] = {1,2,5};
 for(int i=0;i<3;i++) {
  const EpdWaveformPhases *p=e0470_waveform_phases(w,modes[i]);
  if(p) {char path[100];sprintf(path,"%s/%s",name,names[i]);dump(path,p);}
 }
}
int main(void) {
 e0470_waveform_init();
 dump("raw/du",&e0470_full_du_phases);
 dump("raw/gc16",&e0470_full_gc16_phases);
 dump("raw/gl16",&e0470_full_gl16_phases);
 dump("raw/gray8_gc16",&e0470_gray8_gc16_phases);
 dump("raw/gray8_gl16",&e0470_gray8_gl16_phases);
 family("full",&E0470_FULL_WAVEFORM);
 family("default",&E0470_WAVEFORM);
 family("gray8",&E0470_GRAY8_WAVEFORM);
 family("follow",&E0470_FOLLOW_WAVEFORM);
 return 0;
}
'''
(BUILD / 'export.c').write_text(program)
gcc = shutil.which('gcc')
if not gcc: raise SystemExit('GCC is required')
exe = BUILD / 'export.exe'
subprocess.run([gcc,'-std=c99','-O2','-I'+str(BUILD),'-I'+str(src),
 '-I'+str(src/'include'),'-I'+str(src/'waveforms'),str(BUILD/'export.c'),
 str(src/'e0470_waveform_trim.c'),'-o',str(exe)],check=True)
lines = subprocess.check_output([str(exe)],text=True).splitlines()
manifest = json.loads((HERE/'source_manifest.json').read_text())
for rel, info in manifest['files'].items():
    assert hashlib.sha256((src/rel).read_bytes()).hexdigest()==info['sha256'], rel
results = []
for i in range(0,len(lines),2):
    name,n = lines[i].split(); n=int(n); data=bytes.fromhex(lines[i+1])
    assert len(data)==n*64 and n<=64
    dest=HERE/name; dest.parent.mkdir(parents=True,exist_ok=True)
    bram=convert_to_caster(data,n)
    write_mi(bram,str(dest.with_suffix('.mi')),f'MindReset E0470A01 {name}; {n} phases')
    write_csv(bram,str(dest.with_suffix('.csv')),n)
    actual=read_mi(dest.with_suffix('.mi')); assert len(actual)==4096
    # Independently decode every source/target/phase from the serialized MI.
    for f in range(64):
      for t in range(16):
       for s in range(16):
        expected=((data[f*64+t*4+s//4]>>(6-2*(s%4)))&3) if f<n else 0
        if expected==3: expected=0
        observed=(actual[f*64+t*4+s//4]>>(2*(s%4)))&3
        assert observed==expected,(name,f,t,s)
    results.append({'name':name,'phases':n,'checked_actions':64*256,
      'mi_sha256':hashlib.sha256(dest.with_suffix('.mi').read_bytes()).hexdigest()})
    print(name,n,'phases: PASS')
(HERE/'conversion_manifest.json').write_text(json.dumps({'upstream_commit':manifest['commit'],
 'verification':'all 64x16x16 actions matched, including zero padding',
 'tables':results},indent=2),encoding='utf-8')
