// Resident full-body animation. All pose coordinates use the same 1440-unit stage.
function makePlayer(images,peanut){
  "use strict";
  let stage,g,snack=null,mode="idle",frameValues=null;
  const state={x:1},tau=Math.PI*2,rad=Math.PI/180;
  const cap=(n,a,b)=>Math.max(a,Math.min(n,b));
  const sat=n=>cap(n,0,1),mix=(x,y,w)=>x+(y-x)*w,soft=n=>sat(n)**2*(3-2*sat(n));
  let awake=false,clock=0,blinkTime=-2,chewTime=-3;
  const parts={},goal={},wires={};
  function set(name,to,speed,loss=1,delay=0){
    const part=parts[name]??={x:0,v:0};
    goal[name]=to;wires[name]={speed,loss,after:clock+delay};
  }
  const value=k=>frameValues ? frameValues[k]||0 : parts[k]?.x||0;
  function drive(dt){
    const steps=Math.max(1,Math.ceil(dt*160)),h=dt/steps;
    for(const name in parts){
      const a=parts[name],dest=goal[name],{speed:w,loss:d,after}=wires[name];
      if(after>clock)continue;
      if(Math.abs(a.v)<.0007&&Math.abs(dest-a.x)<.0002){a.v=0;a.x=dest;continue}
      for(let i=0;i<steps;i++){
        a.v+=h*(w*w*(dest-a.x)-2*d*w*a.v);a.x+=a.v*h;
      }
    }
  }

  function turn(x=0,y=0){
    x=cap(x,-1,1);y=cap(y,-1,1);
    set('lookX',x,36,.95);set('lookY',y,35,.96);
    set('neckX',x,14,.86);set('neckY',y,13,.94);
  }
  const eyeForms={
    // half-width, outside/inside corners, upper/lower lid, iris size, roundness, lashes, gaze offset, lower line
    2: [33,276,238,213.8,289,1,1,6.7,0,0],
    1: [36,260,264,270,270,.88,0,8,0,0],
    4: [38,250,246,239,239,.82,0,6.3,0,0],
    6: [36,260,248,244,244,.78,0,7.4,0,0],
    5: [39,262,260,260,275,.49,.38,3.7,12,.83],
    13:[37,257,257,249,264,.46,.48,2.4,0,1],
    12:[33.8,274,236,211,290,1.03,1,6.4,0,0],
    7: [34,267,249,205,293,.125,1.02,4.5,0,.48],
    14:[34,251,250,211,289,.685,1,1.6,0,1],
    3: [32,256,255,250,259,.16,.6,1,0,0]
  };
  // Lip outlines share control points; only one mouth is ever painted.
  // Side, two controls to centre of upper lip, two controls to centre of lower lip, teeth, slope, shift.
  const lips={
    2: [45,306,37,314,19,320,320,37,314,19,320,320,0,0,0],
    4: [47,298,36,305,17,307,307,37,311,18,316,316,12,0,0],
    6: [50,308,49,291,28,287,287,51,329,27,348,348,11,.028,0],
    1: [19,328,17,322,9,319,319,21,333,11,333,333,0,.046,0],
    13:[11,323,7,320,4,320,320,7,320,4,320,320,0,0,0],
    5: [66,321,39,326,23,327,327,39,326,23,327,327,0,-.115,6],
    12:[28,327,28,311,16,295,295,28,344,17,353,353,9,0,0],
    7: [30,308,28,288,32,291,291,34,351,43,349,349,9,-.045,1],
    14:[43,325,43,303,30,287,291,44,352,17,340,345,0,0,0],
    3: [23,316,22,305,10,298,298,24,324,14,330,330,0,-.04,1]
  };
  const moods={
    // roll at the neck, lift, cheeks, flush, sparkle, tearfulness, fright, dizzy, closed smile, sleep, smirk
    2: [0,0,0,.24,0,0,0,0,0,0,0],
    4: [-2.8,4,1,.76,0,0,0,0,.23,0,0],
    6: [2.8,-7,1,1,0,0,0,0,1,0,0],
    1: [4.8,13,0,.42,0,0,0,0,0,1,0],
    13:[-1.5,4,0,.09,0,0,0,0,0,0,0],
    5: [-3,7,.24,.23,0,0,0,0,0,0,1],
    12:[-.7,-6,0,.63,1,0,0,0,0,0,0],
    7: [-3,-8,0,0,0,0,1,0,0,0,0],
    3: [-5.4,1,0,0,0,0,0,1,0,0,0],
    14:[1.8,7,0,.7,0,1,0,0,0,0,0]
  };
  function retarget(id){
    const wink=id===17||id===18,wave=id===19||id===20;
    const k=wink||wave?2:id===16?12:id===15?14:id, falling=k===1&&mode==='sleep';
    const r=moods[k],rest=id===2,fast=k===7;
    const eyeSpeed=falling?8.6:fast?35:rest?15:23;
    eyeForms[k].forEach((num,j)=>set('e'+j,num,eyeSpeed,1));
    lips[wink||wave?4:k].forEach((num,j)=>set('m'+j,num,falling?8:fast?25:rest?13:17,1,rest?0:fast?.014:.036));
    r.forEach((num,j)=>set('r'+j,num,falling?7:j<2?(fast?20:11):j===5?10:j===3?10:16,j<2?.78:1,j===4?.065:j===5?.112:0));
    set('peek',0,23);
    set('winkL',id===17?1:0,wink?28:18);
    set('winkR',id===18?1:0,wink?28:18);
    if(wink||wave){
      set('r0',(id===17||id===19?-1:1)*(wink?5:3),13,.84);
      set('r3',wink?.85:.58,12);
    }
    if(!awake){
      for(const [n,p] of Object.entries(parts)){p.x=goal[n];p.v=0}
      awake=true;
    }
  }

  const r=i=>value('r'+i), skin='#ffeddf',ink='#30241f',pencil='#684436';
  function path(s,fill,stroke,thick=1){
    const p=typeof s==='string'?new Path2D(s):s;
    if(fill){g.fillStyle=fill;g.fill(p)}
    if(stroke){g.strokeStyle=stroke;g.lineWidth=thick;g.stroke(p)}
    return p;
  }
  function dot(x,y,w,h,fill,angle=0){
    g.beginPath();g.ellipse(x,y,Math.max(.01,w),Math.max(.01,h),angle,0,tau);g.fillStyle=fill;g.fill()
  }
  function tint(x,y,w,h,color){
    g.save();g.translate(x,y);g.scale(w,h);
    const light=g.createRadialGradient(0,0,0,0,0,1);
    light.addColorStop(0,color);light.addColorStop(1,'rgba(249,148,119,0)');
    dot(0,0,1,1,light);g.restore();
  }
  function cut(art,n){
    g.save();g.clip(art);g.drawImage(images[n],0,0);g.restore();
  }
  const scalp=new Path2D('M-4 -4H390V419L325 419C303 442 272 447 247 438Q222 431 224 398Q236 404 247 404L252 367L267 341C253 351 234 358 220 361Q191 374 159 361C136 356 126 350 116 342L133 398L134 410Q154 405 159 402Q158 436 116 441Q90 441 63 416H-4Z');
  const faceWindow=new Path2D('M87.3 233Q104 208 120 185Q127 201 143.8 207.2Q140.8 193 143 183L147.5 183Q168.5 225 207 220Q222 220 231.6 210.6Q219 199 214 185Q235 202 251.5 204.3Q246 196 243 185L245 186Q256 195 266.3 201Q268 207 268.7 216Q277 208 279.6 202Q287 219 298 235Q300.4 267 289.5 294L266 340Q251 350 224 355Q198 362 164 356Q135 351 116 340Q84 280 87.3 233Z');
  const tuft=new Path2D('M169 0H207V32L197 42L187 42L172 30Z');
  // Rig coordinates follow the transparent 765 × 1280 standing print.
  // Both feet have a fixed contact point. Bend the two knees independently
  // to absorb the weight of the dress and the head during a press.
  const frameHeight=1440;
  function cheeks(munch){
    const blush=sat(r(3)+.22*munch),happy=sat(r(8)),sorrow=sat(r(5)),star=sat(r(4)),shock=sat(r(6)),swirl=sat(r(7));
    for(const side of [-1,1]){
      const yy=292-18*happy-6*r(2),x=191.5+side*69;
      g.save();g.globalAlpha=.22+.77*blush;
      tint(x,yy,48,32,'rgba(245,126,96,.72)');
      dot(x+side*13,yy-3,3.6,2.4,'#fff6e9');g.restore();
      g.save();g.translate(x,yy);g.scale(side,1);
      g.globalAlpha=sat(.58*happy+.46*r(10)+.4*munch);
      for(let j=0;j<5;j++)path('M-20 '+(j*4-7)+'q17 -2 38 2',null,'#df765d',1.25);
      g.globalAlpha=sat(.75*star+.77*sorrow+.48*r(9));
      for(let j=0;j<5;j++)path('M'+(-14+6*j)+' 2l3 '+(8+4*Math.sin(.6*j)),null,'#dd765f',1.35);
      g.restore();
    }
    if(shock>.002){
      g.save();g.globalAlpha=shock;
      const cast=g.createLinearGradient(0,217,0,286);
      cast.addColorStop(0,'#9d756000');cast.addColorStop(.66,'#8c594aab');cast.addColorStop(1,'#975a4200');
      g.fillStyle=cast;g.fillRect(148,213,87,77);
      for(let i=0;i<8;i++)path('M'+(165+i*7)+' 205l4 '+(47+15*Math.sin(i/2)),null,'#7285b1a8',1.55);
      for(const [x,y] of [[125,311],[261,296],[247,331]]){
        dot(x,y+4*shock,3.1,3.4,'#ceaa98');dot(x,y+4*shock-2,3,2.7,'#fff9f0');
      }g.restore();
    }
    if(swirl>.005){
      g.save();g.globalAlpha=.72*swirl;
      for(let j=0;j<6;j++)path('M'+(95+8*j)+' 257l11 '+(53-5*j),null,'#8c9cbf',1.35);
      g.restore();
    }
    if(sorrow>.002){
      g.save();g.globalAlpha=.68*sorrow;tint(191,277,40,23,'#ee8968');
      for(let i=-3;i<=3;i++)path('M'+(193+i*6)+' 268l-8 12',null,'#ce775d',1.2);
      g.restore();
    }
  }

  const eyeWhite='#fcfbfa', eyelash='#251f1c';
  const sparkleShape=new Path2D('M0 -26 Q2 -3 21 0 Q2 3 0 26 Q-2 3 -21 0 Q-2 -3 0 -26Z');
  function iris(side,scale,x,y,star,shock,swirl){
    g.save();g.translate(x,y);g.scale(-side,1);
    if(scale>.03&&swirl<.99){
      g.save();g.scale(scale,scale);
      g.beginPath();g.ellipse(0,0,21.6,29.6,0,0,tau);g.clip();
      g.drawImage(images[2],side===-1?115:225.5,223.5,43.5,59.5,-21.8,-29.7,43.6,59.5);
      dot(-10,-17,7.3,9.2,'#fffefb',.39);
      dot(-8,-7.2,1.9,1.9,'#fffefb');
      if(shock>.02)dot(0,0,21.6,29.6,'rgba(28,47,41,'+shock+')');
      if(star>.005){
        g.save();g.scale(star,star);
        const lit=g.createRadialGradient(0,0,0,0,0,31);
        lit.addColorStop(0,'#fff7afa8');lit.addColorStop(1,'#ffff4000');
        dot(0,0,31,31,lit);
        const size=.96+.045*Math.sin(12*clock);
        g.scale(size,size);g.clip(sparkleShape);
        g.drawImage(images[12],133.8,229.2,42,52,-21,-26,42,52);
        path(sparkleShape,'#fff887b8','#faae33',3.4);
        g.restore();
      }
      g.restore();
    }
    if(swirl>.01){
      const u=soft(swirl);
      g.rotate(1.3*Math.sin(6*clock)+.4);
      const spin=new Path2D();
      for(let j=0;j<75;j++){
        const a=j*.161+.12,radius=(3+j*.411)*u;
        const px=Math.cos(a)*radius,py=Math.sin(a)*radius;
        j?spin.lineTo(px,py):spin.moveTo(px,py);
      }
      path(spin,null,eyelash,6.5*u);
    }
    g.restore();
  }
  function eye(side,shut){
    const v=i=>value('e'+i), tear=sat(r(5)),laugh=sat(r(8)),swirl=sat(r(7)),shock=sat(r(6)),smirk=sat(r(10)),sleep=sat(r(9)),star=sat(r(4));
    const peeking=sat(value('peek')),passive=(state.x<.5?-1:1)===side;
    const blink=Math.max(shut,passive?peeking*.96:0,sat(value(side<0?'winkL':'winkR')));
    const aperture=1-blink,wide=v(0),round=v(6)*aperture;
    const pt=256+4*sleep,oy=mix(v(1),259,blink),iy=mix(v(2),260,blink);
    const top=mix(v(3),pt+9,blink),bottom=mix(v(4),pt+9,blink);
    const ox=-wide+6*round,ix=wide;
    const sx=side===-1?132.2:250.8;
    const topPath=[ox,oy,ox-(18-13*tear-11*shock)*round+wide*.22*(1-round),mix(oy,top,.51),-wide*(.47+.22*round),top,0,top,
      wide*(.45+.03*round),top,ix-2*round-wide*.22*(1-round),mix(iy,top,.65),ix,iy];
    const bottomPath=[ix,iy,ix+3*round-wide*.22*(1-round),mix(iy,bottom,.69),wide*(.45+.18*round),bottom,0,bottom,
      -wide*(.47+.01*round),bottom,ox-(1+2*tear+1.1*shock)*round+wide*.22*(1-round),mix(oy,bottom,.36),ox,oy];
    const line=new Path2D();line.moveTo(ox,oy);line.bezierCurveTo(...topPath.slice(2,8));line.bezierCurveTo(...topPath.slice(8));
    const globe=new Path2D(line);globe.bezierCurveTo(...bottomPath.slice(2,8));globe.bezierCurveTo(...bottomPath.slice(8));globe.closePath();
    g.save();g.translate(sx+value('neckX')*1.7,0);g.scale(-side,1);
    const visible=1-soft(swirl);
    if(tear>.03){
      const dry=side===1?value('wipe'):0,a=sat((tear-.23)/.77)*(1-dry),extend=(1-dry)*soft((tear-.48)/.52)*(side===-1?44:31);
      g.save();g.globalAlpha=a;
      const channel=new Path2D('M-17 279Q-9 286 -13 '+(289+extend*.62)+' C-26 '+(292+extend)+' 6 '+(299+extend)+' 1 '+(283+extend)+' Q-4 288 7 279Z');
      path(channel,'#fafafa','#796b60',1.2);dot(-6,284+extend,5,4,'#dddcd9');
      dot(-7,285,12,4,'#fafafa');g.restore();
    }
    if(visible>.005){
      g.save();g.globalAlpha=visible;
      if(bottom-top>1.6){
        g.save();g.clip(globe);g.fillStyle=eyeWhite;g.fillRect(-52,180,108,128);
        const shadow=g.createLinearGradient(0,top,0,top+18);
        shadow.addColorStop(0,'#3e363538');shadow.addColorStop(1,'#8e7c6800');
        g.fillStyle=shadow;g.fillRect(-58,top,116,18);
        const gaze=-(value('lookX')*6.4+v(8)+(passive?0:(state.x<.5?12:-12)*peeking))*side;
        const iy0=253.3+smirk*9+4*peeking-7*sat(r(2))-7*tear+value('lookY')*5;
        iris(side,v(5),3.9+gaze,iy0,star,shock,0);
        g.restore();
      }
      if(v(9)>.04||tear>.02){
        const lid=new Path2D();
        lid.moveTo(ix,iy);lid.bezierCurveTo(...bottomPath.slice(2,8));lid.bezierCurveTo(...bottomPath.slice(8));
        g.save();g.globalAlpha=visible*sat(v(9))*aperture;path(lid,null,'#453530',1.65);
        if(tear>.05){g.globalAlpha=visible*sat(tear);dot(-6,bottom-.6,8,2.8,eyeWhite)}
        g.restore();
      }
      // Follow the changing tangent of the top eyelid, including each individual lash.
      const pts=[];
      for(let i=0;i<=32;i++){
        const j=i<=16?0:6,t=(i-(j?16:0))/16,q=1-t;
        const f=d=>q*q*q*topPath[j+d]+3*t*q*q*topPath[j+d+2]+3*q*t*t*topPath[j+d+4]+t*t*t*topPath[j+d+6];
        pts.push([f(0),f(1)]);
      }
      const upper=[],lower=[],crease=[],dots=[];
      const weight=mix(v(7),7.3,blink),fan=sat((weight-2.5)/3)*(1-tear);
      for(let i=0;i<pts.length;i++){
        const p=pts[i],p0=pts[Math.max(0,i-1)],p1=pts[Math.min(32,i+1)],a=i/32;
        const dx=p1[0]-p0[0],dy=p1[1]-p0[1],length=Math.hypot(dx,dy)||1,ux=dy/length,uy=-dx/length;
        const thick=weight*(.21+Math.sin(Math.PI*(a*.98+.01))**.5)*(.96-.42*a**3);
        const P=v=>[p[0]+ux*v,p[1]+uy*v];
        upper.push(P(thick*.64));lower.push(P(-thick*.36));crease.push(P(6.3+weight*.28));
        dots.push({x:p[0],y:p[1],ux,uy,thick});
      }
      const edge=new Path2D();edge.moveTo(...upper[0]);
      for(const p of [...upper,...lower.reverse()])edge.lineTo(...p);
      edge.closePath();path(edge,eyelash);
      const fold=new Path2D();fold.moveTo(...crease[8]);for(let j=9;j<30;j++)fold.lineTo(...crease[j]);
      g.save();g.globalAlpha=visible*(.75-.66*tear);path(fold,null,'#725247',1.2);g.restore();
      if(fan>.03){
        for(const j of [2,4,6,8]){
          const {x,y,ux,uy,thick}=dots[j],h=fan*(j<6?6:4.1)+thick*.4;
          const tip=new Path2D();tip.moveTo(...pts[j-1]);
          tip.quadraticCurveTo(x+ux*h*.32,y+uy*h*.35,x+ux*h-4*fan,y+uy*h-1);
          tip.quadraticCurveTo(x+ux*h*.61,y+uy*h*.59,...pts[j+1]);
          path(tip,eyelash,eyelash,1.1);
        }
        if(laugh>.05){g.globalAlpha=visible*laugh;dot(-19,top+1,2.5,1.6,'#fffbf4');dot(-14,top-.5,1.35,.9,'#fff')}
      }
      const lowerAmt=visible*sat((bottom-top-33)/36)*(1-tear);
      if(lowerAmt>.05){
        g.globalAlpha=lowerAmt;
        for(let i=-1;i<=1;i++){
          const x=i*7-3,y=bottom-.02*x*x;
          path('M'+x+' '+y+'l-1.3 2.4',null,pencil,1.5);
        }
      }
      g.restore();
    }
    if(swirl>.01)iris(side,0,1,250,0,0,swirl);
    if(shock>.03){
      g.save();g.globalAlpha=shock;path('M-14 297q15 5 27 -1M-12 300q14 5 24 0',null,'#866f62',1.18);g.restore()
    }
    if(star+shock+tear+smirk>.1){
      g.save();g.globalAlpha=sat(star+shock+tear+smirk)*.84;
      const y=204+38*smirk-6*tear;
      path('M-25 '+y+'Q3 '+(y-11)+' 37 '+(y+17*shock-12*tear+2*smirk),null,'#7e4538',2.05);
      g.restore();
    }
    g.restore();
  }

  function mouth(bite){
    const closed=snack?.closure||0;
    const m=j=>value('m'+j);
    const laugh=sat(r(8)),smirk=sat(r(10)),sad=sat(r(5)),stun=sat(r(6));
    const breath=Math.sin(clock*2)*r(9);
    const jig=(Math.sin(clock*16)*laugh*2.1+Math.sin(clock*25)*sad*1.48);
    const n=(1-.31*bite)*(1-.63*closed),w=m(0)*n;
    const cy=317+3*bite;
    const top=mix(m(6)+2*bite,cy,closed),bottom=mix(m(11)+jig+2*breath-3*bite,cy,closed);
    const y=mix(m(1)+4*bite,cy-3,closed);
    g.save();g.translate(191.5+m(14)+value('neckX')*1.5,316);g.rotate(m(13));g.translate(0,-316);
    const lip=new Path2D();lip.moveTo(-w,y);
    const t1=mix(m(3)+4*bite,cy-1,closed),t2=mix(m(5)+2*bite,cy,closed);
    const b1=mix(m(8)-bite*2,cy-1,closed),b2=mix(m(10)+jig-bite*3,cy,closed);
    lip.bezierCurveTo(-m(2)*n,t1,-m(4)*n,t2,0,top);
    lip.bezierCurveTo(m(4)*n,t2,m(2)*n,t1,w,y);
    lip.bezierCurveTo(m(7)*n,b1,m(9)*n,b2,0,bottom);
    lip.bezierCurveTo(-m(9)*n,b2,-m(7)*n,b1,-w,y);
    lip.closePath();
    if(bottom-top>.65){
      g.save();g.clip(lip);
      const inner=g.createLinearGradient(0,top,0,bottom);
      inner.addColorStop(0,'#a16f62');inner.addColorStop(1,'#cea08a');
      g.fillStyle=inner;g.fillRect(-85,278,170,95);
      const tongue=top+(bottom-top)*.3+stun;
      const tonguePath=new Path2D();tonguePath.moveTo(-w-5,bottom+7);
      tonguePath.quadraticCurveTo(-w*1.33,tongue+4,-w*.3,tongue);
      tonguePath.bezierCurveTo(w*.58,tongue-3,w*1.32,tongue+5,w+5,bottom+7);
      path(tonguePath,'#e9b89f');
      if(m(12)>.2){
        const teeth=top+m(12),a=teeth+2*stun+3*laugh;
        const rim=new Path2D();rim.moveTo(-80,275);rim.lineTo(80,275);rim.lineTo(80,a-9);
        rim.quadraticCurveTo(0,teeth+9-(a-teeth),-80,a-9);rim.closePath();
        path(rim,'#fbfaf9','#7b5448',.9);
      }g.restore();
    }
    path(lip,null,pencil,1.43+.39*smirk+.25*stun);
    const morsel={lip,centre:(top+bottom)/2,pose:g.getTransform()};
    if(smirk>.01){
      g.globalAlpha=sat(smirk);path('M-23 337Q4 343 25 336M62 315q9 6 3 7M-65 321l2 -2',null,pencil,1.4);
      path('M69 308q13 8 7 10',null,'#d4a78f',2.7);
    }
    g.restore();
    return morsel;
  }
  // The timeline is evaluated in seconds. Hermite curves keep velocities continuous
  // at the in-betweens and come to rest where a movement reverses direction.
  const s=Math.sin,c=Math.cos;
  function curve(t,list){
    let i=0;
    while(i+2<list.length && t>=list[i+2])i+=2;
    if(i+2>=list.length || t<=list[0])return list[i+1];
    function tangent(j){
      if(j<=0||j>=list.length-2)return 0;
      const a=(list[j+1]-list[j-1])/(list[j]-list[j-2]);
      const b=(list[j+3]-list[j+1])/(list[j+2]-list[j]);
      return a*b>0?2*a*b/(a+b):0;
    }
    const h=list[i+2]-list[i],x=(t-list[i])/h;
    return mix(list[i+1],list[i+3],soft(x))+x*(1-x)*h*((1-x)*tangent(i)-x*tangent(i+2));
  }
  const duration={sleep:9.6,press:3.5,wave:3.8,laugh:3.25,spin:4.1,feed:4.8,scare:3.2,sad:4.6,peek:4.1,wink:4.25,idle:6.6};
  const cues={
    sleep:[[.16,'look',.15,.32],[.45,'blink'],[.78,1,'','sleep'],[1.2,'look',0,.5],[6.97,2,'','idle'],[7.03,'look',-.25,-.6],[7.36,'blink'],[7.86,'look',0,-.4],[8.46,4,'smile'],[8.65,'look',0,0],[9.02,2]],
    press:[[.12,'blink'],[.49,'hold',1],[.84,'look',.08,-.64],[1.66,'hold',0],[1.68,4,'smile'],[2.47,'look',0,0],[2.67,2]],
    wave:[[.22,'look',.76,-.32],[.38,20,'pop'],[1.89,2],[2.34,'look',.44,.12],[2.48,'blink'],[2.9,'look',0,0]],
    laugh:[[.14,'look',0,-.4],[.43,6,'happy'],[1.78,4,'smile'],[2.01,'look',0,0],[2.43,2]],
    spin:[[.1,'look',-.97,-.38],[.35,'look',.86,-.37],[.56,3,'wobble'],[.69,'look',0,0],[2.76,2,'nod'],[2.77,'blink'],[3.15,'blink']],
    feed:[[.16,'look',-.9,.12],[.29,12,'pop'],[.68,'look',-.72,-.44],[1.03,16,'happy'],[1.32,'look',-.3,.45],[1.76,'look',0,.63],[2.08,'taste'],[2.245,4,'nod'],[3.1,'look',0,0],[3.82,2]],
    scare:[[.15,'look',-.73,-.65],[.52,7,'jump'],[1.9,2],[1.95,'blink'],[2.35,'look',0,0],[2.43,'blink']],
    sad:[[.24,14,'shy'],[.31,'look',-.24,.67],[1.56,15,'shy'],[2.8,'look',.4,-.1],[3.35,2],[3.52,'blink'],[3.8,'look',0,0]],
    wink:[[.24,'look',-.55,-.05],[.46,17,'smile'],[1.21,2],[1.34,'look',0,0]],
    peek:[[.17,'look',-.89,.15],[.43,13,'shy'],[1.33,'look',.8,-.23],[1.72,5,'smile'],[2.92,2],[3.05,'blink'],[3.36,'look',0,0]],
    idle:[[.53,'blink'],[1.18,'look',.68,.23],[2.58,'look',0,0],[3.49,'blink'],[3.98,'look',-.72,-.17],[5.31,'look',-.3,.22],[5.65,'blink'],[5.72,'look',0,0]]
  };
  // A gesture is keyed at the elbow, forearm azimuth and projection,
  // wrist rotation, palm opening, finger curl and depth relative to the dress.
  // The negative angle path brings a hand UP across the torso, not down
  // alongside it. The large turns are hidden in the near edge-on view.
  const hips=[229,82,-36,135,-8,0,0,1];
  const inClear=[233,81,-39,77,-22,0,0,0];
  const across=[197,116,-78,93,-21,0,0,0];
  const mid=[173,127,-107,96,-21,0,0,0];
  const liftArm=[159,110,-136,120,-13,0,0,0];
  const reach=[156,88,-148,134,-13,0,0,0];
  const sideClear=[225,90,-14,73,11,0,0,0];
  const spread=[219,94,51,107,-6,.93,0,0];
  const waveHi=[217,60,-204,137,3,.96,0,0];
  const cheek=[157,86,-154,127,-18,0,0,0];
  const rubEye=[157,43,-154,145,-13,0,1,0];
  const pillow=[121,102,-160,129,-32,0,0,0];
  const cradling=[136,134,-94.15,190,-2.5,0,0,0];
  function poseAt(t,keys){
    return hips.map((_,k)=>curve(t,keys.flatMap(([time,v])=>[time,v[k]])));
  }
  function hop(q,t,start,span,rise,press,lead,land,lag){
    // The low point, push-off, free flight and landing share derivatives.
    const end=start+span,u=sat((t-start)/span),v=4*rise/span;
    const heel=rise*.17;
    const p=sat((t-start+lead)/lead),b=sat((t-end)/lag);
    const h=4*rise*u*(1-u);
    let base=0;
    if(t<start-lead)base=press*soft(1+(t-start+lead)/.263);
    else if(t<start)base=mix(press,-heel,soft(p))+v*lead*p*p*(1-p);
    else if(t<end)base=-heel-h;
    else if(t<end+lag)base=mix(-heel,land,soft(b))+v*lag*b*(1-b)**2;
    else base=curve(t-end-lag,[0,land,.31,-1.5,.58,0]);
    // Unroll heel first and leave the toes last. The leading foot
    // reaches the floor first, the other follows a fraction later.
    const contact=Math.max(0,Math.min(t-start,end-t));
    const travel=h-v*contact*(1-sat(contact/(span*.287)))**2.32;
    q.lift=travel;
    q.y=travel+base;
    q.Rroll=soft((t-start+.076)/.108)*soft((end+.081-t)/.107);
    q.Lroll=soft((t-start+.078)/.119)*soft((end+.105-t)/.119);
    return u;
  }

  function choreography(name,t){
    const K=(...v)=>curve(t,v),P=(a,b,d,e)=>soft((t-a)/(b-a))*soft((e-t)/(e-d));
    const pulse=(a,b)=>s(Math.PI*sat((t-a)/(b-a)))**2;
    const phase=t/duration[name]*tau,drift=s(phase);
    const q={x:0,lean:0,y:0,lift:0,angle:0,head:0,down:0,dx:0,sit:0,flap:0,flare:0,hem:0,tiltHem:0,
      breath:s(phase*Math.round(duration[name]/3.5)),tip:0,eyeRub:0,spark:0,z:0,heart:0,shock:0,spin:0,
      Lstep:0,Rstep:0,Lroll:0,Rroll:0,Lfold:0,Rfold:0,
      Rturn:0,Lturn:0,Rshow:0,Lshow:0,Llapel:0,Rlapel:0,Rcheek:0,Lcheek:0,Rtouch:0,Ltouch:0,Lcurl:0,Rcurl:0,
      Rtear:0,Ltear:0,Lprotect:0,Rprotect:0,Rchin:0,Lchin:0,
      Llift:0,Rlift:0,Lknee:0,Rknee:0,Lfoot:0,Rfoot:0,fold:0,swing:0,support:0,proud:1};
    let L=hips.slice(),R=hips.slice();const A=(...keys)=>poseAt(t,keys);
    if(name==='sleep'){
      const rub=P(.68,1.25,1.9,2.44),wipe=s(11.1*(t-1.27))*P(1.23,1.42,1.78,2.03);
      const cosy=P(2.48,3.38,6.94,7.64);
      q.proud=1-P(.08,.64,8.98,9.52);
      q.breath=mix(q.breath,s((t-3.85)*2.3),cosy);
      q.x=K(.21,0,1.09,-13,1.99,-5,2.81,9,3.57,21,6.92,21,7.5,-6,8.66,4,9.34,0);
      q.y=K(.14,0,1,9,1.33,4,2.37,13,3.08,7,3.76,16,4.16,10,5.53,14,6.9,11,7.28,2,7.72,8,8.5,-4,9,4,9.41,0);
      q.lean=K(.19,0,1.31,14,2.02,10,2.66,2,3.65,11,6.86,10,7.52,-3,8.57,0);
      q.angle=K(.1,0,1.33,-3,2.37,1.8,3.45,3,6.91,3,7.55,-1.9,8.05,1.1,8.8,0);
      q.head=K(.13,0,.86,-3,1.32,4,1.9,4,2.52,-4,3.03,1,3.61,11,4.11,8,5.22,11,5.71,9,6.84,11,7.38,-3,7.83,2,8.41,-2,9.29,0)+wipe*1.1;
      q.down=K(.23,0,.95,11,1.45,3,2.43,12,2.99,5,3.72,30,4.11,20,5.35,30,5.76,22,6.92,24,7.32,-3,7.68,7,8.57,-6,8.99,5,9.4,0);
      q.support=P(2.20,2.83,7.3,7.85);q.eyeRub=rub;q.z=P(3.74,4.18,6.69,7.24);q.dx=10*cosy;
      q.flap=-5*rub+5*cosy;q.flare=q.y*.21;
      q.Lknee=-9*rub-14*cosy;q.Rknee=-7*rub-2*cosy;
      L=A([1.77,hips],[2.07,inClear],[2.49,across],[3.24,cradling],[7.11,cradling],[7.68,across],[8.13,inClear],[8.56,hips]);
      R=A([.22,hips],[.48,inClear],[.73,across],[.99,liftArm],[1.32,rubEye],[1.9,rubEye],[2.37,[161,85,-143,122,-24,0,.30,0]],[2.72,[150,104,-154,109,-24,0,0,0]],[3.43,pillow],[6.98,pillow],[7.37,reach],[7.82,mid],[8.25,across],[8.62,inClear],[9.04,hips]);
      R[0]+=wipe*6;R[1]-=wipe*5;R[4]-=wipe*7;
      q.eyeRub=P(.93,1.29,1.94,2.37);
      q.Lturn=1;q.Rturn=P(2.045,2.92,9.06,9.48);q.Rtouch=cosy;q.Rcheek=P(2.32,3.15,7.25,7.85);q.support=P(2.41,3.13,7.21,7.9);
      R[1]+=cosy*((q.down-21)*.68-1.9*q.breath);L[1]+=cosy*(R[1]-102);
    }else if(name==='press'){
      const p=K(.49,0,.61,.57,.81,1,1.09,.88,1.58,.92,1.67,.95,1.95,-.14,2.19,.08,2.55,0);
      q.proud=1-P(.43,.74,2.71,3.3);
      q.y=42*p;q.down=15*p;q.x=9*p;q.head=-4.5*pulse(1.7,2.75);q.angle=1.2*p;
      q.flare=curve(t-.065,[.49,0,.8,14,1.6,12,1.99,-4,2.3,0]);q.heart=P(1.93,2.12,2.39,2.88);
      q.Lknee=-19*p;q.Rknee=-13*p;
      L[0]+=4*p;R[0]+=7*p;L[1]-=12*p;R[1]-=14*p;
      L[2]-=2*p;R[2]-=3*p;L[3]+=5*p;R[3]+=8*p;
    }else if(name==='wave'){
      const a=P(.23,.89,2.07,2.83),f=P(.69,.94,1.9,2.28),u=11.2*(t-.75);
      q.proud=1-P(.18,.71,2.19,3.15);
      q.x=K(.22,0,.47,-11,.96,28,1.7,36,2,31,2.51,-6,2.94,2,3.54,0);
      q.lean=12*a;q.angle=-3.9*a+1.55*f*s(u-.7);q.head=-8.5*a+1.47*f*s(u-.9);
      q.y=K(.2,0,.52,12,.94,-4,1.74,0,2.41,9,2.96,-2,3.39,0)+2.1*f*s(u-.64);
      q.flap=-6*a+3*f*s(u-1.6);q.flare=5*a;
      q.Rturn=q.Rshow=1;
      R=A([.06,hips],[.251,inClear],[.435,across],[.637,[182,114,-152,102,-21,.16,0,0]],[.965,waveHi],[2.11,waveHi],[2.4,[185,104,-161,110,-13,.34,0,0]],[2.69,across],[2.97,inClear],[3.29,hips]);
      R[0]+=4*f*s(u);R[1]+=3*f*s(u);R[2]+=9*f*s(u-.42);R[4]+=9*f*s(u-1.14);R[5]-=.084*f*(.5+.5*s(2*u-1.3));
      q.Lroll=.57*a;q.Lknee=-6*a;
    }else if(name==='laugh'){
      q.proud=1-P(.13,.44,2.48,3.13);
      const u=hop(q,t,.597,.391,75,31,.151,26,.143);
      const float=P(.38,.74,.91,1.44),land=pulse(.954,1.42);
      q.down=K(.19,0,.43,8,.59,5,.79,-4,.965,1,1.146,10,1.46,-1.8,1.94,0);
      q.angle=-3.3*float+1.56*land;q.head=6*float-3*land;
      q.x=K(.135,0,.43,-7,.89,8,1.16,4,1.76,0);
      q.flare=K(.176,0,.48,7,.654,-3,.965,18,1.16,11,1.48,-1,1.79,0);
      q.hem=K(.16,0,.394,-4,.641,9,.975,-11,1.29,4,1.67,0);
      q.flap=K(.18,0,.49,3,.95,-15,1.42,5,1.89,0);
      q.tiltHem=K(.1,0,.45,3,.91,17,1.36,-3,1.83,0);
      const kick=P(.602,.804,.811,1.022),trail=s(Math.PI*u)**2;
      q.Lknee=q.y*.18+kick*4;q.Rknee=q.y*.21+3*trail;
      q.Llift=45*kick;q.Rlift=0;
      q.Lstep=34*kick;q.Rstep=-8*trail;
      q.Lfoot=24*kick;q.Rfoot=-5*trail;
      q.Lfold=kick;q.Rfold=0;
      // The elbows release first, taking each wrist through a shallow arc
      // close to the shoulder. Palms open as the heels lift, trailing the head.
      const raise=d=>poseAt(t-d,[
        [.002,hips],[.185,inClear],[.348,[212,105,-88,82,-14,0,0,0]],
        [.496,[188,95,-153,99,-14,.29,0,0]],
        [.631,[195,35,-200,129,7,.86,0,0]],
        [.85,[217,-46,-224,141,-5,1,0,0]],
        [1.062,[220,-15,-230,139,-6,1,0,0]],
        [1.362,[218,48,-208,128,1,.9,0,0]],
        [1.74,[182,109,-148,109,-13,.06,0,0]],[2.092,across],[2.354,inClear],[2.704,hips]]);
      q.Lturn=q.Rturn=q.Lshow=q.Rshow=1;
      R=raise(0);L=raise(.036);
      L[1]+=float*16;L[2]-=float*6;L[4]+=8*land;
      q.heart=P(.73,.99,1.46,1.98);
    }else if(name==='spin'){
      const a=P(.38,1,2.63,3.51),u=(t-.47)*5.95;
      q.proud=1-P(.14,.54,3.13,3.92);
      q.Lturn=q.Rturn=q.Lshow=1;
      q.spin=a;q.x=9*a*s(u-.4);q.lean=10*a*s(u-.58);q.angle=2.5*a*s(u-.43);
      q.head=7*a*s(u-1.45)+3*a+1.75*a*s(u-.43);q.y=a*(14+3*c(2*u+.7));q.down=6*a*s(u-1.2);
      q.dx=9*a*s(u);q.flap=4*a*s(u-1);q.flare=5*a;
      q.Lknee=-9*a;q.Rknee=-11*a;
      const brace=[191,26,-160,157,-4,0,0,0],sideways=[220,74,-259,126,10,.93,0,0];
      const catchAir=[192,92,-150,92,-17,.16,0,0],reachOut=[218,67,-227,110,7,.92,0,0];
      L=A([.194,hips],[.417,inClear],[.61,across],[.817,catchAir],[1.078,reachOut],[1.369,sideways],[2.616,sideways],[2.96,reachOut],[3.23,catchAir],[3.46,across],[3.67,inClear],[3.96,hips]);
      R=A([.105,hips],[.345,inClear],[.57,across],[.78,liftArm],[1.15,brace],[2.66,brace],[3.01,liftArm],[3.35,across],[3.59,inClear],[3.92,hips]);
      const hold=P(.82,1.17,2.64,3.05);
      R[0]+=hold*(q.dx+11*s(u-1.45));R[1]+=hold*q.down;
      q.Rtouch=hold;q.Rcheek=P(.57,.92,2.89,3.35);
      const balance=P(.95,1.36,2.85,3.15);
      L[2]+=8*balance*s(u-.93);L[4]-=5*balance*s(u-1.45);L[1]+=12*balance*s(u-1.23);
    }else if(name==='scare'){
      const a=P(.49,.78,1.52,2.37),b=P(.56,.77,1.09,1.54);
      q.proud=1-P(.21,.46,2.18,2.92);
      const h=s(Math.PI*hop(q,t,.58,.275,27,17,.117,19,.13))**2;
      q.y+=12*P(.88,1.35,1.56,2.49);
      q.lean=20*a+1.8*b*s(t*36);q.angle=4.3*a;q.head=2*a;q.x=10*a;q.shock=a;
      q.flare=18*h+9*a;q.flap=-8*a;
      const startle=d=>poseAt(t-d,[[.174,hips],[.358,inClear],[.536,[185,113,-94,80,-14,0,0,0]],[.798,[179,95,-168,115,-13,.37,0,0]],[1.25,[182,106,-161,106,-10,.36,0,0]],[1.78,[168,123,-138,91,-13,.22,0,0]],[2.19,across],[2.52,inClear],[2.822,hips]]);
      R=startle(.069);L=startle(0);
      R[2]+=8*a+2*b*s(27*t);L[2]-=2.6*b*s(t*29);R[1]+=a*19;L[1]-=a*7;
      q.Lturn=q.Rturn=q.Lshow=q.Rshow=1;
      q.Lprotect=P(.443,.774,1.45,2.22)*(1-.13*pulse(.89,1.52));
      q.Rprotect=P(.5,.845,1.56,2.29)*(1-.18*pulse(1,1.64));
      q.Lknee=-19*a;q.Rknee=-11*a;
    }else if(name==='feed'){
      q.proud=1-P(.09,.33,3.9,4.56);
      const chew=P(2.31,2.54,3.1,3.55)*s(16*(t-2.2));
      q.x=-18*pulse(.16,2.27)+10*P(2.6,3.14,3.45,4.21);
      q.lean=-11*pulse(.14,1.98);q.angle=-3.1*pulse(.31,1.69);
      q.head=K(.2,0,.75,-3.8,1.16,4.6,1.92,0,2.34,3,2.92,-5,3.56,-3,4.3,0);
      q.y=K(.43,0,.87,12,1.21,-4,1.43,-1,1.7,-5,2.18,0,2.45,12,2.72,2,3.06,6,3.94,0);
      q.down=3.8*chew;q.flap=7*pulse(.18,3.57);
      q.Lknee=-8*pulse(.31,2.3);q.Rknee=-15*pulse(.32,2.3);
      const cup=d=>poseAt(t-d,[
        [.223,hips],[.504,inClear],[.7,[202,114,-81,81,-20,0,0,0]],
        [.949,[160,129,-121,102,-22,0,0,0]],[1.194,[143,121,-141,120,-18,0,0,0]],
        [1.446,[133,107,-146,121,-24,0,0,0]],[1.99,[134,113,-142,116,-27,0,0,0]],
        [2.605,[149,132,-134,121,-22,0,0,0]],[3.14,[143,125,-136,121,-24,0,0,0]],
        [3.63,[161,132,-116,105,-20,0,0,0]],[3.954,across],[4.24,inClear],[4.58,hips]]);
      L=cup(0);R=cup(.027);L[1]+=chew*2.5;R[1]+=chew*2.5;
      q.Lcurl=P(.486,1.29,3.17,4.12);q.Rcurl=P(.525,1.322,3.21,4.15);
      q.spark=P(.95,1.18,1.55,1.98);q.heart=P(2.7,2.94,3.39,3.91);
    }else if(name==='sad'){
      const a=P(.23,.81,3.03,3.92),b=P(1.21,1.74,2.76,3.4);
      q.proud=1-P(.05,.29,3.7,4.46);
      q.x=13*a;q.lean=-18*a;q.head=-8*a+4*b;q.y=15*a+2*b*s(14*t);q.down=14*a-2.3*b;
      q.angle=-2.8*a;q.flap=-6*a;q.Lknee=-18*a;q.Rknee=-15*a;
      const collar=[131,140,-133,111,-6,0,0,0];
      L=A([.23,hips],[.48,inClear],[.84,across],[1.08,mid],[1.51,collar],[2.95,collar],[3.34,mid],[3.59,across],[3.87,inClear],[4.18,hips]);
      R=A([.32,hips],[.59,inClear],[.88,across],[1.24,[174,119,-138,107,-16,0,0,0]],[1.553,[173,96,-162,139,-9,0,0,0]],[1.79,[151,74,-162,149,-10,0,0,0]],[2.39,[171,81,-162,146,-9,0,0,0]],[2.872,[180,91,-162,129,-12,0,0,0]],[3.42,mid],[3.741,across],[4.04,inClear],[4.389,hips]);
      q.Lturn=1;q.Llapel=P(.73,1.39,3.09,3.62);
      q.Rtear=P(.95,1.63,2.59,3.24);q.eyeRub=P(1.36,1.78,2.53,3.04);
      R[1]+=2*b*s(12*t);L[1]+=2*b*s(12*t+.9);
    }else if(name==='peek'){
      const a=P(.26,.88,1.39,2.11),b=P(1.43,2.12,2.6,3.47);
      q.proud=1-P(.1,.42,3.4,4);
      q.x=-28*a+23*b;q.lean=-18*a+9*b;q.angle=-5*a+2.7*b;q.head=-3.4*a+4*b;q.down=8*a+5*b;
      q.y=13*a+5*b;q.flap=7*a-6*b;q.Lknee=-19*b;q.Rknee=-18*a;
      const chin=[141,102,-135,132,-17,0,0,0];
      R=A([.34,hips],[.632,inClear],[1.052,across],[1.47,mid],[2.056,chin],[2.63,chin],[3.09,mid],[3.35,across],[3.619,inClear],[3.974,hips]);
      q.Rchin=P(1.14,2.02,2.7,3.36);
    }else if(name==='wink'){
      q.proud=1-P(.08,.45,3.06,3.84);
      const v=P(.25,.74,1.03,1.65);
      q.x-=21*v;q.angle-=2.9*v;q.y+=7*v;q.head-=2.3*v;q.flap+=7*v;
      q.Rknee-=13*v;
      L=poseAt(t,[[.002,hips],[.189,inClear],[.354,[202,110,-87,86,-16,0,0,0]],[.565,[178,98,-147,107,-15,0,0,0]],[.746,[146,79,-161,145,-6,0,0,0]],[1.054,[146,82,-162,146,-6,0,0,0]],[1.246,[174,106,-142,106,-14,0,0,0]],[1.477,across],[1.725,inClear],[1.97,hips]]);
      q.Lchin=P(.234,.697,1.071,1.569);
      q.Ltouch=P(.52,.759,1.025,1.306);
    }else{
      const a=P(.65,2.07,2.79,3.79),b=P(3.6,4.78,5.5,6.53);
      q.x=15*a-16*b;q.lean=5*a-4*b;q.head=3.15*a-2.18*b;q.angle=-1.3*a+1.4*b;
      q.Lknee=-8*a;q.Rknee=-9*b;q.flap=-2*a+2*b;
    }
    q.x+=1.9*drift+q.proud*6;q.lean+=1.3*q.breath;
    q.flap+=1.75*q.breath-3*q.proud;q.angle+=.69*q.proud;q.head-=1.44*q.proud;
    for(const k of ['L','R']){
      const arm=k==='L'?L:R;
      arm[1]-=6*s(Math.PI*arm[7]);
      arm[1]+=arm[7]*(1.5*q.breath+(k==='L'?-1:1)*1.6);
      for(let i=0;i<arm.length;i++)q[k+i]=arm[i];
    }
    return q;
  }

  // All coordinates are model space. Feet pivot on the toe at ground level.
  const lineInk='#45312d',rim='#382a29',edge='#664537',bone='#fff5f0',softEdge='#885b4c';
  const grad=(x1,y1,x2,y2,...stops)=>{
    const f=g.createLinearGradient(x1,y1,x2,y2);for(let i=0;i<stops.length;i+=2)f.addColorStop(stops[i],stops[i+1]);return f
  };
  function ground(x,y,w,h,a){
    g.save();g.translate(x,y);g.scale(w,h);
    const f=g.createRadialGradient(0,0,0,0,0,1);
    f.addColorStop(0,'rgba(79,50,45,'+a+')');f.addColorStop(.57,'rgba(91,58,53,'+(a*.38)+')');f.addColorStop(1,'rgba(91,58,53,0)');
    dot(0,0,1,1,f);g.restore();
  }
  const dressEdge='#312727',dressShade='#342a2a',hosiery='#fbf8f6';
  // In the front view each leg is one continuous shape through the sock
  // and into the shoe. The main bend projects inside the skirt.
  function legPose(q,side){
    const k=side<0?'L':'R';
    const step=q[k+'step'],push=q[k+'roll']||0,fold=q[k+'fold']||0;
    const base=119;
    const x=side*(base+step),y=1278-q[k+'lift'];
    // A rise onto the toes extends the instep while the toe box stays planted.
    const dir=side*(1.2+.18*q[k+'foot']+.11*step-4.3*fold)*rad;
    const ax=x-side*(2.5+push*.6+fold*3.8+.061*q[k+'foot']),ay=y-62-15*push+13*fold;
    const hy=823+q.y*.73,hx=side*77+q.x*.67;
    const ky=978+q.y*.57-6*fold;
    const kx=side*(102+.28*step+q[k+'knee']*.17+6*fold)+q.x*.31+q.lean*.08;
    const dy=ay-ky;
    const mid=(kx+ax)*.5;
    const calf=side*(3.3+1.2*fold);
    // Two controls express a single shallow sweep from the knee to the ankle.
    const a=kx+(ax-kx)*.40+calf,b=kx+(ax-kx)*.80+calf*.68;
    const u=(z)=>((1-z)**3*kx+3*(1-z)**2*z*a+3*(1-z)*z*z*b+z**3*ax);
    const v=(z)=>3*((1-z)**2*(a-kx)+2*z*(1-z)*(b-a)+z*z*(ax-b))/dy;
    const cuff=ay-96+fold*14;
    const t=(cuff-ky)/dy;
    return {side,x,y,hx,hy,kx,ky,ax,ay,a,b,dy,dir,push,fold,xc:u(t),yc:cuff,slant:-Math.atan(v(t))};
  }
  function legs(q,ft,hemY){
    const {side,x,y,hx,hy,kx,ky,ax,ay,a,b,dy,dir,push,fold,xc,yc,slant}=ft;
    const r=29.5;
    const silhouette=new Path2D();
    silhouette.moveTo(hx-33,hy);
    silhouette.bezierCurveTo(hx-30,hy+72,kx-r-(a-kx+1)*.68,ky-dy*.22667,kx-r,ky);
    silhouette.bezierCurveTo(a-28.5,ky+dy/3,b-17.0,ay-dy/3,ax-21.8,ay);
    silhouette.bezierCurveTo(ax-22,ay+9,x-15,y-30,x-10,y-21);
    silhouette.quadraticCurveTo(x,y-14,x+10,y-21);
    silhouette.bezierCurveTo(x+14,y-30,ax+22,ay+8,ax+21.8,ay);
    silhouette.bezierCurveTo(b+17.0,ay-dy/3,a+28.5,ky+dy/3,kx+r,ky);
    silhouette.bezierCurveTo(kx+r-(a-kx-1)*.68,ky-dy*.22667,hx+30,hy+72,hx+33,hy);
    silhouette.closePath();
    // Cast light under the hem dies out in the skin. Nothing crosses the calf.
    const z=hemY+Math.min(108,(yc-hemY)*.71);
    const legLight=grad(kx-6,hemY-3,kx+5,z,0,'#c58d76',.17,'#dfb49e',.50,'#f2d2ba',.84,'#fce5d2',1,skin);
    path(silhouette,legLight);
    g.save();g.clip(silhouette);
    g.save();g.translate(xc,yc);g.rotate(slant);
    path('M-90 11L90 11V272H-90Z',hosiery);
    path('M-60 0H52V46 Q20 39 17 34Q10 49 3 41Q-8 48 -17 38L-22 99L-45 116Z','#e5dad6');
    g.restore();g.restore();
    path(silhouette,null,'#593e36',2.18);
    g.save();g.translate(xc,yc);g.rotate(slant*.88);g.scale(side,1);
    // The top of the cuff wraps round the leg. The hem falls into four flutes.
    path('M-23.45 -3.7 C-17.8 3 16 3.6 23.45 -3.7 Q24.4 12 33 32 Q30 34 25 31 Q21 42 14 34 Q7 47 -1 35 Q-12 47 -18 34 Q-24 41 -32 34 Q-24.6 16 -23.45 -3.7Z',hosiery,'#61483d',1.94);
    path('M-18 34Q-19 30 -18 26 M-1 35L-1 30 M14 34L13 28 M25 31L23 26',null,'#a58c7c',1.12);
    g.restore();
    // Both walls of the shoe wrap the ankle at its actual position. Yaw
    // displaces the toe, never the attachment at the top of the shoe.
    g.save();g.translate(ax,ay);g.scale(side,1);
    const dx=(x-ax)*side,h=y-ay,rim=h-39-11*push+5*fold;
    const shoe=new Path2D();
    shoe.moveTo(-21.9,-.7);
    shoe.bezierCurveTo(-21.3,rim*.67,-13,rim+2,dx*.21,rim+2);
    shoe.bezierCurveTo(15,rim+2,21.4,rim*.68,21.85,-.7);
    shoe.quadraticCurveTo(22.7,-4,24.3,1);
    shoe.bezierCurveTo(26.6,10,dx+33,h-35,dx+32,h-22);
    shoe.bezierCurveTo(dx+31.8,h-6,dx+18,h,dx+1,h);
    shoe.bezierCurveTo(dx-16,h,dx-30.8,h-5,dx-30.8,h-22);
    shoe.bezierCurveTo(dx-31,h-31,-25,9,-24.1,1);
    shoe.quadraticCurveTo(-23.2,-3,-21.9,-.7);shoe.closePath();
    path(shoe,grad(-23,3,dx+22,h-5,0,'#302326',.59,'#463331',1,'#5b4140'));
    g.save();g.clip(shoe);g.translate(dx,h);
    path('M-36 -77Q-22 -16 -5 -6Q-28 -10 -37 -18Z','#3a2929');
    path('M3 -29Q14 -33 19 -27 Q11 -30 6 -26Z','#735552');
    path('M-34 -32 C-28 -1 30 1 36 -33L44 8H-39Z','#513935','#332525',1.65);
    path('M-17 -8Q3 1 20 -7Q8 -3 1 -3Q-13 -4 -17 -8Z','#8c6354');
    g.restore();path(shoe,null,'#2f2221',2.17);
    g.restore();
  }
  function wardrobe(q,cx,cy,slant){
    const sit=q.sit,t=q.fold,u=c(slant),v=s(slant);
    const at=(x,y)=>[cx+x*u-y*v,cy+y*u+x*v];
    const H=q.x*.77+q.flap+sit*28,W=218+q.flare+56*sit;
    const drape=976+q.y*.855+q.hem+q.breath*1.3;
    const Y=mix(drape,1277+q.breath*.36,soft((sit-.91)/.09));
    const rise=mix(28,36,t),tilt=59*slant-q.flap*.81-4+q.tiltHem;
    const lower=(x)=>Y-rise*((x-H)/W)**2+tilt*((x-H)/W);
    const lx=H-W,rx=H+W,ly=lower(lx),ry=lower(rx);
    const bodice=new Path2D();
    bodice.moveTo(...at(-106,2));
    bodice.bezierCurveTo(...at(-108,-58),...at(-53,-53),...at(-21,-58));
    bodice.bezierCurveTo(...at(36,-58),...at(103,-57),...at(108,1));
    bodice.bezierCurveTo(...at(108,47),...at(100,54),...at(107,101));
    function sidePanel(pts,k,folded){
      const interpolate=(a,b,w)=>a.map((v,i)=>mix(v,b[i],w));
      const [a,b,c,d]=pts;
      const ab=interpolate(a,b,k),bc=interpolate(b,c,k),cd=interpolate(c,d,k);
      const lm=interpolate(ab,bc,k),rm=interpolate(bc,cd,k);
      const p=interpolate([...ab,...lm,...interpolate(lm,rm,k),...rm,...cd,...d],folded,sat(t));
      bodice.bezierCurveTo(...p.slice(0,6));bodice.bezierCurveTo(...p.slice(6));
    }
    sidePanel([at(107,101),at(118,225),[rx-47,ry-86],[rx,ry-7]],.706,
      [...at(121,154),rx-40,ry-189,rx-10,ry-102,rx+15,ry-40,rx-8,ry-35,rx,ry-15]);
    bodice.quadraticCurveTo(rx+3,ry+1,rx-5-t*9,ry+3+t*6);
    bodice.bezierCurveTo(rx-49-14*t,ry+18+23*t,H+68,Y+2-11*t,H+6,Y);
    bodice.bezierCurveTo(H-68,Y-1,H-W+61,ly+23+16*t,lx+6,ly+3);
    bodice.quadraticCurveTo(lx-2,ly+1,lx,ly-8);
    sidePanel([[lx,ly-8],[lx+39,ly-121],at(-122,218),at(-106,102)],.292,
      [lx-11,ly-65,lx+6,ly-69,lx+22,ly-111,lx+57,ly-208,...at(-119,152),...at(-106,102)]);
    bodice.bezierCurveTo(...at(-98,62),...at(-105,47),...at(-106,2));bodice.closePath();
    function cloth(){
      path(bodice,grad(cx-27,cy+27,H+40,Y,0,'#514441',.63,'#4b3e3b',1,'#433735'));
      g.save();g.clip(bodice);
      const l=new Path2D();l.moveTo(...at(-105,65));
      l.quadraticCurveTo(...at(-98,170),lx-8,ly-105+66*t);
      l.bezierCurveTo(lx+14,ly-105+39*t,...at(-81,227-98*t),...at(-55,127-14*t));
      l.quadraticCurveTo(...at(-89,181-33*t),...at(-105,65));
      path(l,'#352b2b');
      const r=new Path2D();r.moveTo(...at(74,159));
      r.bezierCurveTo(...at(100,235-36*t),H+107+48*t,Y-168,H+42+29*t,Y+15);
      r.lineTo(H+4+25*t,Y+15);
      r.bezierCurveTo(H+84+48*t,Y-168,...at(100,235-36*t),...at(74,159));
      path(r,'#362b2b');
      g.restore();path(bodice,null,dressEdge,2.35);
    }
    return {cloth,lower};
  }
  function neckBow(q){
    path('M-61 -46 Q-34 -52 -35 -63 L-36 -119 L35 -119 L35 -62 Q35 -48 63 -44 Q58 -30 48 -17 Q5 -6 -47 -16 Q-58 -21 -61 -46Z',skin,pencil,1.77);
    path('M-33 -109H33L34 -57Q7 -34 -34 -56Z','#d9b49f');
    path('M-48 -32L-14 -27M14 -27L44 -32',null,pencil,1.62);
    g.save();g.translate(0,18);g.rotate((-q.angle*.55-.36*q.flap-.12*q.lean)*rad);
    for(const side of [-1,1]){
      g.save();g.scale(side,1);
      const n=138-15*q.sit,dx=63-7*q.sit+side*(q.flap*.17+q.breath*1.18);
      const bow=new Path2D();bow.moveTo(9,5);
      bow.quadraticCurveTo(34,44,dx+10,n-6);bow.quadraticCurveTo(dx+5,n-1,dx-8,n+1);
      bow.quadraticCurveTo(29,59,2,9);bow.closePath();
      path(bow,'#fff3ef',dressEdge,1.92);
      path('M8 -9C22 -12 60 -6 67 3Q71 10 65 24Q35 13 9 10Z','#fff8f5',dressEdge,1.93);
      path('M9 7Q45 11 66 21L63 24L11 10Z','#d0bdb9','#534440',1.36);g.restore();
    }
    path('M-10 -9Q-2 -13 10 -9Q12 -2 9 9Q-1 12 -9 9Q-12 2 -10 -9Z','#fff7f3',dressEdge,1.94);g.restore();
  }

  // The palm is drawn in the wrist frame. Starting at the outside edge,
  // three cubics wrap each digit, ending at its web. The web is also
  // the moving root of a crease, so neither can float off the knuckle.
  function study(groups,seams,palm=[]){
    const coords=[];
    let x=14,y=0;
    for(const a of groups.flat()){
      if(a.length===4){
        const [i,j,u,v]=a;
        coords.push((x+2*i)/3,(y+2*j)/3,(u+2*i)/3,(v+2*j)/3,u,v);
      }else if(a.length===6)coords.push(...a);
      else throw Error('incomplete contour');
      x=a.at(-2);y=a.at(-1);
    }
    if(coords.length!==108||x!==-14||y!==0)throw Error('landmarks');
    return {coords,seams,palm};
  }
  // At the waist the hand lies on its edge, the four fingers turned in.
  const restGrip=study([
    [[14.5,-7,21,-17,21,-27]],
    [[21,-33,20,-36,18,-40],[16,-44,12,-47,7,-49],[5,-50,2,-51,-1,-51]],
    [[-3,-52,-6,-52],[-9,-52,-11,-51],[-12,-50,-13,-49]],
    [[-16,-49,-18,-47],[-20,-45,-20,-42],[-20,-40,-19,-38]],
    [[-21,-37,-22,-35],[-23,-32,-22,-30],[-22,-28,-21,-27]],
    [[-21,-24,-20,-22],[-19,-19,-17,-17],[-15.5,-14,-15,-11]],
    [[-14,-9,-14,-6],[-13.8,-3,-14,0]]
  ],[[2,-48,3,-45,0],[-9,-49,-7,-47,.55],[-15,-40,-12,-39,.8],[-19,-29,-17,-29,.6]]);
  // Knuckles face the spectator. The fingers stay gathered while the
  // elbows travel. On taking interest the last two fingers close first.
  // A relaxed fist seen from its back. During the lift the thumb rolls
  // towards the chest and only then are the finger pads seen in profile.
  const gatheredBack=study([
    [[14,-7,19.8,-17,20,-27]],
    [[20.1,-36,17,-41,13,-44],[11,-46,7,-47,3.5,-47],[0,-49,-4,-50,-8,-48.5]],
    [[-11,-49,-14,-47],[-16,-46,-17,-44],[-18.5,-42.5,-18.2,-40.5]],
    [[-20,-39,-21,-37],[-22.2,-35,-22,-32.6],[-22,-31,-21,-29.8]],
    [[-22,-28,-21,-25],[-20,-22,-18,-20],[-16.6,-18.6,-15.5,-17]],
    [[-14.5,-16,-14,-14],[-13.6,-12,-13.5,-11],[-13.5,-10,-13.5,-9]],
    [[-13.6,-6,-13.7,-4],[-13.9,-2,-14,0]]
  ],[[-6,-45,-5,-42,.59],[-13,-41,-10,-38,.66],[-18,-32,-15,-31,.56],[-15,-17,-15,-17,0]]);
  const looseGrip=study([
    [[14,-8,19,-17,19,-27]],
    [[19,-36,15,-42,10,-46],[4,-51,-5,-55,-12,-53],[-17,-52,-20,-49,-19,-45]],
    [[-21,-47,-23,-45],[-25,-43,-24.5,-40],[-24,-38,-22,-37]],
    [[-25,-36,-26,-33],[-27,-31,-26,-29],[-25,-27,-23,-27]],
    [[-24,-25,-23.5,-23],[-23,-21,-21,-20],[-20,-19,-18,-19]],
    [[-18,-18,-17,-16],[-16,-15,-15,-14],[-14,-12,-14,-9]],
    [[-13.5,-7,-13.7,-5],[-14,-2,-14,0]]
  ],[[-9,-49,4,-41,1],[-12,-41,-1,-34,1],[-16,-31,-8,-27,.9],[-16,-20,-15,-20,.26]]);
  const tinyFists=study([
    [[14,-8,20.5,-16,20.5,-27]],
    [[20.5,-35,15,-42,9,-46],[4.5,-51,-2,-54,-6,-52],[-13,-53,-18,-50,-16,-45]],
    [[-19,-47,-21,-44],[-23,-42,-22,-39],[-21,-37,-19,-37]],
    [[-22,-35,-22.5,-32],[-23,-30,-22,-28],[-21,-27,-19.5,-27]],
    [[-21,-25,-20,-22],[-19,-20,-17,-19.5],[-16,-19,-14.5,-20]],
    [[-13,-20,-12.7,-19],[-12,-18,-12,-16],[-12,-14,-12.6,-12]],
    [[-13.7,-8,-14,-5],[-14.2,-3,-14,0]]
  ],[[-5,-50,9,-40,1],[-8,-43,4,-34,1],[-12,-32,-3,-28,.97],[-13,-22,-11.4,-21,.55]]);
  const eyeKnuckle=study([
    [[14,-9,20,-14,20,-26]],
    [[20,-36,14,-44,6,-48],[0,-51,-10,-54,-16,-53],[-21,-52,-23,-48,-22,-44]],
    [[-25,-43,-26,-40],[-27,-38,-26,-36],[-25,-34,-23,-34]],
    [[-25,-32,-25,-29],[-25,-26,-23,-25],[-22,-24,-20,-24]],
    [[-21,-23,-20,-21],[-19,-19,-17,-18],[-16,-17,-14,-17]],
    [[-13,-16,-13,-14],[-13,-13,-13.4,-11],[-13.6,-9,-13.8,-7]],
    [[-14,-5,-14,-3],[-14,-1,-14,0]]
  ],[[-11,-48,3,-39,1],[-15,-38,-5,-33,.95],[-14,-27,-11,-25,.72],[-12,-17,-11,-17,0]]);
  // Only the index unfolds for the chin, cheek and lower eyelid.
  const pointIndex=study([
    [[14,-8,19,-16,19,-25]],
    [[19,-35,12,-39,6,-45],[1.6,-49,-2.1,-60,-7,-65.4],[-9,-67.5,-12.5,-70,-14.3,-68.2]],
    [[-16.4,-66,-14.6,-63.2,-13,-60.4],[-11,-57.1,-10.7,-53,-10,-50],[-9,-47.7,-8.3,-45,-8,-43]],
    [[-13,-43,-17,-40],[-19.4,-38.4,-19.6,-35.8],[-20,-33.4,-18.6,-32.4]],
    [[-21,-31,-21,-28],[-21,-25.4,-19,-24],[-18,-23.3,-17.5,-23]],
    [[-18,-21,-17,-19],[-16,-17,-14,-16],[-13,-15,-12.7,-13]],
    [[-12,-10,-13,-7],[-14,-3,-14,0]]
  ],[[-14,-66,-13,-66,0],[-2,-43,3,-39,1],[-13,-36,-6,-32,.92],[-13,-26,-10,-24,.83]]);
  const wipeIndex=study([
    [[14,-9,19,-13,19,-25]],
    [[19,-35,15,-40,5,-45],[-3,-49,-10,-54.2,-16,-55.3],[-20,-56.2,-26,-56.1,-30,-55.5]],
    [[-34.7,-54.9,-35.5,-51,-32,-49.2],[-29,-47.8,-23.5,-48.6,-19,-46.9],[-15.7,-45.5,-13,-42,-12,-40.4]],
    [[-15,-40,-18,-38.5],[-21,-37,-21,-34.4],[-21.5,-32,-19.5,-31]],
    [[-22,-29.8,-22,-27],[-22.5,-24,-20,-23],[-19,-22,-18,-22]],
    [[-18,-20,-17,-18],[-16,-16,-15,-15],[-13,-13,-13,-11]],
    [[-13,-10,-13.3,-8],[-14,-4,-14,0]]
  ],[[-28,-54,-26,-55,0],[-6,-41,2,-35,1],[-15,-34,-8,-31,.93],[-14,-25,-11,-23,.77]]);
  const together=study([
    [[14,-9,20,-16,19.5,-30]],
    [[19.4,-36,19,-42,17.4,-48],[16.4,-52.2,12.3,-54.3,10.7,-50],[10.4,-49,10.2,-48,9.8,-47]],
    [[9,-51,8,-57.8,6,-61.2],[3.6,-65.4,-2,-65,-2.1,-60],[-2.2,-59,-1.8,-57,-1.8,-56]],
    [[-2.8,-60,-4,-63.5,-6.3,-65.9],[-9.7,-69.3,-14,-67.7,-13.8,-62.8],[-13.7,-60.3,-12.5,-56.4,-12,-54.5]],
    [[-12.9,-56.5,-14,-59.2,-16.2,-60.4],[-20,-62.7,-23,-59.5,-22.1,-55],[-21,-49,-19,-44,-19,-39]],
    [[-19,-37,-19.5,-34],[-20.4,-31,-20.5,-28],[-20.8,-25,-20.1,-22]],
    [[-19,-17,-16,-13,-15,-9],[-14,-5,-14,0]]
  ],[[11,-42,11,-37,.82],[.6,-49,1,-41,.93],[-9,-47,-9,-41,.9],[-19,-36,-18,-34,0]]);
  const cheekRest=study([
    [[14,-9,21,-17,20.5,-31]],
    [[20.2,-38,19,-47,16.8,-52],[15.4,-56,11.5,-56.3,10.8,-52.5],[10.6,-51.4,10.35,-50,10.1,-49]],
    [[9.35,-52,8,-60.8,5.7,-64.4],[2.9,-69.4,-2.3,-68.4,-2.6,-63.9],[-2.2,-62,-2.3,-61,-2.45,-60]],
    [[-3.2,-64,-4.8,-68,-6.4,-70],[-9.8,-74.4,-14.8,-72.3,-14.6,-67],[-14.4,-65,-13.3,-60.2,-13,-57.7]],
    [[-13.5,-60,-14.4,-62,-16.1,-63.1],[-19.5,-66,-23.8,-63.1,-22.4,-58],[-21.2,-53,-20.5,-45,-20.5,-40]],
    [[-20.5,-37,-21,-34],[-22,-31,-22,-28],[-22,-24,-21,-21]],
    [[-20,-16,-16,-12,-15,-8],[-14,-5,-14,0]]
  ],[[11.1,-42,11,-37,.94],[-.8,-51,.5,-44,.97],[-11,-51,-11,-43,.93],[-20,-37,-19,-34,0]]);
  const toCollar=study([
    [[14,-8,20,-16,21,-27]],
    [[22,-33,21,-40,20,-46],[19.5,-51,14.3,-53.5,12.7,-49.2],[12,-48,11.5,-46,11.5,-44]],
    [[11,-49,10.5,-57,9,-61.4],[7.6,-66,1.4,-66.4,.8,-61.8],[.5,-60,0,-58,0,-56]],
    [[0,-61,-1,-64.4,-2,-66.6],[-4.3,-71.4,-9.6,-70.8,-10.2,-65.6],[-10.6,-63,-10.6,-59,-10.5,-55]],
    [[-10.8,-58.8,-11.7,-60.7,-13.3,-63],[-15.4,-66,-20.8,-65.6,-20,-59.3],[-19.6,-55,-19.1,-45,-19.7,-41]],
    [[-20.7,-36,-22.7,-34],[-24.5,-31,-24.6,-28],[-24.7,-25,-24,-23]],
    [[-23,-16,-16,-13,-15,-7],[-14,-4,-14,0]]
  ],[[12,-40,11.5,-36,.78],[.6,-49,.5,-42,.88],[-10,-48,-10,-41,1],[-19,-37,-19,-33,.19]]);
  const holdElbow=study([
    [[14,-10,21,-15,21.5,-27]],
    [[22,-34,22,-42,20.4,-47],[18.5,-52,13.6,-52,12,-48],[11.6,-47,11.4,-46.5,11.2,-46]],
    [[11,-51,10.8,-56,9.4,-59],[7.1,-62.4,2.8,-62.6,1.4,-59],[1.2,-57,1.1,-56,.96,-55]],
    [[.7,-58,.3,-61,-1,-63.8],[-2.9,-68.5,-9.3,-68.9,-9.8,-63],[-10,-61,-10,-59,-10,-57.8]],
    [[-10.7,-60,-11.8,-61.6,-13.8,-62.5],[-17.7,-64,-21,-61.8,-20.3,-57.2],[-19,-50,-18.5,-46,-19.5,-41]],
    [[-20,-38,-20.5,-35],[-21,-31,-21.3,-29],[-21.5,-26,-20.5,-23]],
    [[-19,-17,-15.4,-12,-15,-8],[-14,-5,-14,0]]
  ],[[13,-41,12,-36,.82],[2,-48,1.5,-42,.94],[-8.5,-52,-8.8,-44,.93],[-19,-39,-18,-37,0]]);
  const greeting=study([
    [[14.6,-8,23,-14,25,-30]],
    [[26,-36,34,-47,34.8,-51],[35.7,-55,32.3,-57.3,29,-54],[26,-51,19.5,-42,17.4,-43.2]],
    [[15,-44.4,22,-63.2,21.1,-67.8],[20.4,-72.6,15.5,-72.9,13.4,-68.6],[11.5,-64,7.8,-49.4,5.5,-49.4]],
    [[3.2,-49.4,5.5,-70.9,3.6,-76],[2.2,-80.1,-3,-80.5,-4.1,-75.4],[-5.3,-70.8,-5,-50.3,-7.5,-49.7]],
    [[-10.6,-49,-14.8,-65.3,-18.4,-69.1],[-21.2,-72.7,-26.2,-71,-25.2,-65.8],[-24.2,-61,-18.6,-43,-20.6,-37]],
    [[-21.6,-33.5,-25.8,-34.4,-29.2,-36],[-34.7,-38.8,-41.7,-39,-42.6,-35],[-43.1,-31.1,-38,-30.4,-33,-27.7]],
    [[-25,-23,-19,-15,-16.5,-9],[-14.5,-5,-14,0]]
  ],[[17,-42,16,-40,0],[5,-48,5,-45,0],[-7,-48,-6,-46,0],[-20,-36,-19,-34,0]],[[-11,-39,1,-35,14,-40],[-17,-29,-10,-24,-10,-18]]);
  const startled=study([
    [[15,-7,23,-14,24.5,-26]],
    [[25.5,-33,30.5,-43,30.3,-47.5],[30,-51.9,25.6,-52.8,23.5,-49],[21,-45.3,18.4,-40,16.3,-40.2]],
    [[14.7,-41.6,18.7,-57,17.8,-61],[16.7,-66.6,11.5,-66.3,10,-61.8],[8.9,-58.5,6.5,-47,4.5,-47]],
    [[2,-47,3,-66,1.4,-69.7],[0,-73.6,-5.1,-74,-6.3,-69],[-7.2,-64,-6.7,-47,-9.1,-46]],
    [[-11.5,-45,-13.6,-59.4,-17.7,-63.9],[-20.9,-67.4,-25.7,-65,-24.4,-60],[-23,-54,-18.2,-41,-20.1,-35.6]],
    [[-21.7,-32,-24,-33,-27,-34.7],[-31,-37,-38,-38,-39,-33.5],[-40,-30,-36,-29.5,-31,-26]],
    [[-24,-21,-18,-14,-16,-8],[-14.7,-4,-14,0]]
  ],[[16,-40,15,-38,0],[4,-46,4,-45,0],[-9,-44,-9,-43,0],[-20,-34,-19,-32,0]],[[-10,-36,1,-33,13,-37],[-16,-25,-10,-23,-9,-17]]);
  // Turn the wrist through a narrow side view. This is a closed hand
  // with each fingertip beginning to emerge on the same side of the palm.
  const looseEdge=study([
    [[14,-8,20,-15,20,-27]],
    [[20,-32,19.5,-38,17,-41],[15.5,-43,13,-44,11.5,-43],[10.8,-42.6,10.4,-42,10,-41]],
    [[9.8,-43,9,-47,6.6,-48.3],[3.4,-50.6,.6,-50,.1,-47.8],[-.4,-46.9,-.6,-46,-.7,-45.4]],
    [[-1,-48,-2,-51,-5,-52],[-8.8,-53.4,-11,-52.1,-11,-49],[-11,-48,-10.8,-47,-10.8,-46.2]],
    [[-11.8,-48,-13,-49,-15.1,-49.2],[-18,-49.5,-20.2,-46.6,-20.3,-43.8],[-20.6,-40,-20,-37,-20.5,-34]],
    [[-21,-32,-21.7,-29],[-22.2,-27,-21.8,-24],[-21.5,-21,-20,-19]],
    [[-18,-16,-15,-12,-14.6,-8],[-14,-4,-14,0]]
  ],[[11,-39,11,-36,.56],[.4,-41,.6,-39,.68],[-10,-42,-10,-39,.71],[-20,-32,-20,-31,0]]);

  // Knuckles turn away before an index clears its neighbours.
  const knuckleLift=study([
    [[14,-8,19.5,-16,19.5,-25]],
    [[19.5,-34,14,-39,6,-44],[-1,-48,-10,-50,-16,-49],[-20,-48,-23,-46,-24,-44]],
    [[-26,-42,-27,-39,-24,-37],[-22.3,-36,-20.3,-37.3,-18,-38.5],[-16,-39.4,-13.3,-39.4,-12,-39]],
    [[-17,-39,-20,-37],[-22,-35,-21,-32],[-21,-31,-20,-30.5]],
    [[-22,-29,-22,-26],[-22,-23,-20,-22],[-19,-21.4,-18,-21.5]],
    [[-18,-20,-17,-18],[-16,-16,-14,-15],[-13.4,-14,-13.4,-12]],
    [[-13.5,-9,-13.6,-7],[-14,-4,-14,0]]
  ],[[-22,-46,-20,-47,0],[-5,-40,-1,-36,1],[-15,-34,-7,-31,.95],[-14,-24,-10,-22,.7]]);
  const knuckleTurn=study([
    [[14,-8,19,-16,19,-25]],
    [[19,-35,13,-40,6,-44],[-1,-50,-6,-53,-12,-55],[-17,-56.5,-23,-57.6,-26,-57.4]],
    [[-30,-57.2,-31,-52.8,-27.6,-50.8],[-25,-49,-19.6,-49,-16.3,-47.3],[-13,-45.5,-12,-44,-10,-41.9]],
    [[-15,-42,-18,-39.5],[-20.5,-37.7,-20.5,-35],[-20.5,-33,-19,-32]],
    [[-21,-30.7,-21.5,-27.7],[-21.5,-25,-19.5,-24],[-18.7,-23,-17.7,-23]],
    [[-18,-20,-17,-18],[-16,-16,-14,-15],[-13.4,-14,-13.4,-12]],
    [[-13.5,-9,-13.6,-7],[-14,-4,-14,0]]
  ],[[-24,-57,-23,-57,0],[-3,-42,2,-38,1],[-14,-35,-7,-32,.95],[-13,-26,-10,-24,.7]]);
  // Foreshortened profile as the back of the rubbing hand rolls towards us.
  const profile=study([
    [[14,-8,17,-17,17,-26]],
    [[17,-30,17,-35,15,-40],[14,-43,12,-45,10,-46.5],[9,-47.2,8,-47.8,7,-48.3]],
    [[5,-50,4,-51,2,-51.8],[-1,-53,-4,-53.5,-5.5,-53],[-6.6,-52.8,-7.4,-52,-8,-52]],
    [[-9.4,-52.6,-11.3,-52.6],[-14,-52.2,-16,-50],[-17,-49,-17,-47]],
    [[-19,-46,-19.3,-44],[-20,-42,-19.5,-39],[-19,-36,-19,-34]],
    [[-19,-31,-19.5,-28],[-20,-25,-19,-22],[-18.6,-20,-17.5,-17]],
    [[-16,-14,-14.1,-9,-14,-6],[-13.9,-2,-14,0]]
  ],[[8,-46,9,-43,.25],[-5,-50,-4,-47,.52],[-15,-47,-13,-44,.51],[-17,-35,-16,-35,0]]);
  // The thumb leaves the palm on an arc. Even halfway through the
  // rotation the tip and its crease can be read separately.
  const palmRoll=study([
    [[14,-8,20,-15,21,-29]],
    [[21.5,-36,23.8,-45,23.5,-49.7],[23.4,-54.2,17.9,-54.6,16.1,-50.6],[14.9,-48.2,14,-45.2,12.7,-45.7]],
    [[11.6,-46,12.5,-58.1,11.7,-62.8],[10.7,-67,5.8,-67.8,3.9,-63.5],[2.6,-60.5,2.2,-52,.5,-51.5]],
    [[-1,-51.1,-1.7,-67.3,-4.4,-71.1],[-6.9,-75.1,-11.4,-73.4,-11.6,-69.2],[-11.7,-65.5,-9.8,-51,-11.5,-50]],
    [[-13.1,-49,-15.9,-61,-18.4,-64],[-21.3,-67.8,-25.7,-65.8,-25,-61.3],[-24.1,-54.4,-21.9,-45.2,-22.8,-39]],
    [[-23.4,-36,-25.7,-38.5,-27,-41],[-29.8,-46.5,-34.6,-47.5,-35.7,-43.7],[-36.7,-40.1,-33.6,-34.3,-30.5,-30]],
    [[-26,-23.3,-19.8,-18.6,-16.3,-10],[-14,-5,-14,0]]
  ],[[13.2,-43,13,-37,.36],[1,-48,1.6,-43,.37],[-10,-46,-9,-40,.33],[-23,-38,-22,-34,.16]],[[-11,-39,1,-35,14,-40],[-17,-29,-10,-24,-10,-18]]);
  function poseInk(q,k){
    const dep=q[k+7],fan=q[k+5],defend=q[k+'protect'],open=sat(fan+defend*(1-fan)),
      cheek=q[k+'cheek'],rub=q[k+6],tears=q[k+'tear'],touch=q[k+'chin'],
      cup=q[k+'curl'],support=k==='L'?q.support:0,collar=q[k+'lapel'];
    const bits=[];
    const add=(ink,m,skew=0)=>{if(m>0)bits.push([ink,m,skew])};
    const ready=1-soft((dep-.03)/.89);
    const weight=ready;
    add(restGrip,1-ready);
    // The gesture is selected at the waist, before the wrist rolls.
    const flat=sat(q[k+'turn']);
    const outer=soft((flat-.42)/.58),inner=soft((.58-flat)/.58);
    const palm=weight*outer,grasp=weight*inner;
    add(profile,weight*(1-inner-outer));
    const index=touch+tears,expose=soft((index-.14)/.86);
    const rotate=soft((touch-.34)/.66);
    const lift=soft(index/.36);
    const pass=lift*(1-expose);
    add(pointIndex,grasp*rotate);
    add(wipeIndex,grasp*expose*(1-touch/(index||1)));
    add(knuckleTurn,grasp*(expose*touch/(index||1)-rotate));
    add(knuckleLift,grasp*pass);
    add(eyeKnuckle,grasp*(1-expose-pass)*rub);
    const broad=grasp*(1-expose-pass)*(1-rub);
    const reveal=soft((-q[k+2]-59)/66+cup*.135);
    add(gatheredBack,broad*(1-reveal));
    const gathered=broad*reveal;
    add(tinyFists,gathered*cup,.19*(1-cup));
    add(looseGrip,gathered*(1-cup),-.19*cup);
    const extend=soft((-q[k+2]-40)/91);
    const unfurl=open*(1+.19*(1-open));
    const fanOut=unfurl*unfurl;
    const back=palm*(1-unfurl)*(1-unfurl);
    add(greeting,palm*fanOut*(1-defend));
    add(startled,palm*fanOut*defend);
    add(palmRoll,palm*2*unfurl*(1-unfurl));
    add(cheekRest,back*cheek);
    add(holdElbow,back*(1-cheek)*support);
    add(toCollar,back*(1-cheek)*(1-support)*collar);
    const calm=back*(1-cheek)*(1-support)*(1-collar);
    add(together,calm*extend);
    add(looseEdge,calm*(1-extend));
    const p=new Float64Array(108);
    const details=new Path2D();
    const seams=Array.from({length:4},()=>new Float64Array(5));
    for(const [key,pct,skew] of bits){
      for(let i=0;i<108;i+=2){
        const m=pct*(1+skew*cap((i-33)/24,-1,1));
        p[i]+=m*key.coords[i];p[i+1]+=m*key.coords[i+1];
      }
      for(let j=0;j<4;j++){
        const m=pct*(1+skew*cap((j*18-11)/24,-1,1));
        for(let i=0;i<5;i++)seams[j][i]+=m*key.seams[j][i];
      }
    }
    // A tapered interior mark grows from the web, with the outside line
    // following the whole fingertip. The marks shorten as the fingers fan.
    function hairline(x,y,u,v,tx,ty,a,w){
      if(a<.01)return;
      const h=Math.hypot(tx-x,ty-y);
      if(h<.5)return;
      const dx=(ty-y)/h*w*a,dy=(x-tx)/h*w*a;
      const ex=x+a*(tx-x),ey=y+a*(ty-y);
      details.moveTo(x+dx,y+dy);
      details.quadraticCurveTo(x+(u-x)*a+dx,y+(v-y)*a+dy,ex,ey);
      details.quadraticCurveTo(x+(u-x)*a-dx,y+(v-y)*a-dy,x-dx,y-dy);
      details.closePath();
    }
    for(let j=0;j<4;j++){
      const i=22+j*18;
      hairline(p[i],p[i+1],...seams[j],.91);
    }
    if(q[k+'show']>0){
      // Carry the thumb along the edge of the folded palm, and release it
      // just ahead of the spread. Other fingers keep their own attachment.
      const m=q[k+'show']*back*soft((-q[k+2]-31)/69);
      const thumbSide=[p[76]-2,p[77]+1.7,-23.2,-41.8,-24.7,-45,-27.7,-50.5,-32,-49.1,-31.6,-44.1,-31.2,-37.7,-27.1,-27,-24.4,-22.3];
      if(m>0){
        for(let i=0;i<18;i++)p[i+78]=mix(p[i+78],thumbSide[i],m*(1+.47*(1-m)));
        hairline(p[76],p[77],-19,-36,-18,-31,.83*m,.77);
      }
    }
    if(unfurl>0){
      const ease=soft((unfurl-.24)/.65);
      for(let j=0;j<2;j++){
        const [x,y,u,v,ex,ey]=greeting.palm[j].map((n,i)=>mix(n,startled.palm[j][i],defend));
        hairline(x,y,u,v,ex,ey,ease,.77);
      }
    }
    // The thumb is on the far edge when a palm rests against her own
    // chest. Split that edge into matching cubic intervals before rolling it.
    const [x1,y1,x2,y2,x3,y3]=p;
    const div=(t,a,b,d,e)=>{
      const v=1-t;
      const point=a*v**3+3*b*v*v*t+3*d*v*t*t+e*t**3;
      const slope=((b-a)*v*v+(d-b)*2*v*t+(e-d)*t*t)/4;
      return [point,point+slope,point-slope];
    };
    const base=new Float64Array(24);
    for(let j=0;j<4;j++){
      const start=j/4,end=(j+1)/4;
      const X=div(end,14,x1,x2,x3),Y=div(end,0,y1,y2,y3);
      base.set([div(start,14,x1,x2,x3)[1],div(start,0,y1,y2,y3)[1],X[2],Y[2],X[0],Y[0]],j*6);
    }
    const thumb=[14.6,-9,21,-12,26,-19,29,-23,34,-31,32,-35,30,-38,26,-36,24.6,-32,22.8,-28.8,21.8,-26.2,21,-27];
    const alpha=collar*back;
    if(alpha>.001){
      for(let i=0;i<24;i++)base[i]=mix(base[i],thumb[i],alpha);
      hairline(base[22],base[23],19,-24,18,-21,alpha*.82,.76);
    }
    const vertices=new Float64Array(126);
    vertices.set(base);vertices.set(p.subarray(6),24);
    return {p:vertices,details};
  }


  function armArt(q,k){
    const side=k==='L'?-1:1;
    const [x,y,deg,len,bend,fan,closed,depth]=Array.from({length:8},(_,i)=>q[k+i]);
    const shoulderX=87,shoulderY=-13;
    const u=Math.atan2(x-shoulderX,y-shoulderY),l=Math.hypot(x-shoulderX,y-shoulderY);
    const b=deg*rad,offset=bend*rad;
    const fold=soft((.97-c(b-u))/.98);
    const w=[x+len*s(b),y+len*c(b)];
    const elbow=22+1.4*fold;
    const size=1.025-.06*closed-.075*soft((107-len)/43)-.015*fan;
    const near=soft((133-l)/49);
    const hand=poseInk(q,k);
    const sleeve=()=>{
      g.save();g.scale(side,1);g.translate(shoulderX,shoulderY);g.rotate(-u);
      // The upper arm is the axis of the sleeve. Ease the longer underarm
      // towards gravity. The open cuff has a rear lining, a front and a turn.
      const raised=soft((u-.76)/.91), forward=soft((164-l)/65);
      const centre=.703*l+8-7*raised+3*forward-10*near;
      const drag=q[k+'loft']||0;
      const width=54+2*forward-6*raised-4*near, drop=5+10*raised+4*fold+drag;
      const lo=-width-drop, hi=width-drop*.47, bias=8-13*raised-drag*.63;
      const a=centre-bias, z=centre+bias, bow=10+forward*6+3*raised;
      const hem=d=>{
        d.bezierCurveTo(hi-12,z-bow,lo+19,a-bow*1.39,lo,a);
      };
      const rim=new Path2D();
      rim.moveTo(hi,z);hem(rim);
      rim.bezierCurveTo(lo+10,a+bow*1.54,hi-14,z+bow,hi,z);
      rim.closePath();
      path(rim,'#352a29','#302626',1.9);
      // Start deep inside the sleeve. The hem occludes the proximal end.
      const base=new Path2D(),rr=elbow,top=centre-34;
      base.moveTo(-rr,top);base.lineTo(-rr,l);
      base.bezierCurveTo(-rr,l+rr*1.334,rr,l+rr*1.334,rr,l);
      base.lineTo(rr,top);
      const band=grad(-1,centre-bow,1,centre+9-near*4,0,'#e4bda9',.52,'#e9c3ad',.56,skin,1,skin);
      path(base,band,pencil,1.88);
      const d=new Path2D();
      d.moveTo(-48,7);
      d.bezierCurveTo(-45,-26,9,-41,29,-17);
      d.bezierCurveTo(42,0,37,29,42-9*raised,z*.46);
      d.bezierCurveTo(43-10*raised,z*.68,hi-2,z-20,hi,z-6);
      d.quadraticCurveTo(hi+1,z-1,hi,z);
      hem(d);
      d.quadraticCurveTo(lo-1,a-3,lo,a-9);
      d.bezierCurveTo(lo+7,a*.61,-47,a*.57,-48,7);
      d.closePath();
      path(d,grad(11,16,-21,181,0,'#554743',.63,'#4e413e',1,'#483937'));
      g.save();g.clip(d);
      const pleat=new Path2D();
      pleat.moveTo(-41,21);
      pleat.bezierCurveTo(-42,a*.62,-24,a*.68,-12,a+4);
      pleat.lineTo(lo-12,a+12);pleat.lineTo(lo-10,40);
      path(pleat,'#403331');
      const crease=new Path2D();
      crease.moveTo(-37,a*.51);
      crease.bezierCurveTo(-19,a*.55,6,z*.43,hi+3,z*.45);
      crease.bezierCurveTo(13,z*.53,-10,a*.6,-37,a*.51);
      path(crease,'#3c3130');
      const seam=new Path2D();
      seam.moveTo(hi+3,z-6);
      seam.bezierCurveTo(hi-12,z-bow-6,lo+19,a-bow*1.39-6,lo-4,a-6);
      path(seam,null,'#433634',1.55);
      g.restore();path(d,null,'#302727',2);
      g.restore();
    };

    const arm=()=>{
      g.save();g.scale(side,1);g.translate(x,y);g.rotate(-b);
      const skinInk='#68483a',rot=offset;

      const wrist=(a,j=0)=>[a*c(rot)*size+j*s(rot),len-a*s(rot)*size+j*c(rot)];
      // The inside edge meets the upper arm where its projection on
      // the upper-arm normal is one elbow radius. Round that actual corner
      // instead of leaving two crossing strokes at the fold.
      const dif=Math.atan2(s(b-u),c(b-u)),theta=Math.abs(dif);
      const inside=dif>=0?1:-1,A=s(theta),B=c(theta);
      const p=new Path2D(),armLine=new Path2D();
      const t0=Math.min(42,len*.39),t1=Math.min(22,len*.218);
      const edge=d=>[[d*elbow,0],[d*(elbow+.86),t0],wrist(14.45*d,-t1),wrist(14*d)];
      const neg=edge(-1),pos=edge(1),inner=inside<0?neg:pos;
      const at=(a,b,t)=>[mix(a[0],b[0],t),mix(a[1],b[1],t)];
      function split(t){
        const x=at(inner[0],inner[1],t),y=at(inner[1],inner[2],t);
        const z=at(inner[2],inner[3],t),u=at(x,y,t),v=at(y,z,t);
        return [at(u,v,t),v,z,inner[3]];
      }
      const outline=hand.p,pt=(i)=>wrist(-outline[i],-outline[i+1]*size);
      function drawArm(target,left,right){
        target.moveTo(...left[0]);
        target.bezierCurveTo(...left[1],...left[2],...left[3]);
        for(let i=0;i<outline.length;i+=6)target.bezierCurveTo(...pt(i),...pt(i+2),...pt(i+4));
        target.bezierCurveTo(...right[2],...right[1],...right[0]);
      }
      drawArm(p,neg,pos);
      // One filled silhouette across the bend. Two antialiased edges
      // sharing a diameter expose a hairline when the elbow crosses cloth.
      p.arc(0,0,elbow-1.1,0,-Math.PI,true);
      p.closePath();path(p,skin);
      const first=inside>0?Math.PI:0;
      const round=new Path2D();
      round.arc(0,0,elbow,first,first+dif,dif<0);
      let t=0;
      const bendAway=soft((theta-1.82)/.39);
      if(bendAway<1&&theta>.003){
        let l=0,h=Math.min(.74,46/len);
        for(let n=0;n<12;n++){
          t=(l+h)/2;
          const [x,y]=split(t)[0];
          if(inside*x*B+y*A<elbow)l=t;else h=t;
        }
      }
      const corner=split(t)[0];
      // The crease is visible only when the forearm moves in front.
      const far=soft((theta-2.21)/.74);
      const inset=mix(t,Math.min(.24,(20-near*8)/len)*(1-far),bendAway);
      const cut=split(inset);
      drawArm(armLine,inside<0?cut:neg,inside>0?cut:pos);
      path(armLine,null,skinInk,1.86);
      path(round,null,skinInk,1.86);
      const f=6*soft(theta/.88)*(1-soft((theta-1.56)/.26));
      if(f>.05){
        const join=new Path2D(),end=split(t+f/(len*1.09))[0];
        join.moveTo(corner[0]+inside*f*A,corner[1]-f*B);
        join.quadraticCurveTo(...corner,...end);
        const patch=new Path2D(join);
        patch.lineTo(corner[0]-inside*3,corner[1]+f*.46);
        patch.lineTo(corner[0]-inside*3,corner[1]-3.5);
        patch.lineTo(corner[0]+inside*(f*A-1),corner[1]-f*B-2);
        patch.closePath();path(patch,skin);path(join,null,skinInk,1.86);
      }
      g.save();g.clip(p);
      // Edge light follows the two contours, with no stroke across the joint.
      const shade=new Path2D();
      const darkX=side*c(b);
      const sideEdge=darkX<0?1:-1;
      const ee=sideEdge===1?pos:neg;
      shade.moveTo(...ee[0]);shade.bezierCurveTo(...ee[1],...ee[2],...ee[3]);
      shade.bezierCurveTo(ee[2][0]-sideEdge*3,ee[2][1],ee[1][0]-sideEdge*6,t0,...ee[0]);
      g.save();g.globalAlpha=Math.abs(darkX)*.36*soft((theta-1.24)/1.6);
      path(shade,'#ce937e');g.restore();
      g.translate(0,len);g.rotate(-rot);g.scale(-size,-size);
      path(hand.details,'#865845');
      g.restore();g.restore();
    };
    return {sleeve,arm,size,behind:depth>.044,wrist:[side*w[0],w[1]],e:[side*x,y],b:b+offset};
  }

  function starlet(x,y,R,rot){
    g.save();g.translate(x,y);g.rotate(rot);g.scale(.84*R/26,R/26);
    path(sparkleShape,'#ffe794','#da8b32',2.6);g.restore()
  }
  function decorate(q,t,px,py){
    if(q.z>.001){
      for(let j=0;j<4;j++){
        const life=(t-3.64-.74*j)/1.65;
        if(life<0||life>1)continue;
        g.save();g.globalAlpha=q.z*soft(life*5)*soft((1-life)*4);
        g.translate(px+189+64*life+8*s(8*life),py-232-161*life);
        const z=.66+.42*life;g.scale(z,z);g.rotate(.26*s(3*life-1));
        path('M-16 -14H16L-16 14H16',null,'#fff4e9',13);
        path('M-16 -14H16L-16 14H16',null,'#936853',7);
        g.restore();
      }
    }
    if(q.spin>.001){
      g.save();g.globalAlpha=q.spin;
      for(let j=0;j<3;j++){
        const a=t*4.7+j*tau/3;
        starlet(px+201*c(a),py-319+38*s(a),22+5*s(a),a*.2);
      }g.restore()
    }
    if(q.heart>.001){
      g.save();g.translate(px+207+(1-q.heart)*23,py-236-20*t-44*soft(.9-q.heart));
      g.scale(q.heart,q.heart);g.rotate(.25+.09*s(t*4));
      path('M0 22C-40 -5 -20 -32 0 -14C20 -32 40 -5 0 22Z','#ff9396','#ac5262',2.6);
      path('M-16 -7Q-17 -14 -10 -13',null,'#fffbef',3);g.restore();
    }
    if(q.shock>.01){
      g.save();g.translate(px-226,py-268);g.scale(q.shock,q.shock);g.rotate(-.44);
      path('M-6 1L-10 -63Q0 -72 10 -63L6 1Q0 7 -6 1Z','#ffd585','#a46033',2);
      dot(0,22,9,9,'#bd7047');dot(0,22,7,7,'#ffd585');g.restore();
    }
    if(q.spark>.001){
      for(const a of [-1,1])starlet(px+a*206,py-207-a*60,29*q.spark,(t-1)*a);
    }
  }

  // The same SVG arrives from AppKit at a known point on the portrait.
  // Move into the animated mouth's coordinate system, then let the upper
  // lip cover the tip first and the lower lip close over the remaining end.
  function foodAtLips({lip,centre,pose},{age,diameter,y}){
    const enter=soft((age-.045)/.285);
    const start=pose.inverse().transformPoint(new DOMPoint(stage.width/2,y*stage.height));
    const size=diameter*frameHeight*(1-.32*enter);
    const gate=new Path2D(lip);
    // Stop exposing the outside half while the mouth is still open.
    // Keep both shapes concentric so no crumbs appear below the lip.
    const free=1-soft((age-.073)/.146);
    if(free>0){
      const y=centre+7*free;
      gate.moveTo(61*free,y);
      gate.ellipse(0,y,61*free,68*free,0,0,tau);
    }
    g.save();g.setTransform(pose);g.clip(gate);
    g.translate(mix(start.x,0,enter),mix(start.y,centre-26,enter));
    g.rotate(mix(-Math.atan2(pose.b,pose.a),-.27,enter));
    g.drawImage(peanut,-size/2,-size/2,size,size);
    g.restore();
  }
  function actor(a){
    const q=a.q,t=a.clock,breath=q.breath,shut=q.shut,bite=q.bite;
    const nx=value('neckX'),ny=value('neckY'),sit=q.sit;
    const cx=q.x+q.lean+nx*5.5,cy=445+q.y+13*sit-(2.7+sit*1.6)*breath;
    const slant=q.angle*rad;
    const tilt=cap(r(0)*.68+q.head+.46*q.angle+nx*3+breath*(.33+.69*sit),-23,23);
    const headX=cx+q.dx+nx*5+slant*54;
    const headY=cy-90+q.down+ny*5+r(1)*.4+1.5*bite-1.9*breath;
    const unit=stage.height/frameHeight;
    g.setTransform(1,0,0,1,0,0);g.clearRect(0,0,stage.width,stage.height);
    g.lineCap='round';g.lineJoin='round';g.imageSmoothingEnabled=true;g.imageSmoothingQuality='high';
    g.setTransform(unit,0,0,unit,stage.width*.5,124*unit);
    const feet=[legPose(q,-1),legPose(q,1)],dress=wardrobe(q,cx,cy,slant);
    const alpha=1-.55*sat(q.lift/80);
    ground(q.x*.4,1277,200+q.lift*.29,23+q.lift*.13,.12*alpha);
    for(const foot of feet)ground(foot.x,1278,48,9,alpha*.32*(1-soft((1278-foot.y+q.lift)/28))*(1-.33*foot.push));
    g.translate(0,-q.lift);
    for(const f of feet)legs(q,f,dress.lower(f.kx));
    const arms=[armArt(q,'L'),armArt(q,'R')];
    g.save();g.translate(cx,cy);g.rotate(slant);
    for(const item of arms)item.sleeve();
    for(const item of arms)if(item.behind)item.arm();
    g.restore();
    g.save();g.translate(headX,headY);g.rotate(tilt*rad);
    path('M-109 -55H109L96 40Q59 56 14 44Q-27 41 -93 50Z','#af5c57','#61302f',1.84);
    path('M-74 15Q-56 38 -65 44 M64 12Q47 36 54 42',null,'#70342f',1.6);g.restore();
    dress.cloth();
    g.save();g.translate(cx,cy);g.rotate(slant);neckBow(q);g.restore();
    g.save();g.translate(headX,headY);
    g.rotate(tilt*rad);g.translate(-191.5,-344);
    g.save();g.clip(scalp);g.drawImage(images[2],0,34,383,410,0,34,383,410);g.restore();
    g.save();g.translate(191,37);g.rotate(rad*q.tip+.003*q.flap);
    g.translate(-191,-37);cut(tuft,2);g.restore();
    g.save();g.clip(faceWindow);g.fillStyle=skin;g.fillRect(70,170,252,200);
    g.translate(nx*2.35,ny*1.8+q.down*.19);
    cheeks(bite);eye(-1,shut);eye(1,shut);
    path('M191.2 276.5Q188.7 280 191.4 282Z',pencil,pencil,.84);const mouthPose=mouth(bite);
    g.restore();g.restore();

    g.save();g.translate(cx,cy);g.rotate(slant);
    for(const item of [arms[1],arms[0]])if(!item.behind)item.arm();
    g.restore();
    decorate(q,t,headX,headY);
    if(a.bite && a.bite.age<.36)foodAtLips(mouthPose,a.bite);
    g.setTransform(1,0,0,1,0,0);
  }
  function phaseFor(a){return a.t/duration[a.name]*tau*2}

  // Drive the face in fixed time steps, independent of the display refresh rate.
  let runName='',tick=0,cueIndex=0,eatTime=-3,neutral;
  function signal(arr){
    const [when,id,action,aux]=arr;
    if(id==='blink')blinkTime=when;
    else if(id==='hold')set('press',action,action?19:16,action?.89:.58);
    else if(id==='look')turn(action,aux);
    else if(id==='taste'){eatTime=when;chewTime=when+.355}
    else{mode=aux||'reply';retarget(id)}
  }
  function zero(name){
    runName=name;tick=0;cueIndex=0;clock=0;
    for(const d of [parts,goal,wires])for(const k of Object.keys(d))delete d[k];
    awake=false;mode='idle';blinkTime=chewTime=eatTime=-3;
    turn();retarget(2);set('press',0,16,.58);
    neutral={...goal};
  }
  const rate=120;
  // Resolve a fingertip in the same head space that paints the face. The elbow
  // follows a smaller arc while the finger stays on the lid, cheek or temple.
  function follow(q,f,name,t){
    const nx=f.neckX||0,ny=f.neckY||0,sl=q.angle*rad;
    const tilt=cap((f.r0||0)*.68+q.head+.46*q.angle+nx*3+q.breath*.33,-23,23)*rad;
    const hx=q.dx+nx*5+sl*54,hy=-90+q.down+ny*5+(f.r1||0)*.4+1.5*q.bite-1.9*q.breath;
    function touch(k,amt,tx,ty,px,py,angle,follow=.6){
      if(amt<=0)return;
      const sign=k==='L'?-1:1;
      const X=sign*tx+nx*2.35,Y=ty-344+ny*1.8+q.down*.19;
      const dx=hx+X*c(tilt)-Y*s(tilt),dy=hy+X*s(tilt)+Y*c(tilt);
      const a=angle*rad+follow*sign*(tilt-sl),sz=1.025-.06*q[k+6];
      const x=sign*(dx*c(sl)+dy*s(sl))-(px*c(a)-py*s(a))*sz;
      const y=dy*c(sl)-dx*s(sl)-(px*s(a)+py*c(a))*sz;
      const ex=q[k+0],ey=q[k+1],ux=x-ex,uy=y-ey,d=Math.hypot(ux,uy);
      const reach=cap(d,93,156),b=Math.atan2(ux,uy)/rad;
      const fore=b>0?b-360:b;
      q[k+0]+=amt*ux*(1-reach/d);
      q[k+1]+=amt*uy*(1-reach/d);
      q[k+2]=mix(q[k+2],fore,amt);
      q[k+3]=mix(q[k+3],reach,amt);
      q[k+4]=mix(q[k+4],-180-a/rad-fore,amt);
    }
    if(name==='sleep'){
      const d=s(11.1*(t-1.27));
      touch('R',q.eyeRub,65+d*6,265-2*d,-12,-52,-13+d*6);
      touch('R',q.Rtouch,77,298,-8,-70,5,.67);
    }else if(name==='sad'){
      const slide=soft((t-1.82)/.66);
      touch('R',q.eyeRub,62+20*slide,294+5*slide,-32,-53,-6+slide*9);
      f.wipe=soft((t-1.81)/.36);
    }else if(name==='wink'){
      for(const k of ['L','R'])touch(k,q[k+'touch'],66,295,-13,-67,-13);
    }else if(name==='peek'){
      touch('R',q.Rchin,17,350,-13,-67,-23);
    }else if(name==='spin'){
      touch('R',q.Rtouch,106,234,-10,-69,-8,.8);
    }
  }
  function sample(name,when){
    const t=cap(when,0,duration[name]),end=Math.round(t*rate);
    frameValues=null;
    if(runName!==name||end<tick)zero(name);
    const list=cues[name];
    for(;tick<end;){
      clock=++tick/rate;
      while(cueIndex<list.length && list[cueIndex][0]<=clock)signal(list[cueIndex++]);
      drive(1/rate);
    }
    // Settle residual eye and hair motion before the next gesture.
    // Breathing and weight transfer keep their own continuous motion.
    const release=soft((duration[name]-t)/.23);
    const f={};for(const [k,p] of Object.entries(parts))f[k]=release===1?p.x:mix(neutral[k]||0,p.x,release);
    const curr=choreography(name,t);
    const past=choreography(name,Math.max(0,t-.103));
    for(const k of ['L','R']){
      const arm=q=>Math.atan2(q[k+0]-87,q[k+1]+13);
      const swing=arm(curr)-arm(past);
      curr[k+'loft']=6.6*Math.tanh(1.83*swing)*release;
    }
    curr.tip=cap((past.head-curr.head)*.72+(past.down-curr.down)*.21+(past.y-curr.y)*.04,-15,15);
    const dt=t-blinkTime,stamp=t-chewTime,age=t-eatTime;
    curr.shut=soft(dt/.089)*soft((.226-dt)/.121);
    curr.bite=soft(stamp/.125)*soft((.65-stamp)/.155)*(.52-.48*c((stamp+.026)*19.8));
    curr.closure=soft((age-.17)/.19)*soft((1.15-age)/.24);
    curr.tip+=2*s(phaseFor({name,t}));
    if(name==='press'){
      const push=soft((t-.48)/.252)*soft((1.835-t)/.193);
      f.r3+=.32*push;
      f.e3+=4.5*push;
      f.m6-=2.6*push;
      f.m11-=2.6*push;
    }
    const ease=name==='idle'?soft((t-1.11)/1.15)*soft((6.36-t)/1.83):0;
    const joy=[44-ease*7,306+ease*3,43-ease*7,294+ease*10,24,291+ease*17,291+ease*17,43-ease*7,332-ease*9,22,339-ease*13,339-ease*13,10-ease*4,0,0];
    joy.forEach((v,i)=>{f['m'+i]=mix(f['m'+i],v,curr.proud)});
    follow(curr,f,name,t);
    const land=name==='laugh'?.988:name==='scare'?.855:0;
    const flight=land && t>.543 && t<=land?{name,t,land}:null;
    return {f,q:curr,name,t,clock:t,flight};
  }
  function blend(a,b,k){
    if(k>=1)return b;
    if(k<=0)return a;
    const result={...b};
    for(const table of ['q','f']){
      result[table]={};
      for(const prop of new Set([...Object.keys(a[table]),...Object.keys(b[table])])){
        result[table][prop]=mix(a[table][prop]||0,b[table][prop]||0,k);
      }
    }
    if(a.name!==b.name && (a.q.spin>.01 || a.q.z>.01 || a.q.heart>.01 || a.q.spark>.01 || a.f.r7>.01)){
      result.clock=a.clock;
    }
    return result;
  }
  function settle(a,b,u,hold,span=.71) {
    const f=soft(u);
    const r=blend(a,b,f);
    if(!hold || u>=1 || u<=0)return r;
    const q=r.q;
    // Even if another gesture is selected in the air, finish the arc,
    // toe contact and transfer of weight without arresting the jump.
    if(a.flight){
      const {name,land}=a.flight,t=a.flight.t+u*span;
      const recover=soft((t-land)/.245);
      const next=recover>=1?b.q:choreography(name,t);
      for(const key of ['y','lift','hem','flare','tiltHem','flap','Lstep','Rstep','Lroll','Rroll','Llift','Rlift','Lknee','Rknee','Lfold','Rfold','Lfoot','Rfoot']){
        q[key]=mix(next[key],b.q[key],recover);
      }
      r.flight=t<land?{name,t,land}:null;
    }
    for(const k of ['L','R']){
      const start=hips.map((_,i)=>a.q[k+i]),end=hips.map((_,i)=>b.q[k+i]);
      q[k+'turn']=a.q[k+'turn'];q[k+'show']=a.q[k+'show'];
      if(start[7]>.001)continue;
      const angle=start[2],poses=[start];
      if(angle<-206)poses.push([202,72,-187,119,0,.61,0,0]);
      if(angle<-155)poses.push([178,109,-132,102,-14,0,0,0]);
      if(angle<-95)poses.push(across);
      if(angle<-47||start[0]<207||start[3]>86)poses.push(inClear);
      else if(start[7]===0)poses.push([232,84,-37,78,-20,0,0,0]);
      poses.push(end);
      // Timing follows the distance left to travel. Do not accelerate
      // a hand already nearly home just to hit a fixed middle pose.
      let distance=0;
      const route=poses.map((pose,i)=>{
        if(i>0){
          const prev=poses[i-1];
          distance+=Math.max(33,Math.hypot(pose[0]-prev[0],pose[1]-prev[1],2.13*(pose[2]-prev[2]),1.28*(pose[3]-prev[3]),pose[4]-prev[4]));
        }
        return [distance,pose];
      });
      poseAt(u*distance,route).forEach((n,i)=>q[k+i]=n);
      for(const prop of ['cheek','touch','chin','protect','curl','tear','lapel']){
        q[k+prop]=a.q[k+prop]*(1-soft(u/.63));
      }
    }
    if(a.q.support>0)q.support=a.q.support*(1-soft(u/.55));
    return r;
  }
  function paint(canvas,a){
    state.x=a.side??1;stage=canvas;g=stage.getContext('2d');frameValues=a.f;
    const before=clock;
    clock=a.clock;
    snack=a.q.closure>0 ? {closure:a.q.closure,start:0}:null;
    actor(a);
    clock=before;frameValues=null;snack=null;
  }
  return {sample,paint,blend,duration,settle};

}
