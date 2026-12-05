import {blank, getLayoutForModel} from './layout.mjs';
import {KEYBOARD_MODEL_IDS} from './keyboard-models.mjs';
import {scaleColor} from './render-animation.mjs';

// Store physical key names and relative positions so a design made offline can
// be rendered again on a different keyboard without reusing its LED addresses.
const groups = {
  letters: key => /^Key[A-Z]$/.test(key.code),
  numbers: key => /^Digit\d$/.test(key.code),
  function: key => /^F\d+$/.test(key.code),
  arrows: key => key.code.startsWith('Arrow'),
  wasd: key => /^Key[WASD]$/.test(key.code),
  numpad: key => key.code.startsWith('Numpad') || key.code === 'NumLock',
  modifiers: key => /^(Control|Shift|Meta|Alt)(Left|Right)$/.test(key.code) || key.code === 'Fn',
};
const keyNames = new Set(KEYBOARD_MODEL_IDS.flatMap(id => getLayoutForModel(id).map(k => k.code)));
const directions = ['right','left','up','down'];
const patterns = ['solid','gradient','bands','radial'];
const motions = ['still','breathe','scroll','twinkle','blink','chase','move'];
const regions = ['all','left','right','center','top','bottom','topRow','bottomRow'];
const pixelColumns = 13;
const travellingMotions = ['scroll','chase','move'];
const colorWords = [
  ['#ff0000','红','red'], ['#ffa500','橙','orange'], ['#ffff00','黄','yellow'],
  ['#00ff00','绿','green'], ['#00ffff','青','cyan'], ['#0000ff','蓝','blue'],
  ['#a020f0','紫','purple'], ['#ff69b4','粉','pink'], ['#ffffff','白','white'], ['#000000','黑','black'],
];
const colorTokens = /#[\da-f]{6}(?![\da-f])|[红橙黄绿青蓝紫粉白黑]色?|\b(?:red|orange|yellow|green|cyan|blue|purple|pink|white|black)\b/giu;

