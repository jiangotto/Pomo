/* Pomo 4096x8 MI layout. */
"use strict";
const Waveform = (() => {
  function integer(value, low, high, name) {
    if ((typeof value!=="number" && typeof value!=="string") || String(value).trim()==="" ||
        !Number.isInteger(Number(value)) || Number(value)<low || Number(value)>high)
      throw Error(`${name}必须是 ${low}～${high} 的整数`);
    return Number(value);
  }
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
  return {integer,hex,address,drive,image,parseMI,encodeMI,setDrive};
})();
if(typeof module!=="undefined")module.exports=Waveform;
