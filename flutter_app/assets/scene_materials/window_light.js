// Soft rectangular window radiance in world coordinates, shared by the two room renderers.
// The low-frequency ceiling and floor colours represent diffuse room bounce.
function windowReflections(T, windowX, windowZ) {
  const cache = new Map();
  return function environment(night) {
    if (cache.has(night)) return cache.get(night);
    const w = 128, h = 64, pixels = new Uint16Array(w * h * 4);
    const direction = new T.Vector2(windowX, windowZ).normalize();
    const floor = night ? [.052, .032, .020] : [.165, .111, .071];
    const ceiling = night ? [.12, .085, .058] : [.38, .36, .32];
    const sky = night ? [.16, .24, .43] : [3.85, 3.50, 2.95];
    for (let y = 0; y < h; y++) {
      const lat = ((y + .5) / h - .5) * Math.PI;
      const up = Math.sin(lat), horiz = Math.cos(lat);
      const blend = T.MathUtils.smoothstep(up, -.7, .7);
      for (let x = 0; x < w; x++) {
        const lon = ((x + .5) / w - .5) * 2 * Math.PI;
        const dx = Math.cos(lon) * horiz, dz = Math.sin(lon) * horiz;
        const facing = dx * direction.x + dz * direction.y;
        const side = Math.abs(dz * direction.x - dx * direction.y);
        const pane = facing > 0 ? (1 - T.MathUtils.smoothstep(side / facing, .38, .48))
          * (1 - T.MathUtils.smoothstep(Math.abs(up / facing - .22), .31, .41)) : 0;
        const index = (y * w + x) * 4;
        for (let c = 0; c < 3; c++)
          pixels[index + c] = T.DataUtils.toHalfFloat(floor[c] +
            blend * (ceiling[c] - floor[c]) + pane * sky[c]);
        pixels[index + 3] = T.DataUtils.toHalfFloat(1);
      }
    }
    const texture = new T.DataTexture(pixels, w, h, T.RGBAFormat, T.HalfFloatType);
    texture.mapping = T.EquirectangularReflectionMapping;
    texture.needsUpdate = true;
    cache.set(night, texture);
    return texture;
  };
}

