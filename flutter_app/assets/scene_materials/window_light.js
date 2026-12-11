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

// Local civil time, shared by the porch, room windows and attic skylight.
// Fixed twilight hours deliberately avoid requiring the user's location.
function houseDaylight(now = new Date()) {
  const hour = now.getHours() + now.getMinutes()/60;
  const morning = hour < 12;
  const t = Math.max(0, Math.min(1, morning ? (hour-5)/3 : (20-hour)/3));
  const light = t*t*(3-2*t);
  return {light, warmth:4*t*(1-t), morning, night:light<.22};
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
