// AppKit samples in points. Here both axes are in portrait heights relative
// to the top centre. Use the native sample time even when WebKit is busy.
class AnyaGestures {
  reset(){
    this.last=null;
    this.circle=null;
    this.faceCircle=null;
    this.stroke=null;
    this.consumed=false;
  }

  move(x,y,at){
    const gap=at-this.last;
    if(this.last==null || gap>230 || gap<0)this.reset();
    this.last=at;
    if(this.consumed)return;
    // A single continuous motion can win just once, even if the user
    // keeps drawing circles longer than the dizzy animation.
    // A circle may frame just the face or the entire standing figure.
    const action=this.orbit(x,y-.235,at,'faceCircle') || this.orbit(x,y-.44,at,'circle') || this.sweep(x,y,at);
    if(action)this.consumed=true;
    return action;
  }

  orbit(x,y,at,key){
    const radius=Math.hypot(x,y);
    if(radius<.062 || radius>.85){this[key]=null;return}
    // Work backwards from the current sample so the approach from either
    // side can't cancel a circle that turns in the opposite direction.
    const path=this[key]??=[];
    const theta=Math.atan2(y,x),prev=path.at(-1);
    const delta=prev ? Math.atan2(Math.sin(theta-prev.theta),Math.cos(theta-prev.theta)):0;
    if(Math.abs(delta)>1.55)path.length=0;
    path.push({theta,delta,at});
    while(at-path[0].at>3000)path.shift();
    let angle=0,travel=0;
    for(let i=path.length-1;i>0;i--){
      angle+=path[i].delta;
      travel+=Math.abs(path[i].delta);
      const arc=Math.abs(angle);
      if(arc>5.24 && arc>.74*travel && path.length-i>=7 && at-path[i-1].at>=145)return 'dizzy';
    }
  }

  // An approach and the top of a circle can look like two strokes.
  // Confirm a short rub only if the pointer actually stops in the hair.
  get pendingRub(){
    const s=this.stroke;
    return !this.consumed && s?.zone==='rub' && s.legs>=2 && this.last-s.start>=120;
  }
  finishRub(at){
    if(this.last!==at || !this.pendingRub)return;
    this.consumed=true;
    return 'rub';
  }

  sweep(x,y,at){
    const zone=y>.045 && y<.247 && Math.abs(x)<.225 ? 'rub'
      : y>-.08 && y<.70 && Math.abs(x)>.24 && Math.abs(x)<1.85 ? (x<0?'left':'right') : null;
    if(!zone){this.stroke=null;return}
    const s=this.stroke;
    const rub=zone==='rub',range=rub ? .13 : .19;
    // Count purposeful horizontal reversals, not distance accumulated from
    // hand tremor. A curved pass through the hair or a side is insufficient.
    if(!s || s.zone!==zone || at-s.start>2300 ||
       Math.max(s.bottom,y)-Math.min(s.top,y)>(rub ? .11 : .18)){
      this.stroke={zone,start:at,top:y,bottom:y,peak:x,direction:0,legs:0};
      return;
    }
    s.top=Math.min(s.top,y);s.bottom=Math.max(s.bottom,y);
    const dx=x-s.peak;
    if(s.direction*dx>0){s.peak=x;return}
    if(Math.abs(dx)<range)return;
    s.peak=x;s.direction=Math.sign(dx);s.legs++;
    if(s.legs>=3 && at-s.start>=210)return zone;
  }
}
