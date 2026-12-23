// Real production UI + isolated HTTP service. Fake HID and generated works only.
import {spawn} from 'node:child_process';
import {mkdtemp,mkdir,readFile,writeFile,rm} from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import {fileURLToPath} from 'node:url';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {FEATURE_IDS} from '../shared/sidebar-features.mjs';
import {getLayoutForModel} from '../shared/layout.mjs';
import {createPresets,lightingPresetKind} from '../shared/presets.mjs';
import {fakeService} from '../tests/helpers/fake-service.mjs';
import {initialSession,demoEvents} from '../ui/src/music/model.ts';

const root=fileURLToPath(new URL('../',import.meta.url));
const output=process.argv[2]??await mkdtemp(path.join(os.tmpdir(),'nuphylab-feature-browser-'));
await mkdir(output,{recursive:true});
const dir=await mkdtemp(path.join(os.tmpdir(),'nuphylab-feature-isolated-'));
const cleanup=[],checks=[],exceptions=[];let chrome,ws,send;
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function until(read,check,label){for(let n=0;n<160;n++){const value=await read();if(check(value))return value;await delay(50);}throw Error('Timed out: '+label);}
try {
 const service=await fakeService({after:fn=>cleanup.push(fn)},{freshLibrary:true,storedSettings:{language:'zh-CN'},firmwareVersion:'1.0.23.6',latestFirmware:'1.0.23.6',firmwareOffline:true},{environment:{PATH:'/usr/bin:/bin:/usr/sbin:/sbin',HOME:dir,TMPDIR:dir},uiDir:process.argv[3]??path.join(root,'ui/dist')});
 const musicRequest=async(suffix,method='GET',value)=>{const response=await fetch(new URL('/api/music/'+suffix,service.url),{method,headers:{'X-Air-Token':service.token,'Content-Type':'application/json'},...(value?{body:JSON.stringify(value)}:{})});const data=await response.json();assert(data.ok,JSON.stringify(data));return data;};
 const original={...initialSession(),projectId:randomUUID(),name:'Morning Notes',events:demoEvents()};
 await musicRequest('session','POST',original);
 await musicRequest('works','POST',{...initialSession(),projectId:randomUUID(),name:'Quiet Rhythm',drumEnabled:true});
 assert((await service.command({op:'saveScene',scene:{name:'Evening Glow',colors:Array(84).fill('#88aacc'),animation:{effect:'static',direction:'right',speed:4,loop:true}}})).ok);
 const catalog=createPresets(getLayoutForModel('air75-v3'));
 for(const [name,source] of [['Saved echoes',catalog.find(p=>p.trigger?.effect==='echo-rings')],['Saved bass',catalog.find(p=>p.audio?.effect==='bass-iris')]]){
   const {colors,animation,trigger,audio}=source;
   assert((await service.command({op:'saveScene',scene:{name,colors,animation,trigger,audio}})).ok);
 }
 const profile=path.join(dir,'chrome');await mkdir(profile);
 chrome=spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',['--headless=new','--remote-debugging-port=0','--user-data-dir='+profile,'--no-first-run','--no-default-browser-check','--disable-background-networking','--disable-component-update','--disable-gpu','--mute-audio','about:blank'],{stdio:'ignore'});
 const port=await until(()=>readFile(path.join(profile,'DevToolsActivePort'),'utf8').catch(()=>''),text=>text.includes('\n'),'Chrome port');
 const target=await(await fetch('http://127.0.0.1:'+port.split('\n')[0]+'/json/new?about:blank',{method:'PUT'})).json();
 ws=new WebSocket(target.webSocketDebuggerUrl);await new Promise((resolve,reject)=>{ws.onopen=resolve;ws.onerror=reject;});let seq=0;const pending=new Map();
 ws.onmessage=event=>{const msg=JSON.parse(event.data);if(msg.id){const job=pending.get(msg.id);pending.delete(msg.id);msg.error?job.reject(Error(JSON.stringify(msg.error))):job.resolve(msg.result);}else if(msg.method==='Runtime.exceptionThrown')exceptions.push(msg.params.exceptionDetails);};
 send=(method,params={})=>new Promise((resolve,reject)=>{const id=++seq;pending.set(id,{resolve,reject});ws.send(JSON.stringify({id,method,params}));});
 const evaluate=async expression=>{const result=await send('Runtime.evaluate',{expression,awaitPromise:true,returnByValue:true});if(result.exceptionDetails)throw Error(result.exceptionDetails.text+': '+result.exceptionDetails.exception?.description);return result.result?.value;};
 const click=async(label,scope='document')=>{await until(()=>evaluate(`Array.from(${scope}.querySelectorAll('button')).some(b=>b.getClientRects().length && !b.disabled && (b.textContent.trim()===${JSON.stringify(label)} || b.getAttribute('aria-label')===${JSON.stringify(label)}))`),Boolean,'button '+label);const point=await until(()=>evaluate(`(()=>{const b=Array.from(${scope}.querySelectorAll('button')).find(b=>b.getClientRects().length && !b.disabled && (b.textContent.trim()===${JSON.stringify(label)} || b.getAttribute('aria-label')===${JSON.stringify(label)}));b.scrollIntoView({block:'center'});const r=b.getBoundingClientRect();const x=r.x+r.width/2,y=r.y+r.height/2;if(!b.contains(document.elementFromPoint(x,y)))return null;return {x,y};})()`),Boolean,'uncovered '+label);await send('Input.dispatchMouseEvent',{type:'mousePressed',button:'left',clickCount:1,...point});await send('Input.dispatchMouseEvent',{type:'mouseReleased',button:'left',clickCount:1,...point});};
 const page=expected=>until(()=>evaluate(`document.querySelector('.app-shell')?.dataset.page`),v=>v===expected,'page '+expected);
 const settle=()=>delay(180);
 const shot=async name=>{await settle();const value=await send('Page.captureScreenshot',{format:'png',captureBeyondViewport:false});await writeFile(path.join(output,name+'.png'),Buffer.from(value.data,'base64'));};
 await send('Page.enable');await send('Runtime.enable');const downloads=path.join(dir,'downloads');await mkdir(downloads);await send('Page.setDownloadBehavior',{behavior:'allow',downloadPath:downloads});await send('Emulation.setDeviceMetricsOverride',{width:1120,height:820,deviceScaleFactor:1,mobile:false});await send('Page.navigate',{url:service.url});await page('studio');await click('稍后');
 const sidebarNames = await until(
   () => evaluate("Array.from(document.querySelectorAll('.feature-sidebar-nav button'), b => b.getAttribute('aria-label'))"),
   names => names.length === 4, 'fresh sidebar'
 );
 assert.deepEqual(sidebarNames, ['灯光创作','键盘搭子','AI 助手','作品库']);
 // Check the window surfaces, not the colour wheel or the user's artwork.
 const checkSurfaces = async () => {
   const colors = await evaluate(`['.app-shell', '.sidebar', '.app-shell main'].map(selector => {
     const node = document.querySelector(selector);
     const images = [null, '::before', '::after'].map(part => getComputedStyle(node, part).backgroundImage);
     return [getComputedStyle(node).backgroundColor, ...images.filter(image => image !== 'none')];
   })`);
   assert.deepEqual(colors, [['rgb(255, 255, 255)'], ['rgb(245, 245, 247)'], ['rgb(255, 255, 255)']]);
 };
 await checkSurfaces();
 // Losing the glass layer must never replace a button, intercept its hit area,
 // or change a draft. This run deliberately allows a software-only browser.
 const hitTest = () => evaluate(`(() => {
   const b = document.querySelector('.v7-keyboard-action button[data-optic="action"]');
   const bead = b?.querySelector('[data-glass-drop]');
   if (!bead || bead.getAttribute('aria-hidden') !== 'true') return false;
   return [b.querySelector('.lab-action-label'), bead].every(part => {
     const box = part.getBoundingClientRect();
     return box.width > 0 && document.elementFromPoint(box.x + box.width/2, box.y + box.height/2)?.closest('button') === b;
   });
 })()`);
 const keyColors = () => evaluate(`Array.from(document.querySelectorAll('.v5-keyboard .keyboard-matrix .key'),
   k => getComputedStyle(k).getPropertyValue('--key-color'))`);
 await until(hitTest, Boolean, 'label and bead share one playback button');
 const initialKeyColors = await keyColors();
 // Real pointer events cover capture, a synthesized click after dragging and
 // delayed confirmation. These run against the test service only.
 const center = (selector, i, ratio=.5) => evaluate(`(() => {
   const box = document.querySelectorAll('${selector}')[${i}].getBoundingClientRect();
   return {x:box.left + box.width * ${ratio}, y:box.top + box.height/2};
 })()`);
 const dragControl = async (from,to,held) => {
   const mouse=(type,point,buttons)=>send('Input.dispatchMouseEvent',
     {type,...point,buttons,button:'left',clickCount:type==='mouseMoved'?0:1});
   await mouse('mousePressed',from,1);
   try {
     for(const part of [.25,.5,.75,1])await mouse('mouseMoved',
       {x:from.x+(to.x-from.x)*part,y:from.y+(to.y-from.y)*part},1);
     await held();
   } finally { await mouse('mouseReleased',to,0); }
 };
 const toolAt=()=>evaluate("Array.from(document.querySelectorAll('.v5-tool-group button')).findIndex(b=>b.matches('.active,[aria-pressed=true]'))");
 const changeTool=async(from,to)=>{
   const at=i=>center('.v5-tool-group button',i);
   await dragControl(await at(from),await at(to),async()=>assert.equal(await toolAt(),from));
   await until(toolAt,i=>i===to,'drag selects the destination tool only on release');
 };
 await changeTool(0,2);
 const range='.studio-brightness input';
 const values=()=>evaluate("Array.from(document.querySelectorAll('.studio-brightness input'),e=>+e.value)");
 await evaluate("document.querySelector('.studio-brightness input').scrollIntoView({block:'center',behavior:'instant'})");
 await settle();
 const [work,keyboard]=await values();
 assert.equal(work,100);
 await dragControl(await center(range,0,.96),await center(range,0,.45),async()=>{
   const [live,output]=await values();
   assert(live>25 && live<65);
   assert.equal(output,keyboard);
 });
 await dragControl(await center(range,0,.45),await center(range,0,.99),async()=>{});
 await until(values,([v,output])=>v===work&&output===keyboard,'range round trip');
 await evaluate("document.querySelector('.v5-tool-group').scrollIntoView({block:'center',behavior:'instant'})");
 await settle();
 assert.deepEqual(await keyColors(),initialKeyColors);
 checks.push('Segmented tool selection commits on release and brightness changes stay independent');
 assert(initialKeyColors.length > 0 && initialKeyColors.some(Boolean));
 await send('Emulation.setEmulatedMedia',{features:[{name:'prefers-reduced-motion',value:'reduce'}]});
 await until(()=>evaluate("!document.querySelector('[data-glass-host] canvas')"),Boolean,'reduced motion');
 await changeTool(2,0);
 assert(await hitTest());
 assert.deepEqual(await keyColors(), initialKeyColors);
 await send('Emulation.setEmulatedMedia',{features:[]});
 checks.push('Play label and bead share one hit area with and without motion, retaining all draft colors');
 await click('侧边栏');
 await until(()=>evaluate("document.querySelector('.app-shell').dataset.sidebar"),v=>v==='icons','collapsed sidebar');
 assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('.feature-sidebar-nav button'), b=>b.getAttribute('aria-label'))"), sidebarNames);
 await checkSurfaces();
 checks.push('Expanded and compact windows keep a plain light sidebar and white workspace');
 await click('键盘搭子');await page('key-buddy');
 await click('侧边栏');
 await until(()=>evaluate("document.querySelector('.app-shell').dataset.sidebar"),v=>v==='full','expanded sidebar');
 checks.push('Collapsed navigation retains accessible names and opens the selected feature');
 checks.push('Four default entries appear in the requested order and Key Buddy opens');
 const collection=()=>evaluate("document.querySelector('.unified-source button[aria-pressed=true]')?.textContent.trim()");
 await click('作品库');await page('library');
 assert.equal(await collection(),'默认预设');
 assert.equal(await evaluate("document.querySelector('.unified-source button').textContent.trim()"),'默认预设');
 const assertNoWorkTotals=async()=>{
   const labels=await evaluate("document.querySelector('.unified-library').innerText");
   assert.doesNotMatch(labels,/[0-9]+ *(?:个作品|works?\b)/i);
 };
 const checkLibraryPositions = async (width,height) => {
   await send('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
   await settle();
   const positions=await evaluate(`(async()=>{
     const samples=[];
     const frame=()=>new Promise(requestAnimationFrame);
     for(const index of [0,1,2,0,1,0]){
       document.querySelectorAll('.unified-filter button')[index].click();
       for(let i=0;i<3;i++){
         await frame();
         const rect=selector=>document.querySelector(selector).getBoundingClientRect();
         const controls=document.querySelector('.unified-library-scopes');
         const collection=rect('.unified-source'), search=rect('.unified-search'), title=rect('.lab-page-header');
         const first=Array.from(document.querySelectorAll('.unified-work-grid article'))
           .find(item=>item.getClientRects().length).getBoundingClientRect();
         samples.push({
           coords:[search.left, search.top, search.width, collection.left, collection.top, first.left, first.top,
             title.left, title.top, window.scrollX, window.scrollY],
           noTotals:!document.querySelector('.library-work-count') && !/[0-9]+ *(?:个作品|works?)/i.test(controls.innerText),
           toolbar:rect('.unified-actions .primary').right<=rect('.unified-library').right+1 &&
             !document.querySelector('.unified-work-grid .lab-library-actions') && document.documentElement.scrollWidth<=innerWidth
         });
       }
     }
     return samples;
   })()`);
   for(const sample of positions){
     assert(sample.noTotals,'unexpected work count on a filter at '+width);
     assert(sample.toolbar,'work actions should fit inside the toolbar at '+width);
     assert.deepEqual(sample.coords,positions[0].coords,'library moved at '+width);
   }
   await assertNoWorkTotals();
   const geometry=await evaluate(`(async()=>{
     const frame=()=>new Promise(requestAnimationFrame);
     const header=document.querySelector('.lab-page-header');
     const top=()=>header.getBoundingClientRect().top;
     const first=()=>document.querySelector('.unified-work-grid article').getBoundingClientRect().top;
     const start=top(),initial=first();
     const toast=document.createElement('div');
     toast.className='overlay-toast';
     document.body.append(toast);await frame();
     const withToast=first();toast.remove();
     window.scrollTo(0,160);await frame();
     const scrolled=top(), offset=window.scrollY;
     window.scrollTo(0,0);await frame();
     return {start,initial,withToast,scrolled,offset};
   })()`);
   assert(geometry.offset>0,'expected a scrolling library at '+width);
   assert.equal(geometry.start,geometry.scrolled,'page header moved on scroll at '+width);
   assert.equal(geometry.initial,geometry.withToast,'toast displaced the library at '+width);
 };
 await checkLibraryPositions(720,520);
 await checkLibraryPositions(1080,720);
 await send('Emulation.setDeviceMetricsOverride',{width:1120,height:820,deviceScaleFactor:1,mobile:false});
 checks.push('Library search, collection and first result stay put between all work types. No work totals. Scrolling keeps the title visible and notifications do not move the grid.');
 for(const category of ['灯光','灯光','演奏','全部']){
   await click('我的作品');assert.equal(await collection(),'我的作品');await assertNoWorkTotals();
   await click(category,"document.querySelector('.unified-filter')");assert.equal(await collection(),'默认预设');
 }
 assert.equal(await evaluate("document.querySelector('.library-lighting-filters button[aria-pressed=true]')"),null);
 await click('全部灯效',"document.querySelector('.library-lighting-filters')");
 assert.equal(await evaluate("document.querySelector('.unified-filter button[aria-pressed=true]').textContent"),'灯光');
 assert.equal(await evaluate("Array.from(document.querySelectorAll('.unified-work-grid article')).filter(a=>a.getClientRects().length).length"),catalog.length);
 await click('全部',"document.querySelector('.unified-filter')");
 const labels={trigger:'按键触发',audio:'音乐律动',normal:'普通灯效'};
 const expectedSaved={trigger:'Saved echoes',audio:'Saved bass',normal:'Evening Glow'};
 const lightingCards=()=>evaluate("Array.from(document.querySelectorAll('.unified-work-grid article')).filter(a=>a.getClientRects().length).map(a=>a.querySelector('h3')?.textContent)");
 for(const [kind,label] of Object.entries(labels)){
   await click(label,"document.querySelector('.library-lighting-filters')");
   assert.equal(await evaluate("document.querySelector('.unified-filter button[aria-pressed=true]').textContent"),'灯光');
   const wanted=catalog.filter(p=>lightingPresetKind(p)===kind).map(p=>p.name);
   await until(lightingCards,names=>names.length===wanted.length,label+' presets');
   assert.deepEqual((await lightingCards()).sort(),wanted.sort());
   await assertNoWorkTotals();
   if(kind!=='normal')await shot('library-'+kind+'-zh');
   await click('我的作品');
   await until(lightingCards,names=>names.length===1&&names[0]===expectedSaved[kind],label+' saved');
   if(kind==='audio'){
     await click('打开作品 Saved bass');
     assert.match(await evaluate("document.querySelector('[role=dialog]').textContent"),/模拟节拍/);
     await click('关闭',"document.querySelector('[role=dialog]')");
   }
   await click('默认预设');
 }
 const setSearch=async text=>evaluate(`(()=>{const input=document.querySelector('.unified-search input');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(input,${JSON.stringify(text)});input.dispatchEvent(new Event('input',{bubbles:true}));})()`);
 await setSearch('不存在的灯效');await until(()=>evaluate("document.querySelector('.unified-empty h2')?.textContent"),label=>label==='没有找到匹配的作品','empty filtered library');
 await assertNoWorkTotals();
 await click('清除筛选');
 checks.push('Lighting kind and search filters work across both collections, with matching presets, saved audio previews and no music works leaking in');
 await click('全部灯效',"document.querySelector('.library-lighting-filters')");
 await until(lightingCards,names=>names.length===catalog.length,'all lighting presets');
 assert((await lightingCards()).includes('Bad Apple'));
 await click('按键触发',"document.querySelector('.library-lighting-filters')");
 const auroraCard = "Array.from(document.querySelectorAll('.lab-preset-library article')).find(article => article.querySelector('h3')?.textContent === '极光晕染')";
 const auroraLitKeys = () => evaluate(`(() => {
   const keys = (${auroraCard})?.querySelectorAll('.keyboard-matrix .key:not(.fixed-keycap)');
   return keys?.length ? Array.from(keys).filter(key => key.style.getPropertyValue('--key-color') !== '#000000').length : null;
 })()`);
 const auroraKey = code => `button[data-led="${getLayoutForModel('air75-v3').find(key => key.code === code).index}"]`;
 const auroraColor = code => evaluate(`(${auroraCard})?.querySelector(${JSON.stringify(auroraKey(code))})?.style.getPropertyValue('--key-color')`);
 const auroraLabel = code => evaluate(`(${auroraCard})?.querySelector(${JSON.stringify(auroraKey(code))})?.getAttribute('aria-label')`);
 const beforeAurora = await service.state();
 await until(auroraLitKeys, count => count > 0, 'Aurora Bloom thumbnail');
 const pointerKey = await until(() => auroraLabel('KeyD'), Boolean, 'Aurora D button');
 await click(pointerKey, `(${auroraCard})`);
 await until(() => auroraColor('KeyD'), color => Boolean(color && color !== '#000000'), 'Aurora Bloom lights the clicked key');
 await shot('aurora-bloom-library');
 await until(auroraLitKeys, count => count === 0, 'Aurora Bloom returns to black after the click');
 await click('仅页面预览 极光晕染');
 assert.equal(await auroraLitKeys(),0,'Preview waits for input');
 await send('Input.dispatchKeyEvent',{type:'keyDown',key:'l',code:'KeyL',windowsVirtualKeyCode:76});
 await send('Input.dispatchKeyEvent',{type:'keyUp',key:'l',code:'KeyL',windowsVirtualKeyCode:76});
 await until(() => auroraColor('KeyL'), color => Boolean(color && color !== '#000000'), 'Aurora Bloom lights the typed key');
 await click('停止页面预览 极光晕染');
 await page('library');
 const afterAurora = await service.state();
 assert.equal(afterAurora.trigger.armed, beforeAurora.trigger.armed);
 assert.equal(afterAurora.playback.framesSent, beforeAurora.playback.framesSent);
 assert.equal(afterAurora.scenes.length, beforeAurora.scenes.length);
 checks.push('Aurora Bloom in the default library responds to a pointer click or typed key, fades to black and leaves output and saved works alone');
 await click('普通灯效',"document.querySelector('.library-lighting-filters')");
 await click('使用预设 星光闪闪');await click('放弃修改并打开');await page('studio');
 const started=await until(()=>service.state(),state=>state.playback.mode==='animation'&&Boolean(state.playback.editorId),'editor animation on keyboard');
 assert(started.previewColors.some(c=>c!=='#000000'));
 await until(()=>evaluate("Array.from(document.querySelectorAll('button')).some(b=>b.textContent.trim()==='暂停播放')"),Boolean,'editor acknowledges current playback');
 await click('绘制');assert.equal(await evaluate("document.querySelector('#studio-color-scope').value"),'pattern');
 assert.equal(await evaluate("document.querySelector('input[aria-label=十六进制颜色]').value.toUpperCase()"),'#DC9B1F');
 await click('作品库');await until(()=>service.state(),state=>!state.playback.editorId,'editor releases artwork priority');
 checks.push('Presets first on every category click; confirmed open starts the selected animation, editor shows Pause and paint defaults to Current pattern');
 await click('功能中心');await page('features');await until(()=>evaluate(`document.querySelectorAll('.feature-card').length`),n=>n===FEATURE_IDS.length,'feature cards');await shot('feature-center-zh');
 const cardCount = expected => until(()=>evaluate("document.querySelectorAll('.feature-card').length"),n=>n===expected,'feature count '+expected);
 const centerOrder = () => evaluate("Array.from(document.querySelectorAll('.feature-card'),el=>el.dataset.feature)");
 assert.deepEqual((await centerOrder()).slice(-2),['key-buddy','egg-one']);
 assert.deepEqual((await centerOrder()).sort(),[...FEATURE_IDS].sort());
 await click('已添加 · 4');await cardCount(4);
 assert.equal((await centerOrder()).at(-1),'key-buddy');
 await click('全部功能');await cardCount(FEATURE_IDS.length);
 for(const text of ['趣味互动','Just for fun']){
   await evaluate("document.querySelector('.feature-search input').focus()");
   await send('Input.insertText',{text});await cardCount(2);
   assert.deepEqual(await centerOrder(),['key-buddy','egg-one']);
   for(const type of ['keyDown','keyUp'])await send('Input.dispatchKeyEvent',{type,key:'Escape',code:'Escape'});
   await cardCount(FEATURE_IDS.length);
 }
 await evaluate("document.querySelector('.feature-search input').focus()");
 await send('Input.insertText',{text:'AI 与输入'});await cardCount(4);
 assert.deepEqual(await evaluate("Array.from(document.querySelectorAll('.feature-card'),el=>el.dataset.feature).sort()"),['codex','screen-awareness','selection-question','voice-input']);
 for(const type of ['keyDown','keyUp'])await send('Input.dispatchKeyEvent',{type,key:'Escape',code:'Escape'});
 await cardCount(FEATURE_IDS.length);
 checks.push('Feature Center filters pinned tools, searches group names and clears with Escape');
 await click('添加键盘口袋');await until(()=>service.state(),s=>s.settings.sidebarFeatures.includes('keyboard-pocket'),'add pocket');
 await click('移除灯光创作');await until(()=>service.state(),s=>!s.settings.sidebarFeatures.includes('studio'),'remove default');await send('Page.reload');await page('features');await settle();if(await evaluate(`Array.from(document.querySelectorAll('[role=dialog] button')).some(b=>b.textContent.trim()==='稍后')`))await click('稍后');
 assert(!(await service.state()).settings.sidebarFeatures.includes('studio'));checks.push('add/remove and restart persistence');
 for(const id of [...(await service.state()).settings.sidebarFeatures]){await evaluate(`document.querySelector('[data-feature="${id}"] .feature-remove').click()`);await until(()=>service.state(),s=>!s.settings.sidebarFeatures.includes(id),'remove '+id);await settle();}
 assert.equal(await evaluate(`document.querySelectorAll('.feature-sidebar-nav button').length`),0);checks.push('empty personalized sidebar retains Feature Center, Devices and Settings');
 await click('添加作品库');await until(()=>service.state(),s=>s.settings.sidebarFeatures.includes('library'),'library add');await settle();await click('作品库');await page('library');await click('我的作品');await until(()=>evaluate(`document.querySelectorAll('.unified-work-grid article').length`),n=>n===5,'all works mixed');await shot('unified-library-zh');
 checks.push('existing lighting + music visible without adding their editors');
 await click('演奏');await click('我的作品');await until(()=>evaluate(`document.querySelectorAll('.unified-work-grid article').length`),n=>n===2,'music filter');await click('添加演奏模式并编辑');await page('music');await until(()=>evaluate(`document.querySelector('input[aria-label="演奏名称"]')?.disabled`),v=>v===false,'editor read');
 const chosenName=await evaluate(`document.querySelector('input[aria-label="演奏名称"]').value`);assert(['Morning Notes','Quiet Rhythm'].includes(chosenName));
 const all=(await musicRequest('works')).works,chosen=all.find(w=>w.name===chosenName);const before=(await musicRequest('works/'+chosen.id)).work.session;
 await evaluate(`(()=>{const field=document.querySelector('input[aria-label="演奏名称"]');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field,'Edited in unified library');field.dispatchEvent(new Event('input',{bubbles:true}));})()`);
 await until(()=>musicRequest('works/'+chosen.id),x=>x.work.session.name==='Edited in unified library','autosave existing');await click('作品库',`document.querySelector('.ml-tabs')`);await page('library');
 assert.equal(await evaluate(`document.querySelector('.unified-filter button[aria-pressed="true"]').textContent.trim()`),'演奏');const after=(await musicRequest('works/'+chosen.id)).work.session;assert.equal(after.projectId,before.projectId);assert.deepEqual(after.events,before.events);assert.equal((await musicRequest('works')).works.length,2);checks.push('add editor + reopen + save updates original ID/events and returns to music filter');
 await click('我的作品');await click('查看作品Edited in unified library');await click('导出工程');const exported=await until(()=>readFile(path.join(downloads,'Edited in unified library.nuphy-music'),'utf8').catch(()=>''),Boolean,'project export');assert.deepEqual(JSON.parse(exported).events,before.events);assert.deepEqual(JSON.parse(exported).clips,before.clips);checks.push('project export preserves notes and imported-clip configuration');await click('复制作品');await until(()=>musicRequest('works'),x=>x.works.length===3,'duplicate');
 await click('重命名');await evaluate(`(()=>{const field=document.querySelector('input[aria-label="新的作品名称"]');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field,'Renamed music');field.dispatchEvent(new Event('input',{bubbles:true}));})()`);await click('保存名称');await until(()=>musicRequest('works/'+chosen.id),x=>x.work.session.name==='Renamed music','rename');
 await click('查看作品Renamed music');await click('移到最近删除');await click('移到最近删除',`document.querySelector('[role="dialog"]')`);await until(()=>musicRequest('works?deleted=1'),x=>x.works.some(w=>w.id===chosen.id),'delete');await click('最近删除');await assertNoWorkTotals();await click('恢复作品');await until(()=>musicRequest('works'),x=>x.works.some(w=>w.id===chosen.id),'restore');
 await click('我的作品');await settle();await click('继续编辑');await page('music');await until(()=>evaluate(`document.querySelector('input[aria-label="演奏名称"]')?.disabled`),v=>v===false,'restored editor');checks.push('duplicate/rename/delete/restore keep full project and subsequent editor works');
 await click('作品库',`document.querySelector('.ml-tabs')`);await page('library');await service.command({op:'settings',settings:{language:'en'}});await until(()=>evaluate(`document.documentElement.lang`),value=>value==='en','English');await click('All');await shot('unified-library-en');
 for(const width of [720,920,1080,1120])await checkLibraryPositions(width,720);
 await send('Emulation.setDeviceMetricsOverride',{width:1120,height:820,deviceScaleFactor:1,mobile:false});
 checks.push('English gallery stays aligned from the minimum window through desktop widths');
 const libraryText=await evaluate(`(()=>{const copy=document.querySelector('.unified-library').cloneNode(true);copy.querySelectorAll('[translate=no]').forEach(n=>n.remove());return copy.textContent;})()`);assert.doesNotMatch(libraryText,/[\u3400-\u9fff]/);await click('Feature Center');await page('features');assert.doesNotMatch(await evaluate(`document.querySelector('.feature-center').innerText`),/[\u3400-\u9fff]/);await shot('feature-center-en');
 await send('Emulation.setDeviceMetricsOverride',{width:900,height:660,deviceScaleFactor:1,mobile:false});await shot('feature-center-small-en');assert.equal(await evaluate(`document.documentElement.scrollWidth>innerWidth`),false);checks.push('Chinese/English + 900px viewport without horizontal overflow');

 const selectedFeatures=(await service.state()).settings.sidebarFeatures;
 assert((await service.command({op:'settings',settings:{sidebarFeatures:[...new Set([...selectedFeatures,'selection-question'])]}})).ok);
 await click('Smart Selection',"document.querySelector('.feature-sidebar-nav')");
 await page('selection-question');
 for (const [width,height] of [[720,520],[1080,708],[1440,900],[1920,1080]]) {
   await send('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
   for (const tab of ['first-of-type','last-of-type']) {
     await evaluate("document.querySelector('.mc-tabs button:"+tab+"').click()");
     await until(()=>evaluate("Boolean(document.querySelector('.my-selection-commands'))"),shown=>shown===(tab==='last-of-type'),'Smart Selection tab');
     const bounds=await evaluate(`(() => {
       const header=document.querySelector('.lab-page-header').getBoundingClientRect();
       const card=document.querySelector('.sl-settings-card').getBoundingClientRect();
       return [Math.abs(header.left-card.left),Math.abs(header.right-card.right),document.documentElement.scrollWidth-innerWidth];
     })()`);
     assert(bounds.every(delta=>delta<=1),'Smart Selection does not fit the workspace at '+width+'px: '+bounds);
   }
 }
 checks.push('Both Smart Selection tabs use the full workspace at four window sizes');
 assert.deepEqual(exceptions,[]);await writeFile(path.join(output,'RESULT.json'),JSON.stringify({ok:true,checks,scope:'headless Chrome, production dist and isolated real HTTP service with fake HID; no native or physical-input claim'},null,2));console.log(JSON.stringify({ok:true,checks,output}));
} catch(error) {
 if(send){try{const result=await send('Page.captureScreenshot',{format:'png'});await writeFile(path.join(output,'failure.png'),Buffer.from(result.data,'base64'));}catch{}}
 await writeFile(path.join(output,'FAILURE.json'),JSON.stringify({error:String(error.stack??error),checks,exceptions},null,2));throw error;
} finally {ws?.close();if(chrome){chrome.kill('SIGTERM');await new Promise(resolve=>{chrome.once('exit',resolve);setTimeout(resolve,1500);});}for(const stop of cleanup.reverse())await stop();await rm(dir,{recursive:true,force:true});}
