// Bathroom fixtures and their local moving parts, in metres.
function createBathroom({roomAudio,T,camera,MAT,box,ball,cyl,roundedPanel,bentTube,ceramicShell,stone,porcelain,cloth,metal,
  animateView,invalidate,still,complete,labels}){
  const fixtures=new Map(), owned=[];
  let active=null,last=0;
  const keep=m=>(owned.push(m),m);
  const tint=(color,roughness=.55)=>keep(new T.MeshStandardMaterial({color,roughness}));
  const group=(p,x=0,y=0,z=0)=>{const g=new T.Group();g.position.set(x,y,z);p.add(g);return g;};
  const vec=(x,y,z)=>new T.Vector3(x,y,z);
  const smooth=x=>{x=T.MathUtils.clamp(x,0,1);return x*x*(3-2*x);};
  function control(s,id,node){
    node.userData.bathControl=id;s.controls.set(id,node);return node;
  }
  function valve(s,id,x,y,z,side=false){
    const hub=control(s,id,group(s.g,x,y,z));
    const chrome=cyl(hub,.026,.029,.033,metal,0,.012,0,24);
    if(side)chrome.rotation.x=Math.PI/2;
    box(hub,.073,.012,.019,metal,.024,.033,0);
    cyl(hub,.007,.007,.003,id==="heat"?MAT.gold:MAT.blue,.048,.041,0,16);
    return hub;
  }
  function drain(s,x,y,z,r=.023){
    const plug=cyl(s.g,r,r*.96,.006,metal,x,y,z,28);
    for(let i=0;i<5;i++)cyl(plug,.0026,.0026,.0016,MAT.cavity,
      Math.cos(i*1.257)*r*.58,.0035,Math.sin(i*1.257)*r*.58,8);
    return plug;
  }
  function basin(s,vanity){
    const g=s.g,w=vanity?1.10:1.18,y=.85;
    // Countertop has an actual opening through to the ceramic bowl.
    const shape=new T.Shape();
    shape.moveTo(-w/2,-.35);shape.lineTo(w/2,-.35);shape.lineTo(w/2,.35);shape.lineTo(-w/2,.35);shape.closePath();
    const hole=new T.Path();hole.absellipse(0,0,.324,.197,0,2*Math.PI,true);shape.holes.push(hole);
    const top=new T.Mesh(new T.ExtrudeGeometry(shape,{depth:.034,bevelSize:.003,bevelThickness:.003,
      bevelSegments:2,curveSegments:32}),stone);
    top.rotation.x=-Math.PI/2;top.position.y=y-.034;top.receiveShadow=true;g.add(top);
    const bowl=ceramicShell(g,[[.684,.021,.016],[.696,.14,.08],[.745,.25,.15],[.847,.322,.195],
      [.855,.334,.205],[.862,.334,.206],[.864,.318,.188],[.846,.307,.18],[.75,.231,.13],
      [.712,.12,.067],[.705,.017,.015]]);
    const washing=vanity?"face":"washHands";
    control(s,washing,bowl);
    drain(s,0,.707,0).userData.bathControl=washing;
    if(vanity){
      for(const x of [-.49,.49])for(const z of [-.27,.27])cyl(g,.026,.020,.82,MAT.walnut,x,.41,z,20);
      for(const x of [-.493,.493])box(g,.048,.085,.61,MAT.walnut,x,.782,0);
      box(g,.99,.06,.032,MAT.walnut,0,.79,-.29);
      bentTube(g,[[0,.69,0],[0,.52,0],[0,.44,.015],[0,.42,-.075],[0,.49,-.13],[0,.5,-.35]],.023,metal);
      for(const h of [.675,.57])cyl(g,.032,.032,.022,metal,0,h,0,20);
      // The towel hangs over a rail on the open front, within reach of the sink.
      for(const x of [.22,.48])bentTube(g,[[x,.794,.30],[x,.794,.352],[x,.77,.378]],.009,metal);
      bentTube(g,[[.21,.77,.378],[.34,.77,.378],[.49,.77,.378]],.010,metal);
      const geo=new T.PlaneGeometry(.222,.45,20,32),p=geo.attributes.position;
      for(let i=0;i<p.count;i++){
        const x=p.getX(i),v=(.225-p.getY(i))/.45;
        const a=v*Math.PI,fall=Math.abs(v-.5)*2;
        p.setXYZ(i,.35+x,.773-fall*(v<.5?.18:.28)+.009*Math.sin(a),.378-.018*Math.cos(a)+.009*Math.sin(x*92)*fall);
      }
      geo.computeVertexNormals();const towel=cloth.clone();towel.side=T.DoubleSide;keep(towel);
      const mesh=new T.Mesh(geo,towel);mesh.castShadow=mesh.receiveShadow=true;g.add(mesh);
    }else{
      for(const x of [-.56,.56])box(g,.044,.78,.64,MAT.walnut,x,.426,0);
      for(const x of [-.283,.283]){
        box(g,.55,.74,.035,MAT.walnut,x,.425,.333);
        box(g,.155,.017,.026,metal,x,.69,.365);
      }
      box(g,1.14,.052,.63,MAT.walnut,0,.064,0);
    }
    // Side-mount clears the window ledge even at the crown of the spout.
    const x=vanity?-.397:.414, sign=Math.sign(x);
    cyl(g,.046,.049,.012,metal,x,.859,-.07,28);
    bentTube(g,[[x,.865,-.07],[x,1.021,-.07],[x-sign*.055,1.048,-.057],
      [x-sign*.156,1.035,-.025],[x-sign*.18,1.006,-.018]],.017,metal);
    s.outlet=vec(x-sign*.18,.995,-.018);
    cyl(g,.019,.018,.018,metal,s.outlet.x,1.003,s.outlet.z,20);
    valve(s,"flow",x,.93,-.04);
    if(vanity){
      const cup=group(g,.435,.854,-.18);
      const profile=[[.002,0],[.047,0],[.052,.116],[.048,.122],[.044,.115],[.04,.009],[.002,.009]];
      cup.add(new T.Mesh(new T.LatheGeometry(profile.map(([r,h])=>new T.Vector2(r,h)),32),porcelain));
      s.brush=control(s,"brush",group(g,.427,.87,-.18));
      s.brush.rotation.z=-.20;
      roundedPanel(s.brush,.012,.165,.014,MAT.green,0,.085,0,.004);
      box(s.brush,.017,.035,.010,porcelain,0,.181,.004);
      for(let j=0;j<5;j++)box(s.brush,.015,.003,.009,cloth,0,.169+j*.006,.012);
      const paste=group(g,.346,.854,-.201);paste.rotation.z=.11;
      cyl(paste,.019,.019,.023,porcelain,0,.012,0,16);
      const body=ball(paste,1,MAT.cream,0,.073,0);body.scale.set(.033,.064,.020);
      box(paste,.053,.031,.002,MAT.green,0,.077,.020);
      box(paste,.060,.009,.015,MAT.cream,0,.133,0);
      cup.userData.bathControl=paste.userData.bathControl="brush";
      s.brushHome=s.brush.position.clone();
    }
  }
  function tub(s){
    const g=s.g;
    ceramicShell(g,[[.015,.64,.29],[.04,.72,.32],[.12,.78,.36],[.34,.86,.402],
      [.53,.91,.43],[.567,.914,.433],[.585,.903,.425],[.588,.868,.392],
      [.571,.852,.38],[.48,.83,.367],[.25,.725,.298],[.14,.62,.25],[.125,0,0]]);
    control(s,"drain",drain(s,-.32,.139,0,.035));
    const x=-.47,z=-.514;
    cyl(g,.057,.066,.024,metal,x,.019,z,30);
    bentTube(g,[[x,.027,z],[x,.69,z],[x,.826,z+.018],[x,.844,z+.15],[x,.804,-.132]],.024,metal);
    cyl(g,.025,.025,.019,metal,x,.796,-.132,24);
    s.outlet=vec(x,.785,-.132);
    box(g,.178,.048,.052,metal,x,.69,z);
    valve(s,"flow",x+.08,.706,z);valve(s,"heat",x-.08,.706,z);
    const liquid=keep(new T.MeshPhysicalMaterial({color:0x91c7c8,roughness:.16,transparent:true,
      opacity:.76,depthWrite:false,clearcoat:.65}));
    s.water=cyl(g,1,1,.003,liquid,0,.14,0,64);s.water.castShadow=false;s.water.visible=false;
    const tray=group(g,-.32,.602,0);
    for(const x of [-.078,0,.078])roundedPanel(tray,.058,.016,.81,MAT.walnut,x,0,0,.01);
    const colors=[0xdab2be,0xa2cbc0,0xe5ba82];s.dyes=colors;
    s.bombs=colors.map((color,i)=>{
      const node=control(s,"bomb"+i,group(tray,0,.055,-.052+i*.097));
      const fizzer=ball(node,.046,tint(color,.88),0,0,0);
      fizzer.name="bath-bomb";return node;
    });
    s.foam=group(g);s.foam.name="bath-foam";s.foam.visible=false;
    const vertices=[],foamColors=[],foamUV=[],faces=[];
    const mound=(x,z)=>.005+.014*(.5+.5*Math.sin(7*x+3*z)*Math.cos(9*z-2*x))
      +.003*(.5+.5*Math.sin(34*x-11*z)*Math.cos(29*z+8*x));
    const rings=22,steps=84;
    for(let ring=0;ring<=rings;ring++){
      const r=ring/rings;
      for(let j=0;j<steps;j++){
        const a=2*Math.PI*j/steps;
        const edge=.89+.044*Math.sin(7*a)+.027*Math.cos(11*a)+.017*Math.sin(19*a);
        const x=r*edge*Math.cos(a),z=r*edge*Math.sin(a);
        const height=mound(x,z)*(1-smooth((r-.90)/.10));
        vertices.push(x,height,z);
        const shade=.85+height*4.6;
        const pool=Math.hypot((x-.32)*1.1,(z+.31)*.68)+.026*Math.sin(15*z+3*x);
        const cover=(1-smooth((r-.90)/.10))*(.16+.84*smooth((pool-.055)/.115));
        foamColors.push(shade*.99,shade,shade*.98,cover);
        foamUV.push((1+x)*3,(1+z)*1.4);
        if(ring){
          const k=ring*steps+j,next=ring*steps+(j+1)%steps;
          faces.push(k-steps,next,k,next-steps,next,k-steps);
        }
      }
    }
    const foamGeo=new T.BufferGeometry();
    foamGeo.setAttribute("position",new T.Float32BufferAttribute(vertices,3));
    foamGeo.setAttribute("color",new T.Float32BufferAttribute(foamColors,4));
    foamGeo.setAttribute("uv",new T.Float32BufferAttribute(foamUV,2));
    foamGeo.setIndex(faces);foamGeo.computeVertexNormals();
    const foamTile=document.createElement("canvas");foamTile.width=foamTile.height=128;
    const brush=foamTile.getContext("2d");brush.fillStyle="#f3f4ef";brush.fillRect(0,0,128,128);
    let seed=23452;
    const noise=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/4294967296);
    for(let i=0;i<1250;i++){
      const x=noise()*128,y=noise()*128,r=.35+1.45*noise()**2;
      brush.fillStyle="rgba(159,175,171,.30)";brush.beginPath();
      brush.arc(x,y,r,0,2*Math.PI);brush.fill();
      brush.fillStyle="rgba(255,255,250,.72)";brush.beginPath();
      brush.arc(x-.24*r,y-.28*r,r*.64,0,2*Math.PI);brush.fill();
    }
    const grain=keep(new T.CanvasTexture(foamTile));grain.colorSpace=T.SRGBColorSpace;
    grain.wrapS=grain.wrapT=T.RepeatWrapping;
    const layer=new T.Mesh(foamGeo,keep(new T.MeshStandardMaterial({
      color:0xfffcf5,map:grain,bumpMap:grain,bumpScale:.00055,vertexColors:true,
      transparent:true,depthWrite:false,roughness:.91,side:T.FrontSide})));
    layer.name="foam-blanket";layer.renderOrder=2;s.foam.add(layer);
    const film=keep(new T.MeshPhysicalMaterial({color:0xe5f8ff,transparent:true,opacity:.27,
      roughness:.08,clearcoat:1,iridescence:.4,depthWrite:false}));
    s.bubbles=new T.InstancedMesh(new T.SphereGeometry(1,12,9),film,34);
    s.bubbles.name="foam-film-bubbles";s.bubbles.renderOrder=3;
    for(let i=0;i<s.bubbles.count;i++){
      const a=2.39996*i,r=.12+.71*Math.sqrt((i+.5)/34);
      const x=r*Math.cos(a),z=r*Math.sin(a),radius=.0026+.0043*(.5+.5*Math.sin(i*8.91));
      const pose=new T.Object3D();pose.position.set(x,mound(x,z)+radius*.33,z);
      // The parent follows the elliptical pool; compensate the resting aspect.
      pose.scale.set(radius/.8,radius,radius/.35);pose.updateMatrix();
      s.bubbles.setMatrixAt(i,pose.matrix);
    }
    s.foam.add(s.bubbles);
    const surface=foamGeo.getAttribute("position"),matrices=s.bubbles.instanceMatrix;
    const resting=matrices.array.slice();
    let lastWave=-1;
    s.rippleFoam=()=>{
      const t=s.time;
      if(t-lastWave<1/30 && t>=lastWave)return;
      lastWave=t;
      // Two crossing swells, attenuated at the waterline. Always use rest heights.
      const swell=(x,z,h)=>Math.min(.009,h*.76)*
        (.64*Math.sin(x*5+z*3-t*1.95)+.36*Math.sin(z*8-x*2+t*2.6));
      for(let i=0;i<vertices.length;i+=3){
        surface.array[i+1]=vertices[i+1]+swell(vertices[i],vertices[i+2],vertices[i+1]);
      }
      surface.needsUpdate=true;
      foamGeo.computeVertexNormals();
      for(let i=12;i<resting.length;i+=16){
        const x=resting[i],z=resting[i+2];
        matrices.array[i+1]=resting[i+1]+swell(x,z,mound(x,z));
      }
      matrices.needsUpdate=true;
    };
  }
  function wetGlass(pane){
    // A film on the inner face. Each track has its own width, bend and bead.
    const material=keep(new T.ShaderMaterial({
      uniforms:{wet:{value:0},clock:{value:0}},
      transparent:true,depthWrite:false,side:T.DoubleSide,
      vertexShader:`varying vec2 vUv;
        void main(){vUv=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.0);}`,
      fragmentShader:`varying vec2 vUv;
        uniform float wet,clock;
        float noiseAt(vec2 p){return fract(sin(dot(p,vec2(71.37,43.19)))*4317.31);}
        void main(){
          vec2 tiled=vUv*vec2(13.,3.), cell=floor(tiled), p=fract(tiled);
          float seed=noiseAt(cell), bend=noiseAt(cell+3.1);
          float dry=1.-wet;
          float head=.18+.21*seed-.13*dry+.012*sin(clock*1.45+9.*bend);
          float trailLength=(.26+.42*bend)*(.10+.90*wet);
          float along=clamp((p.y-head)/trailLength,0.,1.);
          float center=.28+.43*seed+.044*sin(p.y*8.+8.*bend)+.024*sin(p.y*15.+seed);
          float x=p.x-center, width=mix(.046,.012,along)*(.78+.35*bend);
          float edge=max(.006,fwidth(x)*.65);
          float line=(1.-smoothstep(width,width+edge,abs(x)))*
            smoothstep(head-.008,head+.013,p.y)*(1.-smoothstep(.7,1.,along));
          vec2 bulb=vec2(x/.064,(p.y-head)/.019);
          float bead=1.-smoothstep(.67,1.08,length(bulb));
          float gleam=smoothstep(-width*.8,width*.5,x);
          vec3 color=mix(vec3(.24,.40,.42),vec3(.91,.98,1.),gleam);
          float alpha=max(line*.62,bead*.78)*smoothstep(0.,.54+.46*seed,wet);
          gl_FragColor=vec4(color,alpha);
          #include <colorspace_fragment>
        }`
    }));
    const film=new T.Mesh(new T.PlaneGeometry(1.015,1.79),material);
    film.name="shower-wet-glass";film.rotation.y=Math.PI/2;
    film.position.x=.0068;film.visible=false;film.renderOrder=2;
    pane.add(film);return film;
  }
  function shower(s){
    const g=s.g;
    roundedPanel(g,1.2,.06,1.2,stone,0,.03,0,.025);
    for(const x of [-.57,.57])box(g,.045,.055,1.16,porcelain,x,.083,0);
    drain(s,.12,.064,-.32,.047);
    const pane=new T.Mesh(new T.BoxGeometry(.012,1.86,1.04),s.glass);
    pane.position.set(-.56,1.02,-.06);g.add(pane);
    s.film=wetGlass(pane);
    box(g,.028,.03,1.05,metal,-.56,.106,-.06);
    for(const y of [.48,1.67])box(g,.045,.05,.045,metal,-.56,y,-.573);
    for(const y of [.94,1.88])box(g,.046,.045,.14,metal,.12,y,-.55);
    box(g,.285,.068,.09,metal,.12,.956,-.485);
    valve(s,"flow",.22,.967,-.435,true);valve(s,"heat",.02,.967,-.435,true);
    bentTube(g,[[.12,.969,-.49],[.12,1.90,-.49],[.12,2.026,-.463],[.12,2.06,-.25],[.12,2.035,-.14]],.018,metal);
    cyl(g,.088,.119,.037,metal,.12,2.01,-.14,36);
    cyl(g,.109,.109,.006,MAT.dark,.12,1.99,-.14,36);
    for(let i=0;i<28;i++){
      const a=i*2.4,r=.097*Math.sqrt((i+.5)/28);
      cyl(g,.003,.003,.004,porcelain,.12+r*Math.cos(a),1.986,-.14+r*Math.sin(a),8);
    }
    s.outlet=vec(.12,1.982,-.14);
  }
  function hands(s){
    const skin=tint(0xc99b7e,.70);
    return [-1,1].map(sign=>{
      const hand=group(s.g);hand.visible=false;
      const palm=ball(hand,1,skin,0,0,0);palm.scale.set(.036,.016,.044);
      for(let j=0;j<4;j++){
        const finger=ball(hand,1,skin,(j-1.5)*.015,.004,-.046);
        finger.scale.set(.009,.009,.025-Math.abs(j-1)*.003);
      }
      const thumb=ball(hand,1,skin,-sign*.034,.008,-.012);thumb.scale.set(.013,.011,.028);thumb.rotation.y=sign*.44;
      const wrist=ball(hand,1,skin,0,-.004,.049);wrist.scale.set(.025,.015,.038);
      return hand;
    });
  }
  function waterEffects(s){
    const n=s.key==="shower"?90:18, geo=new T.BufferGeometry();
    geo.setAttribute("position",new T.Float32BufferAttribute(new Float32Array(n*6),3));
    const mat=keep(new T.LineBasicMaterial({color:0xbde9f2,transparent:true,opacity:.67,depthWrite:false}));
    s.jets=new T.LineSegments(geo,mat);s.jets.name="running-water";s.jets.visible=false;s.jets.frustumCulled=false;s.g.add(s.jets);
    const rippleMat=keep(new T.MeshBasicMaterial({color:0xd7eceb,transparent:true,opacity:.43,depthWrite:false}));
    const ripples=group(s.g);ripples.name="water-impact";s.ripples=ripples;ripples.visible=false;
    for(let i=0;i<4;i++){
      const ring=new T.Mesh(new T.RingGeometry(.87,1,40),rippleMat);
      ring.rotation.x=-Math.PI/2;ripples.add(ring);
    }
    if(s.key!=="shower"){
      s.stream=cyl(s.g,.010,.007,1,keep(new T.MeshPhysicalMaterial({color:0xb8dfe5,
        transparent:true,opacity:.52,roughness:.13,depthWrite:false})),0,0,0,16);
      s.stream.castShadow=false;s.stream.visible=false;
      const dropMat=keep(new T.MeshPhysicalMaterial({color:0xb4dee7,roughness:.08,clearcoat:1,
        transparent:true,opacity:.89,depthWrite:false}));
      s.bead=ball(s.g,1,dropMat,0,0,0);s.bead.name="faucet-last-drop";
      s.bead.castShadow=false;s.bead.visible=false;
      const crest=keep(new T.MeshBasicMaterial({color:0xc6f3f5,transparent:true,depthWrite:false}));
      s.wave=new T.Mesh(new T.RingGeometry(.89,1,56),crest);s.wave.name="last-drop-wave";
      s.wave.rotation.x=-Math.PI/2;s.wave.visible=false;s.wave.renderOrder=2;s.g.add(s.wave);
      if(s.key!=="bathtub"){
        // At this height the bowl's inside profile is a 51 by 29 cm ellipse.
        const poolMat=keep(new T.MeshPhysicalMaterial({color:0x9cc8cc,roughness:.16,clearcoat:.75,
          transparent:true,depthWrite:false,opacity:.38}));
        s.pool=new T.Mesh(new T.CircleGeometry(1,64),poolMat);
        s.pool.position.y=.780;s.pool.rotation.x=-Math.PI/2;s.pool.scale.set(.254,.146,1);
        s.pool.visible=false;s.g.add(s.pool);
      }
    }
    if(s.key==="bathtub"||s.key==="shower"){
      const cv=document.createElement("canvas");cv.width=cv.height=64;const c=cv.getContext("2d");
      const gr=c.createRadialGradient(32,32,0,32,32,32);
      gr.addColorStop(0,"rgba(255,252,243,.62)");gr.addColorStop(.45,"rgba(255,253,246,.33)");gr.addColorStop(1,"rgba(255,255,255,0)");
      c.fillStyle=gr;c.fillRect(0,0,64,64);
      const map=keep(new T.CanvasTexture(cv));
      s.vapor=Array.from({length:11},()=>{const mat=keep(new T.SpriteMaterial({map,transparent:true,depthWrite:false}));
        const puff=new T.Sprite(mat);puff.visible=false;s.g.add(puff);return puff;});
    }
  }
  function build(key,g,glass){
    const s={key,g,glass,controls:new Map(),flow:0,hot:false,level:0,foamAmount:0,time:0};
    fixtures.set(key,s);
    if(key==="bathtub")tub(s);else if(key==="shower")shower(s);else basin(s,key==="vanity");
    waterEffects(s);
    // Water, foam and mist let a tap reach the fittings beneath them.
    for(const effect of [s.jets,s.ripples,s.stream,s.foam,s.water,s.bead,s.wave,s.pool,s.film,...(s.vapor||[])]){
      if(effect)effect.traverse(node=>{node.raycast=()=>{};});
    }
    if(key==="sink"||key==="vanity"){
      s.hands=hands(s);
      const suds=tint(0xf1f3df,.28);
      s.lather=s.hands.map(h=>{
        const clump=group(h,0,.014,-.012);
        for(let i=0;i<9;i++){
          const a=i*2.4,r=.025*Math.sqrt(i/9);
          ball(clump,.008+(i%3)*.002,suds,r*Math.cos(a),.003*(i%2),r*Math.sin(a));
        }
        return clump;
      });
    }
    return g;
  }
  const views={bathtub:[-.44,.48,-.09,1.02,1.34,.39],shower:[.1,1.32,-.28,2.05,.15,.08],
    vanity:[0,.94,0,1.12,.075,.54],sink:[.02,.88,-.015,1.15,.12,.55]};
  function pose(s,values){
    const [x,y,z,dist,yaw,pitch]=values;
    return {focus:s.g.localToWorld(vec(x,y,z)).toArray(),dist,yaw:yaw+s.g.rotation.y,pitch};
  }
  function setFlow(s,next){
    const running=!!s.flow;
    if(s.flow!==next)roomAudio.faucet(next,s.key==="shower");
    s.flow=next;
    if(running===!!next)return;
    const now=performance.now();
    if(s.film){
      s.wetFrom=s.film.material.uniforms.wet.value;
      s.wetSince=now;
    }else{
      s.shutAt=!next&&!still()?now:null;
      s.bead.visible=s.wave.visible=false;
    }
  }
  function surfaceHeight(s){
    return s.water?s.water.position.y:s.pool?s.pool.position.y:.069;
  }
  function residuals(s,now){
    if(s.film){
      if(s.wetSince==null)return false;
      const goal=s.flow?1:0, duration=s.flow ? .65 : 3.8;
      const t=still()?1:Math.min(1,Math.max(0,now-s.wetSince)/(duration*1000));
      const u=s.film.material.uniforms;
      u.wet.value=T.MathUtils.lerp(s.wetFrom,goal,smooth(t));
      u.clock.value=still()?0:s.time;
      s.film.visible=u.wet.value>.001;
      if(t===1 && !s.flow)s.wetSince=null;
      return t<1;
    }
    if(s.pool){
      s.pool.visible=!!s.flow||s.shutAt!=null;
      if(s.flow)s.pool.material.opacity=.38;
    }
    if(s.shutAt==null)return false;
    const age=Math.max(0,(now-s.shutAt)/1000),base=s.outlet,y=surfaceHeight(s);
    const radius=.010,release=.23;
    const fall=Math.sqrt(2*Math.max(0,base.y-y-3*radius)/9.81);
    const sinceImpact=age-release-fall;
    s.bead.visible=sinceImpact<0;s.wave.visible=sinceImpact>=0 && sinceImpact<.82;
    if(s.bead.visible){
      const grown=.22+.78*smooth(age/release),dt=Math.max(0,age-release);
      s.bead.scale.set(radius*grown,radius*1.5*grown,radius*grown);
      s.bead.position.set(base.x,base.y-s.bead.scale.y-4.905*dt*dt,base.z);
    }else if(s.wave.visible){
      const t=sinceImpact/.82;
      s.wave.position.set(base.x,y+.0025,base.z);
      s.wave.scale.setScalar(.007+(s.water ? .078 : .054)*(1-(1-t)*(1-t)));
      s.wave.material.opacity=.78*(1-smooth(t));
      if(s.pool)s.pool.material.opacity=.38*(1-smooth(t));
    }else{
      s.shutAt=null;if(s.pool)s.pool.visible=false;
      return false;
    }
    return true;
  }
  function enter(key){
    const s=fixtures.get(key);if(!s)return false;
    active=s;s.played=false;s.elapsed=0;s.task=null;last=0;
    if(key==="bathtub"&&!still()){
      animateView(pose(s,[0,.58,0,1.5,.96,.62]),480,()=>{
        if(active===s)animateView(pose(s,views[key]),570);
      });
    }else animateView(pose(s,views[key]));
    return true;
  }
  function leave(){
    if(!active)return;
    const s=active;setFlow(s,0);s.task=null;s.draining=false;
    if(s.drop){s.drop.node.position.copy(s.drop.from);s.drop.node.scale.setScalar(1);s.drop=null;}
    s.hands?.forEach(h=>h.visible=false);
    if(s.brush){s.brush.position.copy(s.brushHome);s.brush.rotation.set(0,0,-.20);}
    s.vapor?.forEach(p=>p.visible=false);s.jets.visible=false;s.ripples.visible=false;if(s.stream)s.stream.visible=false;
    s.controls.get("flow").rotation.y=0;active=null;last=0;
  }
  const ids={bathtub:["flow","heat","bomb0","bomb1","bomb2","drain"],shower:["flow","heat"],
    sink:["flow","washHands"],vanity:["flow","face","brush"]};
  function controls(key,add){
    const s=fixtures.get(key);if(!s)return false;
    for(const id of ids[key]){
      const obj=s.controls.get(id);
      const p=obj?obj.getWorldPosition(vec(0,0,0)):s.g.localToWorld(vec(0,.83,.10));
      add(()=>labels()[id==="flow"?["waterOff","waterLow","waterHigh"][s.flow]:
        id==="heat"?(s.hot?"waterHot":"waterCool"):id],p,key,()=>act(s,id),id==="flow");
    }
    return true;
  }
  function act(s,id){
    if(active!==s)return;
    if(id==="flow"){setFlow(s,(s.flow+1)%3);s.draining=false;}
    else if(id==="heat"){s.hot=!s.hot;s.controls.get(id).rotation.z=s.hot?.48:0;}
    else if(id==="drain"){setFlow(s,0);s.draining=true;}
    else if(id.startsWith("bomb")){
      if(s.drop)return;
      const index=Number(id.slice(4)),node=s.bombs[index];
      s.drop={node,from:node.position.clone(),index,t:0};s.draining=false;
      if(s.level<.1 && !s.flow)setFlow(s,1);
    }else if(!s.task){
      s.task={id,t:0};setFlow(s,s.flow||1);
    }
    s.controls.get("flow").rotation.y=s.flow*.62;
    invalidate();
  }
  function pick(object,flowOnly=false){
    if(!active)return false;
    for(let o=object;o&&o!==active.g;o=o.parent){
      const id=o.userData.bathControl;
      if(!id)continue;
      if(flowOnly && id!=="flow")return false;
      act(active,id);return true;
    }
    return false;
  }
  const temp=new T.Object3D(),white=new T.Color(0x91c7c8);
  function fill(s,dt){
    const before=s.level;
    if(s.draining)s.level=Math.max(0,s.level-dt*.25);
    else if(s.flow)s.level=Math.min(1,s.level+dt*(s.flow===1?.14:.27));
    if(s.level===0&&s.draining){s.draining=false;s.foamAmount=0;s.dye=null;s.water.material.color.copy(white);}
    const added=Math.max(0,s.level-before);
    if(added)s.warmth=((s.warmth||0)*before+(s.hot?1:0)*added)/s.level;
    else if(s.flow&&s.level>=1)s.warmth+=((s.hot?1:0)-(s.warmth||0))*(1-Math.exp(-dt*.22));
    const y=.14+.392*s.level;
    s.water.visible=s.level>.015;s.water.position.y=y;
    const low=s.level<.28, t=low?s.level/.28:(s.level-.28)/.72;
    const rx=low?.615+.105*t:.72+.123*t,rz=low?.245+.05*t:.295+.078*t;
    s.water.scale.set(rx,1,rz);
    if(s.drop){
      const d=s.drop;d.t+=dt;
      const u=smooth(d.t/.65),dest=d.node.parent.worldToLocal(s.g.localToWorld(vec(-.16,y,0)));
      d.node.position.lerpVectors(d.from,dest,u);d.node.position.y+=.10*Math.sin(u*Math.PI);
      d.node.scale.setScalar(1-.94*smooth((d.t-.65)/.45));
      if(d.t>.52)s.dye=s.dyes[d.index];
      if(d.t>=1.12){d.node.position.copy(d.from);d.node.scale.setScalar(1);s.drop=null;}
    }
    if(s.dye!=null){s.foamAmount=Math.min(1,s.foamAmount+dt*.58);s.water.material.color.lerp(tempColor.setHex(s.dye),1-Math.exp(-dt*2.7));}
    s.foam.visible=s.water.visible&&s.foamAmount>.01;
    if(s.foam.visible){
      if(!still())s.rippleFoam();
      const growth=Math.sqrt(s.foamAmount);
      s.foam.position.set(-.16*(1-growth),y+.002,0);
      s.foam.scale.set(rx*growth,.22+.78*growth,rz*growth);
    }
    return y;
  }
  const tempColor=new T.Color();
  function effects(s,y){
    const base=s.outlet,shower=s.key==="shower";
    s.jets.visible=!!s.flow;
    if(s.stream){
      s.stream.visible=!!s.flow;s.stream.position.set(base.x,(base.y+y)/2,base.z);
      s.stream.scale.set(s.flow===2?1.4:1,base.y-y,s.flow===2?1.4:1);
    }
    s.ripples.visible=!!s.flow;
    if(s.flow){
      s.ripples.position.set(base.x,y+.004,base.z);
      s.ripples.children.forEach((ring,i)=>{
        const u=(s.time*(s.flow===2?1.5:1.0)+i*.25)%1;
        ring.scale.setScalar(.006+u*(shower?.125:s.key==="bathtub"?.041:.022));
        ring.position.set(shower?.096*Math.cos(i*2.4):0,i*.0004,shower?.086*Math.sin(i*2.4):0);
      });
      const p=s.jets.geometry.attributes.position,n=p.count/2;
      for(let i=0;i<n;i++){
        const t=(s.time*(s.flow===2?1.35:1.04)+i*.61803)%1,a=i*2.39996;
        const r=(shower?.095:.007)*Math.sqrt(((i*7)%n+.5)/n);
        for(let j=0;j<2;j++){
          const v=Math.min(1,t+j*(shower?.076:.10)),spread=r*(1+v*(shower?2.3:.36));
          p.setXYZ(i*2+j,base.x+Math.cos(a)*spread,base.y-(base.y-y)*v,base.z+Math.sin(a)*spread);
        }
      }
      p.needsUpdate=true;
    }
    s.vapor?.forEach((p,i)=>{
      const tub=s.key==="bathtub";p.visible=tub?s.warmth>.22&&s.level>.1:s.hot&&!!s.flow;
      if(!p.visible)return;
      const t=(s.time*.24+i*.38197)%1,a=i*2.4;
      p.position.set((tub?0:base.x)+Math.cos(a)*(tub?.60:.16)+.035*Math.sin(t*5+i),
        (tub?y:.86)+t*(tub?.46:.82),(tub?0:base.z)+Math.sin(a)*(tub?.24:.16));
      p.scale.setScalar(.10+.22*t);p.material.opacity=.30*(tub?s.warmth:1)*Math.sin(t*Math.PI);
    });
  }
  function nearFace(s,x,y,z){
    return s.g.worldToLocal(camera.localToWorld(vec(x,y,z)));
  }
  function perform(s,dt){
    const a=s.task;if(!a)return;
    a.t+=dt;
    const t=Math.min(1,a.t/2.9),lift=Math.sin(Math.PI*t),work=Math.sin(t*45);
    s.hands.forEach((h,i)=>{
      const side=i?1:-1;h.visible=true;
      s.lather[i].visible=a.id!=="brush";
      s.lather[i].scale.setScalar(lift);
      if(a.id==="brush"){
        if(i===0){h.visible=false;return;}
        const u=smooth(t/.24)*(1-smooth((t-.77)/.23));
        s.brush.rotation.set(-.30*u,0,-.20+1.39*u);
        const grip=nearFace(s,.012+work*.024,-.065,-.24)
          .sub(vec(0,.181,.012).applyQuaternion(s.brush.quaternion));
        s.brush.position.lerpVectors(s.brushHome,grip,u);
        h.position.copy(s.brush.position).add(vec(0,.049,0).applyQuaternion(s.brush.quaternion));
        h.rotation.set(.30,0,-.40);
      }else{
        const wash=a.id==="face",u=wash?lift*lift:0;
        h.position.set(side*.046+work*(wash?.005:.017),.807+.014*lift,.025);
        if(wash)h.position.lerp(nearFace(s,side*.048,-.063,-.24),u);
        h.rotation.set(-.34-.82*u,side*(.35+.16*work),side*(wash?.14:.40*work));
      }
    });
    if(t===1){
      s.task=null;setFlow(s,0);s.controls.get("flow").rotation.y=0;s.hands.forEach(h=>h.visible=false);
      if(s.brush){s.brush.position.copy(s.brushHome);s.brush.rotation.set(0,0,-.20);}
      complete(s.key);
    }
  }
  function tick(now){
    const s=active;
    let lingering=false;
    for(const fixture of fixtures.values()){
      if(fixture!==s && residuals(fixture,now))lingering=true;
    }
    if(!s)return lingering;
    const dt=last?Math.min(.10,(now-last)/1000):0;last=now;
    s.time+=dt;
    const y=s.key==="bathtub"?fill(s,dt):surfaceHeight(s);
    perform(s,dt);effects(s,y);
    if(!s.played&&(s.key==="bathtub"?s.level>.35:s.key==="shower"&&s.flow)){
      s.elapsed+=dt;if(s.elapsed>=2){s.played=true;complete(s.key);}
    }
    const moving=(s.foam?.visible&&!still())||s.flow||s.task||s.draining||s.drop||s.dye!=null&&s.foamAmount<1||
      s.warmth>.22&&s.level>.1||!s.played&&s.key==="bathtub"&&s.level>.35;
    if(residuals(s,now))lingering=true;
    if(!moving && !lingering)last=0;
    return !!moving||lingering;
  }
  function clear(){leave();fixtures.clear();owned.splice(0).forEach(m=>m.dispose());}
  return {build,enter,leave,controls,pick,tick,clear};
}