// Season is interpolated between March, June, September and December.
const houseClimate = {code:null, south:false};
function windowClimate(now,code,south){
  const month=now.getMonth()+(now.getDate()-1)/new Date(now.getFullYear(),now.getMonth()+1,0).getDate();
  const phase=((month+10+(south?6:0))%12)/3;
  const weight=i=>Math.max(0,1-Math.min(Math.abs(phase-i),4-Math.abs(phase-i)));
  const snow=[71,73,75,77,85,86].includes(code);
  const rain=!snow && ((code>=51 && code<=67)||[80,81,82,95,96,99].includes(code));
  const fog=code===45||code===48;
  const shade=fog ? .67:snow ? .52:rain ? .62:code===3 ? .43:code===2 ? .21:0;
  return {spring:weight(0),autumn:weight(2),winter:weight(3),fog,shade,
    fall:snow?-1:rain?([65,82,95,96,99].includes(code)?2:1):0};
}
// Local XY spans the opening. Positive Z faces indoors.
function windowDetails(T,parent,width,height,x,y,z,rotation=0){
  const frame=new T.Group();
  frame.name="exterior-weather";
  frame.position.set(x,y,z);frame.rotation.y=rotation;parent.add(frame);
  const time={value:0}, intensity={value:0};
  const wet=new T.ShaderMaterial({
    uniforms:{clock:time,rain:intensity},transparent:true,depthWrite:false,side:T.DoubleSide,
    vertexShader:`varying vec2 st;
      void main(){st=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.); }`,
    fragmentShader:`varying vec2 st;
      uniform float clock,rain;
      float hash(vec2 p){return fract(52.982*fract(dot(p,vec2(.06711,.00584))));}
      vec2 bead(vec2 p,float speed){
        float lane=floor(p.x);
        float seed=hash(vec2(lane,37.));
        p.y+=seed*7.+speed*(.78*clock+.18*sin(clock*3.+seed*32.))*(.45+seed);
        vec2 id=floor(p);
        float h=hash(id);
        vec2 q=fract(p)-vec2(.16+.68*h,.28);
        q.x+=.028*sin(18.*q.y+h*8.);
        float trail=(1.-smoothstep(.004,.023,abs(q.x)))*smoothstep(.0,.05,q.y)*(1.-smoothstep(.08,.64,q.y));
        q.y*=3.8;
        float r=length(q);
        float rim=smoothstep(.032,.071,r)*(1.-smoothstep(.071,.095,r));
        float glint=1.-smoothstep(.006,.034,length(q-vec2(-.026,.034)));
        return vec2(glint+.22*trail+rim*.5,glint*.68+trail*.13+rim*.34)*
          smoothstep(.0,.22,fract(p.y))*(1.-smoothstep(.89,1.,fract(p.y)))*step(.68-.12*rain,h);
      }
      void main(){
        vec2 uv=st*vec2(35.,9.);
        vec2 drops=bead(uv,.41*rain)+.62*bead(uv*1.81+3.,0.);
        gl_FragColor=vec4(vec3(.75,.87,1.)*drops.x,min(.72,drops.y));
      }`
  });
  function add(group,geometry,material){
    const obj=new T.Mesh(geometry,material);
    obj.raycast=()=>{};group.add(obj);return obj;
  }
  const panes=[];
  function pane(group,w,h){
    const film=add(group,new T.PlaneGeometry(w,h),wet);
    film.position.z=.003;film.visible=false;film.renderOrder=1;
    // Continue the drop pattern across adjacent casements instead of mirroring it.
    const uv=film.geometry.attributes.uv;
    for(let i=0;i<uv.count;i++)uv.setX(i,uv.getX(i)*w/width+panes.length*.5);
    panes.push(film);
    return film;
  }
  // Rounded wind-blown drifts, gently tapered towards the jambs.
  const geo=new T.PlaneGeometry(width,.16,56,10), pos=geo.attributes.position;
  for(let i=0;i<pos.count;i++){
    const u=pos.getX(i),v=pos.getY(i)/.08;
    const bank=.053+.009*Math.sin(9*u)+.005*Math.cos(23*u+v);
    pos.setXYZ(i,u,bank*Math.sqrt(Math.max(0,1-v*v))*
        Math.min(1,(width/2-Math.abs(u))*12),-.12-v*.08);
  }
  geo.computeVertexNormals();
  const drift=add(frame,geo,new T.MeshStandardMaterial({color:0xe6eff9,roughness:.91}));
  drift.name="sill-snow";drift.receiveShadow=true;
  const leafGeo=new T.BufferGeometry();
  leafGeo.setAttribute('position',new T.Float32BufferAttribute([
    0,-.043,0,-.019,-.009,.006,-.014,.018,.004,0,.044,-.005,
    .015,.018,.007,.018,-.009,.009,0,0,-.005],3));
  leafGeo.setIndex([0,1,6,1,2,6,2,3,6,3,4,6,4,5,6,5,0,6]);leafGeo.computeVertexNormals();
  const leaves=new T.InstancedMesh(leafGeo,new T.MeshStandardMaterial({side:T.DoubleSide,roughness:.86}),12);
  const pose=new T.Object3D();
  leaves.name="autumn-leaves";
  leaves.raycast=()=>{};leaves.frustumCulled=false;frame.add(leaves);
  for(let i=0;i<12;i++)leaves.setColorAt(i,new T.Color([0xb85820,0xe6a235,0x994128,0xc9872c][i%4]));
  leaves.visible=drift.visible=false;
  let amount=0,target=0,previous=null;
  return {
    pane,
    apply(c){
      intensity.value=Math.max(0,c.fall);
      for(const film of panes)film.visible=intensity.value>0;
      target=c.fall<0?1:0;
      leaves.count=target?0:Math.round(12*Math.max(0,c.autumn-.24));
      leaves.visible=leaves.count>0;
    },
    tick(now,still){
      const dt=previous===null?0:Math.max(0,Math.min(.12,(now-previous)*.001));
      previous=now;
      if(still)amount=target;
      else if(target)amount=Math.min(1,amount+dt*.09);
      else amount=Math.max(0,amount-dt*.05);
      drift.visible=amount>0;drift.scale.y=amount;
      const t=time.value=still?0:now*.001;
      for(let i=0;i<leaves.count;i++){
        const phase=i*2.39996,fall=(t*(.105+.017*(i%4))+i*.618)%1;
        pose.position.set(width*(.32*Math.sin(phase)+.13*Math.sin(t*1.42+phase)),
          height*(1.08-1.16*fall),-.38-.052*i);
        pose.rotation.set(t*2+phase,Math.sin(phase+t)*1.3,phase+Math.sin(t*2.4+phase));
        pose.updateMatrix();leaves.setMatrixAt(i,pose.matrix);
      }
      if(leaves.visible)leaves.instanceMatrix.needsUpdate=true;
      return !still && (leaves.visible||amount!==target);
    },
    dispose(){wet.dispose();drift.material.dispose();leaves.dispose();leaves.material.dispose();}
  };
}

