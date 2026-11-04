/* Offline MI editor. File access uses a browser-granted handle when available. */
"use strict";
(() => {
 const $=id=>document.getElementById(id), codes=["00","01","10","11"];
 const meanings=["公共电压","负压 / 驱黑","正压 / 驱白","高阻 Hi-Z"];
 let data=null,saved=null,fileHandle=null,name="untitled.mi",dirty=false,busy=false;
 let anchor={row:0,phase:0},extent={row:0,phase:0},dragging=false;
 let undo=[],redo=[];
 const cell=(row,p)=>$("c-"+row+"-"+p);
 const source=row=>Math.floor(row/16),target=row=>row%16;
 const message=text=>$("status").textContent=text;
 function update() {
   dirty=!!data && (!saved || data.some((v,i)=>v!==saved[i]));
   $("fileName").textContent=data?name:"未打开文件";
   $("dirty").textContent=dirty?"● 未保存":"";
   document.title=(dirty?"* ":"")+(data?name+" · ":"")+"MI 波形编辑器";
   for(const id of ["save","saveAs","dts","frames","packetDelay"])$(id).disabled=!data||busy;
   for(const b of document.querySelectorAll("[data-drive]"))b.disabled=!data||busy;
   $("undo").disabled=busy||!undo.length;$("redo").disabled=busy||!redo.length;
   $("new").disabled=busy;$("open").disabled=busy;
 }
 function bounds() {return {r0:Math.min(anchor.row,extent.row),r1:Math.max(anchor.row,extent.row),p0:Math.min(anchor.phase,extent.phase),p1:Math.max(anchor.phase,extent.phase)};}
 function select() {
   if(!data)return;
   for(const c of $("grid").querySelectorAll(".selected,.anchor"))c.classList.remove("selected","anchor");
   const {r0,r1,p0,p1}=bounds();
   for(let r=r0;r<=r1;r++)for(let p=p0;p<=p1;p++)cell(r,p).classList.add("selected");
   cell(anchor.row,anchor.phase).classList.add("anchor");
   const n=(r1-r0+1)*(p1-p0+1),v=Waveform.drive(data,anchor.phase,target(anchor.row),source(anchor.row));
   $("selection").textContent=n===1?`${source(anchor.row)} → ${target(anchor.row)} · 第 ${anchor.phase+1} 帧 · ${codes[v]} ${meanings[v]}`:`已选 ${n} 格 · 第 ${p0+1}～${p1+1} 帧`;
   for(const b of document.querySelectorAll("[data-drive]"))b.setAttribute("aria-pressed",String(n===1 && +b.dataset.drive===v));
 }
 function playback() {
   const value=$("frames").value;
   let n=null;try{if(value!=="")n=Waveform.frames(value);}catch(e){$("error").textContent=e.message;}
   for(const c of $("grid").querySelectorAll("[data-phase]"))c.classList.toggle("outside",n!==null && +c.dataset.phase>=n);
 }
 function table() {
   const html=['<table aria-label="源灰度到目标灰度的完整波形"><thead><tr><th>源 → 目标 / 帧</th>'];
   for(let p=0;p<64;p++)html.push(`<th data-phase="${p}">${p+1}</th>`);
   html.push('</tr></thead><tbody>');
   for(let r=0;r<256;r++) {
     html.push(`<tr${r%16===0?' class="source-start"':''}><th>${source(r)} → ${target(r)}</th>`);
     for(let p=0;p<64;p++) {
       const v=Waveform.drive(data,p,target(r),source(r));
       html.push(`<td id="c-${r}-${p}" data-row="${r}" data-phase="${p}" data-code="${v}" title="${source(r)} → ${target(r)} · 第 ${p+1} 帧 · ${codes[v]} ${meanings[v]}">${codes[v]}</td>`);
     }
     html.push('</tr>');
   }
   html.push('</tbody></table>');$("grid").innerHTML=html.join("");playback();select();
 }
 function repaint(changes) {
   for(const [a] of changes) {
     const p=a>>6,t=(a>>2)&15,s0=(a&3)*4;
     for(let s=s0;s<s0+4;s++) {
       const c=cell(s*16+t,p),v=Waveform.drive(data,p,t,s);
       c.dataset.code=v;c.textContent=codes[v];c.title=`${s} → ${t} · 第 ${p+1} 帧 · ${codes[v]} ${meanings[v]}`;
     }
   }
   select();update();
 }
 function apply(value) {
   if(!data||busy)return;
   const before=new Map(),{r0,r1,p0,p1}=bounds();
   for(let r=r0;r<=r1;r++)for(let p=p0;p<=p1;p++) {
     const a=Waveform.address(p,target(r),source(r));if(!before.has(a))before.set(a,data[a]);
     Waveform.setDrive(data,p,target(r),source(r),value);
   }
   const changes=Array.from(before,([a,v])=>[a,v,data[a]]).filter(c=>c[1]!==c[2]);
   if(!changes.length)return;
   undo.push(changes);if(undo.length>100)undo.shift();redo=[];repaint(changes);message(`已修改 ${changes.length} 个存储字节。`);
 }
 function history(back) {
   const from=back?undo:redo,to=back?redo:undo;if(!from.length||busy)return;
   const changes=from.pop();for(const [a,old,next]of changes)data[a]=back?old:next;
   to.push(changes);repaint(changes);message(back?"已撤销。":"已重做。");
 }
 function discard() {return !dirty||window.confirm("当前 MI 尚未保存，继续将丢弃这些修改。是否继续？");}
 function load(bytes,filename,handle=null,n=null,isNew=false) {
   data=Waveform.image(bytes);saved=isNew?null:data.slice();name=filename;fileHandle=handle;
   undo=[];redo=[];anchor={row:0,phase:0};extent={...anchor};$("frames").value=n??"";
   $("error").textContent="";table();update();
   message(isNew?"新建波形：全部 64 帧均为 11 高阻，可直接编辑。":"已打开完整 MI；导出 DTS 前请填写播放帧数。");
 }
 async function action(fn) {
   if(busy)return;$("error").textContent="";
   try{busy=true;update();await fn();}catch(e){if(e.name!=="AbortError")$("error").textContent=e.message;}
   finally{busy=false;update();}
 }
 async function open() {
   if(!discard())return;
   if(window.showOpenFilePicker) {
     const [h]=await window.showOpenFilePicker({multiple:false,types:[{description:"Gowin MI 波形",accept:{"text/plain":[".mi"]}}]});
     const f=await h.getFile(),bytes=Waveform.parseMI(await f.text());load(bytes,f.name,h);
   }else{$("file").value="";$("file").click();}
 }
 function download(text,filename) {
   const url=URL.createObjectURL(new Blob([text],{type:"text/plain;charset=utf-8"}));
   const a=document.createElement("a");a.href=url;a.download=filename;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
 }
 async function save(asNew) {
   const snapshot=data.slice(),text=Waveform.encodeMI(snapshot);
   let h=asNew?null:fileHandle;
   if(!h && window.showSaveFilePicker)h=await window.showSaveFilePicker({suggestedName:name,types:[{description:"Gowin MI 波形",accept:{"text/plain":[".mi"]}}]});
   if(h) {
     const writable=await h.createWritable();await writable.write(text);await writable.close();
     fileHandle=h;name=h.name;saved=snapshot;message("已保存 "+name+"。");
   }else {
     download(text,name);fileHandle=null;saved=snapshot;
     message("已下载 MI。此浏览器不能直接覆盖原文件，请在下载对话框选择保存位置。");
   }
   update();
 }
 async function exportDTS() {
   const n=Waveform.frames($("frames").value),delay=Waveform.integer($("packetDelay").value,0,255,"数据包后延迟"),text=Waveform.encodeDTS(data,n,delay),filename=name.replace(/\.mi$/i,"")+"-init.dts";
   if(window.showSaveFilePicker) {
     const h=await window.showSaveFilePicker({suggestedName:filename,types:[{description:"RK3506 初始化 DTS 片段",accept:{"text/plain":[".dts"]}}]});
     const w=await h.createWritable();await w.write(text);await w.close();
   }else download(text,filename);
   message(`已导出 ${n} 帧 LP 初始化 DTS；仅上传并提交波形，不切换显示模式。`);
 }
 $("new").onclick=()=>{if(!busy&&discard())load(new Uint8Array(4096).fill(255),"untitled.mi",null,1,true);};
 $("open").onclick=()=>action(open);
 $("file").onchange=()=>action(async()=>{const f=$("file").files[0];if(f)load(Waveform.parseMI(await f.text()),f.name);});
 $("save").onclick=()=>action(()=>save(false));$("saveAs").onclick=()=>action(()=>save(true));
 $("dts").onclick=()=>action(exportDTS);$("undo").onclick=()=>history(true);$("redo").onclick=()=>history(false);
 $("packetDelay").oninput=()=>{
   $("error").textContent="";
   try{const delay=Waveform.integer($("packetDelay").value,0,255,"数据包后延迟");$("delayHelp").textContent=`数据包累计等待约 ${(delay*256/1000).toFixed(2)} 秒。`;}
   catch(e){$("delayHelp").textContent="";$("error").textContent=e.message;}
 };
 $("frames").oninput=()=>{$("error").textContent="";playback();};
 for(const b of document.querySelectorAll("[data-drive]"))b.onclick=()=>apply(+b.dataset.drive);
 $("grid").onpointerdown=e=>{
   const c=e.target.closest("td[data-row]");if(!c||!data||busy||e.button!==0)return;
   e.preventDefault();$("grid").focus({preventScroll:true});const pos={row:+c.dataset.row,phase:+c.dataset.phase};
   if(!e.shiftKey)anchor=pos;extent=pos;dragging=true;select();
 };
 $("grid").onpointerover=e=>{const c=e.target.closest("td[data-row]");if(dragging&&e.buttons===1&&c){extent={row:+c.dataset.row,phase:+c.dataset.phase};select();}};
 window.addEventListener("pointerup",()=>{dragging=false;});window.addEventListener("blur",()=>{dragging=false;});
 window.addEventListener("keydown",e=>{
   const mod=e.ctrlKey||e.metaKey;
   if(mod&&e.key.toLowerCase()==="s"&&data){e.preventDefault();action(()=>save(e.shiftKey));return;}
   if(e.target.matches("input,textarea,select")||busy)return;
   if(mod&&e.key.toLowerCase()==="z"){e.preventDefault();history(!e.shiftKey);return;}
   if(mod&&e.key.toLowerCase()==="y"){e.preventDefault();history(false);return;}
   if(!data||mod||e.altKey)return;
   if(/^[0-3]$/.test(e.key)){e.preventDefault();apply(+e.key);return;}
   const delta={ArrowLeft:[0,-1],ArrowRight:[0,1],ArrowUp:[-1,0],ArrowDown:[1,0]}[e.key];
   if(delta){e.preventDefault();extent={row:Math.max(0,Math.min(255,extent.row+delta[0])),phase:Math.max(0,Math.min(63,extent.phase+delta[1]))};if(!e.shiftKey)anchor={...extent};select();cell(extent.row,extent.phase).scrollIntoView({block:"nearest",inline:"nearest"});}
 });
 window.addEventListener("beforeunload",e=>{if(dirty){e.preventDefault();e.returnValue="";}});
 update();
 if(window.INITIAL_B64)try{const initial=JSON.parse(atob(window.INITIAL_B64));if(initial)load(initial.bytes,initial.name,null,initial.frames);}catch(e){$("error").textContent=e.message;}
})();
