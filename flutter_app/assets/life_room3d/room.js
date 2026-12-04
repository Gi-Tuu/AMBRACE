// 小家独立 3D 房间引擎：接收 Flutter 配置，按房间与家具布局渲染可交互场景。
(() => {
  "use strict";
  const send = (v) => window.RoomBridge?.postMessage(v);
  const $ = (id) => document.getElementById(id);
  try {
    const T = THREE;
    const canvas = document.querySelector("canvas");
    const renderer = new T.WebGLRenderer({ canvas, antialias: true, powerPreference: "low-power" });
    renderer.setPixelRatio(Math.min(devicePixelRatio, 1.7));
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = T.PCFShadowMap;
    renderer.shadowMap.autoUpdate = false;
    renderer.toneMapping = T.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.0;

    const scene = new T.Scene();
    scene.background = new T.Color(0xc8ba9e);
    const camera = new T.PerspectiveCamera(46, 1, 0.05, 60);
    const surface = (color, roughness = 0.85, extra = {}) =>
      new T.MeshStandardMaterial({ color, roughness, ...extra });
    const loader = new T.TextureLoader();
    function loadMap(name, color = false) {
      const uri = window.lifeRoomTextures?.[name];
      if (!uri) return null;
      const tex = loader.load(uri, () => invalidate());
      tex.wrapS = tex.wrapT = T.RepeatWrapping;
      tex.colorSpace = color ? T.SRGBColorSpace : T.NoColorSpace;
      tex.anisotropy = Math.min(4, renderer.capabilities.getMaxAnisotropy());
      return tex;
    }
    function scanned(name, color, roughness, strength, period) {
      const material = surface(color, roughness, {
        map: loadMap(name + "-color.webp", true),
        normalMap: loadMap(name + "-normal.webp"),
        normalScale: new T.Vector2(strength, strength),
        roughnessMap: loadMap(name + "-rough.webp"),
      });
      material.userData.period = period;
      return material;
    }
    function glazedTiles(base, grout, roughness, period) {
      const tile = document.createElement("canvas");
      tile.width = tile.height = 128;
      const ctx = tile.getContext("2d");
      ctx.fillStyle = grout;
      ctx.fillRect(0, 0, 128, 128);
      const glaze = ctx.createLinearGradient(0, 0, 128, 128);
      glaze.addColorStop(0, "#fcf9ee");
      glaze.addColorStop(1, base);
      ctx.fillStyle = glaze;
      ctx.fillRect(3, 3, 122, 122);
      const map = new T.CanvasTexture(tile);
      map.wrapS = map.wrapT = T.RepeatWrapping;
      map.colorSpace = T.SRGBColorSpace;
      const material = surface(0xffffff, roughness, {map, bumpMap: map, bumpScale: .002});
      material.userData.period = period;
      return material;
    }
    const linen = scanned("linen", 0xacc0a7, .95, .29, .48);
    const bedding = linen.clone();
    bedding.color.set(0xe6d5bd);
    const MAT = {
      walnut: scanned("walnut", 0xe5c1a2, .78, .31, 1.15),
      linen,
      bedding,
      plaster: scanned("plaster", 0xeee2d1, 1, .13, 2.3),
      floor: scanned("floor", 0xcbb499, .82, .27, 1.4),
      tileWall: glazedTiles("#d1dbce", "#999487", .48, .39),
      tileFloor: glazedTiles("#b6b5a7", "#847f73", .64, .45),
      cream: new T.MeshStandardMaterial({ color: 0xf0e7d6, roughness: 0.9 }),
      white: new T.MeshStandardMaterial({ color: 0xf7f5f0, roughness: 0.6 }),
      green: new T.MeshStandardMaterial({ color: 0x5f9e4a, roughness: 0.9 }),
      greenD: new T.MeshStandardMaterial({ color: 0x3f7a35, roughness: 0.9 }),
      metal: new T.MeshStandardMaterial({ color: 0xc8ccd0, roughness: 0.32, metalness: 0.8 }),
      dark: new T.MeshStandardMaterial({ color: 0x4a443c, roughness: 0.7 }),
      blue: new T.MeshStandardMaterial({ color: 0x6fa8c4, roughness: 0.35 }),
      water: new T.MeshStandardMaterial({ color: 0x7ec6dd, roughness: 0.2, transparent: true, opacity: 0.85 }),
      screen: new T.MeshStandardMaterial({ color: 0x16323f, roughness: 0.25, emissive: 0x123040, emissiveIntensity: 0.8 }),
      gold: new T.MeshStandardMaterial({ color: 0xd8a24a, roughness: 0.35, metalness: 0.6 }),
      cavity: new T.MeshStandardMaterial({ color: 0x2e2620, roughness: 1 }),
      soil: new T.MeshStandardMaterial({ color: 0x5a4028, roughness: 1 }),
      fire: new T.MeshStandardMaterial({ color: 0xff9a3c, emissive: 0xff6a1a, emissiveIntensity: 1.6 }),
      lamp: new T.MeshStandardMaterial({ color: 0xffd9a0, emissive: 0xffb45a, emissiveIntensity: 1.2 }),
    };

    MAT.plaster.onBeforeCompile=shader=>{
      shader.fragmentShader=shader.fragmentShader.replace("#include <map_fragment>",
        "#include <map_fragment>\ndiffuseColor.rgb = mix(vec3(.64,.58,.50), diffuseColor.rgb, .34);");
    };
    MAT.walnut.onBeforeCompile=shader=>{
      shader.fragmentShader=shader.fragmentShader.replace("#include <roughnessmap_fragment>",
        "#include <roughnessmap_fragment>\nroughnessFactor = max(.36, roughnessFactor);");
    };
    const printMap=loadMap("bindings.webp",true);
    if(printMap){printMap.repeat.set(.49,.482);printMap.offset.set(.503,.007);}
    const artPrint=surface(0xf7eee0,.94,{map:printMap});
    const ceiling=surface(0xd7cfbf,.93);

    // 程序化 HDR 环境（主页风格核心，代码生成非贴图）：窗侧强光 + 室内漫反射
    function roomEnvironment() {
      const w = 128, h = 64, data = new Uint16Array(w * h * 4);
      for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
        const longitude = ((x + 0.5) / w - 0.5) * 2 * Math.PI;
        const latitude = ((y + 0.5) / h - 0.5) * Math.PI;
        const west = -Math.cos(latitude) * Math.cos(longitude);
        const glazing = west > 0.7 && latitude > -0.12 && latitude < 0.75;
        const rgb = glazing ? [3.6, 3.9, 3.5]
          : latitude < 0 ? [0.17, 0.11, 0.07] : [0.34, 0.29, 0.24];
        for (let c = 0; c < 4; c++)
          data[(y * w + x) * 4 + c] = T.DataUtils.toHalfFloat(c === 3 ? 1 : rgb[c]);
      }
      const env = new T.DataTexture(data, w, h, T.RGBAFormat, T.HalfFloatType);
      env.mapping = T.EquirectangularReflectionMapping;
      env.needsUpdate = true;
      return env;
    }
    scene.environment = roomEnvironment();

    // 接触阴影（程序化 canvas 径向渐变，非贴图文件）：家具落地贴合感
    const cv = document.createElement("canvas"); cv.width = cv.height = 96;
    const cx = cv.getContext("2d");
    const grad = cx.createRadialGradient(48, 48, 0, 48, 48, 48);
    grad.addColorStop(0, "rgba(32,19,9,.6)");
    grad.addColorStop(.46, "rgba(32,19,9,.34)");
    grad.addColorStop(1, "rgba(32,19,9,0)");
    cx.fillStyle = grad; cx.fillRect(0, 0, 96, 96);
    const contactMap = new T.CanvasTexture(cv);
    function contact(parent, x, z, w, d, alpha = 0.85) {
      const sh = new T.Mesh(new T.PlaneGeometry(w, d), new T.MeshBasicMaterial({
        map: contactMap, transparent: true, opacity: alpha, depthWrite: false,
        polygonOffset: true, polygonOffsetFactor: -1,
      }));
      sh.rotation.x = -Math.PI / 2; sh.position.set(x, 0.035, z);
      sh.raycast = () => {};
      parent.add(sh);
    }

    // 光照（暖色系，对齐主页）
    const hemi = new T.HemisphereLight(0xffefd9, 0x857060, 1.28);
    scene.add(hemi);
    const sun = new T.DirectionalLight(0xfff0d6, 1.5);
    sun.position.set(-4.5, 4.0, -6.8);
    sun.target.position.set(-.15,.60,-.25);
    scene.add(sun.target);
    const fixtureLights=[];
    const litShade=surface(0xf2dcc1,.72,{emissive:0xffbd79,emissiveIntensity:0});
    const lampMetal=surface(0x8b6f46,.42,{metalness:.54});
    sun.castShadow = true;
    sun.shadow.mapSize.set(1024, 1024);
    sun.shadow.camera.left = -8; sun.shadow.camera.right = 8;
    sun.shadow.camera.top = 8; sun.shadow.camera.bottom = -8;
    sun.shadow.bias = -0.0006;
    scene.add(sun);

    // 工具
    const box = (p, w, h, d, m, x, y, z) => {
      const geo = new T.BoxGeometry(w, h, d);
      const period=m.userData.period;
      if(period){
        const uv=geo.attributes.uv;
        for(let i=0;i<uv.count;i++){
          const face=Math.floor(i/4), size=face<2?[d,h]:face<4?[w,d]:[w,h];
          uv.setXY(i,uv.getX(i)*size[0]/period,uv.getY(i)*size[1]/period);
        }
      }
      const o = new T.Mesh(geo, m);
      o.position.set(x, y, z); o.castShadow = true; o.receiveShadow = true; p.add(o); return o;
    };
    function roundedPanel(parent,w,h,d,material,x,y,z,radius=.025){
      const halfX=w/2,halfZ=d/2;
      const s=new T.Shape();
      s.moveTo(-halfX+radius,-halfZ);s.lineTo(halfX-radius,-halfZ);
      s.quadraticCurveTo(halfX,-halfZ,halfX,-halfZ+radius);
      s.lineTo(halfX,halfZ-radius);s.quadraticCurveTo(halfX,halfZ,halfX-radius,halfZ);
      s.lineTo(-halfX+radius,halfZ);s.quadraticCurveTo(-halfX,halfZ,-halfX,halfZ-radius);
      s.lineTo(-halfX,-halfZ+radius);s.quadraticCurveTo(-halfX,-halfZ,-halfX+radius,-halfZ);
      const b=Math.min(.012,h*.1);
      const geo=new T.ExtrudeGeometry(s,{depth:h-2*b,bevelEnabled:true,bevelSegments:3,bevelSize:b,bevelThickness:b,curveSegments:6});
      const uv=geo.attributes.uv;
      const period=material.userData.period || 1;
      for(let i=0;i<uv.count;i++)uv.setXY(i,uv.getX(i)/period,uv.getY(i)/period);
      geo.rotateX(-Math.PI/2);
      const mesh=new T.Mesh(geo,material);
      mesh.position.set(x,y-h/2+b,z);
      mesh.castShadow=mesh.receiveShadow=true;parent.add(mesh);
      return mesh;
    }
    function cushion(p, w, h, d, m, x, y, z, roundness=.52){
      const geo=new T.SphereGeometry(1,32,18),pos=geo.attributes.position;
      const soft=q=>Math.sign(q)*Math.abs(q)**roundness;
      for(let i=0;i<pos.count;i++){
        const vx=pos.getX(i),vy=pos.getY(i),vz=pos.getZ(i);
        const px=soft(vx)*w/2,pz=soft(vz)*d/2;
        const top=vy>0 ? .009*Math.sin(px*22+pz*15)*Math.abs(vz)**3 : 0;
        pos.setXYZ(i,px,soft(vy)*h/2+top,pz);
      }
      geo.computeVertexNormals();
      const mesh=new T.Mesh(geo,m);
      mesh.position.set(x,y,z);mesh.castShadow=mesh.receiveShadow=true;p.add(mesh);
      return mesh;
    }
    const cyl = (p, rt, rb, h, m, x, y, z, s = 16) => {
      const o = new T.Mesh(new T.CylinderGeometry(rt, rb, h, s), m);
      o.position.set(x, y, z); o.castShadow = true; o.receiveShadow = true; p.add(o); return o;
    };
    const ball = (p, r, m, x, y, z) => {
      const o = new T.Mesh(new T.SphereGeometry(r, 12, 9), m);
      o.position.set(x, y, z); o.castShadow = true; o.receiveShadow = true; p.add(o); return o;
    };
    const floorPlane = (p, w, d, m, x, z) => {
      const geo=new T.PlaneGeometry(w,d), uv=geo.attributes.uv, period=m.userData.period;
      if(period)for(let i=0;i<uv.count;i++)uv.setXY(i,uv.getX(i)*w/period,uv.getY(i)*d/period);
      const o = new T.Mesh(geo, m);
      o.rotation.x = -Math.PI / 2; o.position.set(x, 0.02, z); o.receiveShadow = true; p.add(o); return o;
    };

    // 房间配置：尺寸（米）、地板/墙材质、相机机位
    const ROOM_CFG = {
      living: { name:"客厅", w:8, d:6, floor:MAT.floor, wall:MAT.plaster,
        focus:[.24,1.00,-.79], yaw:.46, pitch:.21, dist:5.20, fov:74 },
      bedroom: { name:"卧室", w:7, d:6, floor:MAT.floor, wall:MAT.plaster,
        focus:[-.25,.91,-1.17], yaw:.43, pitch:.19, dist:4.55, fov:56 },
      kitchen: { name:"厨房", w:7, d:5, floor:MAT.floor, wall:MAT.plaster,
        focus:[-.07,1.15,-1.15], yaw:.38, pitch:.17, dist:4.55, fov:60 },
      bathroom: { name:"浴室", w:6, d:5, floor:MAT.tileFloor, wall:MAT.tileWall,
        focus:[.03,1.10,-.87], yaw:.40, pitch:.20, dist:4.49, fov:61 },
    };
    const windowViews=Object.fromEntries(Object.keys(ROOM_CFG).map(id=>{
      const map=loadMap("window-"+id+".webp",true);
      return [id,new T.MeshBasicMaterial({map,color:0xdce5d5})];
    }));
    const frosted=surface(0xd6dfd1,.86,{transparent:true,opacity:.73,depthWrite:false});
    const windowFrame=surface(0x68705e,.69);
    const skirting=surface(0xcabda5,.75);


    const petModels = createLifePetModels(T);
    const supportedPets = new Set(petModels.species);
    let roomGroup = null;
    let furnitureMeshes = [];
    let townDoor = null;
    let cfg = null;
    let paused = false;
    let night = false;
    const ray = new T.Raycaster();
    const pointer = new T.Vector2();
    let tapStart = null;
    const keyActions={living:["tv","game","petbed"],bedroom:["bed"],kitchen:["stove","table"],bathroom:["sink","bathtub"]};
    const hotspots=[];
    function addHotspot(label, point, action) {
      const button=document.createElement("button");
      button.type="button";button.textContent=label;
      button.onclick=()=>send(action);
      $("hotspots").append(button);hotspots.push({button,point});
    }
    function addHotspots(roomId){
      if(townDoor && cfg.townDoorLabel){
        const point=townDoor.localToWorld(new T.Vector3(0,1.38,.17));
        addHotspot(cfg.townDoorLabel,point,"town-door");
      }
      for(const object of furnitureMeshes){
        if(!keyActions[roomId]?.includes(object.userData.key))continue;
        const bounds=new T.Box3().setFromObject(object);
        const point=bounds.getCenter(new T.Vector3());point.y=bounds.max.y+.10;
        addHotspot(object.userData.name,point,"furniture:"+object.userData.key);
      }
    }
    function projectHotspots(){
      camera.updateMatrixWorld();
      for(const {button,point} of hotspots){
        const v=point.clone().project(camera);
        button.hidden=v.z>1||Math.abs(v.x)>.85||Math.abs(v.y)>.85;
        button.style.left=((v.x+1)*50)+"%";
        button.style.top=((1-v.y)*50)+"%";
      }
    }

    function clear() {
      if (roomGroup) {
        scene.remove(roomGroup);
        roomGroup.traverse((o) => {
          if (o.geometry) o.geometry.dispose();
          if (o.material && o.material !== MAT.walnut && o.material !== MAT.linen &&
              o.material !== MAT.plaster && o.material !== MAT.floor) {
            // 共享材质不释放；临时克隆材质可释放
          }
        });
      }
      roomGroup = null;
      furnitureMeshes = [];
      townDoor = null;
      fixtureLights.length=0;
      hotspots.length=0;
      $("hotspots").replaceChildren();
    }

    // 建房间外壳：地板 + 三面墙（南/东开放，便于俯视）+ 踢脚
    function buildShell(rc,roomId) {
      const g = new T.Group();
      roomGroup = g; scene.add(g);
      const { w, d, floor, wall } = rc;
      floorPlane(g, w, d, floor, 0, 0);
      const wallH = 3.2;
      box(g,w+.12,.09,d+3.8,ceiling,0,wallH+.045,1.9);
      const wz=-d/2, wx=-w*.285, winWidth=1.85, lo=1.12, hi=2.61;
      const left=wx-winWidth/2, right=wx+winWidth/2;
      box(g,w,lo,.12,wall,0,lo/2,wz);
      box(g,w,wallH-hi,.12,wall,0,(wallH+hi)/2,wz);
      box(g,left+w/2,hi-lo,.12,wall,(left-w/2)/2,(lo+hi)/2,wz);
      box(g,w/2-right,hi-lo,.12,wall,(w/2+right)/2,(lo+hi)/2,wz);
      box(g,.12,wallH,d,wall,-w/2,wallH/2,0);
      box(g,w,.12,.14,skirting,0,.075,wz+.08);
      box(g,.14,.12,d,skirting,-w/2+.08,.075,0);
      for(const x of [left,right,wx])box(g,.059,hi-lo,.17,windowFrame,x,(lo+hi)/2,wz+.035);
      for(const y of [lo,hi])box(g,winWidth+.08,.07,.17,windowFrame,wx,y,wz+.035);
      box(g,winWidth+.16,.055,.31,MAT.walnut,wx,lo-.052,wz+.11);
      const view=new T.Mesh(new T.PlaneGeometry(6.35,4.25),windowViews[roomId]);
      view.position.set(wx,1.89,wz-1.26);
      g.add(view);
      if(rc===ROOM_CFG.bathroom){
        const pane=new T.Mesh(new T.PlaneGeometry(winWidth-.04,hi-lo-.04),frosted);
        pane.position.set(wx,(lo+hi)/2,wz-.085);g.add(pane);
      }
      if(rc===ROOM_CFG.kitchen){
        const splashTop=1.53;
        box(g,w,lo-.86,.025,MAT.tileWall,0,(lo+.86)/2,wz+.075);
        box(g,left+w/2,splashTop-lo,.025,MAT.tileWall,(left-w/2)/2,(lo+splashTop)/2,wz+.075);
        box(g,w/2-right,splashTop-lo,.025,MAT.tileWall,(w/2+right)/2,(lo+splashTop)/2,wz+.075);
      }
      if(roomId==="living"){
        townDoor=new T.Group();
        townDoor.position.set(1.36,0,wz+.10);
        g.add(townDoor);
        box(townDoor,.94,2.12,.09,MAT.walnut,0,1.06,.014);
        for(const x of [-.49,.49])box(townDoor,.085,2.21,.14,windowFrame,x,1.105,0);
        box(townDoor,1.065,.085,.14,windowFrame,0,2.17,0);
        box(townDoor,1.06,.03,.24,skirting,0,.015,.04);
        box(townDoor,.70,.87,.029,MAT.walnut,0,1.54,.064);
        box(townDoor,.70,.64,.029,MAT.walnut,0,.50,.064);
        box(townDoor,.045,.13,.022,lampMetal,.35,1.03,.073);
        box(townDoor,.12,.025,.04,lampMetal,.31,1.06,.098);
      }
      buildFixtures(g, roomId, wz);
      return g;
    }

    function installLight(parent,x,y,z,power,color=0xffcca0){
      const light=new T.PointLight(color,0,8,2);
      light.position.set(x,y,z);
      parent.add(light);fixtureLights.push({light,power});
    }
    function pendant(parent,x,y,z,r,power){
      cyl(parent,.011,.011,3.18-y,lampMetal,x,(3.18+y)/2,z);
      const shade=new T.Mesh(new T.CylinderGeometry(r*.54,r,.18,32,1,true),
        surface(0xa17e51,.52,{side:T.DoubleSide}));
      shade.position.set(x,y-.07,z);parent.add(shade);
      cyl(parent,r*.76,r*.76,.018,litShade,x,y-.14,z,32);
      installLight(parent,x,y-.20,z,power);
    }
    function buildFixtures(parent,roomId,wallZ){
      if(roomId==="living"){
        const x=-1.0,z=wallZ+.37;
        box(parent,.105,.27,.045,lampMetal,x,2.22,wallZ+.095);
        box(parent,.026,.026,.27,lampMetal,x,2.23,z-.09);
        cyl(parent,.078,.14,.23,litShade,x,2.11,z,28);
        installLight(parent,x,1.94,z+.065,14);
      }else if(roomId==="bedroom"){
        const x=-1.15,z=wallZ+.32;
        box(parent,.105,.25,.045,lampMetal,x,1.69,wallZ+.09);
        box(parent,.025,.025,.24,lampMetal,x,1.68,z-.10);
        cyl(parent,.086,.153,.21,litShade,x,1.64,z,28);
        installLight(parent,x,1.47,z+.055,13);
      }else if(roomId==="kitchen"){
        pendant(parent,-.45,2.45,wallZ+.72,.19,14);
        pendant(parent,.49,2.45,wallZ+.72,.19,14);
      }else{
        const x=-.23,z=wallZ+.18;
        box(parent,.58,.078,.055,lampMetal,x,2.48,z);
        roundedPanel(parent,.49,.040,.088,litShade,x,2.438,z+.025,.021);
        installLight(parent,x,2.36,z+.1,15,0xffe2b5);
      }
    }

    // 家具建模：返回 Group，正面朝 +Z；尺寸用米
    const FB = {
      sofa: () => { const g = new T.Group();
        box(g,2.37,.17,.87,MAT.walnut,0,.25,0);
        cushion(g,2.37,.35,.85,MAT.linen,0,.44,0);
        cushion(g,2.37,.61,.23,MAT.linen,0,.82,-.34);
        for(const x of [-1.09,1.09])cushion(g,.23,.46,.89,MAT.linen,x,.65,.02);
        for(const x of [-.67,0,.67]){
          cushion(g,.65,.14,.72,MAT.linen,x,.65,.05);
          cushion(g,.65,.43,.19,MAT.linen,x,.88,-.22).rotation.x=-.14;
        }
        cushion(g,.36,.36,.13,MAT.bedding,.75,.89,-.07).rotation.z=.28;
        return g; },
      bed: () => { const g = new T.Group();
        box(g,1.96,.29,2.18,MAT.walnut,0,.30,0);
        cushion(g,1.92,.235,2.12,MAT.bedding,0,.55,0,.39);
        box(g,1.96,.94,.12,MAT.walnut,0,.89,-1.05);
        cushion(g,1.95,.11,1.42,MAT.linen,0,.70,.27,.34);
        cushion(g,1.86,.12,.22,MAT.bedding,0,.735,-.38,.44);
        for(const x of [-.46,.46])cushion(g,.62,.14,.42,MAT.bedding,x,.72,-.76,.59);
        return g; },
      tv: () => { const g = new T.Group();
        for(const x of [-.65,.65])box(g,.04,.16,.36,MAT.dark,x,.13,.02);
        roundedPanel(g,1.8,.33,.47,MAT.walnut,0,.34,0);
        for(const x of [-.59,0,.59])
          box(g,.55,.27,.032,MAT.walnut,x,.34,.25);
        for(const x of [-.59,0,.59])box(g,.11,.012,.017,lampMetal,x,.38,.277);
        box(g,.47,.028,.29,MAT.dark,0,.515,0);
        box(g,1.67,.94,.055,MAT.dark,0,1.01,-.06);
        box(g,1.60,.87,.011,MAT.screen,0,1.01,-.024);
        return g; },
      table: () => { const g = new T.Group();
        box(g, 1.8, 0.12, 1.1, MAT.walnut, 0, 0.78, 0);
        for (const x of [-0.75, 0.75]) for (const z of [-0.4, 0.4]) box(g, 0.1, 0.75, 0.1, MAT.walnut, x, 0.4, z);
        return g; },
      coffee: () => { const g = new T.Group();
        roundedPanel(g,1.21,.087,.72,MAT.walnut,0,.435,0,.073);
        for(const x of [-.46,.46])for(const z of [-.24,.24]){
          const leg=cyl(g,.042,.025,.39,MAT.walnut,x,.211,z,20);
          leg.rotation.z=-Math.sign(x)*.09;
        }
        const coaster=cyl(g,.079,.079,.009,MAT.bedding,.29,.478,-.14,24);
        const cup=new T.Mesh(new T.LatheGeometry([
          [.034,0],[.047,0],[.055,.078],[.053,.082],[.047,.081],[.039,.012]
        ].map(([x,y])=>new T.Vector2(x,y)),28),MAT.white);
        cup.position.copy(coaster.position);cup.position.y+=.008;g.add(cup);
        const handle=new T.Mesh(new T.TorusGeometry(.023,.0055,8,22),MAT.white);
        handle.position.set(.34,.526,-.14);g.add(handle);
        return g; },
      chair: () => { const g = new T.Group();
        box(g, 0.55, 0.1, 0.55, MAT.walnut, 0, 0.5, 0);
        box(g, 0.55, 0.7, 0.09, MAT.walnut, 0, 0.85, -0.23);
        for (const x of [-0.21, 0.21]) for (const z of [-0.21, 0.21]) box(g, 0.06, 0.48, 0.06, MAT.walnut, x, 0.25, z);
        return g; },
      wardrobe: () => { const g = new T.Group();
        box(g, 1.5, 2.2, 0.65, MAT.walnut, 0, 1.1, 0);
        box(g, 0.72, 2.1, 0.06, MAT.cream, -0.37, 1.1, 0.34);
        box(g, 0.72, 2.1, 0.06, MAT.cream, 0.37, 1.1, 0.34);
        return g; },
      desk: () => { const g = new T.Group();
        box(g, 1.8, 0.1, 0.8, MAT.walnut, 0, 0.75, 0);
        for (const x of [-0.8, 0.8]) box(g, 0.09, 0.72, 0.75, MAT.walnut, x, 0.38, 0);
        box(g, 0.75, 0.5, 0.06, MAT.dark, 0, 1.15, -0.15);
        box(g, 0.68, 0.44, 0.02, MAT.screen, 0, 1.15, -0.1);
        return g; },
      bookshelf: () => { const g = new T.Group();
        box(g, 1.3, 2.1, 0.36, MAT.walnut, 0, 1.05, 0);
        const cols = [0xb05138, 0x5f7d86, 0x7d9168, 0xd8a24a];
        for (let s = 0; s < 4; s++) {
          const y = 0.2 + s * 0.5;
          box(g, 1.2, 0.04, 0.34, MAT.walnut, 0, y, 0);
          for (let b = 0; b < 4; b++) {
            const m = new T.MeshStandardMaterial({ color: cols[(s * 4 + b) % 4], roughness: 0.85 });
            box(g, 0.18, 0.38, 0.26, m, -0.45 + b * 0.3, y + 0.22, 0.02);
          }
        }
        return g; },
      rug: () => { const g = new T.Group();
        const m = MAT.bedding.clone(); m.color.set(0x886b5f);
        const o = new T.Mesh(new T.PlaneGeometry(2.4, 1.6), m);
        o.rotation.x = -Math.PI / 2; o.position.y = 0.03; o.receiveShadow = true; g.add(o);
        return g; },
      plant: () => { const g = new T.Group();
        cyl(g, 0.24, 0.18, 0.4, MAT.soil, 0, 0.2, 0);
        for (let i = 0; i < 4; i++) {
          const a = i / 4 * Math.PI * 2;
          const o = ball(g, 0.3, i % 2 ? MAT.green : MAT.greenD, Math.cos(a) * 0.25, 0.9, Math.sin(a) * 0.25);
          o.scale.set(1.2, 0.4, 0.9);
        }
        return g; },
      stove: () => { const g = new T.Group();
        box(g, 1.2, 0.9, 0.7, MAT.metal, 0, 0.45, 0);
        box(g, 1.25, 0.06, 0.75, MAT.dark, 0, 0.93, 0);
        for(const x of [-.33,.33])for(const z of [-.19,.19])
          cyl(g,.109,.109,.011,MAT.metal,x,.976,z);
        cyl(g,0.22,0.18,0.16,MAT.metal,-.33,1.06,-.19);
        box(g,.11,.03,.04,MAT.dark,-.54,1.11,-.19);
        return g; },
      fridge: () => { const g = new T.Group();
        // 几何精修（2026-11-30）：上下门分缝、双竖把手、底脚。
        // 烤漆/拉丝金属贴图＝素材登记 #T2（占位纯色）。
        box(g, 0.9, 2, 0.75, MAT.white, 0, 1, 0);
        box(g, 0.86, 1.2, 0.04, MAT.metal, 0, 1.38, 0.39);
        box(g, 0.86, 0.7, 0.04, MAT.metal, 0, 0.55, 0.39);
        box(g, 0.86, 0.03, 0.02, MAT.dark, 0, 0.79, 0.385);
        box(g, 0.035, 0.5, 0.055, MAT.metal, 0.37, 1.55, 0.43);
        box(g, 0.035, 0.4, 0.055, MAT.metal, 0.37, 0.72, 0.43);
        for (const [x, z] of [[-0.38, -0.31], [0.38, -0.31], [-0.38, 0.31], [0.38, 0.31]])
          cyl(g, 0.035, 0.045, 0.05, MAT.dark, x, 0.025, z);
        return g; },
      sink: () => { const g = new T.Group();
        roundedPanel(g,1.18,.79,.66,MAT.walnut,0,.42,0,.03);
        const stone=MAT.tileFloor;
        for(const x of [-.50,.50])roundedPanel(g,.24,.055,.72,stone,x,.843,0,.023);
        for(const z of [-.29,.29])roundedPanel(g,.77,.055,.14,stone,0,.843,z,.023);
        roundedPanel(g,.71,.058,.40,MAT.white,0,.73,0,.09);
        for(const x of [-.29,.29]){
          box(g,.54,.67,.035,MAT.walnut,x,.43,.343);
          box(g,.155,.018,.026,lampMetal,x,.65,.37);
        }
        const neck=new T.CatmullRomCurve3([
          new T.Vector3(0,.86,-.26),new T.Vector3(0,1.04,-.26),
          new T.Vector3(0,1.085,-.19),new T.Vector3(0,1.042,-.11)
        ]);
        g.add(new T.Mesh(new T.TubeGeometry(neck,20,.016,8,false),MAT.metal));
        return g; },
      bathtub: () => { const g = new T.Group();
        const section=(w,h,r)=>{const shape=new T.Shape(),x=w/2,y=h/2;
          shape.moveTo(-x+r,-y);shape.lineTo(x-r,-y);shape.quadraticCurveTo(x,-y,x,-y+r);
          shape.lineTo(x,y-r);shape.quadraticCurveTo(x,y,x-r,y);
          shape.lineTo(-x+r,y);shape.quadraticCurveTo(-x,y,-x,y-r);
          shape.lineTo(-x,-y+r);shape.quadraticCurveTo(-x,-y,-x+r,-y);
          return shape;
        };
        const outer=section(1.83,.91,.24),inside=section(1.66,.74,.19);
        outer.holes.push(inside);
        const rim=new T.ExtrudeGeometry(outer,{depth:.48,bevelEnabled:true,bevelSegments:3,bevelSize:.018,bevelThickness:.018});
        const shell=new T.Mesh(rim,MAT.white);
        shell.rotation.x=-Math.PI/2;shell.position.y=.10;shell.castShadow=shell.receiveShadow=true;g.add(shell);
        const pool=new T.Mesh(new T.ShapeGeometry(inside),MAT.water);
        pool.rotation.x=-Math.PI/2;pool.position.y=.39;g.add(pool);
        cyl(g,.038,.038,.21,MAT.metal,-.75,.61,-.28);
        box(g,.21,.038,.045,MAT.metal,-.68,.71,-.28);
        return g; },
      toilet: () => { const g = new T.Group();
        // 几何精修（2026-11-30）：基座圈、座圈环、内胆水面、水箱盖板与冲水钮。
        // 白釉表面贴图＝素材登记 #T1（占位纯色，Codex 交付后替换）。
        cyl(g, 0.34, 0.26, 0.1, MAT.white, 0, 0.05, 0.25);
        cyl(g, 0.38, 0.3, 0.45, MAT.white, 0, 0.28, 0.25);
        const seat = new T.Mesh(new T.TorusGeometry(0.3, 0.05, 10, 24), MAT.white);
        seat.rotation.x = Math.PI / 2;
        seat.position.set(0, 0.47, 0.25); g.add(seat);
        cyl(g, 0.24, 0.2, 0.02, MAT.water, 0, 0.43, 0.25);
        box(g, 0.55, 0.9, 0.4, MAT.white, 0, 0.45, -0.2);
        box(g, 0.6, 0.05, 0.45, MAT.white, 0, 0.93, -0.2);
        box(g, 0.2, 0.028, 0.1, MAT.metal, 0, 0.972, -0.2);
        return g; },
      washer: () => { const g = new T.Group();
        // 几何精修（2026-11-30）：支脚、顶控板＋旋钮＋抽屉把手、舷窗玻璃。
        // 机身烤漆与面板丝印＝素材登记 #T2（占位纯色）。
        for (const [x, z] of [[-0.35, -0.29], [0.35, -0.29], [-0.35, 0.29], [0.35, 0.29]])
          cyl(g, 0.04, 0.05, 0.05, MAT.dark, x, 0.025, z);
        box(g, 0.85, 0.88, 0.75, MAT.white, 0, 0.51, 0);
        box(g, 0.85, 0.09, 0.75, MAT.metal, 0, 0.995, 0);
        for (const x of [-0.3, -0.16]) cyl(g, 0.05, 0.05, 0.02, MAT.dark, x, 1.045, 0.18);
        box(g, 0.26, 0.03, 0.03, MAT.dark, 0.22, 1.05, 0.2);
        const door = new T.Mesh(new T.TorusGeometry(0.28, 0.05, 8, 20), MAT.metal);
        door.position.set(0, 0.5, 0.39); g.add(door);
        const glass = cyl(g, 0.24, 0.24, 0.03, MAT.water, 0, 0.5, 0.41);
        glass.rotation.x = Math.PI / 2;
        return g; },
      lamp: () => { const g = new T.Group();
        cyl(g, 0.2, 0.2, 0.04, MAT.dark, 0, 0.02, 0);
        cyl(g, 0.02, 0.02, 1.6, MAT.gold, 0, 0.8, 0);
        const shade = new T.Mesh(new T.CylinderGeometry(0.36, 0.24, 0.45, 16, 1, true), MAT.cream);
        shade.position.y = 1.7; shade.castShadow = true; g.add(shade);
        ball(g, 0.12, MAT.lamp, 0, 1.6, 0);
        return g; },
      game: () => {
        const g = new T.Group();
        for (const x of [-.27,.27]) {
          for (const z of [-.19,.19]) box(g,.055,.27,.055,MAT.walnut,x,.135,z);
        }
        box(g,.66,.05,.50,MAT.walnut,0,.295,0);
        box(g,.42,.068,.27,MAT.dark,0,.354,-.07);
        box(g,.29,.006,.01,MAT.metal,-.03,.365,.069);
        box(g,.019,.011,.01,litShade,.16,.365,.07);
        box(g,.22,.031,.091,MAT.cream,0,.335,.15);
        box(g,.053,.007,.009,MAT.dark,-.064,.354,.15);
        box(g,.009,.007,.042,MAT.dark,-.064,.354,.15);
        for (const x of [.045,.076]) cyl(g,.008,.008,.007,MAT.dark,x,.354,.15);
        return g;
      },
      petbed: () => {
        const g = new T.Group();
        const pets = (cfg?.pets || []).filter(pet => supportedPets.has(pet?.species));
        if (pets.length) {
          const slots = pets.length === 1 ? [[0, 0]] : pets.length === 2
            ? [[-.53, .05], [.53, -.07]] : [[-.51, .33], [.51, .33], [0, -.46]];
          for (const [i, [x, z]] of slots.entries()) {
            const home = petModels.habitat(pets[i].species);
            home.position.set(x, 0, z);
            home.rotation.y = i === 1 ? .12 : -.13;
            if (pets.length > 1) home.scale.setScalar(.73);
            g.add(home);
          }
          return g;
        }
        const ring = new T.Mesh(new T.TorusGeometry(0.45, 0.14, 10, 20), MAT.linen);
        ring.rotation.x = Math.PI / 2; ring.position.y = 0.16; g.add(ring);
        cyl(g, 0.4, 0.4, 0.08, MAT.cream, 0, 0.06, 0);
        return g; },
      shelf: () => { const g = new T.Group();
        box(g, 0.9, 1.6, 0.3, MAT.walnut, 0, 0.8, 0);
        for (let s = 0; s < 3; s++) box(g, 0.85, 0.04, 0.28, MAT.cream, 0, 0.35 + s * 0.45, 0.02);
        return g; },
      clock: () => { const g = new T.Group();
        const c = cyl(g, 0.3, 0.3, 0.06, MAT.white, 0, 1.9, 0); c.rotation.x = Math.PI / 2;
        box(g, 0.03, 0.16, 0.03, MAT.dark, 0, 1.98, 0.05);
        return g; },
      painting: () => { const g = new T.Group();
        box(g, 0.9, 0.65, 0.05, MAT.gold, 0, 1.9, 0);
        box(g, 0.80, 0.55, 0.02, artPrint, 0, 1.9, 0.04);
        return g; },
      mirror: () => { const g = new T.Group();
        box(g, 0.7, 1.3, 0.05, MAT.gold, 0, 1.7, 0);
        box(g, 0.6, 1.2, 0.02, MAT.metal, 0, 1.7, 0.04);
        return g; },
      fireplace: () => { const g = new T.Group();
        box(g, 1.8, 0.2, 0.8, MAT.walnut, 0, 0.1, 0);
        box(g, 0.4, 1.7, 0.8, MAT.walnut, -0.7, 1, 0);
        box(g, 0.4, 1.7, 0.8, MAT.walnut, 0.7, 1, 0);
        box(g, 1.8, 0.35, 0.8, MAT.walnut, 0, 1.9, 0);
        box(g, 1.0, 1.2, 0.1, MAT.cavity, 0, 1, -0.3);
        for (let i = 0; i < 3; i++) {
          const f = new T.Mesh(new T.ConeGeometry(0.14, 0.45, 5), MAT.fire);
          f.position.set(-0.25 + i * 0.25, 0.55, -0.1); g.add(f);
        }
        return g; },
    };
    // ── 补齐后端 ROOMS_LAYOUT 中其余家具 key（建模归本侧，贴图留 Codex）──
    FB.speaker = () => { const g = new T.Group();
      // 几何精修（2026-11-30）：四只支脚，箱体随之抬离地面。
      for (const [x, z] of [[-0.15, -0.12], [0.15, -0.12], [-0.15, 0.12], [0.15, 0.12]])
        cyl(g, 0.028, 0.036, 0.05, MAT.dark, x, 0.025, z);
      box(g, 0.4, 1.1, 0.36, MAT.dark, 0, 0.6, 0);
      box(g, 0.36, 1.0, 0.03, MAT.linen, 0, 0.6, 0.19);
      for (const [r, y] of [[0.14, 0.8], [0.09, 0.4]]) {
        const d = cyl(g, r, r, 0.03, MAT.dark, 0, y, 0.21, 12); d.rotation.x = Math.PI / 2;
      } return g; };
    FB.game = () => { const g = new T.Group();
      box(g, 0.6, 0.16, 0.45, MAT.white, 0, 0.1, 0);
      box(g, 0.5, 0.02, 0.05, MAT.dark, 0, 0.19, 0.18);
      box(g, 0.16, 0.02, 0.1, MAT.dark, -0.14, 0.185, 0.1);
      box(g, 0.09, 0.008, 0.02, MAT.screen, 0.16, 0.184, 0.18);
      for (const x of [-0.42, 0.42]) {
        box(g, 0.26, 0.1, 0.18, MAT.dark, x, 0.1, 0.2);
        cyl(g, 0.03, 0.03, 0.03, MAT.blue, x - 0.07, 0.16, 0.2, 8);
      } return g; };
    FB.armchair = () => { const g = new T.Group();
      box(g, 0.9, 0.3, 0.85, MAT.linen, 0, 0.35, 0);
      box(g, 0.9, 0.6, 0.2, MAT.linen, 0, 0.72, -0.32);
      box(g, 0.2, 0.45, 0.85, MAT.linen, -0.38, 0.58, 0);
      box(g, 0.2, 0.45, 0.85, MAT.linen, 0.38, 0.58, 0);
      return g; };
    FB.side = () => { const g = new T.Group();
      cyl(g, 0.34, 0.34, 0.06, MAT.walnut, 0, 0.5, 0);
      cyl(g, 0.04, 0.04, 0.48, MAT.walnut, 0, 0.26, 0);
      cyl(g, 0.26, 0.26, 0.04, MAT.walnut, 0, 0.03, 0);
      return g; };
    FB.tablelamp = () => { const g = new T.Group();
      cyl(g, 0.14, 0.14, 0.03, MAT.gold, 0, 0.02, 0);
      cyl(g, 0.02, 0.02, 0.38, MAT.gold, 0, 0.21, 0);
      const sh = new T.Mesh(new T.CylinderGeometry(0.2, 0.13, 0.24, 14, 1, true), MAT.cream);
      sh.position.y = 0.52; sh.castShadow = true; g.add(sh);
      ball(g, 0.07, MAT.lamp, 0, 0.46, 0);
      return g; };
    FB.nightstand = () => { const g = new T.Group();
      box(g, 0.6, 0.55, 0.55, MAT.walnut, 0, 0.28, 0);
      box(g, 0.54, 0.04, 0.5, MAT.cream, 0, 0.42, 0.03);
      cyl(g, 0.1, 0.12, 0.12, MAT.cream, 0, 0.6, 0);
      ball(g, 0.08, MAT.lamp, 0, 0.68, 0);
      return g; };
    FB.vanity = () => { const g = new T.Group();
      box(g, 1.1, 0.1, 0.5, MAT.walnut, 0, 0.75, 0);
      for (const x of [-0.48, 0.48]) box(g, 0.06, 0.72, 0.45, MAT.walnut, x, 0.38, 0);
      box(g, 0.8, 0.65, 0.05, MAT.gold, 0, 1.25, -0.15);
      box(g, 0.7, 0.55, 0.02, MAT.metal, 0, 1.25, -0.11);
      return g; };
    FB.cabinet = () => { const g = new T.Group();
      box(g, 1.0, 0.8, 0.5, MAT.walnut, 0, 0.4, 0);
      box(g, 0.47, 0.74, 0.04, MAT.cream, -0.25, 0.4, 0.27);
      box(g, 0.47, 0.74, 0.04, MAT.cream, 0.25, 0.4, 0.27);
      return g; };
    FB.bin = () => { const g = new T.Group();
      // 几何精修（2026-11-30）：盖钮与脚踏板。
      cyl(g, 0.16, 0.13, 0.36, MAT.dark, 0, 0.18, 0);
      cyl(g, 0.17, 0.17, 0.04, MAT.metal, 0, 0.38, 0);
      cyl(g, 0.02, 0.02, 0.02, MAT.metal, 0, 0.41, 0);
      box(g, 0.14, 0.018, 0.09, MAT.metal, 0, 0.015, 0.16);
      return g; };
    FB.micro = () => { const g = new T.Group();
      box(g, 0.65, 0.38, 0.46, MAT.dark, 0, 0.2, 0);
      box(g, 0.55, 0.26, 0.03, MAT.screen, 0, 0.22, 0.24);
      box(g, 0.12, 0.03, 0.03, MAT.metal, 0.22, 0.34, 0.25);
      return g; };
    FB.shower = () => { const g = new T.Group();
      // 几何精修（2026-11-30）：顶喷花洒头＋连接臂。
      box(g, 1.2, 0.06, 1.2, MAT.white, 0, 0.03, 0);
      const glass = new T.Mesh(new T.BoxGeometry(1.2, 1.5, 0.03),
        new T.MeshStandardMaterial({ color: 0xbfe4f2, transparent: true, opacity: 0.3, roughness: 0.1 }));
      glass.position.set(0, 0.78, -0.6); g.add(glass);
      cyl(g, 0.02, 0.02, 1.0, MAT.metal, 0.42, 0.85, 0.42);
      cyl(g, 0.08, 0.05, 0.035, MAT.metal, 0.42, 1.37, 0.3);
      box(g, 0.02, 0.016, 0.22, MAT.metal, 0.42, 1.355, 0.19);
      return g; };

    // 缺省家具：小木块占位，保证任何 key 都能显示
    FB._fallback = () => { const g = new T.Group();
      box(g, 0.8, 0.5, 0.6, MAT.walnut, 0, 0.25, 0); return g; };

    // 3D 语义布局：后端家具 key 决定"摆什么"，这里决定"摆在哪"。
    // 后端 gx/gy 是 2D 像素小家的格坐标，直接映射到 3D 会错位/裁切，
    // 故改按房间语义布位：归一化坐标 x/z ∈ [-0.45,0.45] × 房间宽深。
    // rot：弧度，0=正面朝 +Z（房间内），Math.PI=朝北墙背对，-/+PI/2=贴左右墙。
    const LAYOUT = {
      living: {
        tv:[-.016,-0.43,0], sofa:[-.22,.04,Math.PI/2], coffee:[-.025,-.08,0], rug:[-.07,-.07,0],
        armchair:[-0.345,0.15,Math.PI/2], side:[-0.345,-0.1,0], tablelamp:[-0.345,-0.1,0],
        speaker:[0.38,-0.4,0], game:[0.09,-0.12,0], plant:[-0.42,0.34,0], petbed:[0.15,0.22,0],
        shelf:[0.29,-0.4,0], lamp:[0.34,0.14,0], cabinet:[0.3,0.36,0],
        painting:[-0.16,-0.49,0], clock:[0.14,-0.49,0], mirror:[-0.4,0.1,Math.PI/2]
      },
      bedroom: {
        bed:[0,-0.24,0], nightstand:[-0.32,-0.36,0], wardrobe:[0.36,-0.2,-Math.PI/2],
        desk:[-0.38,0.16,Math.PI/2], chair:[-0.22,0.12,0], bookshelf:[0.42,0.24,-Math.PI/2],
        rug:[0,0.06,0], vanity:[0.36,0.16,-Math.PI/2], cabinet:[0.36,0.36,-Math.PI/2],
        plant:[-0.4,0.36,0], lamp:[0.3,-0.36,0],
        painting:[0,-0.49,0], clock:[0.16,-0.49,0], mirror:[-0.16,-0.49,0]
      },
      kitchen: {
        stove:[.13,-.42,0], fridge:[0.38,-0.34,0], table:[0,0.14,0],
        chair:[0,0.38,0], sink:[-.20,-.42,0], micro:[-.075,-.42,0],
        cabinet:[-0.36,0.06,Math.PI/2], shelf:[0.36,0.1,-Math.PI/2], bin:[0.36,0.36,0],
        plant:[-0.36,0.36,0], painting:[0,-0.49,0], clock:[0.16,-0.49,0]
      },
      bathroom: {
        bathtub:[.17,.02,-Math.PI/2], shower:[0.36,.30,-Math.PI/2], sink:[-0.32,-0.42,0],
        vanity:[-0.08,-0.42,0], toilet:[-0.32,0.3,0], washer:[0.38,0.02,-Math.PI/2],
        shelf:[0.16,-0.42,0], bin:[-0.32,0.46,0], rug:[0,0.02,0], cabinet:[-0.36,0.12,0],
        plant:[-0.36,-0.14,0],
        mirror:[-0.32,-0.49,0], painting:[0.14,-0.49,0]
      },
    };
    function placeFurniture(rc, roomId) {
      const { w, d } = rc;
      const items = (cfg && cfg.furniture) || [];
      const table = LAYOUT[roomId] || {};
      let wallSeq = 0; // 挂墙件横向错位，避免重叠
      for (const f of items) {
        const key = f.key || "";
        const make = FB[key] || FB._fallback;
        const g = make();
        const wallMount = key === "painting" || key === "clock" || key === "mirror";
        const pos = table[key];
        let px, pz, rot, wallLift = 0;
        if (wallMount) {
          // 北墙挂件按 key 分左/右区，避开中间的窗(x=-w/4)与电视(x≈0)：
          // painting 放左侧窗下方，clock/mirror 放右侧避开电视半宽。
          const xByRoom={
            living:{painting:.10,clock:.22,mirror:-.42},
            bedroom:{painting:.16,clock:.30,mirror:.33},
            kitchen:{painting:-.10,clock:.23},
            bathroom:{painting:.28,mirror:-.035}
          };
          px = (xByRoom[roomId]?.[key] ?? .18) * w;
          pz = -d / 2 + .10;
          rot = 0;
          wallLift = key==="mirror" && roomId==="bathroom" ? 0 : .22;
        } else if (pos) {
          px = pos[0] * w; pz = pos[1] * d; rot = pos[2];
        } else {
          // 未列入布局表的家具：靠北墙依次排开，不堆在中心
          px = (-0.3 + (wallSeq++ % 4) * 0.2) * w;
          pz = -d / 2 + 0.45;
          rot = 0;
        }
        g.rotation.y = rot;
        g.position.set(px, wallMount ? wallLift : 0.03, pz);
        roomGroup.add(g);
        if(roomId==="kitchen" && key==="micro"){
          g.position.y=.92;
          box(roomGroup,1.18,.845,.68,MAT.walnut,px,.44,pz);
          box(roomGroup,1.22,.055,.73,MAT.dark,px,.895,pz);
        }
        if(key==="tablelamp") g.position.y=.53; // 桌面台灯落在边几几面（2026-11-30 重叠核对）
        if (key === "petbed" && g.children[0]?.isGroup) {
          for (const home of g.children) contact(roomGroup, px + home.position.x, pz + home.position.z, 1.2, .86, .60);
        } else if (!wallMount) {
          contact(roomGroup, px, pz, 1.3, 1.1, .65);
        }
        g.userData.key = key;
        g.userData.name = f.name || key;
        g.userData.action = f.action || null;
        g.traverse((o) => { if (o.isMesh) o.userData.pickRoot = g; });
        furnitureMeshes.push(g);
      }
    }

    function updateView() {
      const rc=ROOM_CFG[cfg?.room] || ROOM_CFG.living;
      const focus=new T.Vector3(...rc.focus);
      const distance=rc.dist*(camera.aspect<.6?1.12:1);
      camera.position.set(
        focus.x+Math.sin(rc.yaw)*Math.cos(rc.pitch)*distance,
        focus.y+Math.sin(rc.pitch)*distance,
        focus.z+Math.cos(rc.yaw)*Math.cos(rc.pitch)*distance
      );
      camera.lookAt(focus);
    }

    function resize() {
      const w = canvas.clientWidth || window.innerWidth;
      const h = canvas.clientHeight || window.innerHeight;
      if (canvas.width !== Math.round(w * renderer.getPixelRatio()) ||
          canvas.height !== Math.round(h * renderer.getPixelRatio())) {
        renderer.setSize(w, h, false);
        camera.aspect = w / Math.max(1, h);
        camera.fov = camera.aspect < 0.7 ? (ROOM_CFG[cfg?.room] || ROOM_CFG.living).fov : 46;
        camera.updateProjectionMatrix();
        updateView();
        invalidate();
      }
    }

    let pending = false;
    function invalidate() {
      if (pending || paused) return;
      pending = true;
      requestAnimationFrame(() => { pending = false; resize(); renderer.render(scene, camera); projectHotspots(); });
    }

    function applyNight(v) {
      night = v;
      hemi.intensity = v ? .31 : .93;
      sun.intensity = v ? .18 : 2.1;
      sun.color.set(v?0x9badcd:0xffedcf);
      for(const view of Object.values(windowViews))view.color.set(v?0x54667d:0xdce5d5);
      for(const {light,power} of fixtureLights)light.intensity=v?power:0;
      litShade.emissiveIntensity=v?1.30:0;
      MAT.lamp.emissiveIntensity=0;
      for(const mat of Object.values(MAT))mat.envMapIntensity=v?.33:.64;
      scene.background.set(v ? 0x25282b : 0xc8ba9e);
      invalidate();
    }

    window.roomConfigure = (json) => {
      try {
        const next = typeof json === "string" ? JSON.parse(json) : json;
        cfg = next || {};
        const roomId = cfg.room || "living";
        const rc = ROOM_CFG[roomId] || ROOM_CFG.living;
        clear();
        buildShell(rc, windowViews[roomId] ? roomId : "living");
        placeFurniture(rc, roomId);
        addHotspots(roomId);
        $("label").textContent = cfg.roomName || rc.name;
        $("hint").textContent = cfg.hint || "";
        document.body.classList.toggle("still", !!cfg.still);

        camera.fov=camera.aspect<.7?rc.fov:46;
        camera.updateProjectionMatrix();
        applyNight(!!cfg.night);
        updateView();
        renderer.shadowMap.needsUpdate = true;
        invalidate();
      } catch (e) { console.error(e); send("failed"); }
    };

    window.roomPause = (v) => { paused = !!v; if (!paused) invalidate(); };

    // 交互：点击家具 / 返回
    canvas.addEventListener("pointerdown",e=>{
      if(e.isPrimary)tapStart={x:e.clientX,y:e.clientY};
    });
    canvas.addEventListener("pointercancel",()=>{tapStart=null;});
    canvas.addEventListener("pointerup",e=>{
      const start=tapStart;tapStart=null;
      if(!start||Math.hypot(e.clientX-start.x,e.clientY-start.y)>9)return;
      const rect=canvas.getBoundingClientRect();
      pointer.set((e.clientX-rect.left)/rect.width*2-1,1-(e.clientY-rect.top)/rect.height*2);
      ray.setFromCamera(pointer,camera);
      const pickable=townDoor?[...furnitureMeshes,townDoor]:furnitureMeshes;
      const hit=ray.intersectObjects(pickable,true)[0];
      if(hit?.object.parent===townDoor)send("town-door");
      else if(hit)send("furniture:"+hit.object.userData.pickRoot.userData.key);
      else if(cfg?.tapBlankToLeave)send("back");
    });
    window.addEventListener("keydown",e=>{
      if(e.key==="Escape"&&cfg.tapBlankToLeave)send("back");
    });
    window.addEventListener("resize", () => { resize(); updateView(); });
    document.addEventListener("visibilitychange", () => { if (!document.hidden) invalidate(); });

    send("ready");
  } catch (e) { send("failed"); }
})();