function invalid() { throw new TypeError('Invalid lighting recipe'); }
function color(value) {
  if (typeof value !== 'string' || !/^#[0-9a-f]{6}$/i.test(value)) invalid();
  return value.toLowerCase();
}
function choice(value, values, fallback) {
  if (value === undefined) return fallback;
  if (!values.includes(value)) invalid();
  return value;
}
function integer(value, min, max, fallback) {
  if (value === undefined) return fallback;
  if (!Number.isInteger(value) || value < min || value > max) invalid();
  return value;
}
function validatePalette(palette) {
  if (!Array.isArray(palette) || !palette.length || palette.length > 6) invalid();
  return palette.map(color);
}
function validateKeys(keys) {
  if (!Array.isArray(keys) || !keys.length || keys.length > 128 ||
      keys.some(key => typeof key !== 'string' || !(keyNames.has(key) || Object.hasOwn(groups,key)))) invalid();
  return [...new Set(keys)];
}

function normalizeProgram(value) {
  if (!Array.isArray(value.steps) || !value.steps.length || value.steps.length > 8) invalid();
  if (value.loop !== undefined && typeof value.loop !== 'boolean') invalid();
  return {
    version: 2,
    brightness: integer(value.brightness,0,100,100),
    loop: value.loop ?? true,
    steps: value.steps.map(step => {
      if (!Array.isArray(step?.layers) || !step.layers.length || step.layers.length > 13) invalid();
      return {
        duration: integer(step.duration,160,10000,2400),
        layers: step.layers.map(layer => {
          const palette = validatePalette(layer?.palette);
          const pixels = layer.pixels;
          const motion = choice(layer.motion,motions,'still');
          if (pixels !== undefined) {
            if (layer.keys !== undefined || !Array.isArray(pixels) || !pixels.length || pixels.length > 6 ||
                typeof pixels[0] !== 'string' || !pixels[0].length || pixels[0].length > pixelColumns ||
                pixels.some(row => typeof row !== 'string' || row.length !== pixels[0].length ||
                  [...row].some(pixel => pixel !== '.' && (!/^[1-6]$/.test(pixel) || Number(pixel) > palette.length))) ||
                !pixels.some(row => /[1-6]/.test(row)) || ['scroll','chase'].includes(motion)) invalid();
          } else if (motion === 'move') invalid();
          const pattern = choice(layer.pattern,patterns,pixels || palette.length === 1 ? 'solid' : 'gradient');
          if (pixels && pattern !== 'solid') invalid();
          return {
            palette,
            region: choice(layer.region,regions,'all'),
            pattern,
            direction: choice(layer.direction,directions,'right'),
            motion,
            cycles: integer(layer.cycles,1,6,1),
            ...(layer.keys !== undefined ? {keys:validateKeys(layer.keys)} : {}),
            ...(pixels ? {pixels:[...pixels]} : {}),
          };
        }),
      };
    }),
  };
}

export function normalizeLightingRecipe(value) {
  if (value?.version === 2) return normalizeProgram(value);
  if (!value || (value.version !== undefined && value.version !== 1)) invalid();
  const palette = validatePalette(value.palette);
  const accents = value.accents === undefined ? [] : value.accents;
  if (!Array.isArray(accents) || accents.length > 12) invalid();
  return {
    version: 1, palette,
    pattern: choice(value.pattern, patterns, palette.length === 1 ? 'solid' : 'gradient'),
    motion: choice(value.motion, ['still','breathe','flow','twinkle'], 'still'),
    direction: choice(value.direction, directions, 'right'),
    speed: integer(value.speed, 1, 10, 4),
    brightness: integer(value.brightness, 0, 100, 100),
    accents: accents.map(accent => ({keys:validateKeys(accent?.keys),color:color(accent.color)})),
  };
}

function upgradeRecipe(recipe) {
  const {palette,pattern,direction,motion,accents,brightness,speed} = recipe;
  const activeMotion = motion === 'flow' ? 'scroll' : motion;
  return normalizeProgram({
    brightness,steps:[{duration:Math.round(9600/speed),layers:[
      {palette,pattern,direction,motion:activeMotion},
      ...accents.map(accent => ({
        keys:accent.keys,palette:[accent.color],
        motion:motion === 'flow' ? 'still' : motion,
      })),
    ]}],
  });
}

export function parseLightingDesign(text, {upgradeLegacy = false} = {}) {
  if (typeof text !== 'string' || text.length > 16384) invalid();
  const raw = text.trim();
  const fenced = /^\x60{3}(?:json)?\s*([\s\S]*?)\s*\x60{3}$/i.exec(raw);
  const object = JSON.parse(fenced ? fenced[1] : raw);
  const normalized = normalizeLightingRecipe(object?.version === undefined && Object.hasOwn(object ?? {},'steps')
    ? {...object,version:2} : object);
  const recipe = upgradeLegacy && normalized.version === 1 ? upgradeRecipe(normalized) : normalized;
  const name = typeof object.name === 'string' ? object.name.replace(/[\u0000-\u001f\u007f]/g,' ').trim().slice(0,80) : '';
  return {name,recipe};
}

function orderedGradientColors(description) {
  const start = description.split(/渐变|\bgradient\b/iu,1)[0];
  if (start === description) return null;
  // Correct an unequivocal list of colors in the user's order. Qualifiers like
  // "warm", subjects and other details route through the model's plan instead.
  const remaining = start.replace(colorTokens,'').replace(/^(?:我想要|我要|做一个|用|从|from\s+)/iu,'')
    .replace(/(?:再到|到|至|和|与|\bto\b|\band\b|[\s，、,→>-])/giu,'');
  if (remaining) return null;
  const palette = [...start.matchAll(colorTokens)].map(([word])=>{
    const name=word.toLowerCase().replace(/色$/u,'');
    return name.startsWith('#') ? name : colorWords.find(([,zh,en])=>zh===name || en===name)[0];
  });
  return palette.length>=2 && palette.length<=6 ? palette : null;
}

// Match clear requests only. Ambiguous colors, implied motion and clauses that
// exclude a color or an effect are left to the model's interpretation.
export function checkLightingDescription(recipe, prompt, modelId) {
  if (recipe.version !== 2) return {recipe};
  const affirmative = prompt.split(/[\n，。；;,!?]/u).filter(clause =>
    !/(不要|不需要|不希望|不想|不能|避免|禁止|无需|别用|别让|除了|\b(?:no|not|without|avoid|except|don.t)\b)/iu.test(clause));
  const wanted = affirmative.join(' ');
  const colors = [...new Set((wanted.match(/#[0-9a-f]{6}(?![0-9a-f])/ig) ?? []).map(hex=>hex.toLowerCase()))];
  const gradient = /渐变|\bgradients?\b/iu.test(wanted);
  const monochrome = /单色|纯[红橙黄绿青蓝紫粉白]色?|明暗渐变|亮度渐变|\b(?:monochrome|single.colou?r|brightness gradient)\b/iu.test(wanted);
  const movement = /(?<![不别])(?:移动|流动|流过|滚动|走过|扫过|追逐|跑马)|\b(?:mov(?:e|es|ing)|flow(?:s|ing)?|scroll(?:s|ing)?|sweep(?:s|ing)?|chase|walking)\b/iu.test(wanted);
  const breathing = /呼吸|\b(?:breath(?:e|es|ing)|breathe)\b/iu.test(wanted);
  const flashing = /闪烁|闪耀|\b(?:blink(?:s|ing)?|flash(?:es|ing)?|twinkl(?:e|es|ing))\b/iu.test(wanted);
  const drawing = /爱心|心形|小人|轮廓|画出|画成|拼成|像素[图画]|字样|箭头|\b(?:draw|heart|stick figure|silhouette|pixel art|outline|arrow shape)\b/iu.test(wanted);
  const staysStill = /常亮|静止|\b(?:steady|static|stay lit)\b/iu.test(wanted);
  const once = /仅播放一次|只播放一次|只播一次|\bplay (?:it )?once\b/iu.test(wanted);
  if (once) recipe = {...recipe,loop:false};
  const brightness = affirmative.map(clause=>clause.match(/^\s*(?:全局|整体|整把键盘|global |overall )?\s*(?:亮度(?:设为|为)?|brightness)\s*(\d{1,3})\s*[%％]\s*$/iu))
    .find(Boolean);
  if (brightness && Number(brightness[1]) <= 100) recipe = {...recipe,brightness:Number(brightness[1])};
  const [step] = recipe.steps;
  if (recipe.steps.length === 1 && step.layers.length === 1) {
    const layer = {...step.layers[0]};
    const palette = gradient && !layer.pixels ? orderedGradientColors(wanted) : null;
    if (palette) layer.palette = palette;
    if (gradient && (layer.palette.length >= 2 || monochrome) && !layer.pixels && layer.pattern === 'solid') layer.pattern='gradient';
    if (staysStill && !movement && !breathing && !flashing) layer.motion='still';
    if (layer.motion === 'still') {
      if (movement && !breathing && !flashing) layer.motion=layer.pixels ? 'move' : 'scroll';
      else if (breathing && !movement && !flashing) layer.motion='breathe';
    }
    const directional = [
      [/从左(?:至|到|往|向)右|向右|\bleft to right\b|\bto the right\b/iu,'right'],
      [/从右(?:至|到|往|向)左|向左|\bright to left\b|\bto the left\b/iu,'left'],
      [/从上(?:至|到|往|向)下|向下|\btop to bottom\b|\bdownwards?\b/iu,'down'],
      [/从下(?:至|到|往|向)上|向上|\bbottom to top\b|\bupwards?\b/iu,'up'],
    ].filter(([pattern])=>pattern.test(wanted));
    if ((gradient || movement) && directional.length === 1) layer.direction = directional[0][1];
    recipe = {...recipe,steps:[{...step,layers:[layer]}]};
  }
  const layers = recipe.steps.flatMap(step=>step.layers);
  const keys = getLayoutForModel(modelId);
  if (layers.some(layer=>layer.keys?.some(selector=>!keys.some(key=>onKey(key,selector))))) return {recipe,issue:'keys'};
  const usedColors = layer => layer.pixels
    ? [...layer.pixels.join('')].map(i=>layer.palette[Number(i)-1]).filter(Boolean)
    : layer.pattern === 'solid' ? layer.palette.slice(0,1) : layer.palette;
  const visibleLayers = layers.filter(layer=>usedColors(layer).some(hex=>hex !== '#000000'));
  if (colors.some(hex=>!layers.some(layer=>usedColors(layer).includes(hex)))) return {recipe,issue:'color'};
  if (gradient && !visibleLayers.some(layer=>(layer.palette.length > 1 || monochrome) && ['gradient','radial'].includes(layer.pattern)))
    return {recipe,issue:'gradient'};
  if (drawing && !visibleLayers.some(layer=>layer.pixels)) return {recipe,issue:'shape'};
  if (movement && !visibleLayers.some(layer=>travellingMotions.includes(layer.motion))) return {recipe,issue:'movement'};
  if (breathing && !visibleLayers.some(layer=>layer.motion === 'breathe')) return {recipe,issue:'breathing'};
  if (flashing && !visibleLayers.some(layer=>['blink','twinkle'].includes(layer.motion))) return {recipe,issue:'flashing'};
  return {recipe};
}

function paletteColor(palette, position, pattern) {
  if (palette.length === 1 || pattern === 'solid') return palette[0];
  const t = Math.max(0, Math.min(1, position));
  if (pattern === 'bands') return palette[Math.min(palette.length-1, Math.floor(t * palette.length))];
  const segment = t * (palette.length-1);
  const left = Math.floor(segment), right = Math.ceil(segment);
  if (left === right) return palette[left];
  return mixColor(palette[left],palette[right],segment-left);
}

function mixColor(first, second, weight) {
  return '#' + [1,3,5].map(i => {
    const a = parseInt(first.slice(i,i+2),16);
    const b = parseInt(second.slice(i,i+2),16);
    return Math.round(a+(b-a)*weight).toString(16).padStart(2,'0');
  }).join('');
}

const centerX = key => key.x + key.w/2;
const centerY = key => key.y + key.h/2;
const wrap = (value,cycle=1) => ((value%cycle)+cycle)%cycle;

function lightingLayout(modelId) {
  const keys = getLayoutForModel(modelId);
  const rows = new Map();
  for (const key of keys) {
    // Layout gaps and slightly raised arrow keys still belong to the physical row.
    const row = Math.round(key.y);
    if (!rows.has(row)) rows.set(row,[]);
    rows.get(row).push(key);
  }
  const orderedRows = [...rows].sort(([a],[b])=>a-b)
    .map(([,row])=>row.sort((a,b)=>centerX(a)-centerX(b)));
  return {keys,rows:orderedRows};
}

export function describeLightingLayout(modelId) {
  const layout = lightingLayout(modelId);
  const grid = pixelGrid(layout);
  return {
    model: modelId,
    ...(modelId==='air75-v3-iso' ? {keycapLegends:Object.fromEntries(layout.keys
      .filter(key => /^(Key[A-Z]|Digit[0-9]|BracketLeft|BracketRight|Semicolon|Quote|Backslash|IntlBackslash|Backquote|Minus|Equal|Comma|Period|Slash)$/.test(key.code))
      .map(key=>[key.code,key.label]))} : {}),
    pixelColumns:grid[0].length,
    pixelRows:grid.length,
    rows:layout.rows.map(row=>row.map(key=>[key.code,Math.round(centerX(key)*10)])),
  };
}

function onKey(key, selector) {
  return key.code === selector || (Object.hasOwn(groups,selector) && groups[selector](key));
}

function bounds(keys) {
  const xs = keys.map(centerX), ys = keys.map(centerY);
  const x = Math.min(...xs), y = Math.min(...ys);
  return {x,y,width:Math.max(1,Math.max(...xs)-x),height:Math.max(1,Math.max(...ys)-y)};
}

function inRegion(key, region, layout) {
  const {x,y,width,height} = layout.bounds;
  const h = (centerX(key)-x)/width, v = (centerY(key)-y)/height;
  switch (region) {
    case 'left': return h < .5;
    case 'right': return h >= .5;
    case 'center': return h >= 1/3 && h <= 2/3;
    case 'top': return v < .5;
    case 'bottom': return v >= .5;
    case 'topRow': return layout.rows[0].includes(key);
    case 'bottomRow': return layout.rows.at(-1).includes(key);
    default: return true;
  }
}

function pixelGrid(layout) {
  const number = code => centerX(layout.keys.find(key=>key.code === code));
  const left = number('Digit1'), right = number('Digit0');
  // Use the typing area, reserving the mostly wide-key modifier row. Match
  // each pixel to a distinct physical key even across staggered rows or gaps.
  const rows = layout.rows.slice(0,-1)
    .map(row=>row.filter(key=>key.w <= 1.5 && centerX(key) >= left-1.2 && centerX(key) <= right+1.2));
  const columns = Math.min(11,...rows.map(row=>row.length));
  return rows.map(row=>{
    let next = 0;
    return Array.from({length:columns},(_,column)=>{
      const goal = left + (right-left)*column/Math.max(1,columns-1);
      const last = row.length - (columns-column);
      while (next < last && Math.abs(centerX(row[next+1])-goal) < Math.abs(centerX(row[next])-goal)) next++;
      return row[next++];
    });
  });
}

function preparePixels(layer, layout, selected) {
  const grid = layout.grid;
  const xs = [], ys = [];
  grid.forEach((row,y)=>row.forEach((key,x)=>{
    if (key && selected.has(key)) { xs.push(x); ys.push(y); }
  }));
  if (!xs.length) return null;
  const left = Math.min(...xs), top = Math.min(...ys);
  const width = Math.max(...xs)-left+1, height = Math.max(...ys)-top+1;
  const source = layer.pixels;
  const columns = Math.min(width,source[0].length), rows = Math.min(height,source.length);
  const sample = (i,count,size) => count === 1 ? Math.floor((size-1)/2) : Math.round(i*(size-1)/(count-1));
  const pixels = [];
  for (let y=0;y<rows;y++) {
    const line = source[sample(y,rows,source.length)];
    for (let x=0;x<columns;x++) {
      const color = layer.palette[Number(line[sample(x,columns,line.length)])-1];
      if (color) pixels.push({x,y,color});
    }
  }
  return {grid,selected,left,top,spaceX:width-columns,spaceY:height-rows,pixels};
}

function prepareLayer(layer, layout) {
  const keys = layout.keys.filter(key=>inRegion(key,layer.region,layout) &&
    (!layer.keys || layer.keys.some(selector=>onKey(key,selector))));
  if (layer.pixels) return {...layer,bitmap:preparePixels(layer,layout,new Set(keys))};
  const box = bounds(keys);
  const points = keys.map(key=>{
    const x = (centerX(key)-box.x)/box.width, y = (centerY(key)-box.y)/box.height;
    const axis = {right:x,left:1-x,down:y,up:1-y}[layer.direction];
    const position = layer.pattern === 'radial' ? Math.min(1,Math.hypot(x-.5,y-.5)*Math.SQRT2) : axis;
    return {index:key.index,position,seed:((key.index*47+11)%101)/101};
  });
  const palette = layer.palette.length === 1 && ['gradient','radial'].includes(layer.pattern)
    ? [scaleColor(layer.palette[0],.12),layer.palette[0]] : layer.palette;
  return {...layer,palette,points};
}

function movingPalette(palette,position,pattern,phase) {
  if (pattern === 'bands') return paletteColor(palette,phase === 0 ? position : wrap(position-phase),pattern);
  // Move the actual color stops in order. The extra segment eases from the
  // final color back to the first without dimming or reversing the gradient.
  const along = wrap(position*(palette.length-1)-phase*palette.length,palette.length);
  const index = Math.floor(along);
  return mixColor(palette[index],palette[(index+1)%palette.length],along-index);
}

function intensity(motion, position, seed, phase) {
  if (motion === 'breathe') return .08+.92*(.5+.5*Math.cos(2*Math.PI*phase));
  if (motion === 'blink') return phase < .5 ? 1 : 0;
  if (motion === 'twinkle') return .2+.8*((1+Math.cos(2*Math.PI*(phase+seed)))/2)**3;
  if (motion === 'scroll' || motion === 'chase') {
    const distance = Math.abs(wrap(position-phase+.5)-.5);
    return Math.max(0,1-distance/.22);
  }
  return 1;
}

function paintPixels(output, layer, phase) {
  const {grid,selected,left,top,spaceX,spaceY,pixels} = layer.bitmap;
  let offsetX = Math.floor(spaceX/2), offsetY = Math.floor(spaceY/2);
  if (layer.motion === 'move') {
    const travel = room => room > 0 ? Math.floor(phase*(room+1)) : Math.floor(phase*3)-1;
    if (layer.direction === 'left') offsetX = spaceX-travel(spaceX);
    if (layer.direction === 'right') offsetX = travel(spaceX);
    if (layer.direction === 'up') offsetY = spaceY-travel(spaceY);
    if (layer.direction === 'down') offsetY = travel(spaceY);
  }
  for (const {x,y,color} of pixels) {
    const key = grid[top+offsetY+y]?.[left+offsetX+x];
    if (!selected.has(key)) continue;
    const gain = intensity(layer.motion,0,((key.index*47+11)%101)/101,phase);
    output[key.index] = gain === 1 ? color : mixColor(output[key.index],color,gain);
  }
}

function paintLayer(output, layer, stepPhase) {
  const phase = (stepPhase*layer.cycles)%1;
  if (layer.pixels) {
    if (layer.bitmap) paintPixels(output,layer,phase);
    return;
  }
  const drifting = layer.motion === 'scroll' && layer.palette.length > 1 && layer.pattern !== 'solid';
  for (const {index,position,seed} of layer.points) {
    if (drifting) {
      output[index] = movingPalette(layer.palette,position,layer.pattern,phase);
    } else {
      const color = paletteColor(layer.palette,position,layer.pattern);
      const gain = intensity(layer.motion,position,seed,phase);
      output[index] = gain === 1 ? color : mixColor(output[index],color,gain);
    }
  }
}

function renderProgram(recipe, modelId) {
  const layout = lightingLayout(modelId);
  layout.bounds = bounds(layout.keys);
  if (recipe.steps.some(step=>step.layers.some(layer=>layer.pixels))) layout.grid = pixelGrid(layout);
  const steps = recipe.steps.map(step=>({
    ...step,
    layers:step.layers.map(layer=>prepareLayer(layer,layout)),
    animated:step.layers.some(layer=>layer.motion !== 'still'),
  }));
  const frame = (layers,phase) => {
    const colors = blank(modelId);
    for (const layer of layers) paintLayer(colors,layer,phase);
    return colors;
  };
  const animatedDuration = steps.reduce((sum,step)=>sum+(step.animated ? step.duration : 0),0);
  const slice = Math.max(100,Math.ceil(animatedDuration/(120-2*steps.length)));
  const frames = steps.length === 1 && !steps[0].animated ? [] : steps.flatMap(step=>{
    const count = step.animated ? Math.max(2,Math.floor(step.duration/slice)) : 1;
    return Array.from({length:count},(_,i)=>{
      const at = Math.floor(i*step.duration/count);
      return {colors:frame(step.layers,at/step.duration),duration:Math.floor((i+1)*step.duration/count)-at};
    });
  });
  return {
    colors: frames[0]?.colors.slice() ?? frame(steps[0].layers,0),
    animation:{effect:frames.length ? 'frames' : 'static',direction:'right',speed:4,
      loop:recipe.loop,frames,brightness:recipe.brightness},
  };
}

export function renderLightingRecipe(recipe, modelId) {
  if (recipe.version === 2) return renderProgram(recipe,modelId);
  const keys = getLayoutForModel(modelId);
  const centersX = keys.map(k => k.x+k.w/2), centersY = keys.map(k => k.y+k.h/2);
  const minX = Math.min(...centersX), minY = Math.min(...centersY);
  const width = Math.max(1,Math.max(...centersX)-minX), height = Math.max(1,Math.max(...centersY)-minY);
  const points = keys.map((key,i) => {
    const x = (centersX[i]-minX)/width, y = (centersY[i]-minY)/height;
    const axis = {right:x,left:1-x,down:y,up:1-y}[recipe.direction];
    const position = recipe.pattern === 'radial' ? Math.hypot(x-0.5,y-0.5)*Math.SQRT2 : axis;
    const accent = recipe.accents.findLast(a => a.keys.some(code => key.code === code || (Object.hasOwn(groups,code) && groups[code](key))));
    return {index:key.index,position,accent:accent?.color,seed:((key.index*47+11)%101)/101};
  });
  const frame = phase => {
    const colors = blank(modelId);
    for (const {index,position,accent,seed} of points) {
      let t = position, gain = 1;
      if (recipe.motion === 'flow') {
        const wave = (1+Math.cos(2*Math.PI*(position-phase)))/2;
        t = wave;
        gain = 0.25+0.75*wave;
      } else if (recipe.motion === 'twinkle') {
        gain = 0.22+0.78*((1+Math.cos(2*Math.PI*(phase+seed)))/2)**3;
      }
      const rgb = accent ?? paletteColor(recipe.palette,t,recipe.pattern);
      colors[index] = gain === 1 ? rgb : scaleColor(rgb,gain);
    }
    return colors;
  };
  const frames = recipe.motion === 'flow' || recipe.motion === 'twinkle'
    ? Array.from({length:24},(_,i) => ({colors:frame(i/24),duration:100})) : [];
  const effect = frames.length ? 'frames' : recipe.motion === 'breathe' ? 'pulse' : 'static';
  return {colors:frames[0]?.colors.slice() ?? frame(0), animation:{
    effect, direction:recipe.direction, speed:recipe.speed, loop:true, frames, brightness:recipe.brightness,
  }};
}
