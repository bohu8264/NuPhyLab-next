// Physical codes in the artwork always name the switch, independent of its legend.
// Printable legends follow NuPhy IO's regional Mac/Win tables. In Mac ISO mode
// the two HID usages for the top-left and extra key are exchanged by the firmware.
const german = {
  KeyY:'Z', KeyZ:'Y', BracketLeft:'Ü', BracketRight:'+', Semicolon:'Ö', Quote:'Ä',
  Minus:'ß', Equal:'´', Backquote:'^', Backslash:'#', IntlBackslash:'<', Slash:'-',
};
const french = {
  KeyQ:'A', KeyW:'Z', KeyA:'Q', KeyZ:'W', KeyM:',', Semicolon:'M', Quote:'ù',
  BracketLeft:'^', BracketRight:'$', IntlBackslash:'<', Comma:';', Period:':', Minus:')',
  Digit1:'& 1', Digit2:'é 2', Digit3:'" 3', Digit4:"' 4", Digit5:'( 5', Digit7:'è 7',
  Digit9:'ç 9', Digit0:'à 0',
};
const regions = {
  de:[german,german],
  fr:[
    {...french, Backquote:'@', Digit6:'§ 6', Digit8:'! 8', Equal:'-', Backslash:'`', Slash:'='},
    {...french, Backquote:'²', Digit6:'- 6', Digit8:'_ 8', Equal:'=', Backslash:'*', Slash:'!'},
  ],
  uk:[
    {Backquote:'§', IntlBackslash:'`', Backslash:'\\', Digit3:'3 £'},
    {Backquote:'`', IntlBackslash:'\\', Backslash:'#', Digit3:'3 £'},
  ],
};
const cache = new WeakMap();
export function withKeycapLegends(keys, region, profile) {
  if (!Object.hasOwn(regions,region)) return keys;
  const mode = profile === 1 ? 1 : 0;
  let layouts = cache.get(keys);
  if (!layouts) { layouts = new Map(); cache.set(keys,layouts); }
  const id = region+mode;
  if (!layouts.has(id)) {
    const legends = regions[region][mode];
    layouts.set(id,keys.map(key=>Object.hasOwn(legends,key.code) ? {...key,label:legends[key.code]} : key));
  }
  return layouts.get(id);
}
