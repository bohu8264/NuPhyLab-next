import assert from 'node:assert/strict';
import test from 'node:test';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import path from 'node:path';
import {readFile} from 'node:fs/promises';
import {fakeService} from '../tests/helpers/fake-service.mjs';
const run=promisify(execFile);
const [runner,screenshot]=process.argv.slice(2);
if(!runner) throw new Error('Pass the compiled ai-lighting-window executable');
for(const [language,connected,provider] of [['zh-CN',false,'deepSeek'],['zh-CN',true,'deepSeek'],['en',true,'openAI'],['en',false,'anthropic']]){
  test(`AI lighting WKWebView ${language} ${provider} ${connected?'USB':'offline'}`,async t=>{
    const s=await fakeService(t,{freshLibrary:true,skipInitialConnect:!connected,present:connected,storedSettings:{autoConnect:!connected,language,brightness:100}},
      {uiDir:path.resolve('ui/dist'),environment:{...process.env,AIR_STUDIO_SYSTEM_LANGUAGE:language}});
    const result=await run(runner,[s.url,language,connected?'connected':'offline',provider,!connected&&language==='zh-CN'&&screenshot?screenshot:'-'],{timeout:55000});
    console.log(result.stdout.trim());
    const library=JSON.parse(await readFile(path.join(s.dataDir,'library.json'),'utf8'));
    assert.equal(library.scenes.length,1);
    assert.equal(library.scenes[0].name,'Renamed red');
    assert.deepEqual(library.scenes[0].lightingRecipe.steps[0].layers[0].palette,['#ff0000']);
    const writes=(await s.operations()).filter(event=>event.op==='paint');
    assert.equal(writes.length>0,connected);
    if(connected) assert.ok(writes.some(({colors})=>Array.isArray(colors) &&
      colors.filter(c=>/^#[0-9a-f]{2}0000$/i.test(c)&&c!=='#000000').length>60),'per-key red frame reached the USB transport');
    if(connected && provider==='deepSeek') {
      assert.ok(writes.some(({colors})=>colors?.some(c=>c==='#ff69b4')&&colors?.some(c=>c==='#00ff00')),
        'moving gradient carried the specified color order to USB');
      assert.ok(writes.some(({colors})=>colors?.filter(c=>c==='#ffffff').length===8),
        'pixel shape reached USB');
    }
  });
}
