// The coordinates are in metres. The hinge, fittings and panels share a door leaf.
(() => {
  const T = THREE;
  const send = value => window.RoomBridge?.postMessage(value);
  const canvas = document.querySelector('canvas');
  const mailboxButton = document.querySelector('button');
  const ledgerButton = document.querySelector('#ledger');
  const scene = new T.Scene();
  const renderer = new T.WebGLRenderer({canvas, antialias: true, powerPreference: 'low-power'});
  renderer.setPixelRatio(Math.min(devicePixelRatio, 1.65));
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = T.PCFSoftShadowMap;
  renderer.outputColorSpace = T.SRGBColorSpace;
  const camera = new T.PerspectiveCamera(37, 1, .06, 32);
  let progress = 0, frame = 0;
  let daylight=houseDaylight();
  function invalidate() {
    if (!frame) frame = requestAnimationFrame(draw);
  }
  const loader = new T.TextureLoader();
  function texture(data, x, y, space = T.SRGBColorSpace) {
    const map = loader.load(data, invalidate);
    map.wrapS = map.wrapT = T.RepeatWrapping;
    map.colorSpace = space;
    map.repeat.set(x, y);
    return map;
  }
  const timber = texture(porchMaps['walnut-color'], 1, 2);
  const render = texture(porchMaps['plaster-color'], 3, 2);
  const mat = (color, options = {}) => new T.MeshStandardMaterial({color, roughness: .76, ...options});
  const environment = windowReflections(T, -1, 1);
  const relief = (name, scale) => sceneFinishes(T, name, scale);
  const paintedWood = {
    normalMap: texture(porchMaps['walnut-normal'], 1, 2, T.NoColorSpace),
    normalScale: new T.Vector2(.46, .46),
    roughnessMap: texture(porchMaps['walnut-rough'], 1, 2, T.NoColorSpace),
    roughness: .72, envMapIntensity: .42
  };
  const wall = mat(0xe0c8a2, {map:render});
  const green = mat(0x496451, paintedWood), trim = mat(0x59715e, paintedWood);
  const inset = mat(0x394f43, paintedWood);
  const wood = mat(0x986c45,{map:timber}), brass = mat(0xbc9153,{metalness:.56, roughness:.32});
  const bronze = mat(0x3a332a,{metalness:.32}), sandstone = mat(0xc1a780,{map:render});
  const glass = mat(0x8aafa3,{metalness:.15, roughness:.22, emissive:0x343528});
  const amber = mat(0xffe4ae,{emissive:0xffb660,emissiveIntensity:.7});
  function mesh(geometry, material, x,y,z, parent=scene) {
    const obj = new T.Mesh(geometry,material);
    obj.position.set(x,y,z);
    obj.castShadow = obj.receiveShadow = true;
    parent.add(obj);
    return obj;
  }
  const cube = new T.BoxGeometry();
  function box(x,y,z,w,h,d,m,p) {
    const o=mesh(cube,m,x,y,z,p);
    o.scale.set(w,h,d);
    return o;
  }
  function cylinder(x,y,z,rt,rb,h,m,p,segments=24) {
    return mesh(new T.CylinderGeometry(rt,rb,h,segments),m,x,y,z,p);
  }
  function bead(x,y,z,r,m,p) {
    return mesh(new T.SphereGeometry(r,16,12),m,x,y,z,p);
  }
  function rod(a,b,r,m,p) {
    const start=new T.Vector3(...a), end=new T.Vector3(...b), delta=end.clone().sub(start);
    const o=cylinder(0,0,0,r,r,delta.length(),m,p,12);
    o.position.copy(start.addScaledVector(delta,.5));
    o.quaternion.setFromUnitVectors(new T.Vector3(0,1,0),delta.normalize());
    return o;
  }
  function archBand(inner, outer, a, b, z, depth, material) {
    const s=new T.Shape();
    s.absarc(0,0,outer,a,b,false);
    s.absarc(0,0,inner,b,a,true);
    s.closePath();
    return mesh(new T.ExtrudeGeometry(s,{depth,curveSegments:32,bevelEnabled:false}),material,0,2.36,z);
  }

  // One plaster face around the opening keeps the grain continuous over the arch.
  const facade = new T.Shape();
  facade.moveTo(-5.25,-.25);
  facade.lineTo(-.77,-.25);
  facade.lineTo(-.77,2.36);
  facade.absarc(0,2.36,.77,Math.PI,0,true);
  facade.lineTo(.77,-.25);
  facade.lineTo(5.25,-.25);
  facade.lineTo(5.25,8);
  facade.lineTo(-5.25,8);
  facade.closePath();
  const masonry = new T.ExtrudeGeometry(facade,{depth:.32,curveSegments:48,bevelEnabled:false});
  const wallUv = masonry.attributes.uv;
  for (let i=0;i<wallUv.count;i++) wallUv.setXY(i,wallUv.getX(i)*.28,wallUv.getY(i)*.28);
  mesh(masonry,wall,0,0,-.32);
  for (const side of [-1,1]) {
    box(side*3.01,.21,.015,4.48,.40,.09,sandstone);
    // Inner timber and outer stone continue into the two concentric arch bands.
    box(side*.7375,1.18,.044,.075,2.36,.142,wood);
    box(side*.822,1.18,.043,.09,2.36,.15,sandstone);
    box(side*.809,.12,.052,.153,.24,.174,sandstone);
    box(side*.813,2.321,.056,.146,.048,.18,sandstone);
    box(side*.813,2.359,.064,.17,.028,.20,sandstone);
  }
  archBand(.70,.775,0,Math.PI,0,.115,wood);
  for(let i=0;i<13;i++) archBand(.777,.866,i*Math.PI/13+.005,(i+1)*Math.PI/13-.005,.003,.115,sandstone);
  const fan = new T.Shape();
  fan.absarc(0,0,.70,0,Math.PI,false);
  fan.closePath();
  mesh(new T.ShapeGeometry(fan,36),glass,0,2.36,.008);
  for (let i=1;i<8;i++){
    const a=i*Math.PI/8;
    rod([0,2.36,.06],[.69*Math.cos(a),2.36+.69*Math.sin(a),.06],.013,brass);
  }
  archBand(.31,.33,0,Math.PI,.045,.025,brass);
  box(0,2.36,.07,1.49,.09,.17,wood);

  const hinge=new T.Group();
  hinge.position.set(-.695,.105,-.015); scene.add(hinge);
  box(.695,1.11,0,1.39,2.22,.098,green,hinge);
  for (const x of [.36,1.03]) for (const [y,h] of [[.51,.72],[1.54,.98]]) {
    box(x,y,.051,.512,h,.027,inset,hinge);
    box(x,y,.069,.422,h-.09,.035,green,hinge);
    for (const sign of [-1,1]) {
      box(x+sign*.259,y,.088,.026,h+.025,.035,trim,hinge);
      box(x,y+sign*h/2,.088,.53,.026,.035,trim,hinge);
    }
  }
  box(1.27,1.02,.065,.091,.32,.035,brass,hinge);
  bead(1.27,1.05,.137,.055,brass,hinge);
  const lever=new T.Group();
  lever.position.set(1.27,1.052,.14); hinge.add(lever);
  box(-.075,0,0,.15,.039,.052,brass,lever);
  bead(1.27,.935,.088,.017,bronze,hinge);
  for (const y of [.3,1.87]) cylinder(.018,y,.045,.025,.025,.13,brass,hinge);
  box(0,.05,0,1.68,.10,.45,sandstone);
  buildGardenWalk();

  function buildGardenWalk() {
    let seed=28475;
    const random=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/4294967296);
    const center=z=>-.22*Math.sin(z*.91)-.09*Math.sin(z*1.5);
    const width=z=>.54+.065*Math.sin(z*1.8+.5);
    const soil=new T.Color(0x655a42), moss=new T.Color(0x627447), green=new T.Color(0x405d37);
    const tint=new T.Color(), turfColor=new T.Color();
    const turf=new T.PlaneGeometry(20,12,108,80);
    turf.rotateX(-Math.PI/2);
    turf.translate(0,-.008,6);
    const positions=turf.attributes.position, colors=[];
    for(let i=0;i<positions.count;i++) {
      const x=positions.getX(i),z=positions.getZ(i);
      const patch=.5+.25*Math.sin(3*x+z)*Math.cos(2.2*z)+.15*Math.cos(5.2*x-3*z);
      const verge=T.MathUtils.smoothstep(Math.abs(x-center(z))-width(z),-.14,.13);
      tint.copy(soil).lerp(turfColor.copy(green).lerp(moss,patch),verge)
        .multiplyScalar(.94+.12*random());
      colors.push(tint.r,tint.g,tint.b);
      turf.attributes.uv.setXY(i,x*1.5,z*1.5);
    }
    turf.setAttribute('color',new T.Float32BufferAttribute(colors,3));
    // A woven layer of short grass fills the earth between the raised blades.
    const stoneSeed=seed;
    const sod=document.createElement('canvas');sod.width=sod.height=256;
    const brush=sod.getContext('2d');brush.fillStyle='#c7c5ab';brush.fillRect(0,0,256,256);
    for(let i=0;i<18000;i++){
      const x=random()*256,y=random()*256,tilt=3*Math.sin(y*.047)+random()*3-1.5;
      brush.strokeStyle=i%3?'rgba(85,103,63,.38)':'rgba(240,232,178,.53)';
      brush.beginPath();brush.moveTo(x,y);brush.lineTo(x+tilt,y-2-random()*5);brush.stroke();
    }
    const turfMap=new T.CanvasTexture(sod);turfMap.colorSpace=T.SRGBColorSpace;
    turfMap.wrapS=turfMap.wrapT=T.RepeatWrapping;
    const lawn=mesh(turf,mat(0xffffff,{vertexColors:true,...relief('earth',.003),map:turfMap}),0,0,0);
    lawn.castShadow=false;
    lawn.userData.passPointer=true;
    lawn.name='porch-lawn';

    seed=stoneSeed;
    // Palm-sized river stones settle into earth. Pack large stones first and let
    // smaller ones fill the spaces, with an irregular grass verge on either side.
    const stones=[];
    for(const [attempts,min,span] of [[1000,.084,.064],[2100,.040,.043]]) {
      for(let i=0;i<attempts;i++) {
        const radius=min+span*random(),z=.222+radius+random()*(8-radius*2);
        const x=center(z)+(2*random()-1)*(width(z)-radius);
        if(stones.some(s=>Math.hypot(x-s.x,z-s.z)<(radius+s.radius)*.98))continue;
        stones.push({x,z,radius});
      }
    }
    const palette=[0x999987,0x807e71,0xa9a493,0x8e9187,0x948475];
    const stoneMat=mat(0xffffff,{roughness:.82,...relief('stone',.0013,true)});
    const pose=new T.Object3D();
    for(let variant=0;variant<3;variant++) {
      const form=new T.SphereGeometry(1,12,7),p=form.attributes.position;
      for(let i=0;i<p.count;i++) {
        const x=p.getX(i),y=p.getY(i),z=p.getZ(i);
        const waviness=1+.09*Math.sin(3*x+2*z+variant)*Math.cos(2*z-y);
        p.setXYZ(i,x*waviness+.085*y,y*(1-.12*y*y),z*waviness+.055*x*x);
      }
      form.computeVertexNormals();
      const batch=stones.filter((_,i)=>i%3===variant);
      const cobbles=new T.InstancedMesh(form,stoneMat,batch.length);
      cobbles.name='river-pebbles-'+variant;
      batch.forEach(({x,z,radius},i)=>{
        pose.position.set(x,-.011,z);
        pose.scale.set(radius,radius*(.30+.18*random()),radius*(.66+.27*random()));
        pose.rotation.set(.08*(random()-.5),random()*Math.PI,.10*(random()-.5));
        pose.updateMatrix();
        cobbles.setMatrixAt(i,pose.matrix);
        cobbles.setColorAt(i,tint.setHex(palette[Math.floor(random()*palette.length)]));
      });
      cobbles.castShadow=cobbles.receiveShadow=true;
      cobbles.userData.passPointer=true;
      scene.add(cobbles);
    }

    // Small tapered blades pick up the raking sunlight over the mottled turf.
    const blades=[],bladeColors=[];
    const tip=new T.Color(0xa5ac6a),root=new T.Color(0x435b34);
    for(let i=0;i<17000;i++) {
      const x=(random()-.5)*11,z=random()*8.5;
      if(Math.abs(x-center(z))<width(z)-.025 || (Math.abs(x-.95)<.38 && Math.abs(z-1.20)<.28) ||
        Math.hypot(x-1.17,z-.35)<.24)continue;
      const height=.024+random()*.046,theta=random()*Math.PI*2;
      tint.copy(root).lerp(moss,random()*.65);
      for(let j=0;j<3;j++) {
        const a=theta+j*2.22,dx=Math.cos(a),dz=Math.sin(a),w=.004+random()*.005;
        const bx=x+dx*.008,bz=z+dz*.008;
        blades.push(bx-dz*w,-.008,bz+dx*w,bx+dz*w,-.008,bz-dx*w,bx+dx*height*.42,height-.008,bz+dz*height*.42);
        bladeColors.push(tint.r,tint.g,tint.b,tint.r,tint.g,tint.b,tip.r,tip.g,tip.b);
      }
    }
    const tufts=new T.BufferGeometry();
    tufts.setAttribute('position',new T.Float32BufferAttribute(blades,3));
    tufts.setAttribute('color',new T.Float32BufferAttribute(bladeColors,3));
    tufts.computeVertexNormals();
    const grass=mesh(tufts,new T.MeshLambertMaterial({vertexColors:true,side:T.DoubleSide}),0,0,0);
    grass.name='porch-grass';
    grass.userData.passPointer=true;
    grass.castShadow=false;
  }
  box(0,1.65,-3.8,6,3.5,.2,mat(0xd9af77,{map:render}));
  box(0,.026,-2,4,.05,4,wood);
  // End the hall at the inside face of the facade, behind the exterior trim.
  for(const x of [-1.02,1.02]) box(x,1.55,-2.11,.14,3.1,3.58,wall);
  box(0,1.52,-3.66,.81,1.03,.07,wood);
  box(0,1.52,-3.61,.71,.93,.035,mat(0xb9c4a4,{map:render}));
  box(0,.76,-3.34,1.4,.09,.42,wood);
  for(const x of [-.58,.58]) box(x,.38,-3.35,.065,.76,.3,wood);

  // Cast metal letter box, hinged hood, brass lip and enamel number-holder.
  const mail=new T.Group(); mail.position.set(-1.32,1.16,.10); scene.add(mail);
  const enamel=mat(0x42584d,{...relief('enamel',.0018),roughness:.35,metalness:.38});
  const foldedEdge=mat(0x607267,{...relief('brushed',.001),roughness:.38,metalness:.60});
  box(0,0,0,.44,.39,.20,enamel,mail);
  box(0,-.018,.101,.405,.325,.015,foldedEdge,mail);
  box(0,-.018,.111,.393,.313,.012,enamel,mail);
  for(const x of [-.18,.18]) for(const y of [-.16,.13])
    bead(x,y,.119,.006,bronze,mail);
  box(0,.20,.014,.50,.055,.27,enamel,mail).rotation.x=.14;
  box(0,.097,.123,.34,.045,.018,bronze,mail);
  box(0,.126,.14,.38,.023,.044,brass,mail);
  box(0,-.04,.124,.17,.063,.012,brass,mail);
  box(0,-.04,.134,.139,.039,.009,mat(0xc7b48c),mail);
  bead(0,-.13,.12,.021,brass,mail);
  const lampX=-1.31;
  box(lampX,2.13,.05,.115,.36,.10,bronze);
  rod([lampX,2.25,.07],[lampX,2.34,.33],.027,bronze);
  cylinder(lampX,2.21,.32,.19,.14,.09,bronze);
  cylinder(lampX,2.00,.32,.136,.105,.34,amber,undefined,8);
  cylinder(lampX,1.82,.32,.122,.079,.055,bronze);
  for(let i=0;i<4;i++) {
    const a=(i+.5)*Math.PI/2, c=Math.cos(a), s=Math.sin(a);
    rod([lampX+.106*c,1.83,.32+.106*s],[lampX+.139*c,2.17,.32+.139*s],.011,bronze);
  }
  const leafMats=[0x516d43,0x718453,0x3c5b43].map(c=>mat(c,{side:T.DoubleSide,...relief('leaf',.001)}));
  const clay=mat(0xb87957,{...relief('earth',.003),vertexColors:true,roughness:.91});
  // The foot, thrown body, rolled lip and recessed inner wall are one profile.
  const potProfile=[[.148,.008],[.169,.008],[.176,.021],[.171,.039]];
  for(let i=0;i<=40;i++) {
    const t=i/40;
    potProfile.push([.172+.088*t+.0022*Math.sin(i*1.92),.041+.401*t]);
  }
  potProfile.push([.268,.449],[.276,.456],[.279,.477],[.275,.492],[.268,.499],
    [.253,.500],[.246,.493],[.244,.476],[.231,.430]);
  const vessel=new T.LatheGeometry(potProfile.map(([r,y])=>new T.Vector2(r,y)),64);
  const colors=[], pos=vessel.attributes.position, shade=new T.Color();
  for(let i=0;i<pos.count;i++) {
    const y=pos.getY(i), a=Math.atan2(pos.getX(i),pos.getZ(i));
    const kiln=.90+.061*Math.sin(3*a+5*y)+.032*Math.sin(7*a-18*y);
    shade.setRGB(kiln, kiln*(.96+.038*Math.cos(17*y+a)), kiln*.93);
    colors.push(shade.r,shade.g,shade.b);
  }
  vessel.setAttribute('color',new T.Float32BufferAttribute(colors,3));
  mesh(vessel,clay,1.17,0,.35);
  cylinder(1.17,.439,.35,.241,.238,.015,mat(0x443627,relief('earth',.006)));
  const leafShape=new T.Shape();
  leafShape.moveTo(0,0);leafShape.quadraticCurveTo(-.10,.16,0,.35);leafShape.quadraticCurveTo(.095,.16,0,0);
  const leafGeo=new T.ShapeGeometry(leafShape,9);
  for(let i=0;i<12;i++){
    const a=i*2.4, r=.12+(i%3)*.05, h=.72+(i%5)*.125;
    const end=[1.17+r*Math.cos(a),h,.35+r*Math.sin(a)];
    rod([1.17,.51,.35],end,.007,leafMats[0]);
    for(let j=0;j<3;j++){
      const o=mesh(leafGeo,leafMats[(i+j)%3],end[0],h-.10*j,end[2]);
      o.rotation.order='YXZ';o.rotation.set(.66+j*.16,a+j*2.35,.13*Math.cos(a));
    }
  }
  // A sloped oak lectern supports an open, cloth-bound register.
  const book = new T.Group();
  book.position.set(.95, .96, 1.22);
  book.rotation.set(-1.04, 0, 0);
  scene.add(book);
  // A single stock is used for the resting, lifting and newly exposed sheets.
  // The gutter shadow is part of the bound sheet; loose fibres cross its grain.
  function makeStock() {
    const stock=document.createElement('canvas');
    stock.width=512; stock.height=768;
    const ctx=stock.getContext('2d');
    let seed=9021;
    const random=()=>((seed=(Math.imul(seed,1664525)+1013904223)>>>0)/4294967296);
    ctx.fillStyle='#d4d3c8'; ctx.fillRect(0,0,512,768);
    for(const cell of [46,13,3]) {
      const cloud=document.createElement('canvas');
      cloud.width=Math.ceil(stock.width/cell); cloud.height=Math.ceil(stock.height/cell);
      const c=cloud.getContext('2d'), pixels=c.createImageData(cloud.width,cloud.height);
      for(let i=0;i<pixels.data.length;i+=4) {
        pixels.data.fill(130+random()*120,i,i+3); pixels.data[i+3]=255;
      }
      c.putImageData(pixels,0,0);
      ctx.globalAlpha=cell===46?.16:.13;
      ctx.drawImage(cloud,0,0,512,768);
    }
    ctx.globalAlpha=1;
    for(let i=0;i<12500;i++) {
      const x=random()*512,y=random()*768,dx=(random()-.5)*6;
      ctx.strokeStyle=i%3?'rgba(93,79,60,.12)':'rgba(255,254,238,.40)';
      ctx.lineWidth=.35+random()*.65;
      ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(x+dx,y+random()*2-.65);ctx.stroke();
    }
    const gutter=ctx.createLinearGradient(0,0,512,0);
    for(const [t,opacity] of [[0,.24],[.018,.12],[.085,.015],[.24,0],[.969,0],[1,.09]])
      gutter.addColorStop(t,'rgba(96,77,53,'+opacity+')');
    ctx.fillStyle=gutter;ctx.fillRect(0,0,512,768);
    // A faint printer's margin runs outside the writing area.
    ctx.fillStyle='rgba(145,65,53,.30)';ctx.fillRect(18,22,1,723);
    return stock;
  }
  const stock=makeStock(), stockMap=new T.CanvasTexture(stock);
  stockMap.colorSpace=T.SRGBColorSpace;
  const cloth = mat(0x304f45,relief('fabric',.0018)), edges = mat(0xc5b49a);
  const paper = mat(0xf9fcff,{map:stockMap,roughness:.96,...relief('paper',.00016)});
  const ink = mat(0xaf9e80);
  box(.95,.049,1.20,.72,.122,.53,wood);
  box(.95,.48,1.20,.15,.80,.16,wood);
  for (const x of [.68,1.22]) rod([.95,.65,1.2],[x,.89,1.19],.027,brass);
  box(0,0,-.043,1.09,.81,.065,wood,book);
  box(0,-.38,.004,1.09,.034,.11,wood,book);
  box(0,0,.003,.965,.716,.031,cloth,book);
  for(const sign of [-1,1]) {
    const x=sign*.235;
    box(x,0,.029,.457,.681,.043,edges,book);
    for(const z of [.019,.028,.039]) box(x,-.342,z,.451,.002,.002,ink,book);
    box(x,0,.055,.455,.679,.011,paper,book);
  }
  // The left fore-edge is nearest the door. The board underneath is the
  // next sheet; only its loose top sheet needs to flex.
  const leftSheetGeometry=new T.PlaneGeometry(.455,.679,24,32);
  const leftSheet=mesh(leftSheetGeometry,paper.clone(),-.235,0,.0613,book);
  leftSheet.name='ledger-left-sheet';
  leftSheet.material.side=T.DoubleSide;
  leftSheet.visible=false;
  leftSheetGeometry.attributes.position.setUsage(T.DynamicDrawUsage);
  box(0,0,.040,.015,.687,.014,cloth,book);
  box(-.052,-.24,.065,.022,.30,.004,mat(0x954632),book);
  for(let i=0;i<8;i++) box(-.233,.14-i*.036,.063,.32,.0018,.001,ink,book);
  // Letterpress on the facing page is visible before the book is picked.
  const titleCanvas=document.createElement('canvas');
  titleCanvas.width=512; titleCanvas.height=144;
  const titleMap=new T.CanvasTexture(titleCanvas);
  titleMap.colorSpace=T.SRGBColorSpace;
  const titleInk=new T.MeshBasicMaterial({map:titleMap,transparent:true,depthWrite:false});
  mesh(new T.PlaneGeometry(.353,.099),titleInk,-.235,.23,.064,book);
  let printedTitle='';
  function printTitle(label) {
    if (printedTitle===label) return;
    printedTitle=label;
    const ctx=titleCanvas.getContext('2d');
    ctx.clearRect(0,0,512,144);
    ctx.font='bold 72px Georgia, serif'; ctx.fillStyle='#3b493b';
    ctx.textAlign='center'; ctx.textBaseline='middle'; ctx.fillText(label,256,72,495);
    titleMap.needsUpdate=true;
  }
  // A bound leaf bends across its width. The upper corner leads the turn,
  // while every strip keeps its length and the inner edge stays on the spine.
  const strips=32, rows=28;
  const leafGeometry=new T.PlaneGeometry(.455,.679,strips,rows);
  const leafPositions=leafGeometry.attributes.position;
  leafPositions.setUsage(T.DynamicDrawUsage);
  function printedLeaf(side) {
    const surface=document.createElement('canvas');
    surface.width=384; surface.height=576;
    const map=new T.CanvasTexture(surface);
    map.colorSpace=T.SRGBColorSpace;
    const material=new T.MeshStandardMaterial({color:paper.color,map,side,roughness:.91});
    return {surface,map,material};
  }
  const front=printedLeaf(T.FrontSide), reverse=printedLeaf(T.BackSide);
  const nextPage=printedLeaf(T.FrontSide);
  const leaf=new T.Group();
  leaf.position.set(.007,0,.071); book.add(leaf);
  for(const face of [front,reverse]) {
    const side=mesh(leafGeometry,face.material,0,0,0,leaf);
    side.frustumCulled=false;
  }
  const underprint=mesh(new T.PlaneGeometry(.455,.679),nextPage.material,.235,0,.062,book);
  underprint.castShadow=false;
  leaf.visible=underprint.visible=false;
  let typeKey=null;
  function typeset(title,nextLabel) {
    const key=JSON.stringify([title,nextLabel]);
    if(typeKey===key) return;
    typeKey=key;
    for(const [face,heading] of [[front,title],[reverse,''],[nextPage,nextLabel]]) {
      const ctx=face.surface.getContext('2d');
      ctx.drawImage(stock,0,0,384,576);
      ctx.fillStyle='#454838'; ctx.font='bold 24px Georgia, serif';
      ctx.fillText(heading,24,54,335);
      ctx.strokeStyle='#c8baa0'; ctx.lineWidth=1;
      const baselines=face===front ? [69,131,199] : [69,131,199,267];
      for(const y of baselines) {
        ctx.beginPath(); ctx.moveTo(24,y); ctx.lineTo(360,y); ctx.stroke();
      }
      face.map.needsUpdate=true;
    }
  }
  const settledLeaf=box(-.222,0,.068,.455,.679,.002,paper,book);
  settledLeaf.visible=false;
  let pagePrefix='page:', pageIndex=0;
  let turn=0, turnFrom=0, turnStart=0, turnDuration=0;
  function bendLeaf(t) {
    leaf.visible=t>0;
    underprint.visible=t>0 && t<1;
    if(!leaf.visible) return;
    const lift=Math.sin(Math.PI*t);
    for(let row=0;row<=rows;row++) {
      const v=row/rows, y=(.5-v)*.679;
      let x=0,z=0;
      for(let col=0;col<=strips;col++) {
        // The turned tip rests on the stack, away from the printed heading.
        const alongCorner=Math.max(0,1-((x+.455)+(.3395-y))/.13);
        const contact=T.MathUtils.smoothstep(t,.91,1)*alongCorner*alongCorner;
        const clearance=settledLeaf.visible ? .0012 : .0097;
        leafPositions.setXYZ(row*(strips+1)+col,x,y,z-clearance*contact);
        const u=(col+.5)/strips;
        const angle=t*Math.PI + lift*(.97*(u-.5)+.39*(.5-v));
        x+=Math.cos(angle)*.455/strips;
        z+=Math.sin(angle)*.455/strips;
      }
    }
    leafPositions.needsUpdate=true;
    leafGeometry.computeVertexNormals();
  }
  // Curl about a diagonal crease. The tip keeps its length along the arc,
  // so it draws in as it lifts and skims back out just before settling.
  let breeze=null;
  function prepareCorner() {
    const turned=leaf.visible;
    const geometry=turned ? leafGeometry : leftSheetGeometry;
    const pos=geometry.attributes.position;
    const edgeX=turned ? -.455 : -.2275;
    const verts=[];
    for(let i=0;i<pos.count;i++) {
      const x=pos.getX(i), y=pos.getY(i);
      const distance=(.13-(x-edgeX)-(.3395-y))*Math.SQRT1_2;
      if(distance>0) verts.push({i,x,y,z:pos.getZ(i),distance});
    }
    breeze={geometry,verts,turned,lastLift:0,lastSkim:0};
  }
  function curlCorner(lift,skim) {
    if(!breeze || (lift===breeze.lastLift && skim===breeze.lastSkim)) return;
    const {geometry,verts,turned}=breeze;
    const pos=geometry.attributes.position;
    const span=.13*Math.SQRT1_2, curvature=lift*.98/span;
    for(const {i,x,y,z,distance} of verts) {
      const angle=curvature*distance;
      const advance=curvature ? distance-Math.sin(angle)/curvature : 0;
      const height=curvature ? 2*Math.sin(angle/2)**2/curvature : 0;
      const weight=distance/span;
      const slip=skim*.0028*weight*weight;
      pos.setXYZ(i,x+advance*Math.SQRT1_2+slip,y-advance*Math.SQRT1_2+slip,z+height);
    }
    pos.needsUpdate=true;
    geometry.computeVertexNormals();
    if(!turned) leftSheet.visible=lift>0 || skim>0;
    breeze.lastLift=lift; breeze.lastSkim=skim;
  }
  const cornerSight=book.localToWorld(new T.Vector3(-.43,.32,.062));
  cornerSight.y+=.11;
  const pageCenter=book.localToWorld(new T.Vector3(.235,0,.062));
  const pageNormal=new T.Vector3(0,0,1).applyQuaternion(book.quaternion);
  const pageUp=new T.Vector3(0,1,0).applyQuaternion(book.quaternion);
  const readingLight=new T.DirectionalLight(0xfff1d8,0);
  readingLight.position.copy(pageCenter).addScaledVector(pageNormal,2);
  readingLight.target.position.copy(pageCenter);
  scene.add(readingLight,readingLight.target);

  const sky=new T.HemisphereLight(0xffefdb,0xa88d72,1.55); scene.add(sky);
  const sun=new T.DirectionalLight(0xffe4b7,2.05); sun.position.set(-3,5,4); scene.add(sun);
  sun.castShadow=true; sun.shadow.mapSize.set(1024,1024); sun.shadow.normalBias=.012;
  Object.assign(sun.shadow.camera,{left:-3.5,right:3.5,top:4,bottom:-2,far:15});
  sun.shadow.camera.updateProjectionMatrix();
  const lamp=new T.PointLight(0xffbe78,1.2,5,2); lamp.position.set(lampX,2.02,.62); scene.add(lamp);
  let lastWidth=0, lastHeight=0;
  let reading=false, focus=0, focusFrom=0, focusStart=0, entryStart=null;
  let focusDuration=0, entryDuration=0, departingFocus=0, lastRect='';
  const entryEye = new T.Vector3(), entryOrientation = new T.Quaternion();
  const entryAim = new T.Vector3();
  const smooth=t=>t*t*(3-2*t);
  const clamp=t=>Math.min(1,Math.max(0,t));
  function draw(now=performance.now()){
    frame=0;
    const w=canvas.clientWidth,h=canvas.clientHeight;
    if (!w || !h) return;
    if (w!==lastWidth || h!==lastHeight) {
      renderer.setSize(w,h,false); lastWidth=w; lastHeight=h;
    }
    camera.aspect=w/h;
    if (entryStart!==null) {
      progress=clamp((now-entryStart)/entryDuration);
      const phase=(from,to)=>smooth(clamp((progress-from)/(to-from)));
      const liftGaze=phase(0,.24);
      const swing=phase(.12,.79);
      const walk=phase(.44,1);
      focus=departingFocus*(1-liftGaze);
      lever.rotation.z=.22*phase(.055,.17)*(1-phase(.33,.55));
      hinge.rotation.y=1.59*swing;
      // A single gust triggered by the opening door: quick lift, longer
      // release, then a few millimetres of travel along the underlying page.
      const gust=phase(.135,.237)*(1-phase(.237,.415));
      const skim=phase(.275,.39)*(1-phase(.39,.465));
      curlCorner(gust,skim);

      // Look up from the actual page pose. Leave enough room beside the
      // open leaf before moving from the lectern towards the middle of the sill.
      const align=smooth(clamp(walk/.78));
      camera.position.set(
        T.MathUtils.lerp(entryEye.x,.08,align),
        T.MathUtils.lerp(entryEye.y,1.55,walk)+.014*Math.sin(2*Math.PI*walk)*Math.sin(Math.PI*walk),
        T.MathUtils.lerp(entryEye.z,-1.24,walk)
      );
      camera.up.set(0,1,0);
      entryAim.set(.12+.12*(1-walk),1.47+.06*walk,-.55-2.85*walk);
      entryAim.lerp(cornerSight,departingFocus*(1-phase(.245,.52)));
      camera.lookAt(entryAim);
      camera.quaternion.slerp(entryOrientation,1-liftGaze);
      canvas.style.opacity=String(1-phase(.86,1));
    } else {
      const t=focusDuration ? clamp((now-focusStart)/focusDuration) : 1;
      focus=T.MathUtils.lerp(focusFrom,Number(reading),smooth(t));
      const porchDistance=Math.max(4.98,4.7/camera.aspect);
      const desiredPageWidth=w<550 ? w*.92 : Math.min(Math.max(318,h*.62),475);
      const bookDistance=.455*h/(2*Math.tan(T.MathUtils.degToRad(camera.fov)/2)*desiredPageWidth);
      camera.position.set(.53,1.58,porchDistance);
      camera.position.lerp(pageCenter.clone().addScaledVector(pageNormal,bookDistance),focus);
      camera.up.set(0,1,0).lerp(pageUp,focus).normalize();
      camera.lookAt(new T.Vector3(.09,1.51,-.50).lerp(pageCenter,focus));
    }
    const turnTarget=pageIndex;
    if(turn!==turnTarget) {
      const t=turnDuration ? clamp((now-turnStart)/turnDuration) : 1;
      turn=T.MathUtils.lerp(turnFrom,turnTarget,smooth(t));
      settledLeaf.visible=turn>1;
      bendLeaf(turn>1 ? turn-1 : turn);
    }
    camera.updateProjectionMatrix();
    const {light,night}=daylight;
    sky.intensity=.70+.85*light;sun.intensity=.30+1.75*light;lamp.intensity=3.4-2.2*light;
    readingLight.intensity=focus*(1.65-1.10*light);
    scene.environment=environment(night);
    renderer.render(scene,camera);

    function projected(obj,x,y,z) {
      const v=obj.localToWorld(new T.Vector3(x,y,z)).project(camera);
      return [(1+v.x)/2,(1-v.y)/2];
    }
    const pos=projected(mail,0,0,.13), side=projected(mail,.26,.25,.13);
    Object.assign(mailboxButton.style,{left:pos[0]*100+'%',top:pos[1]*100+'%',
      width:Math.max(44,2*Math.abs(side[0]-pos[0])*w)+'px',height:Math.max(44,2*Math.abs(side[1]-pos[1])*h)+'px'});
    const corners=[[-.47,.35],[.47,.35],[-.47,-.35],[.47,-.35]].map(([x,y])=>projected(book,x,y,.06));
    const xs=corners.map(p=>p[0]),ys=corners.map(p=>p[1]);
    const left=Math.min(...xs),right=Math.max(...xs),top=Math.min(...ys),bottom=Math.max(...ys);
    Object.assign(ledgerButton.style,{left:(left+right)*50+'%',top:(top+bottom)*50+'%',
      width:Math.max(44,(right-left)*w)+'px',height:Math.max(44,(bottom-top)*h)+'px'});
    if(reading && focus===1 && turn===turnTarget && entryStart===null) {
      const a=projected(book,.030,.314,.062), b=projected(book,.439,-.313,.062);
      const rect=[a[0],Math.max(a[1],.025),b[0],Math.min(b[1],.975)].map(v=>Number(v.toFixed(5)));
      const payload=JSON.stringify(rect);
      if(payload!==lastRect) { lastRect=payload; send(pagePrefix+payload); }
    }
    if(turn!==turnTarget || (entryStart!==null ? progress<1 : focus!==Number(reading))) invalidate();
  }
  const porchRay=new T.Raycaster();
  canvas.addEventListener('click',event=>{
    if(ledgerButton.hidden || entryStart!==null || reading) return;
    housePick.aim(porchRay,canvas,camera,event.clientX,event.clientY);
    const node=housePick.nearby(porchRay,[scene],canvas,camera,event.clientX,event.clientY,
      h=>[book,mail].find(root=>housePick.belongs(h.object,root)),event.pointerType)?.object;
    if(housePick.belongs(node,book)) ledgerButton.click();
    else if(housePick.belongs(node,mail)) mailboxButton.click();
  });
  mailboxButton.onclick=()=>send('mail');
  ledgerButton.onclick=()=>send('ledger');
  watchHouseDaylight(state=>{
    daylight=state;
    tintDaylight(sun.color,0xb6cae6,0xffe5be,0xffb989,state);
    scene.background=tintDaylight(new T.Color(),0x313b51,0xb7c7cd,0xe1b29c,state);
    invalidate();
  });
  window.porchState=(dark,enabled,label,start,open,title,still,duration,destination,index,registrationLabel,pairingLabel,setupLabel)=>{
    daylight=houseDaylight();
    printTitle(title);
    if(destination!==pagePrefix) {
      const headings={'page:':title,'registrationPage:':registrationLabel,'pairingPage:':pairingLabel,'setupPage:':setupLabel};
      const forward=index>pageIndex;
      typeset(headings[forward?pagePrefix:destination],headings[forward?destination:pagePrefix]);
      pagePrefix=destination; pageIndex=index;
      turnFrom=turn; turnStart=performance.now();
      turnDuration=still ? 0 : 600; lastRect='';
    }
    mailboxButton.hidden=ledgerButton.hidden=!enabled || open || start!==null;
    mailboxButton.setAttribute('aria-label',label);
    ledgerButton.setAttribute('aria-label',title);
    if(start!==null && entryStart===null){
      if (!still) prepareCorner();
      entryEye.copy(camera.position);
      entryOrientation.copy(camera.quaternion);
      document.body.style.backgroundColor='#554b3f';
      departingFocus=focus; entryDuration=duration;
      entryStart=performance.now()-start*duration;
    } else if(open!==reading) {
      focusFrom=focus; focusStart=performance.now(); focusDuration=still?0:480;
      reading=open; lastRect='';
    }
    invalidate();
  };
  canvas.addEventListener('webglcontextlost',e=>{e.preventDefault();send('failed')});
  new ResizeObserver(invalidate).observe(canvas);
  draw();
  send('ready');
})();
