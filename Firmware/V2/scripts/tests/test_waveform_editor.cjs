/* Run with Playwright on NODE_PATH; the browser file pickers are mocked. */
const {chromium}=require('playwright');
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {pathToFileURL}=require('node:url');
const W=require('../waveform_editor/core.js');
const original=Uint8Array.from({length:4096},(_,i)=>(i*73+Math.floor(i/9))&255);
const url=pathToFileURL(path.resolve(__dirname,'../waveform_editor/index.html')).href;
const out=path.resolve(__dirname,'../../../../tmp');
(async()=>{
 const browser=await chromium.launch({headless:true,channel:process.env.PLAYWRIGHT_CHANNEL||'msedge'});
 try{
  const page=await browser.newPage({viewport:{width:1440,height:1000}}),errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  await page.addInitScript(({mi})=>{
   window.__files={original:{name:'original.mi',text:mi},saved:[],pickCount:0};
   const handle=f=>({name:f.name,getFile:async()=>new File([f.text],f.name),createWritable:async()=>{
    let value='';return {write:async text=>{if(window.__failWrite)throw Error('模拟写入失败');value=text;},close:async()=>{f.text=value;}};
   }});
   window.showOpenFilePicker=async()=>{if(window.__cancelOpen)throw new DOMException('cancel','AbortError');return [handle(window.__files.original)];};
   window.showSaveFilePicker=async options=>{
    window.__files.pickCount++;
    if(window.__cancelSave)throw new DOMException('cancel','AbortError');
    const f={name:options.suggestedName.endsWith('.dts')?options.suggestedName:window.__files.saved.length===0?'new.mi':'copy.mi',text:''};
    window.__files.saved.push(f);return handle(f);
   };
  },{mi:W.encodeMI(original)});
  await page.goto(url);
  assert.equal(await page.locator('#dts').isDisabled(),true);
  assert.equal(await page.locator('nav, #format, #platform, #transport').count(),0);
  await page.locator('#new').click();
  assert.equal(await page.locator('tbody tr').count(),256);
  assert.equal(await page.locator('tbody td').count(),16384);
  assert.equal(await page.locator('#c-255-63').innerText(),'11');
  await page.locator('#c-0-0').click();await page.locator('[data-drive="0"]').click();
  assert.equal(await page.locator('#c-0-0').innerText(),'00');
  assert.equal(await page.locator('#c-16-0').innerText(),'11');
  await page.locator('#undo').click();assert.equal(await page.locator('#c-0-0').innerText(),'11');
  await page.locator('#redo').click();assert.equal(await page.locator('#c-0-0').innerText(),'00');
  await page.locator('#c-0-0').click();await page.locator('#c-16-1').click({modifiers:['Shift']});
  await page.locator('[data-drive="2"]').click();
  assert.equal(await page.locator('#c-16-1').innerText(),'10');
  await page.locator('#save').click();
  assert.equal(await page.locator('#fileName').innerText(),'new.mi');
  assert.equal(await page.locator('#dirty').innerText(),'');
  let text=await page.evaluate(()=>__files.saved[0].text),data=W.parseMI(text);
  assert.equal(W.drive(data,0,0,0),2);assert.equal(W.drive(data,1,0,1),2);
  assert.equal(W.drive(data,2,0,0),3);assert.equal(W.drive(data,0,1,1),3);
  // Same-byte multi-cell editing must be one undoable operation.
  await page.locator('#undo').click();assert.match(await page.locator('#dirty').innerText(),/未保存/);
  await page.locator('#redo').click();assert.equal(await page.locator('#dirty').innerText(),'');
  await page.locator('#c-255-63').scrollIntoViewIfNeeded();await page.locator('#c-255-63').click();
  await page.locator('[data-drive="0"]').click();await page.locator('#save').click();
  assert.equal(await page.evaluate(()=>__files.pickCount),1);
  text=await page.evaluate(()=>__files.saved[0].text);data=W.parseMI(text);assert.equal(data[4095],63);
  await page.locator('#saveAs').click();assert.equal(await page.locator('#fileName').innerText(),'copy.mi');
  const firstCopy=await page.evaluate(()=>__files.saved[0].text);
  await page.locator('[data-drive="1"]').click();await page.locator('#save').click();
  assert.equal(await page.evaluate(()=>__files.saved[0].text),firstCopy);
  assert.equal(W.parseMI(await page.evaluate(()=>__files.saved[1].text))[4095],127);
  // Opening an existing MI uses its own handle for Save, not another download.
  await page.locator('#open').click();assert.equal(await page.locator('#fileName').innerText(),'original.mi');
  assert.equal(await page.locator('#frames').inputValue(),'');
  await page.locator('#dts').click();assert.match(await page.locator('#error').innerText(),/播放帧数/);
  await page.locator('#c-0-0').click();await page.locator('[data-drive="3"]').click();
  await page.locator('#save').click();
  const expected=original.slice();W.setDrive(expected,0,0,0,3);
  assert.deepEqual(W.parseMI(await page.evaluate(()=>__files.original.text)),expected);
  await page.locator('#undo').click();assert.match(await page.locator('#dirty').innerText(),/未保存/);
  await page.locator('#redo').click();assert.equal(await page.locator('#dirty').innerText(),'');
  await page.locator('#frames').fill('30');await page.locator('#dts').click();
  assert.equal(await page.evaluate(()=>__files.saved.at(-1).text),W.encodeDTS(expected,30));
  await page.locator('#packetDelay').fill('25');await page.locator('#dts').click();
  assert.equal(await page.evaluate(()=>__files.saved.at(-1).text),W.encodeDTS(expected,30,25));
  await page.locator('#packetDelay').fill('256');await page.locator('#dts').click();
  assert.match(await page.locator('#error').innerText(),/数据包后延迟/);
  await page.locator('#packetDelay').fill('10');
  // Failed writes cannot mark edits as saved; cancelling keeps the document.
  await page.locator('[data-drive="1"]').click();await page.evaluate(()=>window.__failWrite=true);
  await page.locator('#save').click();assert.match(await page.locator('#error').innerText(),/写入失败/);
  assert.match(await page.locator('#dirty').innerText(),/未保存/);
  page.once('dialog',d=>d.dismiss());await page.locator('#new').click();
  assert.equal(await page.locator('#fileName').innerText(),'original.mi');
  await page.evaluate(()=>window.__failWrite=false);await page.locator('#save').click();
  await page.evaluate(()=>window.__cancelOpen=true);await page.locator('#open').click();
  assert.equal(await page.locator('#fileName').innerText(),'original.mi');
  await page.evaluate(()=>{window.__cancelOpen=false;window.__files.original.text='bad MI';});
  await page.locator('#open').click();assert.match(await page.locator('#error').innerText(),/MI/);
  assert.equal(await page.locator('tbody td').count(),16384);
  await page.locator('#frames').fill('30');
  await page.locator('#grid').evaluate(e=>{e.scrollTop=0;e.scrollLeft=0;});
  await page.screenshot({path:path.join(out,'mi-waveform-editor.png'),fullPage:true});
  await page.setViewportSize({width:390,height:844});
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>innerWidth),false);
  await page.screenshot({path:path.join(out,'mi-waveform-editor-mobile.png'),fullPage:true});
  assert.deepEqual(errors,[]);
  // Browsers without file handles must still download edited, valid MI.
  const fallback=await browser.newPage();
  await fallback.addInitScript(()=>{window.showOpenFilePicker=undefined;window.showSaveFilePicker=undefined;});
  await fallback.goto(url);
  await fallback.locator('#file').setInputFiles({name:'fallback.mi',mimeType:'text/plain',buffer:Buffer.from(W.encodeMI(original))});
  await fallback.locator('#c-0-0').click();await fallback.locator('[data-drive="3"]').click();
  const downloadPromise=fallback.waitForEvent('download');await fallback.locator('#save').click();
  const dl=await downloadPromise;assert.equal(dl.suggestedFilename(),'fallback.mi');
  assert.deepEqual(W.parseMI(fs.readFileSync(await dl.path(),'utf8')),expected);
  assert.match(await fallback.locator('#status').innerText(),/不能直接覆盖/);
  console.log('PASS: new/open/edit/range/undo/redo/save/save-as/DTS/cancel/write-error/download/mobile');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1);});
