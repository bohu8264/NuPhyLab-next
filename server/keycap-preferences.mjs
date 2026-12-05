import path from 'node:path';
import {readFile, writeFile, rename, rm} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';

const isoRegions = ['de','fr','uk','iso'];
// USB HID country codes describe the physical layout, independently of the OS input source.
const hidRegions = new Map([[8,'fr'],[9,'de'],[32,'uk']]);
const persistentId = device => /^[a-f0-9]{64}$/.test(device.keycapDeviceId ?? '') ? device.keycapDeviceId : null;

export class KeycapPreferences {
  constructor(dir) { this.file = path.join(dir,'keycap-layouts.json'); this.saved = {}; this.session = null; }
  async load() {
    try {
      const data = JSON.parse(await readFile(this.file,'utf8'));
      if (data?.version !== 1 || !data.boards || Array.isArray(data.boards) || typeof data.boards !== 'object')
        throw new Error('Invalid keycap layout preferences');
      this.saved = Object.fromEntries(Object.entries(data.boards).filter(([k,v])=>persistentId({keycapDeviceId:k}) && isoRegions.includes(v)));
    } catch (error) { if (error.code !== 'ENOENT') this.unreadable = true; }
    return this;
  }
  describe(device) {
    if (!device.modelId || !(device.connected || device.identified)) return null;
    if (device.modelId !== 'air75-v3-iso')
      return {region:device.modelId.endsWith('-jis') ? 'ja' : 'us', source:'model'};
    const id = persistentId(device);
    const choice = id ? this.saved[id] : this.session?.id === device.connectionSessionId ? this.session?.region : null;
    if (choice) return {region:choice,source:id?'saved':'session'};
    const reported = hidRegions.get(device.hidCountryCode);
    return {region:reported ?? null,source:reported?'usb':'unknown'};
  }
  // Commands are serialized with connection changes by the service.
  async choose(device, sessionId, region) {
    if (!device.connected || device.modelId !== 'air75-v3-iso' || !sessionId || sessionId !== device.connectionSessionId)
      throw new Error('键盘连接已改变，请重新选择。 / Keyboard connection changed. Select the layout again.');
    if (!isoRegions.includes(region) && region !== 'auto') throw new Error('Unknown ISO keycap layout');
    const id = persistentId(device);
    if (!id) { this.session = region === 'auto' ? null : {id:sessionId,region}; return; }
    if (this.unreadable) throw new Error('键帽设置文件无法读取，原件已保留。 / Existing keycap preferences could not be read.');
    const next = {...this.saved};
    if (region === 'auto') delete next[id]; else next[id] = region;
    const temp = this.file+'.'+randomUUID()+'.tmp';
    try {
      await writeFile(temp,JSON.stringify({version:1,boards:next}),{mode:0o600,flag:'wx'});
      await rename(temp,this.file);
      this.saved = next;
    } finally { await rm(temp,{force:true}); }
  }
}
