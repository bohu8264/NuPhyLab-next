import {keyLightInputs} from '../shared/trigger.mjs';
const codes = new Map(keyLightInputs.map(k => [k.keyCode, k.code]));
const colorPattern = /^#[0-9a-f]{6}$/i;

// A short lease can paint on an existing Lab-owned artwork canvas. It never arms,
// restores, or writes a user profile to the keyboard.
export class DeckKeyLights {
  constructor() {
    this.scope = null;
    this.rows = [];
    this.lastSerial = -1;
    this.expires = 0;
    this.painted = false;
  }
  receive({rows, serial}, scope, now = performance.now()) {
    if (!Array.isArray(rows) || rows.length > 160 || !Number.isSafeInteger(serial) || serial < 0)
      throw new Error('Invalid Control Deck lighting update');
    const parsed = rows.map(row => {
      if (!row || !Number.isInteger(row.keyCode) || row.keyCode < 0 || row.keyCode > 127 ||
          !colorPattern.test(row.color) || typeof row.pulse !== 'boolean')
        throw new Error('Invalid Control Deck key or color');
      return {code:codes.get(row.keyCode), color:row.color, pulse:row.pulse};
    }).filter(row => row.code);
    if (serial <= this.lastSerial) return;
    this.lastSerial = serial;
    this.rows = parsed;
    this.scope = scope;
    this.expires = now + 3200;
  }
  clear() { this.rows=[]; this.scope=null; this.expires=0; }
  needsFrame(now = performance.now()) {
    return this.painted || (this.rows.length>0 && now<this.expires);
  }
  render(base, layout, scope, now = performance.now()) {
    this.painted=false;
    if (!scope || scope!==this.scope || now>=this.expires || !this.rows.length) return base;
    const frame=[...base];
    for (const row of this.rows) {
      const key=layout.find(k=>k.code===row.code);
      if (!key || !Number.isInteger(key.index) || key.index<0 || key.index>=frame.length) continue;
      const gain=row.pulse ? 0.68+0.32*Math.sin(now*2*Math.PI/1400) : 1;
      frame[key.index] = '#'+[1,3,5].map(start=>Math.round(parseInt(row.color.slice(start,start+2),16)*gain).toString(16).padStart(2,'0')).join('');
      this.painted=true;
    }
    return this.painted ? frame : base;
  }
}