function gardenWeather(materials){
  const uniforms={gardenSpring:{value:0},gardenAutumn:{value:0},gardenWinter:{value:0},
    gardenMist:{value:0},gardenFall:{value:0},gardenClock:{value:0}};
  for(const material of materials){
    const prepare=material.onBeforeCompile.bind(material);
    material.onBeforeCompile=(shader,renderer)=>{
      Object.assign(shader.uniforms,uniforms);
      shader.fragmentShader=`
        uniform float gardenSpring,gardenAutumn,gardenWinter,gardenMist,gardenFall,gardenClock;
        float gardenDrops(vec2 uv,float scale,float speed){
          bool snow= gardenFall<0.;
          vec2 p=uv*vec2(snow?68.:95.,snow?44.:10.)*scale;
          p.x+=snow?sin(gardenClock*1.1+uv.y*5.)*.42:-uv.y*9.;
          p.y+=gardenClock*speed*(snow?1.1:7.);
          vec2 cell=floor(p);
          float seed=fract(sin(dot(cell,vec2(41.53,23.7)))*4375.42);
          vec2 q=fract(p)-vec2(.18+.64*seed,.5);
          q*=snow?vec2(1.):vec2(6.,.49);
          return (1.-smoothstep(.02,.16,length(q)))*step(.73,seed);
        }
      `+shader.fragmentShader.replace('#include <map_fragment>',`
        #include <map_fragment>
        #ifdef USE_MAP
          vec3 leaf=diffuseColor.rgb;
          float green=smoothstep(.002,.08,leaf.g-max(leaf.b,leaf.r*.78));
          float lum=dot(leaf,vec3(.3,.59,.11));
          vec3 season=leaf;
          season=mix(season,vec3(1.24,1.17,.48)*lum,gardenSpring*.46);
          season=mix(season,vec3(1.85,.72,.21)*lum,gardenAutumn*.9);
          season=mix(season,vec3(.93,1.,1.09)*lum,gardenWinter*.85);
          diffuseColor.rgb=mix(leaf,season,green);
          diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.76,.82,.87)*diffuse,gardenMist);
          if(abs(gardenFall)>.1){
            float flakes=gardenDrops(vMapUv,1.,1.)+.45*gardenDrops(vMapUv,1.73,1.41);
            diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.85,.93,1.)*diffuse,
              clamp(flakes*(gardenFall<0. ? .91:.32*gardenFall),0.,1.));
          }
        #endif
      `);
      // Let the study replace the retained map chunk with its depth and wind sampling.
      prepare(shader,renderer);
    };
  }
  return {
    apply(c){
      uniforms.gardenSpring.value=c.spring;
      uniforms.gardenAutumn.value=c.autumn;
      uniforms.gardenWinter.value=c.winter;
      uniforms.gardenMist.value=c.fog ? .48:c.shade*.14;
      uniforms.gardenFall.value=c.fall;
    },
    tick(now,still){
      uniforms.gardenClock.value=still?0:now*.001;
      return !still && uniforms.gardenFall.value!==0;
    }
  };
}

