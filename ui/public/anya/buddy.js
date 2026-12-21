// Live full-body reactions. Screen coordinates and placement stay in AppKit.
(()=>{
  'use strict';
  const root=document.getElementById('anya-living-desk'),$=s=>root.querySelector(s);
  const face=$('.ac-face'),fx=$('.ac-fx'),mini=$('.ac-mini'),label=mini.querySelector('b');
  const cards=Array.from(mini.querySelectorAll('button')), images={};
  for(const id of [2,12]){const pic=new Image();pic.src=id+'.webp';images[id]=pic}
  const peanut=new Image();
  peanut.src='peanut.svg';
  let snack=null;
  const names={1:'睡着了',2:'微笑',3:'晕乎乎',4:'眯眼笑',5:'得意地偷笑',6:'笑开了花',7:'吓了一跳',12:'眼睛亮了',13:'悄悄偷看',14:'有点委屈',15:'握紧小拳头',16:'迫不及待',17:'眨左眼',18:'眨右眼',19:'挥左手',20:'挥右手'};
  const cap=(v,lo,hi)=>Math.max(lo,Math.min(v,hi)),now=()=>performance.now();
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');

  const state={x:1,tuck:false};
  let box={x:0,y:0,w:0,h:0},key=0,mode='idle',game=null,dragging=false,english=false;
  const gestures=new AnyaGestures();
  const timeouts=new Set();
  function later(ms,fn){const id=setTimeout(()=>{timeouts.delete(id);fn()},ms);timeouts.add(id)}

  const stage=$('.ac-portrait'),player=makePlayer(images,peanut);
  const peak={idle:0,sleep:5.2,press:2.2,wave:1,laugh:1.31,spin:1.2,feed:1.52,scare:1.31,sad:2.1,wink:.92,peek:2.31};
  const soften=x=>{const v=cap(x,0,1);return v*v*(3-2*v)};
  const poses={
    closed:player.sample('sleep',4.8).f,looking:player.sample('peek',.95).f,
    eager:player.sample('feed',.68).f,knowing:player.sample('peek',2.33).f
  };
  let ready=false,raf=0,prior=0,drawn=null,fade=null,onScreen=true;
  let scene='idle',time=0,mirror=false,held=0,near=false;
  let aim=null,gaze=0,last=now(),lastResponse=last,rubTimer;

  function show(id){
    if(key===id)return;
    key=id;stage.setAttribute('aria-label','阿尼亚'+names[id]);
    face.dataset.reaction=String(id);
  }
  function turn(x,y){
    aim=x==null?null:{x:cap(x,-1,1),y:cap(y,-1,1)};
    startScene();
  }
  // Mirror the joints and gaze only. Keep the hair, light and dress on
  // their usual sides when the pointer approaches from the other side.
  function reflect({q,f}){
    for(const k in q)if(k.startsWith('L')){
      const other='R'+k.slice(1);
      [q[k],q[other]]=[q[other],q[k]];
    }
    for(const k of ['x','lean','angle','head','dx','tiltHem','flap','tip'])q[k]*=-1;
    for(const k of ['lookX','neckX','r0','m13','m14'])f[k]*=-1;
    [f.winkL,f.winkR]=[f.winkR,f.winkL];
  }
  function play(name,offset=0,reverse=false,blendSeconds=0){
    scene=name;time=offset;mirror=reverse;held=0;prior=0;fade=null;
    if(drawn&&!reduced.matches){
      const {q,flight}=drawn;
      const reach=Math.max(Math.abs(q.L2+36),Math.abs(q.R2+36));
      // Preserve the arc of an interrupted jump and guide a raised hand
      // in front of the sleeve before reaching the next starting pose.
      const hold=!blendSeconds&&(!!flight||reach>36||q.L7<.98||q.R7<.98);
      const span=blendSeconds||Math.max(flight?flight.land-flight.t+.281:0,.115+reach*.00311+(q.support||0)*.12);
      fade={from:drawn,hold,span,elapsed:0};
    }
    startScene();
  }
  function begin(next){
    timeouts.forEach(v=>clearTimeout(v));timeouts.clear();
    clearTimeout(rubTimer);
    if(game){
      game=null;mini.hidden=true;cards.forEach(b=>b.classList.remove('looking'));
    }
    fx.replaceChildren();
    if(next!=='reply'&&next!=='idle')gestures.reset();
    lastResponse=now();mode=next;aim=null;gaze=0;snack=null;near=false;
  }
  function normal(){
    begin('idle');last=now();show(2);play('idle');
  }
  function respond(id,name,offset=0,reverse=false){
    begin('reply');show(id);play(name,offset,reverse);
  }
  const onCheek=(x,y)=>y>=.24&&y<=.305&&Math.abs(x)>=.025&&Math.abs(x)<=.092;
  function pat(x=0,y=0){
    gestures.reset();
    if(onCheek(x,y)){respond(x<0?17:18,'wink',0,x>0);return}
    const pressed=mode==='touch';
    begin('reply');show(4);
    // A settings tap includes the compression. A physical tap resumes
    // the same pose from mouse-down instead of bouncing a second time.
    if(pressed&&time>=.74)play('press',1.661,false,.105);
    else if(!pressed)play('press',.49);
    else startScene();
  }
  function glance(x,y,at){
    if(state.tuck||game||dragging||mode==='feed'||mode==='bite'||mode==='touch'||!box.h)return;
    const dx=(x-box.x-box.w/2)/box.h,dy=(y-box.y)/box.h;
    const dist=Math.hypot(dx,dy-.26);
    if(dist<1.12)last=now();
    if(mode==='sleep'){
      if(dist>.72)return;
      if(time<3.45)normal();
      else {begin('reply');show(2);play('sleep',6.94,false,.22)}
    }
    const action=gestures.move(dx,dy,at);
    clearTimeout(rubTimer);
    if(gestures.pendingRub)rubTimer=setTimeout(()=>{
      if(gestures.finishRub(at))respond(6,'laugh');
    },120);
    if(action==='dizzy')respond(3,'spin');
    else if(action==='rub')respond(6,'laugh');
    else if(action==='left'||action==='right')respond(action==='left'?19:20,'wave',0,action==='left');
    else if(mode==='idle'){
      if(dist>1.55)turn();
      else turn(dx*.9*cap(2.1-dist,0,1),(dy-.26)*cap(1.7-dist,0,1));
    }
  }
  function advance(dt){
    if(fade)fade.elapsed+=dt;
    if(fade?.hold)return;
    if(mode==='feed'){
      // The native mouse can stop or move away at any point in a throw.
      // Advance along the same arm path in both directions.
      const dest=near?2.065:.66;
      time+=cap(dest-time,-dt*1.8,dt*(near?2.7:1.9));
      return;
    }
    time+=dt;
    if(mode==='reply'&&scene==='press'&&time>=.755&&time<1.66){
      play('press',1.661,false,.105);return;
    }
    if(mode==='touch'){
      held+=Math.max(0,time-1.32);time=Math.min(1.32,time);
    }else if(mode==='sleep'&&time>=6.93){
      // Repeat only the standing breath, without replaying the eye rub.
      play('sleep',4.20,false,.24);
    }else if(mode==='bite'){
      if(time>=2.245)show(4);
      if(time>=player.duration.feed)normal();
    }else if(mode==='reply'){
      if(time>=(scene==='wink'?1.97:player.duration[scene]))normal();
    }else time%=player.duration[scene];
  }
  function render(dt){
    const reducedTime=mode==='touch'&&scene==='press'?1:mode==='bite'?2.91:mode==='reply'&&scene==='sleep'?9.58:peak[scene];
    const a=player.sample(scene,reduced.matches?reducedTime:time);
    const {f,q}=a;
    if(mirror)reflect(a);
    if(mode==='touch'&&scene==='press'&&held>0&&!reduced.matches){
      const inhale=Math.sin(held*2.42),sway=Math.sin(held*1.77);
      q.breath+=.52*inhale;q.head+=1.25*sway;q.down+=1.8*inhale;
      q.L2+=sway;q.R2-=sway;f.lookX+=.31*sway;
      const d=held%3.36-1.62;
      if(d>0&&d<.226)q.shut=Math.sin(d/.226*Math.PI)**2;
    }
    if(mode==='carry'||mode==='guess'||mode==='tucked'||mode==='wake'){
      const pose=mode==='carry'?poses.eager:mode==='wake'?poses.knowing:
        key===13?poses.looking:poses.closed;
      Object.assign(f,pose);q.proud=0;q.shut=0;
      if(mode==='guess'&&key===13)f.peek=1;
    }
    if(drawn&&!reduced.matches&&(aim||gaze>.001)){
      gaze+=((aim?1:0)-gaze)*(1-Math.exp(-dt*10));
      for(const k of ['lookX','lookY','neckX','neckY']){
        const target=aim?aim[k.endsWith('X')?'x':'y']:f[k];
        const strength=mode==='feed'?1-soften((time-1.63)/.43):1;
        const value=f[k]+(target-f[k])*strength*gaze;
        f[k]=value+(drawn.f[k]-value)*Math.exp(-dt*(k.startsWith('look')?29:12));
      }
    }
    drawn=fade?player.settle(fade.from,a,fade.elapsed/fade.span,fade.hold,fade.span):a;
    if(fade&&fade.elapsed>=fade.span)fade=null;
    drawn.side=state.x;
    if(snack&&!reduced.matches)drawn.bite={...snack,age:time-2.08};
    player.paint(stage,drawn);
  }
  function step(stamp){
    raf=0;
    if(document.hidden||!onScreen||!root.isConnected){prior=0;return}
    const dt=prior?Math.min(.067,Math.max(0,(stamp-prior)*.001)):0;
    const quiet=!fade&&(mode==='idle'||mode==='guess'||(mode==='sleep'&&time>3.7));
    if(!reduced.matches&&prior&&dt<(quiet?.045:.012)){startScene();return}
    prior=stamp;
    advance(dt);render(dt);
    if(!reduced.matches&&(mode!=='tucked'||fade))startScene();
  }
  function startScene(){
    if(ready&&!raf&&onScreen&&!document.hidden&&root.isConnected)raf=requestAnimationFrame(step);
  }
  const refresh=()=>{prior=0;startScene()};
  document.addEventListener('visibilitychange',refresh);
  reduced.addEventListener?.('change',()=>{fade=null;refresh()});
  if(globalThis.IntersectionObserver)new IntersectionObserver(entries=>{
    onScreen=entries[0].isIntersecting;refresh();
  }).observe(root);
  setInterval(()=>{
    if(!ready||!onScreen||!root.isConnected||document.hidden||state.tuck||game||dragging)return;
    if(mode==='idle'&&now()-last>28000){begin('sleep');show(1);play('sleep')}
    if(reduced.matches&&(mode==='reply'||mode==='bite')&&now()-lastResponse>1350)normal();
  },200);

  const notify=what=>window.webkit.messageHandlers.anya.postMessage(what);
  function startGame(){
    begin('guess');play('idle');
    game={guess:null,done:false,enter:null,fallback:Math.random()>.5?1:0};
    cards.forEach((b,i)=>{
      b.disabled=false;b.classList.remove('ac-reveal','ac-nut');
      b.setAttribute('aria-label',english?['Hide on the left','Hide on the right'][i]:['藏在左边','藏在右边'][i]);
      b.querySelector('use').setAttribute('href','#ac-back');
    });
    label.textContent=english?'Hide the peanut!':'花生藏在哪张牌下？';
    mini.hidden=false;show(1);
    if(!reduced.matches)mini.animate([{opacity:0},{opacity:1}],{duration:220});
  }
  function hoverCard(i){
    if(!game||game.done||game.enter===i)return;
    game.enter=i;
    cards.forEach((c,j)=>c.classList.toggle('looking',i===j));
    if(i<0||game.guess!==null)return;
    const current=game;
    later(170,()=>{
      if(game!==current||game.done||game.guess!==null||game.enter!==i)return;
      game.guess=i;show(13);play('idle',time,false,.145);
      later(625,()=>{if(game===current&&!game.done){show(1);play('idle',time,false,.15)}});
    });
  }
  function pick(i){
    if(!game||game.done||i<0)return;
    const guess=game.guess??game.fallback,win=guess===i;
    game.done=true;turn();
    cards.forEach((card,j)=>{
      card.disabled=true;card.classList.remove('looking');card.classList.add('ac-reveal');
      if(i===j)card.classList.add('ac-nut');
      card.querySelector('use').setAttribute('href',i===j?'#ac-shell':'#ac-miss');
      if(!reduced.matches)card.animate([{transform:'rotateY(78deg)'},{transform:'rotateY(0deg)'}],{duration:330,easing:'ease-out'});
    });
    const side=guess===0?'左':'右';
    label.textContent=english?(win?'I knew it!':'Oops, wrong card!'):(win?'嘿嘿，就知道是'+side+'边！':'诶？我猜的是'+side+'边！');
    mode='result';show(win?5:7);
    play(win?'peek':'scare',win?1.72:0,false,win?.38:.14);
    later(2300,()=>{normal();notify('finished')});
  }
  cards.forEach((b,i)=>b.addEventListener('click',()=>pick(i)));
  function cardAt(x,y){return cards.indexOf(document.elementFromPoint(x,y)?.closest('.ac-pick'))}

  // AppKit positions this small transparent view. The animation itself stays in
  // the same canvas during a resize, a drag, a peek or a new reaction.
  window.anya=(op,p)=>{
    const [x,y,h,side,tuckOffset,tucked,en]=p;
    switch(op){
      case 'layout': {
        const w=h*.85;
        const height=cap(Math.ceil(h/16)*40,720,1120);
        if(stage.height!==height){
          stage.height=height;stage.width=height*.85;
          if(drawn)player.paint(stage,drawn);
        }
        english=!!en;
        state.x=side;state.tuck=!!tucked;
        box={x:x-w/2,y,w,h,sw:root.clientWidth,sh:root.clientHeight};
        face.style.cssText='left:'+box.x+'px;top:'+y+'px;width:'+w+'px;height:'+h+'px;translate:0 '+(tucked?h*tuckOffset:0)+'px';
        mini.classList.toggle('ac-other',side<.5);
        startScene();break;
      }
      case 'glance':
        if(game)hoverCard(cardAt(x,y));else glance(x,y,h??now());
        break;
      case 'leave':
        if(game){hoverCard(-1);break}
        if(mode==='idle')turn();
        gestures.reset();break;

      case 'touch':
        begin('touch');
        if(onCheek(x,y))play('idle',0);else play('press',.495);
        turn(x*.9,-.08);break;
      case 'pat':pat(x,y);break;
      case 'tuck':begin('tucked');show(13);play('idle');break;
      case 'wake':
        begin('wake');show(5);play('idle');later(1040,normal);break;
      case 'drag':begin('carry');dragging=true;show(12);play('idle');break;
      case 'dragLook':turn(cap(x/175,-1,1)*-.84,0);break;
      case 'drop':
      case 'reset':dragging=false;gestures.reset();normal();break;
      case 'feed':begin('feed');show(12);play('feed',.16);break;
      case 'follow':
        if(mode!=='feed')break;
        near=!!h;turn(x/.73,y/.89);show(near?16:12);break;
      case 'miss':
        if(x)respond(15,'sad');else respond(13,'peek');
        break;
      case 'eat':
        if(mode!=='feed')break;
        begin('bite');
        play('feed',2.08,false,.15);
        if(reduced.matches){show(4);break}
        // Replace the native sprite only after a matching first paint.
        snack={diameter:x,y};
        render(0);
        return new Promise(done=>requestAnimationFrame(()=>done(true)));
      case 'game':
        // A language change no longer needs a portrait layout pass.
        if(x!=null)english=!!x;
        startGame();break;
      case 'pick':pick(cardAt(x,y));break;
    }
  };
  show(2);
  Promise.all([...Object.values(images),peanut].map(pic=>pic.decode())).then(()=>{
    ready=true;render(0);startScene();notify('ready');
  }).catch(()=>notify('failed'));
})();
