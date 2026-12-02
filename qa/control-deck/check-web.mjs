import {fakeService} from '../../tests/helpers/fake-service.mjs';
import {fileURLToPath} from 'node:url';
import {mkdtemp,rm,mkdir} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {spawn} from 'node:child_process';
const root=fileURLToPath(new URL('../../',import.meta.url));
const [executable,output]=process.argv.slice(2);
if(!executable||!output)throw Error('Pass the checks executable and output directory');
await mkdir(output,{recursive:true});
for(const language of ['zh-CN','en']){
  const dir=await mkdtemp(path.join(tmpdir(),'deck-wk-'));
  const cleanups=[];
  try {
    const service=await fakeService({after:f=>cleanups.push(f)},{freshLibrary:true,skipInitialConnect:true,present:false,firmwareOffline:true,storedSettings:{language,sidebarFeatures:['studio']}},{environment:{PATH:'/usr/bin:/bin:/usr/sbin:/sbin',HOME:dir,TMPDIR:dir},uiDir:path.join(root,'ui/dist')});
    for(const settings of [{language},{sidebarFeatures:['studio']}]){
      if(!(await service.command({op:'settings',settings})).ok)throw Error('Isolated service setup failed');
    }
    const exit=await new Promise((resolve,reject)=>{
      const child=spawn(executable,['web',service.url,language,output],{stdio:'inherit',env:{...process.env,DYLD_FRAMEWORK_PATH:path.join(root,'vendor/sparkle'),DECK_CHECK_REPORT:path.join(output,'WEB-'+language+'.json')}});
      child.once('error',reject);child.once('close',resolve);
    });
    if(exit!==0)throw Error('Control Deck WebKit failed for '+language);
  }finally{for(const cleanup of cleanups.reverse())await cleanup();await rm(dir,{recursive:true,force:true})}
}
