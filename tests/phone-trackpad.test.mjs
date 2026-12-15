import test from 'node:test'
import assert from 'node:assert/strict'
import {execFile} from 'node:child_process'
import {promisify} from 'node:util'
import {mkdtemp,rm,writeFile} from 'node:fs/promises'
import path from 'node:path'
import os from 'node:os'
import {gestures} from '../ui/phone/gestures.mjs'
import {sidebarFeatures,DEFAULT_SIDEBAR_FEATURES} from '../shared/sidebar-features.mjs'

test('phone control is opt-in and leaves feature order intact',()=>{
  assert.ok(!DEFAULT_SIDEBAR_FEATURES.includes('phone-trackpad'))
  const custom=['codex','studio','library','control-deck','phone-trackpad']
  assert.deepEqual(sidebarFeatures(custom),custom)
  assert.deepEqual(sidebarFeatures(custom.slice(0,-1)),custom.slice(0,-1))
})

function fixture(t,settings={speed:1,natural:true},onRailTap){
  const surface=()=>({dataset:{},classList:{toggle(){},add(){},remove(){}},style:{setProperty(k,v){this[k]=v},removeProperty(k){delete this[k]}},clientHeight:300,firstElementChild:{offsetHeight:60},setPointerCapture(){},hasPointerCapture(){return true}})
  const pad=surface(),left=surface(),right=surface(),rail=surface(),events=[]
  let now=0,hold=null
  t.mock.method(performance,'now',()=>now)
  t.mock.method(globalThis,'setTimeout',fn=>{hold=fn;return 1})
  t.mock.method(globalThis,'clearTimeout',()=>{hold=null})
  const frames=new Map()
  let serial=0
  for(const [k,fn] of Object.entries({
    requestAnimationFrame:fn=>{frames.set(++serial,fn);return serial},
    cancelAnimationFrame:id=>frames.delete(id),
  })){
    const previous=globalThis[k]
    globalThis[k]=fn
    t.after(()=>{if(previous)globalThis[k]=previous;else delete globalThis[k]})
  }
  const frame=(ms=0)=>{now+=ms;const queue=[...frames.values()];frames.clear();for(const f of queue)f(now)}
  const reset=gestures(pad,left,right,(...args)=>events.push(args),settings,rail,onRailTap)
  const fire=(target,op,id,x=80,y=90,dt=10)=>{
    now+=dt
    target['onpointer'+op]({pointerId:id,clientX:x,clientY:y,preventDefault(){}})
  }
  return {pad,left,right,rail,frame,fire,events,reset,ops:()=>events.map(e=>e[0]),hold:()=>{now+=400;hold?.()}}
}

