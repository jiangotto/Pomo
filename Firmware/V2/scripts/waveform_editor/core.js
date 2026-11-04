/* Pomo 4096x8 MI layout and RK3506 panel-init-sequence. */
"use strict";
const Waveform = (() => {
  function integer(value, low, high, name) {
    if ((typeof value!=="number" && typeof value!=="string") || String(value).trim()==="" ||
        !Number.isInteger(Number(value)) || Number(value)<low || Number(value)>high)
      throw Error(`${name}必须是 ${low}～${high} 的整数`);
    return Number(value);
  }
  const frames = n => integer(n,1,64,"播放帧数");
  const hex = n => n.toString(16).padStart(2,"0");
  const address = (phase,target,source) => phase*64+target*4+(source>>2);
  const drive = (data,phase,target,source) => (data[address(phase,target,source)]>>(2*(source&3)))&3;
  function image(data) {
    if (!data || data.length!==4096) throw Error("MI 必须包含完整的 4096 字节");
    return Uint8Array.from(data,v=>integer(v,0,255,"字节"));
  }
  function parseMI(text) {
    const header={}, bytes=[];
    for (let line of text.replace(/^\uFEFF/,"").split(/\r?\n/)) {
      line=line.trim();
      if (line.startsWith("#")) {
        const m=line.match(/^#\s*(\w+)\s*=\s*(.*?)\s*$/);
        if(m) header[m[1]]=m[2];
        continue;
      }
      line=line.split("//")[0].trim();
      if(!line)continue;
      if(!/^[0-9a-f]{1,2}$/i.test(line))throw Error("MI 每行应为一个十六进制字节");
      bytes.push(parseInt(line,16));
    }
    if(header.File_format!=="Hex" || header.Address_depth!=="4096" || header.Data_width!=="8")
      throw Error("需要 4096×8 的 Hex MI 文件，请检查文件头");
    return image(bytes);
  }
  function encodeMI(data) {
    return "#File_format=Hex\n#Address_depth=4096\n#Data_width=8\n"+Array.from(image(data),hex).join("\n")+"\n";
  }
  function setDrive(data,phase,target,source,value) {
    integer(phase,0,63,"帧");integer(target,0,15,"目标灰度");integer(source,0,15,"源灰度");integer(value,0,3,"驱动码");
    const a=address(phase,target,source), shift=2*(source&3);
    data[a]=(data[a]&~(3<<shift))|(value<<shift);
  }
  function packets(data,n,delayMs=10) {
    data=image(data);n=frames(n);delayMs=integer(delayMs,0,255,"数据包后延迟");
    const rows=[[0x23,50,2,0x60,0xa6],[0x23,10,2,0x61,n]];
    for(let i=0;i<4096;i+=16) {
      const payload=[];
      for(const v of data.slice(i,i+16))payload.push(v,v,v,v);
      rows.push([0x29,delayMs,64,...payload]);
    }
    rows.push([0x23,50,2,0x63,0]);
    return rows;
  }
  function encodeDTS(data,n,delayMs=10) {
    n=frames(n);
    return `// Pomo RK3506 LP startup LUT: ${n} frames, 4096 MI bytes.\n`+
      "// Put this property inside the existing panel node; replace its old init sequence.\n"+
      "// Rockchip panel-simple-dsi format: DT, delay(ms), payload length, payload.\n"+
      "// Send during LP initialization before video; preserve the existing video timing and dsi,flags.\n"+
      "// Upload and commit only; this sequence does not select a display mode.\n"+
      "panel-init-sequence = [\n"+
      packets(data,n,delayMs).map(r=>"    "+r.map(hex).join(" ")).join("\n")+"\n];\n";
  }
  return {integer,frames,hex,address,drive,image,parseMI,encodeMI,setDrive,packets,encodeDTS};
})();
if(typeof module!=="undefined")module.exports=Waveform;