// Keep local daylight hours independent of location access.
function houseDaylight(now = new Date()) {
  const hour = now.getHours() + now.getMinutes()/60;
  const morning = hour < 12;
  const t = Math.max(0, Math.min(1, morning ? (hour-5)/3 : (20-hour)/3));
  const light = t*t*(3-2*t);
  return {light, climate:windowClimate(now,houseClimate.code,houseClimate.south), warmth:4*t*(1-t), morning, night:light<.22};
}
function watchHouseDaylight(apply) {
  let timer;
  function refresh(){
    clearTimeout(timer);
    if(document.hidden)return;
    apply(houseDaylight());
    timer=setTimeout(refresh,60000-Date.now()%60000+20);
  }
  document.addEventListener("visibilitychange",refresh);
  window.addEventListener("pagehide",()=>clearTimeout(timer));
  window.addEventListener("pageshow",refresh);
  window.setHouseWeather=(code,south)=>{
    houseClimate.code=code;houseClimate.south=south;
    refresh();
  };
  refresh();
}
function tintDaylight(color, dark, day, twilight, state) {
  const C=color.constructor;
  return color.setHex(dark).lerp(new C(day),state.light)
    .lerp(new C(twilight),state.warmth*.74);
}

// Build a textured relief in window coordinates. Each sample moves away along its
// original sightline, so the authored overview keeps its framing. Moving toward
// the glass reveals the different parallax of the canopy, masonry and far sky.
function gardenRelief(T, view, eye, depthMetres) {
  const cols=56, rows=36;
  const {width,height}=view.geometry.parameters;
  const original=view.geometry;
  view.geometry=new T.PlaneGeometry(width,height,cols,rows);
  original.dispose();
  view.name="garden-relief";
  const geo=view.geometry, material=view.material;
  material.vertexColors=true;
  const colors=new Float32Array(geo.attributes.position.count*3).fill(1);
  geo.setAttribute("color",new T.BufferAttribute(colors,3));
  view.onBeforeRender=function initialiseGarden(){
    const photo=material.map.image;
    if (!photo || !(photo.naturalWidth || photo.width)) return;
    view.onBeforeRender=()=>{};
    const sample=document.createElement("canvas");
    sample.width=cols+1; sample.height=rows+1;
    const ctx=sample.getContext("2d",{willReadFrequently:true});
    ctx.drawImage(photo,0,0,sample.width,sample.height);
    const rgba=ctx.getImageData(0,0,sample.width,sample.height).data;
    const distances=new Float32Array(colors.length/3);
    const foliage=new Float32Array(distances.length);
    for(let i=0;i<distances.length;i++){
      const r=rgba[i*4]/255,g=rgba[i*4+1]/255,b=rgba[i*4+2]/255;
      const elevation=1-Math.floor(i/(cols+1))/rows;
      const leaf=T.MathUtils.smoothstep(g-Math.max(.92*r,b),.025,.19);
      const sky=T.MathUtils.smoothstep(Math.min(r,g,b),.63,.94);
      const canopy=T.MathUtils.smoothstep(elevation,.48,.84);
      foliage[i]=leaf;
      distances[i]=T.MathUtils.clamp(.21+.60*elevation+.36*sky
        -canopy*(.54*leaf+.29*(1-Math.max(r,g,b))),0,1);
    }
    // Soften depth boundaries over adjacent texels to avoid sawtooth roof edges.
    const pos=geo.attributes.position, origin=view.worldToLocal(eye.clone());
    for(let j=0;j<=rows;j++)for(let k=0;k<=cols;k++){
      const i=j*(cols+1)+k;
      let sum=0, weight=0;
      for(let dy=-1;dy<=1;dy++)for(let dx=-1;dx<=1;dx++){
        const n=T.MathUtils.clamp(j+dy,0,rows)*(cols+1)+T.MathUtils.clamp(k+dx,0,cols);
        const w=(dx===0?2:1)*(dy===0?2:1);
        sum+=w*distances[n];weight+=w;
      }
      const depth=sum/weight;
      const factor=depthMetres*depth/Math.max(.25,origin.z);
      pos.setXYZ(i,pos.getX(i)+(pos.getX(i)-origin.x)*factor,
        pos.getY(i)+(pos.getY(i)-origin.y)*factor,-depthMetres*depth);
      colors[3*i]=1-depth*.055;
      colors[3*i+1]=1-depth*.031+foliage[i]*.008;
    }
    geo.setAttribute("gardenFoliage",new T.BufferAttribute(foliage,1));
    pos.needsUpdate=true;geo.attributes.color.needsUpdate=true;
    geo.computeBoundingSphere();
  };
}
