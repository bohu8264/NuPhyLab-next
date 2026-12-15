import {fileURLToPath} from 'node:url'
import {build} from 'esbuild'
import {readFile, writeFile} from 'node:fs/promises'
const read = name => readFile(new URL(name,import.meta.url),'utf8')
const code = await build({entryPoints:[fileURLToPath(new URL('phone.mjs',import.meta.url))],bundle:true,define:{__PHONE_PROCESSOR__:JSON.stringify(await read("microphone-worklet.js"))},minify:true,format:'iife',target:['safari15','chrome100'],write:false})
const license=await read('../node_modules/@noble/ciphers/LICENSE')
const html=(await read('phone.html')).replace('/* client */',()=>code.outputFiles[0].text)
await writeFile(new URL('../dist/phone-trackpad.html',import.meta.url),html+'\n<!-- @noble/ciphers\n'+license+' -->\n')
