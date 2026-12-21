import {fakeService} from '../../tests/helpers/fake-service.mjs';
import {mkdtempSync,rmSync} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {spawn} from 'node:child_process';
import path from 'node:path';
import os from 'node:os';

const [binary,uiDir,output] = process.argv.slice(2);
for (const [language,w,h] of [['zh-CN',1080,720],['en',920,680]]) {
  const home=mkdtempSync(path.join(os.tmpdir(),'egg-check-')), tasks=[];
  const environment={PATH:'/usr/bin:/bin:/usr/sbin:/sbin',HOME:home,TMPDIR:home};
  try {
    const service=await fakeService({after:f=>tasks.push(f)},{
      freshLibrary:true,storedSettings:{language,autoConnect:false},present:false,skipInitialConnect:true
    },{token:randomUUID(),environment,uiDir});
    const proc=spawn(binary,[service.url,path.join(uiDir,'egg-one'),path.join(service.dataDir,'sidebar-features.json'),w,h,output,path.resolve('shared/kick75-ansi.json')],{
      stdio:'inherit',env:environment,timeout:120000
    });
    const code=await new Promise((resolve,reject)=>proc.on('close',resolve).on('error',reject));
    if(code!==0)throw Error(language+' failed: '+code);
  } finally {
    for(const cleanup of tasks.reverse())await cleanup();
    rmSync(home,{recursive:true,force:true});
  }
}
