// Physical cartridge selection in the living room. All positions are in room metres.
function createCartridgePicker({T,scene,camera,renderer,canvas,MAT,box,roundedPanel,
  send,invalidate,animateView,still,focus,restore,error}) {
  let state=null, serial=0, blur=null;
  const ray=new T.Raycaster();
  const smooth=x=>{const v=T.MathUtils.clamp(x,0,1);return v*v*(3-2*v);};
  const world=(object,x=0,y=0,z=0)=>object.localToWorld(new T.Vector3(x,y,z));
  const themes={
    undercover:["#223d41","#e2b56b","◈"], truth_or_dare:["#884f54","#ffdaa9","♥"],
    twenty_q:["#2e6262","#e8d8a0","?"], werewolf:["#333553","#e2c990","☾"],
    liars_bar:["#593b4b","#f2bd81","♠"], turtle_soup:["#3a574c","#ece1b6","≈"]
  };
  function cartridge(entry,i,parent) {
    const [ink,paper,mark]=themes[entry.id]||["#35546a","#e7d9b3","✦"];
    const c=document.createElement("canvas");c.width=512;c.height=256;
    const ctx=c.getContext("2d");
    ctx.fillStyle=paper;ctx.fillRect(0,0,512,256);
    ctx.fillStyle=ink;ctx.fillRect(8,8,496,240);
    ctx.fillStyle=paper;ctx.fillRect(19,19,474,6);ctx.fillRect(19,230,474,5);
    ctx.font="bold 74px Georgia,serif";ctx.fillText(mark,30,105);
    ctx.font="bold 51px system-ui,sans-serif";ctx.fillText(entry.name,24,192,464);
    ctx.font="22px monospace";ctx.textAlign="right";ctx.fillText(String(i+1).padStart(2,"0"),480,62);
    const map=new T.CanvasTexture(c);map.colorSpace=T.SRGBColorSpace;
    const label=new T.MeshBasicMaterial({map});
    const g=new T.Group();g.name="game-cartridge:"+entry.id;parent.add(g);
    const shell=roundedPanel(g,.181,.016,.111,MAT.dark,0,0,0,.009);
    shell.rotation.x=Math.PI/2;shell.position.set(0,0,-.007);
    box(g,.153,.008,.010,MAT.gold,0,-.053,0);
    const print=new T.Mesh(new T.PlaneGeometry(.154,.080),label);
    print.position.set(0,.003,.010);g.add(print);
    for(let j=0;j<3;j++)box(g,.002,.064,.002,MAT.metal,.080-j*.003,0,.010);
    return {entry,g,map,label};
  }

  function animate(s,duration,update,done) {
    const token=++s.animation, start=performance.now();
    function step(now){
      if(state!==s||s.animation!==token)return;
      const t=still()?1:Math.min(1,(now-start)/duration);
      update(t);invalidate();
      if(t<1)s.frame=requestAnimationFrame(step);
      else if(done)done();
    }
    step(start);
  }
  function atDrawer(s,i) {
    const n=s.cards.length;
    return s.drawer?world(s.drawer,((i%8)-Math.min(n-1,7)/2)*.050,-.037,.115-Math.floor(i/8)*.034):
      world(s.console,(i-(n-1)/2)*.022,.15,-.13);
  }
  function pose(s,i,index) {
    const delta=i-index, front=Math.max(0,1-Math.abs(delta));
    const spacing=Math.min(.052,.32/Math.max(1,s.cards.length-1));
    const x=delta*spacing+Math.sign(delta)*.085*Math.min(1,Math.abs(delta));
    return {p:world(s.console,x-.028,.333+.015*front,.019+.026*front),
      y:Math.sign(delta)*1.40*Math.min(1,Math.abs(delta))-.095*front,x:-.09*front};
  }
  function rack(s,index){
    s.cards.forEach(({g},i)=>{const a=pose(s,i,index);g.position.copy(a.p);g.rotation.set(a.x,a.y,0,"YXZ");});
    s.index=index;
  }
  function storage(s,amount){if(s.drawer)s.drawer.position.z=.345*amount;}
  // Each cartridge first clears the drawer lip, then crosses the room.
  function fly(g,start,end,t) {
    g.position.lerpVectors(start,end,t);
    g.position.y+=Math.sin(Math.PI*t)*.16;
  }
  function open(consoleObject,tv) {
    if(state)return;
    const s=state={id:++serial,phase:"loading",console:consoleObject,tv,
      drawer:tv?.getObjectByName("cartridge-drawer"),group:new T.Group(),cards:[],animation:0,index:0,choice:0,blur:0};
    scene.add(s.group);focus();
    const p=world(consoleObject,0,.27,0);
    animateView({focus:p.toArray(),dist:1.32,yaw:.075,pitch:.17},580);
    send("cards:catalog:"+s.id);
    invalidate();
  }
  function catalog(id,entries,message){
    const s=state;if(!s||s.id!==id||s.phase!=="loading")return;
    if(!entries.length){reset();restore();error(message);return;}
    s.cards=entries.map((e,i)=>cartridge(e,i,s.group));
    s.cards.forEach(({g})=>g.visible=false);
    s.phase="opening";
    const p=world(s.console,-.028,.255,.019);
    animateView({focus:p.toArray(),dist:Math.max(.85,.33/(camera.aspect*Math.tan(T.MathUtils.degToRad(camera.fov/2)))),yaw:.04,pitch:.12},1100);
    animate(s,1120,t=>{
      storage(s,smooth(t/.34));s.blur=smooth((t-.26)/.62);
      s.cards.forEach(({g},i)=>{
        const u=smooth((t-.26-.14*i/Math.max(1,s.cards.length-1))/.60);
        const home=atDrawer(s,i), a=pose(s,i,0);
        g.visible=t>.20;fly(g,home,a.p,u);
        g.rotation.set(T.MathUtils.lerp(-.22,a.x,u),T.MathUtils.lerp(1.48,a.y,u),0,"YXZ");
      });
    },()=>{s.phase="ready";rack(s,0);canvas.tabIndex=0;canvas.setAttribute("aria-label",s.cards[0].entry.name);canvas.focus({preventScroll:true});});
  }
  function select(s,index) {
    if(s.phase!=="ready")return;
    const next=T.MathUtils.clamp(index,0,s.cards.length-1);
    const from=s.index;s.choice=next;canvas.setAttribute("aria-label",s.cards[next].entry.name);
    animate(s,220,t=>rack(s,T.MathUtils.lerp(from,next,smooth(t))));
  }
  function tvPose(){
    const s=state;if(!s?.tv)return null;
    const center=world(s.tv,0,1.01,-.018);
    const tan=Math.tan(T.MathUtils.degToRad(camera.fov/2));
    const d=Math.max(.87/(2*tan*.82),1.60/(2*tan*camera.aspect*.92));
    return {focus:center.toArray(),dist:d/(camera.aspect<.6?1.12:1),yaw:s.tv.rotation.y,pitch:0};
  }
  function putAway(s,insert) {
    s.phase=insert?"inserting":"closing";
    const starts=s.cards.map(({g})=>({p:g.position.clone(),r:g.rotation.clone()}));
    const slot=s.console.getObjectByName("cartridge-slot");
    animate(s,930,t=>{
      const u=smooth(t/.76);storage(s,1-smooth((t-.76)/.24));s.blur=1-smooth((t-.62)/.38);
      s.cards.forEach(({g},i)=>{
        const a=starts[i];
        if(insert&&i===s.choice){
          const end=world(slot,0,.022,0),top=end.clone();top.y+=.125;
          if(t<.62)fly(g,a.p,top,smooth(t/.62));
          else g.position.lerpVectors(top,end,smooth((t-.62)/.30));
          g.rotation.set(a.r.x*(1-u),a.r.y*(1-u),0,"YXZ");
        }else{
          fly(g,a.p,atDrawer(s,i),u);g.rotation.set(a.r.x*(1-u)-.22*u,T.MathUtils.lerp(a.r.y,1.48,u),0,"YXZ");
          g.visible=t<.80;
        }
      });
    },()=>{
      if(!insert){reset();restore();return;}
      const pose=tvPose();if(pose)animateView(pose,620);
      s.phase="tuning";
      animate(s,650,()=>{},()=>{
        s.phase="playing";if(pose){s.aligned=true;invalidate();}
        send("cards:play:"+s.id+":"+s.cards[s.choice].entry.id);
      });
    });
  }
  function cancel(){
    const s=state;if(!s)return;
    if(s.phase==="ready"){putAway(s,false);return;}
    if(s.phase==="loading"||s.phase==="opening"){reset();restore();}
  }
  function reset(){
    const s=state;if(!s)return;
    state=null;cancelAnimationFrame(s.frame);storage(s,0);canvas.removeAttribute("aria-label");canvas.removeAttribute("tabindex");
    scene.remove(s.group);s.group.traverse(o=>o.geometry?.dispose());
    for(const c of s.cards){c.label.dispose();c.map.dispose();}
    if(blur){blur.target.dispose();blur.target.depthTexture?.dispose();blur.quad.geometry.dispose();blur.quad.material.dispose();blur=null;}
    send("cards:closed");
  }
  function cardAt(x,y){
    const s=state;
    if(s?.phase!=="ready")return -1;
    housePick.aim(ray,canvas,camera,x,y);
    const hit=housePick.nearby(ray,[s.group],canvas,camera,x,y,h=>s.cards.find(c=>housePick.belongs(h.object,c.g)));
    return hit ? s.cards.findIndex(c=>housePick.belongs(hit.object,c.g)) : -1;
  }
  function drag(start,e){
    const s=state;if(s?.phase!=="ready"||!start||start.card<0||!e.isPrimary)return;
    const dx=e.clientX-start.x,dy=e.clientY-start.y;
    if(!s.drag && Math.abs(dx)>10 && Math.abs(dx)>Math.abs(dy)){
      ++s.animation;s.drag={index:s.index};canvas.setPointerCapture(e.pointerId);
    }
    if(s.drag){
      const step=Math.max(64,canvas.clientWidth*.30);
      rack(s,T.MathUtils.clamp(s.drag.index-dx/step,0,s.cards.length-1));invalidate();
    }
  }
  function stopDrag(){
    const s=state;if(!s?.drag)return;
    s.drag=null;select(s,s.choice);
  }
  function pointerUp(start,e){
    const s=state;if(s?.phase!=="ready")return;
    const dx=e.clientX-start.x,dy=e.clientY-start.y;
    if(s.drag){
      const from=s.drag.index;
      s.drag=null;
      const next=Math.abs(dx)>18 && Math.abs(s.index-from)<.5?
        Math.round(from)-Math.sign(dx):Math.round(s.index);
      select(s,next);return;
    }
    if(start.card>=0&&Math.abs(dx)>18&&Math.abs(dx)>Math.abs(dy)){select(s,s.choice-Math.sign(dx));return;}
    if(Math.hypot(dx,dy)>9)return;
    const i=cardAt(e.clientX,e.clientY);
    if(i!==start.card)return;
    if(i<0){cancel();return;}
    if(i===s.choice){if(Math.abs(s.index-i)<.02)putAway(s,true);}
    else select(s,i);
  }
  function key(e){
    const s=state;if(!s)return false;
    if(e.key==="Escape")cancel();
    else if(s.phase==="ready"){
      if(e.key==="ArrowRight")select(s,s.choice+1);
      else if(e.key==="ArrowLeft")select(s,s.choice-1);
      else if(e.key==="Enter"&&!e.repeat&&Math.abs(s.index-s.choice)<.02)putAway(s,true);
      else return false;
    }else return false;
    e.preventDefault();return true;
  }
  function render(){
    const s=state;
    if(!s||s.blur<.005||(!renderer.capabilities.isWebGL2&&!renderer.extensions.has("WEBGL_depth_texture")))return false;
    if(!blur){
      const target=new T.WebGLRenderTarget(1,1,{minFilter:T.LinearFilter,magFilter:T.LinearFilter});
      target.depthTexture=new T.DepthTexture(1,1,T.UnsignedShortType);
      const material=new T.ShaderMaterial({
        uniforms:{image:{value:target.texture},depthMap:{value:target.depthTexture},pixel:{value:new T.Vector2()},
          lens:{value:new T.Vector3()},strength:{value:0}},
        vertexShader:"varying vec2 tex;void main(){tex=uv;gl_Position=vec4(position.xy,0.,1.);}",
        fragmentShader:`uniform sampler2D image,depthMap;uniform vec2 pixel;uniform vec3 lens;uniform float strength;
          varying vec2 tex;
          void main(){float z=texture2D(depthMap,tex).r;float d=lens.x*lens.y/(lens.y-z*(lens.y-lens.x));
            float radius=smoothstep(.16,1.1,d-lens.z)*strength;vec3 c=texture2D(image,tex).rgb;
            for(int i=0;i<12;i++){float theta=float(i)*2.39996;vec2 off=vec2(cos(theta),sin(theta))*sqrt((float(i)+.5)/12.);
              c+=texture2D(image,tex+pixel*off*radius).rgb;}gl_FragColor=vec4(c/13.,1.);
            #include <tonemapping_fragment>
            #include <colorspace_fragment>
          }`,
        depthTest:false,depthWrite:false
      });
      const quad=new T.Mesh(new T.PlaneGeometry(2,2),material);
      const pass=new T.Scene();pass.add(quad);
      blur={target,quad,pass,camera:new T.Camera()};
    }
    const {target,quad,pass,camera:screen}=blur;
    const w=canvas.width,h=canvas.height;
    if(w!==target.width||h!==target.height)target.setSize(w,h);
    const u=quad.material.uniforms;
    u.pixel.value.set(1/w,1/h);u.strength.value=s.blur*4*renderer.getPixelRatio();
    u.lens.value.set(camera.near,camera.far,-world(s.console,0,.30,0).applyMatrix4(camera.matrixWorldInverse).z);
    const previous=renderer.getRenderTarget();
    try{renderer.setRenderTarget(target);renderer.render(scene,camera);}
    finally{renderer.setRenderTarget(previous);}
    renderer.render(pass,screen);return true;
  }
  return {open,catalog,reset,cancel,cardAt,pointer:pointerUp,key,render,tvPose,
    returned:id=>{if(state?.id===id){reset();restore();}},
    get active(){return !!state;},drag,stopDrag,get aligned(){return !!state?.aligned;}};
}
