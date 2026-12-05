import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {readFile,writeFile} from 'node:fs/promises';
import {promisify} from 'node:util';
import path from 'node:path';
import {Store} from '../server/storage.mjs';
import {fakeService} from '../tests/helpers/fake-service.mjs';
const [runner,footage,results] = process.argv.slice(2);
const exec = promisify(execFile);
if (!runner || !footage || !results) throw new Error('Pass the native WebKit runner, decoded public camera clip and output directory');
for (const [language,connected] of [['zh-CN',false],['en',true]]) {
  const cleanup=[];
  try {
    const control={freshLibrary:true,present:connected,skipInitialConnect:!connected,
      outputIdentity:{transport:'USB',protocolReady:connected},recordVisibleWrites:true,
      firmwareVersion:'2.0.0.7',latestFirmware:'2.0.0.7',firmwareOffline:true,
      storedSettings:{sidebarFeatures:['studio','library'],language,brightness:100,lightDurationMs:0,lightIdleMs:0}};
    const svc=await fakeService({after:f=>cleanup.push(f)},control,{uiDir:path.resolve('ui/dist'),
      environment:{PATH:process.env.PATH,HOME:results,AIR_STUDIO_SYSTEM_LANGUAGE:language}});
    const before=(await svc.operations()).length;
    const reportFile=path.join(results,'window-'+language+'.json');
    await exec(runner,[svc.url,language,connected?'usb':'offline',footage,reportFile],{timeout:95000}).catch(e=>{throw Error(e.stderr||e.message);});
    const library=JSON.parse(await readFile(path.join(svc.dataDir,'library.json'),'utf8'));
    assert.equal(library.scenes.length,1);
    const scene=library.scenes[0];assert.equal(scene.name,'Finger trail QA');assert.equal(scene.animation.effect,'frames');
    assert.ok(scene.animation.frames.length>=10);assert.ok(scene.animation.frames.at(-1).colors.every(c=>c==='#000000'));
    assert.ok(scene.animation.airPaint.points.length >= 4);
    assert.ok(scene.animation.frames.every(f => f.airPaintRange?.[1] === f.duration));
    if(!connected)assert.ok(scene.animation.frames.reduce((ms,f)=>ms+f.duration,0)>14000);
    const reopened=await new Store(svc.dataDir).load();
    assert.deepEqual(reopened.data.scenes[0],scene);
    const writes=(await svc.operations()).slice(before).filter(o=>o.event==='simulatedVisibleWrite' && o.operation==='paint');
    if(connected)assert.ok(writes.some(w=>scene.animation.frames.some(f=>JSON.stringify(f.colors)===JSON.stringify(w.colors.slice(0,f.colors.length)) && f.colors.some(c=>c!=='#000000'))));
    else assert.equal(writes.length,0);
    const report=JSON.parse(await readFile(reportFile,'utf8'));
    Object.assign(report,{savedName:scene.name,timedStrokePoints:scene.animation.airPaint.points.length/2,frames:scene.animation.frames.length,transportWrites:writes.length,verifiedLibraryReadback:true,verifiedStoreReopen:true});
    await writeFile(reportFile,JSON.stringify(report,null,2)+'\n');
    console.log(language,scene.animation.frames.length,'persisted frames,',writes.length,'simulated USB writes');
  }finally{for(const f of cleanup.reverse())await f();}
}
