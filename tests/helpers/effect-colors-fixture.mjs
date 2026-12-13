// Execute the shared picker in the same JSX/hook runtime as its parent fixture.
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import ts from '../../ui/node_modules/typescript/lib/typescript.js';
import * as palette from '../../shared/effect-palette.mjs';
import * as trigger from '../../shared/trigger.mjs';
import * as audio from '../../shared/audio-effects.mjs';

const source=readFileSync(new URL('../../ui/src/EffectColors.tsx',import.meta.url),'utf8');
const compiled=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS,jsx:ts.JsxEmit.ReactJSX}}).outputText;
export function loadEffectColors(resolve) {
  const modules={'./third-party/liquid-glass/glass-lens':{GlassLens:()=>null},'../../shared/effect-palette.mjs':palette,'../../shared/trigger.mjs':trigger,'../../shared/audio-effects.mjs':audio};
  const exports={};
  vm.runInNewContext(compiled,{exports,require:id=>id.endsWith('.css')?{}:modules[id]??resolve(id)});
  return exports;
}
