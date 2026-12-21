// Offline GIF export only. Requires gifenc@1.0.3. Pass destination.gif and frames.rgba.
const fs=require('fs'),{GIFEncoder,quantize,applyPalette}=require('gifenc')
const all=fs.readFileSync(process.argv[3] || (__dirname+'/frames.rgba')), n=420, length=4*n*n, total=all.length/length
const frames=[]
const sampler=[]
for(let j=0;j<total;j++){
  const rgba=new Uint8Array(all.subarray(j*length,(j+1)*length))
  for(let k=0;k<rgba.length;k+=4) {
    const a=rgba[k+3]
    if(a<115) continue
    if(a<255) for(let i=k;i<k+3;i++)rgba[i]=Math.min(255,Math.round(255*rgba[i]/a))
    if(k%68===0) sampler.push(rgba[k],rgba[k+1],rgba[k+2],255)
  }
  frames.push(rgba)
}
const palette=quantize(new Uint8Array(sampler),255)
const gif=GIFEncoder()
for(const [i,rgba] of frames.entries()) {
  const idx=applyPalette(rgba,palette)
  for(let k=0;k<idx.length;k++) idx[k]=rgba[k*4+3]<115?0:idx[k]+1
  gif.writeFrame(idx,n,n,{palette:i===0?[[0,0,0],...palette]:undefined,delay:40,transparent:true,transparentIndex:0,repeat:0,dispose:2})
}
gif.finish()
fs.writeFileSync(process.argv[2],gif.bytes())
console.log(total,gif.bytes().length,palette.length)
