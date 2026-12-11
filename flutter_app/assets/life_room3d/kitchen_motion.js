// One short performance, owned by the active kitchen station. Geometry lives in
// fixture coordinates so the recipe, cookware and food share the room camera.
function startKitchenMotion(T, {host, id, group, turned, cyl, box, oval, paint, MAT, dish, empty}) {
  const microwave = host.userData.key === "micro";
  const soups = {soup:"broth", pumpkinSoup:"squash", chowder:"creamSoup", tofuSoup:"clearSoup"};
  if (!microwave && id !== "friedRice" && !soups[id]) return null;

  const root = group(host,0,0,0);
  root.name = "cooking-" + id;
  const clamp = t => Math.min(1,Math.max(0,t));
  const ease = t => {const u=clamp(t);return u*u*(3-2*u);};
  const restores = [];
  let duration, frame;

  if (microwave) {
    duration = 3.4;
    const platter = host.getObjectByName("microwave-platter");
    const rotor = group(root,platter.position.x,.062,platter.position.z);
    rotor.name = "warming-dish";
    turned(rotor,[[.001,0],[.080,0],[.106,.011],[.108,.016],[.101,.017],[.074,.007],[.001,.007]],MAT.cream,0,0,0);
    // Three short glaze marks show the turn even on a round custard bowl.
    for(let i=0;i<3;i++) oval(rotor,"green",.096*Math.cos(i*.13),.016,.096*Math.sin(i*.13),.006,.0015,.003);
    dish(rotor,id,.007,.009,.006);
    rotor.scale.setScalar(.88);
    const light = new T.PointLight(0xffc078,0,.55,1.4);
    light.position.set(.10,.246,.096);root.add(light);
    const lens = new T.MeshStandardMaterial({color:0xffdea1,emissive:0xffbd60,roughness:.48});
    box(root,.021,.045,.062,lens,.154,.216,-.05);
    restores.push(()=>{platter.rotation.y=0;lens.dispose();light.dispose();});
    frame = t => {
      const on=ease(t/.13)*(1-ease((t-3.12)/.16));
      light.intensity=.13*on;lens.emissiveIntensity=2.4*on;
      rotor.rotation.y = platter.rotation.y = Math.min(t,3.14)*2;
    };
  } else if (soups[id]) {
    duration = 3.8;
    const pot = host.getObjectByName("stove-stockpot");
    const lid = pot.getObjectByName("stockpot-lid");
    const surface = group(root,pot.position.x,pot.position.y+.117,pot.position.z);
    cyl(surface,.116,.113,.009,paint[soups[id]],0,0,0,48);
    const bits = {soup:["mushroom","tomato"],pumpkinSoup:["creamSoup","green"],
      chowder:["kernel","potato"],tofuSoup:["tofu","coral"]}[id];
    for(let i=0;i<9;i++){
      const a=i*2.40,r=.018+.007*i;
      oval(surface,bits[i%2],r*Math.cos(a),.004,r*Math.sin(a),.011,.004,.008).rotation.y=a;
    }
    const bubbles=[];
    const rippleMat = new T.MeshStandardMaterial({color:paint[soups[id]].color.clone().lerp(new T.Color(0xffdf9c),.38),roughness:.20});
    for(let i=0;i<13;i++){
      const a=i*2.40,r=.096-.012*(i%4),x=r*Math.cos(a),z=r*Math.sin(a);
      const bubble=oval(surface,soups[id],x,.005,z,1,1,1);
      const ring=new T.Mesh(new T.TorusGeometry(1,.055,5,20),rippleMat);
      ring.rotation.x=-Math.PI/2;ring.position.set(x,.0056,z);surface.add(ring);
      bubbles.push({bubble,ring});
    }
    restores.push(()=>{lid.position.set(0,0,0);lid.rotation.z=0;rippleMat.dispose();});
    frame = t => {
      const lift=ease(t/.55)*(1-ease((t-3.22)/.58));
      lid.position.set(-.28*lift,.10*Math.sin(Math.PI*lift)-.145*ease((lift-.72)/.28),0);
      lid.rotation.z=.28*Math.sin(Math.PI*lift);
      bubbles.forEach(({bubble,ring},i)=>{
        const phase=(t*(1.08+(i%4)*.11)+i*.382)%1;
        const r=(.009+.002*(i%3))*Math.sin(Math.PI*.5*clamp(phase/.68));
        bubble.visible=phase<.68;bubble.scale.set(r,r*.83,r);
        ring.visible=phase>=.68;ring.scale.setScalar(r*(1+1.05*clamp((phase-.68)/.32)));
        ring.position.y=.0057-.002*ease((phase-.78)/.22);
      });
    };
  } else {
    duration = 4.15;
    const wok = group(root,.202,.917,.134);
    wok.name = "rice-wok";
    turned(wok,[[.001,0],[.047,.002],[.084,.020],[.119,.052],[.144,.080],
      [.141,.085],[.134,.077],[.112,.056],[.073,.026],[.043,.009],[.001,.009]],MAT.dark,0,0,0);
    const handle=box(wok,.036,.028,.147,MAT.walnut,.025,.094,.198);handle.rotation.x=-.18;
    const plateX=-.028,plateZ=.14,plateY=.928;
    for(const z of [-.074,.074])box(root,.086,.043,.015,MAT.walnut,plateX,.8965,plateZ+z);
    box(root,.257,.010,.238,MAT.walnut,plateX,.923,plateZ);
    turned(root,[[.001,0],[.079,0],[.108,.008],[.124,.018],[.123,.023],[.109,.018],[.075,.007],[.001,.007]],
      MAT.cream,plateX,plateY,plateZ);
    const piece = new T.Object3D(), grains=[];
    const batch = new T.InstancedMesh(new T.SphereGeometry(1,8,6),paint.rice.clone(),180);
    batch.material.color.setHex(0xffffff);batch.instanceMatrix.setUsage(T.DynamicDrawUsage);
    batch.frustumCulled=false;root.add(batch);restores.push(()=>batch.material.dispose());
    for(let i=0;i<batch.count;i++){
      const a=i*2.39996,r=.092*Math.sqrt((i+.5)/batch.count);
      const x=r*Math.cos(a),z=r*Math.sin(a),fraction=r/.092;
      const y=.018+.030*fraction*fraction+.016*(.5+.5*Math.sin(i*3.81));
      const type=i%14===0?"coral":i%7===0?"yolk":i%11===0?"green":"rice";
      batch.setColorAt(i,paint[type].color);
      grains.push({x,y,z,delay:(x+.092)*1.6+(i%3)*.028,
        size:type==="rice"?[.009,.004,.005]:[.012,.007,.008]});
    }
    const from=new T.Vector3();
    frame = t => {
      const beat=t<1.86?(t%.93)/.93:0;
      const toss=Math.sin(Math.PI*beat)**2, tip=ease((t-1.90)/.65)*(1-ease((t-3.22)/.57));
      wok.position.set(.202-.023*toss-.13*tip,.917+.038*toss+.104*tip,.134+.021*toss);
      wok.rotation.set(-.31*Math.sin(2*Math.PI*beat),0,.87*tip);
      wok.updateMatrix();
      grains.forEach(({x,y,z,delay,size},i)=>{
        // Grains climb the far wall, briefly separate in flight, then fall together.
        from.set(x,y+.093*toss*(.8+(i%5)*.09),z-.055*toss).applyMatrix4(wok.matrix);
        const u=clamp((t-2.35-delay)/.66),v=ease(u);
        piece.position.set(from.x+(plateX+x*.83-from.x)*v,
          from.y+(plateY+.016+.040*(1-Math.hypot(x,z)/.11)+(i%4)*.003-from.y)*v+.055*4*u*(1-u),
          from.z+(plateZ+z*.83-from.z)*v);
        piece.rotation.set(toss+i*.4,i*2.40,.5*toss+u*2);
        piece.scale.set(...size);piece.updateMatrix();batch.setMatrixAt(i,piece.matrix);
      });
      batch.instanceMatrix.needsUpdate=true;
    };
  }
  frame(0);
  return {duration,frame,dispose(){for(const restore of restores)restore();empty(root);root.removeFromParent();}};
}