test('phone jitter permits a tap, fast travel gains distance, motion never taps',t=>{
  const {pad,fire,events,ops}=fixture(t)
  fire(pad,'down',1);fire(pad,'move',1,81);fire(pad,'up',1)
  for(const dt of [48,4]){
    fire(pad,'down',2);fire(pad,'move',2,88,90,dt);fire(pad,'up',2)
  }
  assert.deepEqual(ops(),['tap','move','move'])
  assert.ok(events[2][1]>2*events[1][1]&&events[1][1]<10)
})
test('phone drag releases exactly once on cancellation, loss and page reset',t=>{
  const {pad,fire,hold,ops,reset}=fixture(t)
  fire(pad,'down',1);hold();fire(pad,'move',1,95);fire(pad,'cancel',1)
  pad.onlostpointercapture({pointerId:1});reset();fire(pad,'up',1)
  assert.deepEqual(ops(),['down','move','up'])
})
test('left button supports repeated finger strokes and ignores an unrelated tap',t=>{
  const {pad,left,right,fire,ops}=fixture(t)
  fire(left,'down',1);fire(right,'down',2);fire(right,'up',2)
  for(const id of [3,4]){
    fire(pad,'down',id);fire(pad,'move',id,102);fire(pad,'up',id)
  }
  fire(left,'up',1)
  assert.deepEqual(ops(),['down','move','move','up'])
})
test('lifting one of two fingers does not turn a scroll into a click or move',t=>{
  const {pad,fire,ops,frame}=fixture(t)
  fire(pad,'down',1);fire(pad,'down',2,150)
  fire(pad,'move',1,92);fire(pad,'move',2,162);frame();fire(pad,'up',2,162,90,120);fire(pad,'move',1,152);fire(pad,'up',1)
  assert.deepEqual(ops(),['scroll'])
})
test('pinch direction, reversal, and parallel movement keep independent intents',t=>{
  const {pad,fire,ops,frame,reset}=fixture(t)
  const pair=(op,d,y=90)=>{fire(pad,op,1,150-d,y,80);fire(pad,op,2,150+d,y);frame()}
  pair('down',35);pair('move',48);pair('move',50,112);pair('move',25,112)
  fire(pad,'up',1);fire(pad,'up',2)
  assert.deepEqual(ops(),['zoomIn','zoomOut'])
  pair('down',35);pair('move',35,117);pair('move',52,131)
  reset();frame()
  assert.deepEqual(ops(),['zoomIn','zoomOut','scroll','scroll'])
  pair('down',40);fire(pad,'move',2,220);reset();frame()
  assert.equal(ops().length,4)
})
test('three fingers must agree and can trigger only once per stroke',t=>{
  const {pad,fire,ops}=fixture(t)
  const three=(op,x=0,y=0)=>{for(let i=1;i<=3;i++)fire(pad,op,i,i*45+x,120+y)}
  for(const [x,y] of [[-60,0],[65,1],[0,-56],[2,58]]){
    three('down');three('move',x,y);three('move',2*x,2*y);three('up')
  }
  three('down');fire(pad,'move',1,200);three('up')
  three('down');fire(pad,'down',4);three('move',80,0);three('up');fire(pad,'up',4)
  assert.deepEqual(ops(),['nextSpace','previousSpace','missionControl','appWindows'])
})
test('a slightly late third finger can still swipe without inheriting two-finger inertia',t=>{
  const {pad,fire,ops,frame}=fixture(t)
  fire(pad,'down',1);fire(pad,'down',2,150)
  fire(pad,'move',1,90);fire(pad,'move',2,160);frame()
  fire(pad,'down',3,225)
  for(let i=1;i<=3;i++)fire(pad,'move',i,20+i*70,48)
  for(let i=3;i>0;i--)fire(pad,'up',i)
  frame(50)
  assert.deepEqual(ops(),['scroll','missionControl'])
})
test('side handle keeps rolling at rest, centers, stops immediately and never catches up',t=>{
  const {pad,left,rail,fire,events,reset,frame}=fixture(t)
  for(const op of ['up','cancel','rotate','lost']){
    fire(rail,'down',1);fire(rail,'move',1,30,90)
    fire(pad,'down',2);fire(pad,'up',2);fire(left,'down',3);fire(left,'up',3)
    fire(rail,'move',1,30,94);frame(60)
    assert.equal(events.length,0)
    fire(rail,'move',1,0,120)
    assert.equal(rail.style['--offset'],'30px')
    for(let i=0;i<15;i++)frame(30)
    const down=events.splice(0)
    assert.ok(down.length>=10&&down.every(([op,x,y])=>op==='scroll'&&x===0&&y<0))
    fire(rail,'move',1,10,90);frame(30);frame(30)
    assert.equal(events.length,0)
    fire(rail,'move',1,10,-50);frame(3000);frame(30)
    assert.ok(events.length===2&&events.splice(0).every(([op,x,y])=>op==='scroll'&&x===0&&y>0&&y<=7))
    if(op==='rotate')reset()
    else if(op==='lost')rail.onlostpointercapture({pointerId:1})
    else fire(rail,op,1)
    fire(rail,'move',1,0,40);frame(50);frame(80)
    assert.equal(rail.style['--offset'],undefined)
    assert.deepEqual(events,[])
  }
})
test('wheel multipliers change full travel independently, without overriding precision near neutral',t=>{
  const settings={speed:1,natural:false,wheelSpeed:3}
  const {rail,fire,events,frame}=fixture(t,settings)
  const hold=(rate,offset)=>{
    settings.wheelSpeed=rate
    fire(rail,'down',1,30,200)
    fire(rail,'move',1,30,200+offset)
    for(let i=0;i<50;i++)frame(20)
    fire(rail,'up',1);frame(200)
    return events.splice(0).reduce((sum,[op,x,y])=>{
      assert.equal(op,'scroll');assert.equal(x,0);return sum+y
    },0)
  }
  for(const rate of [.5,1,3,4.5,8]){
    assert.ok(Math.abs(hold(rate,-150)-172*rate)<=1)
    assert.ok(Math.abs(hold(rate,150)+172*rate)<=1)
  }
  assert.ok(hold(8,-6)<40)
  assert.equal(hold(8,0),0)
})
test('a wheel drag, cancellation or long hold cannot count as a fullscreen exit tap',t=>{
  let taps=0
  const {rail,fire}=fixture(t,undefined,()=>taps++)
  fire(rail,'down',1);fire(rail,'up',1,80,90,600)
  fire(rail,'down',1);fire(rail,'cancel',1);fire(rail,'up',1)
  fire(rail,'down',1);fire(rail,'move',1,80,115);fire(rail,'move',1,80,90);fire(rail,'up',1)
  assert.equal(taps,0)
  fire(rail,'down',1);fire(rail,'up',1)
  assert.equal(taps,1)
})
test('native pad confines addresses, rejects tampering and replay, carries fractions and clamps display edges',
 {skip:process.platform!=='darwin',timeout:90000},async t=>{
  const dir=await mkdtemp(path.join(os.tmpdir(),'nuphy-pad-test-'))
  t.after(()=>rm(dir,{recursive:true,force:true}))
  const file=path.join(dir,'main.swift'),bin=path.join(dir,'check')
  await writeFile(file,String.raw`
import Foundation
import AppKit
import CryptoKit
let lan=PadAddress(name:"en0",ip:"10.1.2.10",mask:0xffffff00)
precondition(lan.permits("10.1.2.20") && !lan.permits("10.1.3.1") && !lan.permits("invalid"))
let secret=PadWire.secret()
let stream=PadWire(secret)
var nonce=stream.challenge
nonce[8] ^= 1
let data=try JSONSerialization.data(withJSONObject:["hello","iPhone"])
let box=try ChaChaPoly.seal(data,using:SymmetricKey(data:secret),nonce:ChaChaPoly.Nonce(data:nonce))
let packet=box.ciphertext+box.tag
let original=try stream.open(packet)
precondition(original?.first as? String=="hello")
precondition((try? stream.open(packet))==nil)
precondition((try? PadWire(secret).open(packet))==nil)
let tampered=PadWire(secret)
var seed=tampered.challenge
seed[8] ^= 1
let box2=try ChaChaPoly.seal(data,using:SymmetricKey(data:secret),nonce:ChaChaPoly.Nonce(data:seed))
var modified=box2.ciphertext+box2.tag
modified[modified.startIndex] ^= 1
precondition((try? tampered.open(modified))==nil)
var points=[CGPoint](),types=[CGEventType]()
var cursor=CGPoint(x:2,y:5)
let pointer=PointerOutput(post:{ e in cursor=e.location;points.append(cursor);types.append(e.type) },
    location:{ cursor },screens:{ [CGRect(x:-100,y:0,width:100,height:50),CGRect(x:0,y:0,width:100,height:100)] })
for _ in 0..<10 { pointer.send("move",x:0.1,y:0) }
precondition(cursor.x==3)
pointer.send("move",x:-10,y:0)
precondition(cursor.x == -7)
pointer.send("move",x:-200,y:-100)
precondition(cursor.x == -100 && cursor.y == 0)
pointer.send("down",x:0,y:0)
pointer.send("scroll",x:0,y:10)
pointer.send("move",x:103,y:20)
pointer.release()
pointer.release()
precondition(types.suffix(3)==[.leftMouseDown,.leftMouseDragged,.leftMouseUp])
precondition(cursor.x==3 && cursor.y==20)
var keys=[CGEvent]()
let commands=PointerOutput(post:{keys.append($0)},location:{cursor})
commands.send("key",x:0,y:0)
commands.send("zoomIn",x:1,y:0)
precondition(keys.isEmpty)
commands.send("down",x:0,y:0)
commands.send("nextSpace",x:0,y:0)
commands.release()
precondition(keys.map{$0.type} == [.leftMouseDown,.leftMouseUp])
keys=[]
commands.send("zoomOut",x:0,y:0)
commands.send("zoomIn",x:0,y:0)
commands.send("missionControl",x:0,y:0)
commands.send("previousSpace",x:0,y:0)
precondition(keys.map{$0.type} == [.flagsChanged,.keyDown,.keyUp,.flagsChanged,.flagsChanged,.keyDown,.keyUp,.flagsChanged])
precondition(keys.map{$0.getIntegerValueField(.keyboardEventKeycode)} == [55,27,27,55,59,126,126,59])
precondition(keys[0...2].allSatisfy{$0.flags.contains(.maskCommand)} && !keys[3].flags.contains(.maskCommand))
precondition(keys[4...6].allSatisfy{$0.flags.contains(.maskControl)} && !keys[7].flags.contains(.maskControl))
precondition(keys[5...6].allSatisfy{$0.flags.contains(.maskNumericPad) && $0.flags.contains(.maskSecondaryFn)})
print("ok")
`)
  const run=promisify(execFile)
  await run('swiftc',[file,'native/trackpad/PadWire.swift','native/trackpad/PointerOutput.swift','-o',bin])
  assert.equal((await run(bin)).stdout.trim(),'ok')
})
