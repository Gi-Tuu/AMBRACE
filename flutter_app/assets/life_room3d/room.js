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
    const finish = (name, depth, tint) => sceneFinishes(T, name, depth, tint);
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
    function glazedTiles(base, grout, roughness, period, joint = 3, highlight = "#fcf9ee") {
      const tile = document.createElement("canvas");
      tile.width = tile.height = 128;
      const ctx = tile.getContext("2d");
      ctx.fillStyle = grout;
      ctx.fillRect(0, 0, 128, 128);
      const glaze = ctx.createLinearGradient(0, 0, 128, 128);
      glaze.addColorStop(0, highlight);
      glaze.addColorStop(1, base);
      ctx.fillStyle = glaze;
      ctx.fillRect(joint,joint,128-2*joint,128-2*joint);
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
      cream: surface(0xf0e7d6, .9, finish("enamel", .002, true)),
      shade: surface(0xf0e7d6, .9, finish("fabric", .003, true)),
      white: surface(0xf7f5f0, .24, finish("glaze", .0025)),
      enamel: surface(0xf7f5f0, .37, finish("enamel", .003, true)),
      green: surface(0x5f9e4a, .9, finish("leaf", .003, true)),
      greenD: surface(0x3f7a35, .9, finish("leaf", .003, true)),
      metal: surface(0xc8ccd0, .33, {metalness: .8, ...finish("brushed", .0035)}),
      dark: surface(0x4a443c, .7, finish("plastic", .002, true)),
      blue: new T.MeshStandardMaterial({ color: 0x6fa8c4, roughness: 0.35 }),
      water: new T.MeshStandardMaterial({ color: 0x7ec6dd, roughness: 0.2, transparent: true, opacity: 0.85 }),
      screen: new T.MeshStandardMaterial({ color: 0x16323f, roughness: 0.25, emissive: 0x123040, emissiveIntensity: 0.8 }),
      gold: surface(0xd8a24a, .35, {metalness: .6, ...finish("brushed", .002)}),
      cavity: new T.MeshStandardMaterial({ color: 0x2e2620, roughness: 1 }),
      soil: surface(0x5a4028, 1, finish("earth", .008, true)),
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
    function makeMicrowaveMarkings() {
      const panel = document.createElement("canvas");
      panel.width = 32;
      panel.height = 192;
      const ctx = panel.getContext("2d");
      ctx.fillStyle = "#4e5451";
      ctx.strokeStyle = "#4e5451";
      ctx.lineWidth = 2;
      for (const y of [30, 76, 122]) ctx.strokeRect(6, y, 20, 13);
      ctx.fillRect(9, 158, 14, 3);
      const map = new T.CanvasTexture(panel);
      map.colorSpace = T.SRGBColorSpace;
      return surface(0xffffff, .5, {map, alphaTest: .35});
    }
    const microwaveMarkings = makeMicrowaveMarkings();

    const printMap=loadMap("bindings.webp",true);
    if(printMap){printMap.repeat.set(.49,.482);printMap.offset.set(.503,.007);}
    const artPrint=surface(0xf7eee0,.94,{map:printMap});
    const shelfBacking = surface(0xb89b78, .86, finish("wood", .002, true));
    const ceiling = MAT.plaster.clone();
    ceiling.color.set(0xfff7e8);
    ceiling.normalScale.setScalar(.30);
    ceiling.userData.period = 1.50;
    // Limewash preserves plaster variation while neutralising the raw aggregate colour.
    ceiling.onBeforeCompile = shader => {
      shader.fragmentShader = shader.fragmentShader.replace("#include <map_fragment>",
        "#include <map_fragment>\ndiffuseColor.rgb = vec3(.98,.98,.96) * (.28 + .70 * dot(diffuseColor.rgb, vec3(.213,.715,.072)));");
    };

    const windowEnvironment = windowReflections(T, -.36, -1);

    // 接触阴影（程序化 canvas 径向渐变，非贴图文件）：家具落地贴合感
    const cv = document.createElement("canvas"); cv.width = cv.height = 96;
    const cx = cv.getContext("2d");
    const grad = cx.createRadialGradient(48, 48, 0, 48, 48, 48);
    grad.addColorStop(0, "rgba(32,19,9,.6)");
    grad.addColorStop(.46, "rgba(32,19,9,.34)");
    grad.addColorStop(1, "rgba(32,19,9,0)");
    cx.fillStyle = grad; cx.fillRect(0, 0, 96, 96);
    const contactMap = new T.CanvasTexture(cv);
    function contact(parent, x, z, w, d, alpha = 0.85, height = 0.035) {
      const sh = new T.Mesh(new T.PlaneGeometry(w, d), new T.MeshBasicMaterial({
        map: contactMap, transparent: true, opacity: alpha, depthWrite: false,
        polygonOffset: true, polygonOffsetFactor: -1,
      }));
      sh.rotation.x = -Math.PI / 2; sh.position.set(x, height, z);
      sh.userData.roomContactShadow = true;
      sh.raycast = () => {};
      parent.add(sh);
    }

    // 光照（暖色系，对齐主页）
    const hemi = new T.HemisphereLight(0xffefd9, 0x857060, 1.28);
    scene.add(hemi);
    // Warm secondary light from the sunlit floor; its distance limits it to the window bay.
    const floorBounce = new T.PointLight(0xffcf99,0,4.8,2);
    scene.add(floorBounce);
    const sun = new T.DirectionalLight(0xfff0d6, 1.5);
    // The sun and its shadow frustum are aimed through each room's own opening.
    scene.add(sun.target);
    const fixtureLights=[];
    const litShade=surface(0xf2dcc1,.72,{emissive:0xffbd79,emissiveIntensity:0});
    const lampMetal=surface(0x8b6f46,.42,{metalness:.54,...finish("brushed", .002)});
    sun.castShadow = true;
    sun.shadow.mapSize.set(1024, 1024);
    Object.assign(sun.shadow.camera, {left:-5.1, right:5.1, top:4.2, bottom:-4.2, near:.2, far:17});
    sun.shadow.camera.updateProjectionMatrix();
    sun.shadow.radius = 1.8;
    sun.shadow.normalBias = .008;
    sun.shadow.bias = -.00015;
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
      bedroom: { name:"客卧", w:7, d:6, floor:MAT.floor, wall:MAT.plaster,
        focus:[-.25,.91,-1.17], yaw:.43, pitch:.19, dist:4.55, fov:56 },
      kitchen: { name:"厨房", w:7, d:5, floor:MAT.floor, wall:MAT.plaster,
        focus:[-.07,1.15,-1.15], yaw:.38, pitch:.17, dist:4.55, fov:60 },
      bathroom: { name:"浴室", w:6, d:5,
        floor:glazedTiles("#c5bdaf","#b0a899",.76,.69,1,"#d6cec2"),
        wall:glazedTiles("#dddccf","#c1bfb2",.60,.61,1,"#e9e7db"),
        focus:[.12,1.05,-.80], yaw:.30, pitch:.18, dist:4.70, fov:64 },
    };
    const windowViews=Object.fromEntries(Object.keys(ROOM_CFG).map(id=>{
      const map=window.lifeRoomTextures?.["window-"+id+".webp"]
        ? loadMap("window-"+id+".webp",true) : null;
      return [id,new T.MeshBasicMaterial({map,color:0xdce5d5})];
    }));
    const frosted=surface(0xd6dfd1,.86,{transparent:true,opacity:.73,depthWrite:false});
    const windowFrame=surface(0x68705e, .69, finish("enamel", .002, true));
    const skirting=surface(0xcabda5,.75);


    const petModels = createLifePetModels(T, contact);
    const supportedPets = new Set(petModels.species);
    let roomGroup = null;
    let furnitureMeshes = [];
    let townDoor = null;
    const roomAudio=createRoomAudio();
    let cfg = null;
    let paused = false;
    const ray = new T.Raycaster();
    const pointer = new T.Vector2();
    let tapStart = null;
    const hotspots = [];
    let focusKey = null, pendingKey = null;
    let focusedPet=null, petRequest=null, petSerial=0, idlePetTimer=0;
    function petPose(root) {
      const bounds=new T.Box3().setFromObject(root);
      const center=bounds.getCenter(new T.Vector3());
      const front=new T.Vector3(0,0,1).applyQuaternion(root.getWorldQuaternion(new T.Quaternion()));
      const yaw=Math.atan2(front.x,front.z)+.06,pitch=.22;
      const dir=new T.Vector3(Math.sin(yaw)*Math.cos(pitch),Math.sin(pitch),Math.cos(yaw)*Math.cos(pitch));
      const right=new T.Vector3(Math.cos(yaw),0,-Math.sin(yaw)),up=dir.clone().cross(right);
      const tan=Math.tan(T.MathUtils.degToRad(camera.fov/2));
      let distance=.35;
      for(const x of [bounds.min.x,bounds.max.x])for(const y of [bounds.min.y,bounds.max.y])for(const z of [bounds.min.z,bounds.max.z]){
        const d=new T.Vector3(x,y,z).sub(center);
        distance=Math.max(distance,d.dot(dir)+1.13*Math.max(Math.abs(d.dot(right))/(tan*camera.aspect),Math.abs(d.dot(up))/tan));
      }
      return {focus:center.toArray(),yaw,pitch,dist:distance/(camera.aspect<.6?1.12:1)};
    }
    function petCare(h,action){
      if(returning || petRequest || h.action || focusedPet!==h || focusKey!=="petbed")return;
      const token=++petSerial;
      if(action!=="manage")petRequest={h,action,token};
      send("pet:"+h.pet.id+":"+action+":"+token);
    }
    window.roomPetResult=(token,success,message)=>{
      if(!petRequest || petRequest.token!==token)return;
      const {h,action}=petRequest;petRequest=null;
      if(focusedPet!==h || focusKey!=="petbed")return;
      if(success && !cfg.still){h.action=action;h.start=performance.now();}
      $("result").textContent=message;invalidate();
    };
    function addHotspot(label, point, mode, activate, localValve=false, pet=null) {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = typeof label==="function"?label():label;
      button.onclick = activate;
      if(mode==="overview")button.classList.add("furniture-name");
      $("hotspots").append(button);
      if(pet)button.classList.add("pet-control");
      hotspots.push({button, point, mode,label,localValve,pet});
    }
    let returning=false,guestBook=null;
    function overview() {
      focusedPet=null;
      bathroom.leave();kitchen.leave();
      liftNeedle();
      focusKey=null;
      $("result").textContent="";
      returning=true;
      animateView(ROOM_CFG[cfg?.room]||ROOM_CFG.living,560,()=>{
        returning=false;resetView();send("focus:out");invalidate();
      });
      invalidate();
    }
    function completeFixture(key){
      if(pendingKey || focusKey!==key)return;
      pendingKey=key;send("use:"+cfg.room+":"+key);invalidate();
    }
    function selectObject(object,hitBook=false,pet=null) {
      const {key, action} = object.userData;
      if (returning || (pendingKey && !(key==="speaker" && turntable?.playing))) return;
      if (!action && key !== "petbed" && key !== "game") return;
      if(key==="petbed" && pet){
        if(focusKey==="petbed" && focusedPet===pet){petCare(pet,"manage");return;}
        $("result").textContent="";
        focusedPet=pet;focusKey=key;send("focus:in");
        animateView(petPose(pet.home));return;
      }
      if (key === "game") {
        cartridgePicker.open(object,furnitureMeshes.find(o=>o.userData.key==="tv"));
        return;
      }
      if(key==="bookshelf" && focusKey===key && guestBook?.moving)return;
      $("result").textContent = "";
      if (focusKey === key) {
        if(key==="bookshelf" && guestBook){
          if(!guestBook.turn(guestBook.closed,cfg.still))return;
          if(guestBook.closed)completeFixture(key);
          invalidate();return;
        }
        if(cfg.room==="kitchen" && kitchen.active())return;
        if(cfg.room==="bathroom" && ["bathtub","shower","vanity","sink"].includes(key))return;
        if(key==="speaker" && turntable){
          cueRecord(turntable);
          return;
        }
        if (key === "petbed") send("furniture:" + key);
        else {
          pendingKey = key;
          send("use:" + cfg.room + ":" + key);
          invalidate();
        }
        return;
      }
      focusKey = key;
      send("focus:in");
      if(key==="bookshelf" && guestBook){
        const focus=guestBook.root.localToWorld(new T.Vector3(.025,.018,.012));
        const wasOpen=!guestBook.closed;
        if(!wasOpen)guestBook.turn(true,cfg.still,true);
        animateView({focus:focus.toArray(),dist:.86,yaw:object.rotation.y+.065,pitch:.27},620,()=>{
          if(hitBook && wasOpen && focusKey===key && guestBook && !guestBook.closed)selectObject(object);
        });
        return;
      }
      if(cfg.room==="kitchen" && kitchen.enter(key))return;
      if(bathroom.enter(key))return;
      const bounds = new T.Box3().setFromObject(object);
      const c = bounds.getCenter(new T.Vector3());
      const size = bounds.getSize(new T.Vector3());
      if(key==="speaker"){
        const focus=object.localToWorld(new T.Vector3(0,.50,0));
        animateView({focus:focus.toArray(),dist:1.20,yaw:object.rotation.y+.16,pitch:.56});
        return;
      }
      animateView(key === "petbed"
        ? petPose(object)
        : {focus:[c.x,c.y,c.z],dist:Math.max(1.65,Math.max(size.x,size.z)*1.35),yaw:object.rotation.y + .12,pitch:.29});
    }
    window.roomActionResult = (key, message) => {
      if (pendingKey !== key) return;
      pendingKey = null;
      if (focusKey === key) $("result").textContent = message;
      invalidate();
    };
    function addHotspots() {
      if (townDoor && cfg.townDoorLabel) {
        const point = townDoor.localToWorld(new T.Vector3(0,1.38,.17));
        addHotspot(cfg.townDoorLabel,point,"overview",()=>send("town-door"));
      }
      for (const object of furnitureMeshes) {
        const {key,name,action} = object.userData;
        if (!action && key !== "game" && key !== "petbed") continue;
        if(key==="petbed" && petModels.homes.size){
          for(const h of petModels.homes.values()){
            const point=new T.Box3().setFromObject(h.model).getCenter(new T.Vector3());
            const label=h.pet.name || name;
            addHotspot(label,point,"overview",()=>selectObject(object,false,h));
            addHotspot(label,point,key,()=>petCare(h,"manage"),false,h);
            for(const [action,tool] of Object.entries(h.tools)){
              const anchor=tool.localToWorld(new T.Vector3(0,.055,0));
              addHotspot(cfg.petCareLabels[action],anchor,key,()=>petCare(h,action),false,h);
            }
          }
          continue;
        }
        const bounds = new T.Box3().setFromObject(object);
        const c = bounds.getCenter(new T.Vector3());
        const point = c.clone();
        // Keep the label anchored inside the furniture projection.
        if (cfg.room === "bathroom") {
          const anchor = {shower:[.20,1.50,-.49],bathtub:[0,.56,.38],
            sink:[0,.84,.15],vanity:[0,.862,.13]}[key];
          if (anchor) point.copy(object.localToWorld(new T.Vector3(...anchor)));
        }
        if(cfg.room==="kitchen"){
          const anchor={stove:[.14,.92,.14],fridge:[-.19,.89,.409],micro:[-.035,.18,.20],
            table:[.21,.78,-.022],chair:[0,.505,.012]}[key];
          if(anchor){c.copy(object.localToWorld(new T.Vector3(...anchor)));point.copy(c);}
        }
        if(cfg.room==="bedroom" && key==="desk"){
          c.copy(object.localToWorld(new T.Vector3(.03,.79,.15)));
          point.copy(c);
        }
        if(key==="bookshelf" && guestBook)c.copy(guestBook.root.localToWorld(new T.Vector3(-.118,.004,.197)));
        addHotspot(name,point,"overview",()=>selectObject(object));
        if(cfg.room==="kitchen" && kitchen.handles(key))continue;
        if(key==="speaker"){
          const dial=object.localToWorld(new T.Vector3(.171,.526,.232));
          addHotspot(()=>turntable?.playing?cfg.stopRecordLabel:cfg.labels[action],dial,key,()=>selectObject(object));
        }else if(!bathroom.controls(key,addHotspot))addHotspot(cfg.labels?.[action] || name,c,key,()=>selectObject(object));
      }
    }
    function projectHotspots() {
      camera.updateMatrixWorld();
      const width = canvas.clientWidth, height = canvas.clientHeight;
      for (const {button, point, mode,label,localValve,pet} of hotspots) {
        button.hidden = cfg.showLabels === false || (pet && focusedPet!==pet) || returning || mode !== (focusKey ?? "overview") || (mode==="bookshelf" && guestBook?.moving);
        if (button.hidden) continue;
        if(typeof label==="function" && button.textContent!==label())button.textContent=label();
        button.disabled = !!(pet && (petRequest || pet.action)) || !!pendingKey && !(localValve && pendingKey===mode) && !(mode==="speaker" && turntable?.playing);
        const v = point.clone().project(camera);
        const x = (1 + v.x) * width / 2;
        const y = (1 - v.y) * height / 2;
        button.style.visibility = Math.abs(v.z) > 1 ? "hidden" : "";
        button.style.left = x + "px";
        button.style.top = y + "px";
      }
    }

    function disposeRoomMeshes(root) {
      root.traverse(o => {
        if (o.geometry && !o.userData.sharedPetGeometry) o.geometry.dispose();
        if (o.userData.roomContactShadow) o.material.dispose();
      });
    }
    let weatherGlass=null;
    function clear() {
      weatherGlass?.dispose();weatherGlass=null;
      clearTimeout(idlePetTimer);idlePetTimer=0;petModels.clear();focusedPet=null;petRequest=null;
      liftNeedle(true);turntable=null;
      guestBook?.dispose();guestBook=null;
      kitchen.clear();
      returning=false;bathroom.clear();cartridgePicker.reset();send("focus:out");
      $("hint").hidden=false;
      for(const {face,target} of mirrors){face.material.dispose();target.dispose();}
      mirrors.length=0;
      if (roomGroup) {
        scene.remove(roomGroup);
        disposeRoomMeshes(roomGroup);
      }
      focusKey = pendingKey = null;
      $("result").textContent = "";
      roomGroup = null;
      furnitureMeshes = [];
      townDoor = null;
      for (const {light} of fixtureLights) light.dispose();
      fixtureLights.length=0;
      hotspots.length=0;
      $("hotspots").replaceChildren();
    }

    // 靠镜头的两面墙朝向室内，镜头在墙外时依然可看进屋。
    function buildShell(rc,roomId) {
      const g = new T.Group();
      roomGroup = g; scene.add(g);
      const { w, d, floor, wall } = rc;
      // Continue the floor towards the open camera sides, keeping the built walls fixed.
      const apron = 12.6;
      floorPlane(g, w + apron, d + apron, floor, apron / 2, apron / 2);
      const wallH = 3.2;
      box(g,w+.12,.09,d+3.8,ceiling,0,wallH+.045,1.9);
      const wz=-d/2, wx=-w*.285, winWidth=1.85, lo=1.12, hi=2.61;
      const left=wx-winWidth/2, right=wx+winWidth/2;
      floorBounce.position.set(wx+.9,.28,wz+2.15);
      sun.position.set(wx - 1.8, 3.65, wz - 3.6);
      sun.target.position.set(wx + 1.8, -.20, wz + 3.6);
      box(g,w,lo,.12,wall,0,lo/2,wz);
      box(g,w,wallH-hi,.12,wall,0,(wallH+hi)/2,wz);
      box(g,left+w/2,hi-lo,.12,wall,(left-w/2)/2,(lo+hi)/2,wz);
      box(g,w/2-right,hi-lo,.12,wall,(w/2+right)/2,(lo+hi)/2,wz);
      box(g,.12,wallH,d,wall,-w/2,wallH/2,0);
      const interiorWall = (width, x, z, yaw) => {
        const geo = new T.PlaneGeometry(width, wallH);
        const {uv} = geo.attributes, period = wall.userData.period;
        if (period) for (let i = 0; i < uv.count; i++) {
          uv.setXY(i, uv.getX(i) * width / period, uv.getY(i) * wallH / period);
        }
        const panel = new T.Mesh(geo, wall);
        panel.position.set(x, wallH / 2, z);
        panel.rotation.y = yaw;
        g.add(panel);
        panel.castShadow = false;
        panel.receiveShadow = true;
      };
      interiorWall(3.8, -w / 2, d / 2 + 1.9, Math.PI / 2);
      interiorWall(d + 3.8, w / 2, 1.9, -Math.PI / 2);
      interiorWall(w, 0, d / 2 + 3.8, Math.PI);
      // Two plaster steps butt together at the inside corner.
      for (const [height, lip] of [[.067,.028],[.030,.055]]) {
        box(g,w-.12,height,lip,ceiling,0,wallH-height/2,wz+.06+lip/2);
        box(g,lip,height,d-.06-lip,ceiling,-w/2+.06+lip/2,wallH-height/2,(.06+lip)/2);
      }
      box(g,w,.12,.14,skirting,0,.075,wz+.08);
      box(g,.14,.12,d,skirting,-w/2+.08,.075,0);
      for(const x of [left,right,wx])box(g,.059,hi-lo,.17,windowFrame,x,(lo+hi)/2,wz+.035);
      for(const y of [lo,hi])box(g,winWidth+.08,.07,.17,windowFrame,wx,y,wz+.035);
      box(g,winWidth+.16,.055,.31,MAT.walnut,wx,lo-.052,wz+.11);
      const view=new T.Mesh(new T.PlaneGeometry(6.35,4.25),windowViews[roomId]);
      view.position.set(wx,1.89,wz-1.26);
      g.add(view);
      const eye=new T.Vector3(...rc.focus);
      const distance=rc.dist*(camera.aspect<.6?1.12:1);
      eye.addScaledVector(new T.Vector3(Math.sin(rc.yaw)*Math.cos(rc.pitch),
        Math.sin(rc.pitch),Math.cos(rc.yaw)*Math.cos(rc.pitch)),distance);
      gardenRelief(T,view,eye,3.25);
      box(g,winWidth+.1,.055,.17,MAT.walnut,wx,lo+.007,wz-.12);
      weatherGlass=windowDetails(T,g,winWidth-.06,hi-lo-.07,wx,lo+.035,wz);
      weatherGlass.pane(g,winWidth-.06,hi-lo-.07).position.set(wx,(lo+hi)/2,wz-.04);
      if(rc===ROOM_CFG.bathroom){
        const pane=new T.Mesh(new T.PlaneGeometry(winWidth-.04,hi-lo-.04),frosted);
        pane.position.set(wx,(lo+hi)/2,wz-.085);g.add(pane);
      }
      if(rc===ROOM_CFG.kitchen){
        const splashTop=1.54;
        g.userData.splashFaceZ=wz+.075+.025/2;
        box(g,w,lo-.86,.025,splashTile,0,(lo+.86)/2,wz+.075);
        box(g,left+w/2,splashTop-lo,.025,splashTile,(left-w/2)/2,(lo+splashTop)/2,wz+.075);
        box(g,w/2-right,splashTop-lo,.025,splashTile,(w/2+right)/2,(lo+splashTop)/2,wz+.075);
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
      const light = new T.SpotLight(color, 0, 9, 1.22, .72, 2);
      light.position.set(x, y, z);
      light.target.position.set(x, .36, z + .78);
      light.castShadow = true;
      light.shadow.mapSize.set(512, 512);
      light.shadow.camera.near = .09;
      light.shadow.normalBias = .006;
      light.shadow.radius = 2;
      parent.add(light, light.target);
      fixtureLights.push({light,power});
    }
    function pendant(parent,x,y,z,r,power){
      cyl(parent,.067,.067,.036,lampMetal,x,3.163,z,28);
      cyl(parent,.006,.006,3.14-y,MAT.dark,x,(3.14+y)/2,z,12);
      cyl(parent,.027,.032,.061,lampMetal,x,y-.021,z,20);
      turned(parent,[[r*.97,-.163],[r,-.153],[r*.95,-.138],[r*.74,-.117],
        [r*.47,-.069],[r*.32,-.032],[r*.16,-.025],[r*.16,-.038],[r*.30,-.045],
        [r*.45,-.084],[r*.72,-.131],[r*.93,-.151],[r*.97,-.163]],joinery,x,y,z);
      cyl(parent,r*.93,r*.90,.009,litShade,x,y-.151,z,36);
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
        const x=-.995,z=wallZ+.30;
        box(parent,.105,.25,.045,lampMetal,x,1.69,wallZ+.09);
        box(parent,.025,.025,.24,lampMetal,x,1.68,z-.10);
        cyl(parent,.086,.153,.21,litShade,x,1.64,z,28);
        installLight(parent,x,1.47,z+.055,13);
      }else if(roomId==="kitchen"){
        const layout=LAYOUT.kitchen, {w,d}=ROOM_CFG.kitchen;
        pendant(parent,layout.table[0]*w-.16,2.08,layout.table[1]*d-.08,.221,14);
        if(cfg.furniture?.some(item=>item.key==="stove")){
          const x=layout.stove[0]*w;
          box(parent,.29,1.26,.212,joinery,x,2.55,wallZ+.174);
          roundedPanel(parent,.783,.113,.442,joinery,x,1.911,wallZ+.283,.041);
          roundedPanel(parent,.735,.021,.387,MAT.metal,x,1.847,wallZ+.283,.026);
          for(let i=0;i<7;i++)box(parent,.327,.005,.011,hobIron,x,1.835,wallZ+.197+i*.033);
          for(const dx of [-.27,.27])cyl(parent,.041,.041,.010,litShade,x+dx,1.834,wallZ+.393);
          installLight(parent,x,1.814,wallZ+.412,13);
        }
      }else{
        const x=-.21,z=wallZ+.18;
        box(parent,.58,.078,.055,lampMetal,x,2.48,z);
        roundedPanel(parent,.49,.040,.088,litShade,x,2.438,z+.025,.021);
        installLight(parent,x,2.36,z+.1,15,0xffe2b5);
      }
    }

    // 家具建模：返回 Group，正面朝 +Z；尺寸用米
    const tabletopSpecies = new Set(["snake", "gecko", "turtle", "hamster"]);

    function placePetHabitats(parent, pets) {
      const tabletop = [];
      const floor = [];
      const scale = pets.length > 1 ? .73 : 1;
      parent.userData.petHabitatLayout = true;
      for (const pet of pets) {
        const species=pet.species;
        const home = petModels.homes.get(pet.id)?.home ?? petModels.habitat(pet);
        home.position.set(0,0,0);
        home.rotation.set(0,0,0);
        home.scale.setScalar(scale);
        parent.add(home);
        (tabletopSpecies.has(species) ? tabletop : floor).push(home);
      }

      const floorSlots = tabletop.length
        ? (floor.length === 1 ? [[1.16, .49]] : [[.81, .51], [1.72, .49]])
        : (floor.length === 1 ? [[0, 0]] : floor.length === 2
          ? [[-.53, .05], [.53, -.07]] : [[-.51, .33], [.51, .33], [0, -.46]]);
      for (const [i, home] of floor.entries()) {
        const [x, z] = floorSlots[i];
        home.position.set(x, 0, z);
        home.rotation.y = i === 1 ? .12 : -.13;
        contact(parent, x, z, 1.2 * scale, .86 * scale, .60, .005);
      }
      if (!tabletop.length) return;

      // Fit the table to the actual tank footprints, including any trim or overhang.
      const bounds = tabletop.map(home => new T.Box3().setFromObject(home));
      const sizes = bounds.map(box => box.getSize(new T.Vector3()));
      const gap = .11;
      const span = sizes.reduce((sum, size) => sum + size.x, 0) + gap * (sizes.length - 1);
      const width = span + .18;
      const depth = Math.max(...sizes.map(size => size.z)) + .18;
      const height = .70;
      const x = floor.length ? .19 : -.055;
      const z = floor.length ? -.30 : 0;
      const table = new T.Group();
      table.name = "terrariumTable";
      table.position.set(x, 0, z);
      parent.add(table);
      const top = roundedPanel(table, width, .052, depth, MAT.walnut, 0, height - .026, 0, .038);
      top.geometry.computeBoundingBox();
      table.userData.backEdge = top.geometry.boundingBox.min.z;
      for(const side of [-1,1]){
        box(table,width-.16,.097,.035,MAT.walnut,0,height-.100,side*(depth/2-.083));
        box(table,.035,.097,depth-.16,MAT.walnut,side*(width/2-.083),height-.100,0);
        box(table,.033,.044,depth-.19,MAT.walnut,side*(width/2-.10),.21,0);
      }
      box(table,width-.18,.046,.035,MAT.walnut,0,.21,-depth/2+.10);
      for (const lx of [-width / 2 + .10, width / 2 - .10]) {
        for (const lz of [-depth / 2 + .10, depth / 2 - .10]) {
          cyl(table, .036, .028, .62, MAT.walnut, lx, .311, lz, 12);
        }
      }
      contact(table, 0, 0, width + .22, depth + .17, .49, .005);

      let start = x - span / 2;
      for (const [i, home] of tabletop.entries()) {
        const center = bounds[i].getCenter(new T.Vector3());
        const size = sizes[i];
        const cx = start + size.x / 2;
        home.position.set(cx - center.x, height - bounds[i].min.y, z - center.z);
        contact(parent, cx, z, size.x * 1.12, size.z * 1.12, .49, height + .004);
        start += size.x + gap;
      }
    }

    const potClay = surface(0xb87252,.86,finish("stone",.002));
    const plantStem = surface(0x547646,.76);
    const plantLeaf = surface(0xffffff,.58,{vertexColors:true,side:T.DoubleSide,...finish("leaf",.001)});
    function ceramicShell(parent, rings) {
      const vertices = [], indices = [], steps = 56;
      rings.forEach(([y, rx, rz, z = 0], row) => {
        for (let i = 0; i < steps; i++) {
          const angle = i * Math.PI * 2 / steps;
          vertices.push(rx * Math.sin(angle), y, z + rz * Math.cos(angle));
          if (row === 0) continue;
          const a = (row - 1) * steps + i, b = (row - 1) * steps + (i + 1) % steps;
          indices.push(a, b, a + steps, b, b + steps, a + steps);
        }
      });
      const geo = new T.BufferGeometry();
      geo.setAttribute("position", new T.Float32BufferAttribute(vertices, 3));
      geo.setIndex(indices);
      geo.computeVertexNormals();
      const shell = new T.Mesh(geo, bathPorcelain);
      shell.castShadow = shell.receiveShadow = true;
      parent.add(shell);
      return shell;
    }
    const bathPorcelain = surface(0xf6f3e9, .26);
    const bathStone = surface(0xe0d9c8, .74, finish("stone", .0013));
    const bathGlass = surface(0xc9dfd9, .15, {transparent:true,opacity:.16,depthWrite:false});
    const bathroom=createBathroom({roomAudio,T,camera,MAT,box,ball,cyl,roundedPanel,bentTube,ceramicShell,stone:bathStone,
      porcelain:bathPorcelain,cloth:MAT.linen,metal:MAT.metal,animateView,invalidate,still:()=>!!cfg?.still,
      complete:completeFixture,labels:()=>cfg.bathLabels});
    const mirrorEdge = surface(0x9ab8ac,.14,{metalness:.32});
    const mirrorTrim = surface(0xc5a378,.36,{metalness:.72,...finish("brushed",.001)});
    const mirrors = [];
    const reflectedView = new T.PerspectiveCamera();
    reflectedView.layers.enable(1);
    const mirrorEye = new T.Vector3(), mirrorFrustum = new T.Frustum();
    const mirrorProjection = new T.Matrix4();
    const turnAround = new T.Quaternion().setFromAxisAngle(new T.Vector3(0,1,0),Math.PI);

    function mirrorOutline(w,h,r) {
      const shape=new T.Shape(), x=w/2, y=h/2;
      shape.moveTo(-x+r,-y);
      shape.lineTo(x-r,-y); shape.quadraticCurveTo(x,-y,x,-y+r);
      shape.lineTo(x,y-r); shape.quadraticCurveTo(x,y,x-r,y);
      shape.lineTo(-x+r,y); shape.quadraticCurveTo(-x,y,-x,y-r);
      shape.lineTo(-x,-y+r); shape.quadraticCurveTo(-x,-y,-x+r,-y);
      return shape;
    }

    function framedMirror(parent,w,h,y,z,bath=false) {
      const frame = new T.Group();
      frame.position.set(0,y,z); parent.add(frame);
      const corner=bath ? .118:.044, rail=bath ? .022:.034;
      function rim(width,height,r,border,depth,front,bevel,material) {
        const section=mirrorOutline(width,height,r);
        section.holes.push(mirrorOutline(width-2*border,height-2*border,Math.max(.005,r-border)));
        const geometry=new T.ExtrudeGeometry(section,{depth,bevelEnabled:true,bevelSegments:3,
          bevelSize:bevel,bevelThickness:bevel,curveSegments:8});
        const mesh=new T.Mesh(geometry,material);
        mesh.position.z=front-depth;
        mesh.castShadow=mesh.receiveShadow=true;
        frame.add(mesh);
      }
      rim(w,h,corner,rail,.055,.032,.003,bath?lampMetal:MAT.walnut);
      const lipW=w-2*rail,lipH=h-2*rail,lipR=Math.max(.008,corner-rail);
      rim(lipW,lipH,lipR,.008,.014,.032,.0018,mirrorTrim);
      rim(lipW-.016,lipH-.016,Math.max(.006,lipR-.008),.005,.006,.029,.001,mirrorEdge);

      const width=lipW-.025,height=lipH-.025;
      const geometry=new T.ShapeGeometry(mirrorOutline(width,height,Math.max(.005,lipR-.012)),12);
      const pos=geometry.attributes.position,uv=geometry.attributes.uv;
      // The reflected camera's right points towards local -X.
      for(let i=0;i<pos.count;i++)uv.setXY(i,.5-pos.getX(i)/width,.5+pos.getY(i)/height);
      const target=new T.WebGLRenderTarget(Math.ceil(512*width/Math.max(width,height)),
        Math.ceil(512*height/Math.max(width,height)),{minFilter:T.LinearFilter,magFilter:T.LinearFilter});
      const face=new T.Mesh(geometry,new T.MeshBasicMaterial({map:target.texture,color:0xf8fcfa}));
      face.name="silvered-glass";
      face.position.z=.028; frame.add(face);
      mirrors.push({face,width,height,target});
    }

    function renderMirrors() {
      if(!mirrors.length)return;
      scene.updateMatrixWorld();
      camera.updateMatrixWorld();
      mirrorFrustum.setFromProjectionMatrix(mirrorProjection.multiplyMatrices(camera.projectionMatrix,camera.matrixWorldInverse));
      const previous=renderer.getRenderTarget();
      try {
        for(const {face,width,height,target} of mirrors){
          if(!mirrorFrustum.intersectsObject(face))continue;
          face.worldToLocal(mirrorEye.copy(camera.position));
          const near=mirrorEye.z;
          if(near<=.005)continue;
          // Frame the reflected room exactly through the four edges of the glass.
          // Starting the frustum on the glass also clips its mounting wall.
          reflectedView.position.copy(mirrorEye);
          reflectedView.position.z=-near;
          face.localToWorld(reflectedView.position);
          face.getWorldQuaternion(reflectedView.quaternion).multiply(turnAround);
          reflectedView.near=near; reflectedView.far=near+camera.far;
          reflectedView.projectionMatrix.makePerspective(mirrorEye.x-width/2,mirrorEye.x+width/2,
            height/2-mirrorEye.y,-height/2-mirrorEye.y,near,reflectedView.far);
          reflectedView.projectionMatrixInverse.copy(reflectedView.projectionMatrix).invert();
          face.visible=false;
          try {
            renderer.setRenderTarget(target);
            renderer.render(scene,reflectedView);
          } finally {face.visible=true;}
        }
      } finally {renderer.setRenderTarget(previous);}
    }
    const bathTextile = MAT.linen.clone();
    bathTextile.color.set(0xb7c0ae);
    const mossCloth = MAT.linen.clone();
    mossCloth.normalScale.set(.18,.18);
    const oatCloth = MAT.bedding.clone();
    oatCloth.normalScale.set(.17,.17);
    const clayCloth = oatCloth.clone();
    clayCloth.color.set(0xc09476);

    // Cut each cloth panel in metre-based UVs. Rounded gussets meet a gently
    // crowned face, with the welt sewn just below the crown.
    function tailoredPad(parent,w,t,d,material,x,y,z,crown=.012,welt=true) {
      const pad = new T.Group();
      pad.position.set(x,y,z);
      parent.add(pad);
      const geo = new T.BoxGeometry(2,2,2,18,6,16);
      const pos=geo.attributes.position, normals=geo.attributes.normal, uv=geo.attributes.uv;
      const r=Math.min(.092,t*.38,w*.30,d*.30);
      const offset=new T.Vector3(), core=new T.Vector3();
      const period=material.userData.period || .48;
      for(let i=0;i<pos.count;i++){
        const u=pos.getX(i), v=pos.getY(i), s=pos.getZ(i);
        core.set(u,v,s).clampScalar(-.72,.72);
        offset.set(u,v,s).sub(core).normalize().multiplyScalar(r);
        const px=core.x/.72*(w/2-r)+offset.x;
        const pz=core.z/.72*(d/2-r)+offset.z;
        const fullness=crown*(1-u*u)*(1-s*s)*Math.max(0,v);
        const py=core.y/.72*(t/2-r)+offset.y+fullness;
        pos.setXYZ(i,px,py,pz);
        if(normals.getX(i)) uv.setXY(i,pz/period,py/period);
        else if(normals.getY(i)) uv.setXY(i,px/period,pz/period);
        else uv.setXY(i,px/period,py/period);
      }
      geo.computeVertexNormals();
      const cover=new T.Mesh(geo,material);
      cover.castShadow=cover.receiveShadow=true;
      pad.add(cover);
      if(welt){
        const path = new T.CurvePath();
        const corners=[[1,1],[-1,1],[-1,-1],[1,-1]];
        const cordY=t/2-r;
        for(let i=0;i<4;i++){
          const [sx,sz]=corners[i], start=i*Math.PI/2;
          const points=[];
          for(let j=0;j<=8;j++){
            const a=start+j*Math.PI/16;
            points.push(new T.Vector3(sx*(w/2-r)+r*Math.cos(a),cordY,sz*(d/2-r)+r*Math.sin(a)));
          }
          if(i) path.add(new T.LineCurve3(path.curves.at(-1).v2,points[0]));
          for(let j=1;j<points.length;j++)path.add(new T.LineCurve3(points[j-1],points[j]));
        }
        path.add(new T.LineCurve3(path.curves.at(-1).v2,path.curves[0].v1));
        const cord=new T.Mesh(new T.TubeGeometry(path,112,.003,6,true),material);
        cord.receiveShadow=true;
        pad.add(cord);
      }
      return pad;
    }

    function timberPost(parent,from,to,topRadius,footRadius) {
      const start=new T.Vector3(...from), end=new T.Vector3(...to);
      const axis=end.clone().sub(start), mid=start.addScaledVector(axis,.5);
      const post=cyl(parent,topRadius,footRadius,axis.length(),MAT.walnut,mid.x,mid.y,mid.z,20);
      post.quaternion.setFromUnitVectors(new T.Vector3(0,1,0),axis.normalize());
      return post;
    }

    const dialCanvas = document.createElement("canvas");
    dialCanvas.width = dialCanvas.height = 256;
    const dialInk = dialCanvas.getContext("2d");
    dialInk.fillStyle = "#eee4cf";
    dialInk.fillRect(0,0,256,256);
    dialInk.translate(128,128);
    for(let mark=0;mark<60;mark++) {
      dialInk.fillStyle = mark%5 ? "#807461" : "#483c2f";
      dialInk.fillRect(mark%5 ? -0.9 : -2.1,-117,mark%5 ? 1.8 : 4.2,mark%5 ? 5 : 11);
      dialInk.rotate(Math.PI/30);
    }
    dialInk.fillStyle="#473a2d";dialInk.font="25px Georgia, serif";
    dialInk.textAlign="center";dialInk.textBaseline="middle";
    for(let hour=1;hour<=12;hour++){
      const a=hour*Math.PI/6;
      dialInk.fillText(String(hour),88*Math.sin(a),-88*Math.cos(a));
    }
    const dialMap=new T.CanvasTexture(dialCanvas);
    dialMap.colorSpace=T.SRGBColorSpace;
    const clockFace=surface(0xffffff,.84,{map:dialMap});
    const guestCotton=surface(0xf4ecdc,.93,finish("fabric",.0003,true));
    const guestQuilt=surface(0x91a098,.96,{...finish("fabric",.00055,true),side:T.DoubleSide});
    const headFabric=surface(0xcfbfa8,.95,finish("fabric",.0007,true));
    const desktopWallpaper=new T.MeshBasicMaterial({map:windowViews.bedroom.map,color:0xb9cabf});
    const deskPad=surface(0x6f8279,.91,finish("fabric",.0004,true));
    function guestDeskChair(){
      const chair=new T.Group();
      for(const x of [-.187,.187])for(const z of [-.163,.163]){
        const leg=cyl(chair,.024,.017,.442,MAT.walnut,x,.221,z,14);
        leg.rotation.z=-Math.sign(x)*.060;
      }
      roundedPanel(chair,.46,.037,.405,MAT.walnut,0,.451,0,.068);
      cushion(chair,.435,.061,.39,headFabric,0,.483,0,.49);
      for(const x of [-.183,.183]){
        const stile=cyl(chair,.018,.019,.36,MAT.walnut,x,.636,-.177,16);
        stile.rotation.x=-.09;
      }
      const back=cushion(chair,.445,.19,.064,headFabric,0,.762,-.195,.41);
      back.rotation.x=-.09;
      return chair;
    }
    const bookSpines = [0x905e4f,0x60777a,0x848c71,0xa7875d].map(color=>surface(color,.87,finish("fabric",.0004,true)));
    const joinery = surface(0xa4b1a0,.68,finish("enamel",.0004,true));
    const workstone = surface(0xe2d9c8,.62,finish("stone",.0006,true));
    const hobIron = surface(0x373a36,.68,finish("brushed",.0004));
    const potGlaze = surface(0xa15c43,.29,finish("glaze",.0004));
    const applianceGlass = surface(0x525c56,.16,{transparent:true,opacity:.45,depthWrite:false});
    const citrusSkin = surface(0xc89938,.86,finish("leaf",.0004,true));
    const splashTile = glazedTiles("#c6cdbf","#a6afa2",.27,.16,1,"#d6dbcf");
    function turned(parent, profile, material, x, y, z) {
      const item=new T.Mesh(new T.LatheGeometry(profile.map(([r,h])=>new T.Vector2(r,h)),40),material);
      item.position.set(x,y,z);item.castShadow=item.receiveShadow=true;parent.add(item);
      return item;
    }
    function bentTube(parent, points, radius, material) {
      const path=new T.CatmullRomCurve3(points.map(p=>new T.Vector3(...p)));
      const pipe=new T.Mesh(new T.TubeGeometry(path,24,radius,8,false),material);
      pipe.castShadow=pipe.receiveShadow=true;parent.add(pipe);
    }
    function kitchenBase(g,w,basin) {
      // Keep the cabinet open above the recessed basin. All modules share one counter height.
      box(g,w-.10,.105,.56,MAT.walnut,0,.0525,-.035);
      for(const sign of [-1,1])box(g,.034,.705,.61,joinery,sign*(w/2-.029),.453,-.004);
      box(g,w-.04,.67,.023,joinery,0,.454,-.293);
      for(const sign of [-1,1]){
        const cx=sign*(w/4-.006);
        box(g,w/2-.024,.68,.037,joinery,cx,.461,.298);
        box(g,w/2-.081,.603,.009,joinery,cx,.456,.321);
        box(g,.099,.013,.025,lampMetal,cx,.715,.34);
      }
      if(!basin){
        roundedPanel(g,w,.044,.684,workstone,0,.832,0,.019);
        return;
      }
      const cap=new T.Shape();
      cap.moveTo(-w/2,-.342);cap.lineTo(w/2,-.342);cap.lineTo(w/2,.342);
      cap.lineTo(-w/2,.342);cap.closePath();
      const opening=new T.Path();opening.absellipse(.155,0,.322,.224,0,Math.PI*2,true);
      cap.holes.push(opening);
      const geo=new T.ExtrudeGeometry(cap,{depth:.044,bevelEnabled:false,curveSegments:40});
      geo.rotateX(-Math.PI/2);
      const rim=new T.Mesh(geo,workstone);rim.position.y=.810;rim.castShadow=rim.receiveShadow=true;g.add(rim);
      const well=new T.Group();well.position.x=.155;g.add(well);
      ceramicShell(well,[[.81,.328,.235],[.857,.331,.233],[.859,.32,.225],
        [.847,.31,.215],[.734,.27,.174],[.708,.218,.132],[.696,.034,.034],[.695,0,0]]);
      cyl(well,.028,.028,.003,MAT.metal,0,.698,0,24);
      cyl(well,.012,.012,.004,hobIron,0,.70,0,20);
      bentTube(g,[[.155,.85,-.273],[.155,1.080,-.273],[.155,1.15,-.219],[.155,1.14,-.138],[.155,1.07,-.119]],.014,MAT.metal);
      cyl(g,.025,.032,.037,MAT.metal,.155,.871,-.273);
      box(g,.085,.012,.016,lampMetal,.207,.895,-.273);
      for(let i=0;i<5;i++)box(g,.012,.004,.32,MAT.metal,-.47+i*.05,.855,0);
    }
    const FB = {
      sofa: () => {
        const g=new T.Group();
        for(const sign of [-1,1]){
          for(const z of [-.32,.32])
            timberPost(g,[sign*1.04,0,z],[sign*1.01,.165,z*.92],.040,.027);
        }
        roundedPanel(g,2.23,.075,.78,MAT.walnut,0,.155,0,.065);
        tailoredPad(g,2.27,.16,.85,mossCloth,0,.255,0,0,false);
        const shell=tailoredPad(g,2.24,.18,.62,mossCloth,0,.574,-.349,.008,false);
        shell.rotation.x=Math.PI/2-.10;
        for(const sign of [-1,1]){
          const arm=tailoredPad(g,.195,.384,.90,mossCloth,sign*1.073,.445,.006,.012,false);
          arm.rotation.x=.065;
          const seat=tailoredPad(g,.965,.155,.705,mossCloth,sign*.487,.404,.074);
          seat.rotation.x=-.023;
          const back=tailoredPad(g,.962,.168,.494,mossCloth,sign*.487,.681,-.228,.034);
          back.rotation.x=Math.PI/2-.16;
        }
        const lumbar=tailoredPad(g,.46,.139,.286,clayCloth,.703,.603,-.015,.025);
        lumbar.rotation.set(Math.PI/2-.30,-.09,-.11,"ZXY");
        return g;
      },
      bed: () => { const g = new T.Group();
        g.name="guest-bedroom-bed";
        for(const x of [-.84,.84]){
          roundedPanel(g,.075,.19,2.10,MAT.walnut,x,.327,0,.025);
          for(const z of [-.93,.93])cyl(g,.040,.031,.24,MAT.walnut,x,.12,z);
        }
        roundedPanel(g,1.74,.17,.075,MAT.walnut,0,.327,1.025,.022);
        const head=new T.Group();head.position.set(0,.80,-1.026);head.rotation.x=Math.PI/2;g.add(head);
        roundedPanel(head,1.79,.074,.86,MAT.walnut,0,0,0,.115);
        roundedPanel(head,1.68,.047,.74,headFabric,0,.056,0,.095);
        for(const x of [-.48,-.24,0,.24,.48]){
          const button=cyl(head,.009,.009,.006,headFabric,x,.082,-.035,12);
          button.receiveShadow=true;
        }
        g.add(createBedTextiles(T,1.71,2.02,.59,guestCotton,guestQuilt));
        return g; },
      tv: () => { const g = new T.Group();
        for(const x of [-.65,.65])box(g,.04,.16,.36,MAT.dark,x,.13,.02);
        for(const y of [.19,.49])roundedPanel(g,1.80,.034,.47,MAT.walnut,0,y,0);
        box(g,1.78,.28,.028,MAT.walnut,0,.34,-.218);
        for(const x of [-.884,-.29,.29,.884])box(g,.030,.28,.45,MAT.walnut,x,.34,0);
        for(const x of [-.59,.59]){
          box(g,.55,.27,.032,MAT.walnut,x,.34,.25);
          box(g,.11,.012,.017,lampMetal,x,.38,.277);
        }
        const drawer=new T.Group();drawer.name="cartridge-drawer";drawer.position.y=.34;g.add(drawer);
        box(drawer,.55,.27,.032,MAT.walnut,0,0,.25);
        box(drawer,.11,.012,.017,lampMetal,0,.04,.277);
        box(drawer,.52,.021,.38,MAT.walnut,0,-.111,.037);
        for(const x of [-.254,.254])box(drawer,.014,.126,.38,MAT.walnut,x,-.04,.037);
        box(drawer,.51,.126,.015,MAT.walnut,0,-.04,-.151);
        box(g,.47,.028,.29,MAT.dark,0,.515,0);
        box(g,1.67,.94,.055,MAT.dark,0,1.01,-.06);
        box(g,1.60,.87,.011,MAT.screen,0,1.01,-.024);
        return g; },
      table: () => { const g = new T.Group();
        roundedPanel(g,1.27,.047,.76,MAT.walnut,0,.746,0,.114);
        for(const x of [-.493,.493])for(const z of [-.247,.247]){
          const leg=cyl(g,.043,.026,.723,MAT.walnut,x,.362,z,20);
          leg.rotation.set(Math.sign(z)*.045,0,-Math.sign(x)*.055);
        }
        for(const z of [-.25,.25])box(g,.983,.068,.033,MAT.walnut,0,.687,z);
        for(const x of [-.49,.49])box(g,.034,.068,.506,MAT.walnut,x,.687,0);
        roundedPanel(g,.309,.005,.46,headFabric,.322,.772,0,.024);
        turned(g,[[.001,0],[.077,0],[.118,.012],[.128,.022],[.123,.025],[.084,.014],[.001,.011]],
          MAT.cream,.319,.775,.027).userData.diningPlate=true;
        roundedPanel(g,.062,.008,.152,deskPad,.524,.773,.038,.009);
        turned(g,[[.001,0],[.066,0],[.149,.063],[.153,.077],[.145,.080],[.112,.041],[.055,.012],[.001,.012]],
          potGlaze,-.232,.771,-.038);
        for(const [x,z,y] of [[-.051,.023,.035],[.05,.029,.038],[0,-.046,.051]]){
          const fruit=ball(g,.048,citrusSkin,-.232+x,.79+y,-.038+z);
          fruit.scale.set(1.12,1,.95);
        }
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
      chair: () => { if(cfg.room==="bedroom" || cfg.room==="kitchen")return guestDeskChair();
        const g = new T.Group();
        box(g, 0.55, 0.1, 0.55, MAT.walnut, 0, 0.5, 0);
        box(g, 0.55, 0.7, 0.09, MAT.walnut, 0, 0.85, -0.23);
        for (const x of [-0.21, 0.21]) for (const z of [-0.21, 0.21]) box(g, 0.06, 0.48, 0.06, MAT.walnut, x, 0.25, z);
        return g; },
      wardrobe: () => { const g = new T.Group();
        roundedPanel(g,1.46,.108,.57,MAT.walnut,0,.054,0,.026);
        roundedPanel(g,1.51,1.92,.605,MAT.walnut,0,1.059,0,.030);
        for(const side of [-1,1]){
          const cx=side*.365;
          box(g,.712,1.80,.034,MAT.walnut,cx,1.07,.319);
          box(g,.635,1.69,.022,headFabric,cx,1.07,.339);
          box(g,.021,.145,.033,lampMetal,side*.065,1.02,.365);
        }
        return g; },
      desk: () => { const g = new T.Group();
        const top=.758;
        roundedPanel(g,1.54,.054,.72,MAT.walnut,0,top-.027,0,.043);
        for(const x of [-.663,.663])for(const z of [-.267,.267]){
          const leg=cyl(g,.037,.024,.711,MAT.walnut,x,.356,z,16);
          leg.rotation.z=-Math.sign(x)*.035;
        }
        box(g,1.31,.09,.033,MAT.walnut,0,.674,-.274);
        roundedPanel(g,.405,.083,.49,MAT.walnut,-.414,.659,-.012,.023);
        box(g,.118,.015,.025,lampMetal,-.414,.661,.246);
        roundedPanel(g,.778,.006,.314,deskPad,.028,top+.004,.131,.024);
        roundedPanel(g,.28,.017,.153,MAT.metal,.038,top+.009,-.151,.027);
        box(g,.041,.19,.032,lampMetal,.038,.867,-.182);
        const monitor=new T.Group();monitor.position.set(.038,1.094,-.177);
        monitor.rotation.x=-.052;g.add(monitor);
        const casework=new T.Group();casework.rotation.x=Math.PI/2;monitor.add(casework);
        roundedPanel(casework,.69,.035,.405,MAT.dark,0,0,0,.024);
        box(monitor,.652,.359,.004,MAT.screen,0,.006,.02);
        const display=new T.Mesh(new T.PlaneGeometry(.648,.355),desktopWallpaper);
        display.position.set(0,.006,.0225);monitor.add(display);
        box(monitor,.008,.002,.002,MAT.blue,.302,-.183,.019);
        const keys=new T.Group();keys.position.set(-.026,top+.010,.115);g.add(keys);
        roundedPanel(keys,.402,.012,.142,MAT.dark,0,.006,0,.012);
        const caps=new T.InstancedMesh(new T.BoxGeometry(.023,.006,.019),MAT.enamel,45);
        let index=0;
        for(let row=0;row<4;row++)for(let col=0;col<(row===3?6:13);col++){
          const space=row===3&&col===2, x=row<3 ? -.173+col*.028 : [-.169,-.138,-.039,.062,.104,.149][col];
          const matrix=new T.Matrix4().makeScale(space?5.6:1,1,1);
          matrix.setPosition(x,.014,-.045+row*.028);caps.setMatrixAt(index++,matrix);
        }
        keys.add(caps);
        cushion(g,.058,.031,.091,MAT.enamel,.269,top+.022,.135,.58);
        // Task light and a closed notebook flank the working area.
        cyl(g,.082,.086,.019,lampMetal,-.587,top+.010,-.178,28);
        cyl(g,.009,.012,.275,lampMetal,-.587,top+.149,-.178,16);
        box(g,.12,.013,.014,lampMetal,-.532,1.034,-.178);
        const hood=cyl(g,.036,.079,.090,deskPad,-.471,1.007,-.16,28);
        hood.rotation.x=-.28;
        roundedPanel(g,.157,.018,.216,headFabric,.563,top+.009,.018,.009);
        if(!cfg.furniture.some(item=>item.key==="chair")){
          const seat=guestDeskChair();seat.rotation.y=Math.PI-.08;seat.position.set(.04,0,.49);g.add(seat);
        }
        return g; },
      bookshelf: () => { const g = new T.Group();
        for(const x of [-.615,.615])box(g,.045,1.87,.333,MAT.walnut,x,.935,0);
        box(g,1.19,1.84,.018,shelfBacking,0,.94,-.157);
        for(let level=0;level<=4;level++){
          const y=.074+level*.44;
          roundedPanel(g,1.25,.032,.337,MAT.walnut,0,y,0,.009);
          if(level===4)break;
          const start=level%2 ? .13 : -.53;
          let left=start;
          for(let j=0;j<(level%2 ? 4 : 6);j++){
            const w=.052+.009*((j+level)%4), h=.244+.028*((j*2+level)%5);
            const spine=bookSpines[(j+level)%bookSpines.length];
            box(g,w-.007,h-.006,.187,guestCotton,left+w/2,y+.016+h/2,-.012);
            box(g,w,h,.017,spine,left+w/2,y+.016+h/2,.085);
            box(g,w*.63,.009,.002,MAT.cream,left+w/2,y+h-.037,.095);
            left+=w+.003;
          }
        }
        if(cfg.room==="bedroom")guestBook=createGuestBook(T,g,{box,cloth:bookSpines[1],wood:MAT.walnut,metal:lampMetal});
        return g; },
      rug: () => { const g = new T.Group();
        if(cfg.room==="bathroom"){
          roundedPanel(g,1.28,.014,.58,bathTextile,0,.008,0,.034);
          return g;
        }
        const m = MAT.bedding.clone(); m.color.set(0x886b5f);
        const o = new T.Mesh(new T.PlaneGeometry(1.6, 1.0), m);
        o.rotation.x = -Math.PI / 2; o.position.y = 0.03; o.receiveShadow = true; g.add(o);
        return g; },
      plant: () => {
        const g = new T.Group();
        const profile = [[.001,.012],[.135,.012],[.148,.024],[.193,.307],
          [.201,.316],[.201,.338],[.186,.344],[.178,.330],[.174,.295]];
        const pot = new T.Mesh(new T.LatheGeometry(profile.map(([r,y]) => new T.Vector2(r,y)),40), potClay);
        pot.castShadow = pot.receiveShadow = true;
        g.add(pot);
        cyl(g,.174,.17,.019,MAT.soil,0,.300,0,36);

        // Leaves unfurl from one crown. Each petiole meets the midrib at the blade base.
        const verts = [], colours = [], indices = [];
        for (let i=0; i<13; i++) {
          const angle=i*2.39996, inner=i>=8;
          const radial=new T.Vector3(Math.cos(angle),0,Math.sin(angle));
          const across=new T.Vector3(-radial.z,0,radial.x);
          const origin=radial.clone().multiplyScalar(.025+.009*(i%3));
          origin.y=.305;
          const base=radial.clone().multiplyScalar(inner?.075:.14+.018*(i%3));
          base.y=(inner?.64:.52)+.028*(i%4);
          const stem=new T.QuadraticBezierCurve3(origin,
            new T.Vector3(origin.x,base.y-.09,origin.z),base);
          const stalk=new T.Mesh(new T.TubeGeometry(stem,7,.005,5,false), plantStem);
          stalk.castShadow=true; g.add(stalk);
          const first=verts.length/3, length=(inner?.18:.25)+.023*(i%3);
          const green=new T.Color([0x416c3a,0x567a42,0x365f3e,0x66894b][i%4]);
          for(let row=0;row<=10;row++){
            const t=row/10, arch=Math.sin(Math.PI*t);
            const halfWidth=.001+(.052+.009*(i%3))*Math.pow(arch,.82);
            const mid=base.clone().addScaledVector(radial,length*t)
              .addScaledVector(across,.027*t*t*(i%2?1:-1));
            mid.y+=(inner?.21:.035)*t+.104*arch-.064*t*t;
            for(const side of [-1,-.05,0,.05,1]){
              const pt=mid.clone().addScaledVector(across,side*halfWidth);
              pt.y+=halfWidth*(.34*side*side+.18*side*Math.sin(angle+t));
              verts.push(pt.x,pt.y,pt.z);
              const shade=green.clone().multiplyScalar(side===0?1.55:side<0?.87:1.04);
              colours.push(shade.r,shade.g,shade.b);
            }
            if(row)for(let k=0;k<4;k++){
              const a=first+(row-1)*5+k;
              indices.push(a,a+1,a+5,a+1,a+6,a+5);
            }
          }
        }
        const geo=new T.BufferGeometry();
        geo.setAttribute("position",new T.Float32BufferAttribute(verts,3));
        geo.setAttribute("color",new T.Float32BufferAttribute(colours,3));
        geo.setIndex(indices); geo.computeVertexNormals();
        const blades=new T.Mesh(geo,plantLeaf);
        blades.castShadow=blades.receiveShadow=true; g.add(blades);
        return g;
      },
      stove: () => { const g = new T.Group();
        box(g,.84,.095,.56,MAT.walnut,0,.0475,0);
        roundedPanel(g,.907,.731,.62,joinery,0,.456,0,.025);
        roundedPanel(g,.918,.046,.684,workstone,0,.832,0,.018);
        roundedPanel(g,.784,.020,.547,hobIron,0,.865,0,.030);
        for(const x of [-.202,.202])for(const z of [-.134,.134]){
          const r=x<0?.098:.079;
          cyl(g,r,r,.017,MAT.dark,x,.883,z);
          cyl(g,r*.68,r*.68,.010,hobIron,x,.896,z);
          for(let k=0;k<4;k++){
            const a=k*Math.PI/2;
            box(g,.019,.024,.063,hobIron,x+Math.sin(a)*r,.904,z+Math.cos(a)*r).rotation.y=a;
          }
        }
        const pan=new T.Group();pan.name="stove-stockpot";pan.position.set(.202,.916,-.134);g.add(pan);
        turned(pan,[[.001,0],[.096,0],[.116,.027],[.122,.117],[.126,.123],[.123,.132],[.116,.129],[.109,.031],[.093,.010],[.001,.010]],
          potGlaze,0,0,0);
        const lid=new T.Group();lid.name="stockpot-lid";pan.add(lid);
        turned(lid,[[.001,0],[.125,0],[.128,.007],[.089,.025],[.023,.036],[.001,.036]],
          potGlaze,0,.134,0);
        cyl(lid,.025,.013,.021,lampMetal,0,.177,0);
        for(const sign of [-1,1])bentTube(pan,[[sign*.115,.101,-.041],[sign*.161,.103,-.031],
          [sign*.161,.103,.031],[sign*.115,.101,.041]],.008,hobIron);
        box(g,.757,.443,.033,hobIron,0,.387,.333);
        box(g,.684,.312,.008,MAT.screen,0,.377,.354);
        box(g,.622,.022,.055,lampMetal,0,.605,.366);
        for(const x of [-.223,-.075,.075,.223]){
          const knob=cyl(g,.027,.030,.026,MAT.metal,x,.730,.330,24);knob.rotation.x=Math.PI/2;
        }
        return g; },
      fridge: () => { const g = new T.Group();
        roundedPanel(g,.771,.086,.623,hobIron,0,.043,0,.048);
        roundedPanel(g,.815,.604,.638,MAT.cream,0,.379,-.025,.054);
        box(g,.80,1.10,.047,MAT.cream,0,1.22,-.31);
        for(const x of [-.385,.385])box(g,.043,1.095,.61,MAT.cream,x,1.22,-.017);
        for(const y of [.692,1.745])roundedPanel(g,.807,.055,.63,MAT.cream,0,y,-.019,.017);
        for(const y of [.98,1.24,1.50])roundedPanel(g,.727,.024,.49,workstone,0,y,-.015,.012);
        const hinge=new T.Group();hinge.name="upper-hinge";hinge.position.set(.39,0,.312);g.add(hinge);
        const upper=new T.Group();upper.position.set(-.39,0,-.312);hinge.add(upper);
        for(const [y,h] of [[.371,.555],[1.201,1.063]]){
          const leaf=y<.5?g:upper;
          roundedPanel(leaf,.793,h,.093,joinery,0,y,.312,.044);
          const handleY=y+(y<.5?.113:-.327);
          for(const x of [-.288,-.094])box(leaf,.017,.019,.038,lampMetal,x,handleY,.380);
          box(leaf,.218,.017,.023,lampMetal,-.191,handleY,.405);
        }
        // Pockets sit between the cabinet shelves with the door shut.
        function pocket(y){
          const bin=new T.Group();upper.add(bin);bin.position.set(.018,y,.200);
          roundedPanel(bin,.55,.017,.138,MAT.enamel,0,-.0085,0,.008);
          for(const x of [-.266,.266])roundedPanel(bin,.018,.064,.134,MAT.enamel,x,.026,0,.007);
          bentTube(bin,[[-.264,.042,.057],[-.264,.042,-.051],[-.251,.042,-.066],
            [.251,.042,-.066],[.264,.042,-.051],[.264,.042,.057]],.0045,lampMetal);
          return bin;
        }
        const jars=pocket(1.302), bottles=pocket(1.032);
        const glass=surface(0xdce8da,.20,{transparent:true,opacity:.44,depthWrite:false});
        glass.side=T.DoubleSide;
        for(const [x,h,cap] of [[.142,.151,joinery],[-.045,.110,lampMetal]]){
          const jar=new T.Group();jar.name="door-jar";jar.position.x=x;jars.add(jar);
          turned(jar,[[.001,0],[.030,0],[.036,.008],[.036,h-.029],[.027,h-.018],
            [.026,h-.005],[.022,h-.005],[.022,h-.020],[.032,h-.032],[.032,.009],[.001,.009]],glass,0,0,0);
          cyl(jar,.029,.028,.015,cap,0,h,0,24);
        }
        const milkSlot=new T.Group();milkSlot.name="door-milk";bottles.add(milkSlot);
        milkSlot.position.x=.125;
        const diffuser=new T.MeshStandardMaterial({color:0xe6e8de,roughness:.42,emissive:0xfff3da,emissiveIntensity:0});
        roundedPanel(g,.287,.024,.056,joinery,0,1.709,.147,.009);
        roundedPanel(g,.265,.013,.046,diffuser,0,1.695,.148,.006);
        const lamp=new T.SpotLight(0xfff4db,0,1.32,1.05,.67,1.4);
        lamp.position.set(0,1.682,.148);lamp.target.position.set(0,.91,-.07);
        g.add(lamp,lamp.target);
        // Kitchen owns the state and disposal of these per-fridge resources.
        g.userData.fridgeParts={hinge,lamp,diffuser,glass,milkSlot,jars:jars.children.filter(o=>o.name==="door-jar")};
        for(let i=0;i<5;i++)box(g,.33,.005,.007,MAT.dark,0,.023+.013*i,.313);
        return g; },
      sink: () => { const g = new T.Group();
        if(cfg.room==="kitchen"){kitchenBase(g,1.24,true);return g;}
        return bathroom.build("sink",g,bathGlass); },
      bathtub: () => bathroom.build("bathtub",new T.Group(),bathGlass),
      toilet: () => {
        const g = new T.Group();
        ceramicShell(g, [[.005,.133,.205,-.025],[.022,.143,.213,-.025],
          [.09,.122,.182,-.045],[.18,.115,.172,-.045],[.245,.153,.22,.015],
          [.325,.196,.292,.055],[.398,.211,.311,.068],[.424,.208,.305,.068],
          [.432,.185,.275,.066],[.403,.161,.245,.07],[.285,.086,.13,.036],[.263,0,0]]);
        roundedPanel(g,.37,.40,.145,bathPorcelain,0,.565,-.238,.059);
        roundedPanel(g,.38,.026,.158,bathPorcelain,0,.773,-.238,.061);
        for(const x of [-.026,.021])
          cyl(g,.021,.021,.006,MAT.metal,x,.790,-.238,20);
        // Rubber bumpers leave a fine shadow line beneath the closed seat and lid.
        for(const x of [-.115,.115]){
          cyl(g,.019,.019,.013,MAT.dark,x,.433,.19);
          box(g,.043,.027,.066,MAT.metal,x,.439,-.16);
        }
        const seat = new T.Mesh(new T.SphereGeometry(1,40,12),bathPorcelain);
        seat.position.set(0,.448,.066);seat.castShadow=seat.receiveShadow=true;g.add(seat);
        seat.scale.set(.211,.018,.305);
        const lid = new T.Mesh(new T.SphereGeometry(1,48,16),bathPorcelain);
        lid.scale.set(.215,.023,.314); lid.position.set(0,.48,.061);
        lid.castShadow=lid.receiveShadow=true; g.add(lid);
        return g;
      },
      washer: () => {
        const g = new T.Group();
        roundedPanel(g,.706,.796,.624,MAT.enamel,0,.412,0,.03);
        roundedPanel(g,.749,.041,.70,bathStone,0,.848,.002,.024);
        for(const x of [-.35,.35])box(g,.024,.83,.65,MAT.walnut,x,.415,-.008);
        box(g,.64,.105,.016,MAT.enamel,0,.727,.318);
        box(g,.156,.012,.02,MAT.metal,-.209,.736,.33);
        const dial=cyl(g,.036,.036,.024,MAT.metal,.04,.731,.336,32);
        dial.rotation.x=Math.PI/2;
        box(g,.135,.041,.012,MAT.screen,.221,.732,.331);
        const porthole=cyl(g,.217,.217,.025,MAT.cavity,0,.385,.322,48);
        porthole.rotation.x=Math.PI/2;
        const ring=new T.Mesh(new T.TorusGeometry(.22,.018,10,48),MAT.metal);
        ring.position.set(0,.385,.345);g.add(ring);
        const glass=new T.Mesh(new T.SphereGeometry(1,40,16),MAT.screen);
        glass.scale.set(.19,.19,.024);glass.position.set(0,.385,.343);g.add(glass);
        return g;
      },
      lamp: () => { const g = new T.Group();
        cyl(g, 0.2, 0.2, 0.04, MAT.dark, 0, 0.02, 0);
        cyl(g, 0.02, 0.02, 1.6, MAT.gold, 0, 0.8, 0);
        const shade = new T.Mesh(new T.CylinderGeometry(0.36, 0.24, 0.45, 16, 1, true), MAT.shade);
        shade.position.y = 1.7; shade.castShadow = true; g.add(shade);
        ball(g, 0.12, MAT.lamp, 0, 1.6, 0);
        return g; },
      petbed: () => {
        const g = new T.Group();
        const pets = (cfg?.pets || []).slice(0, 3).filter(pet => supportedPets.has(pet?.species));
        if (pets.length) {
          placePetHabitats(g, pets);
          return g;
        }
        const ring = new T.Mesh(new T.TorusGeometry(0.45, 0.14, 10, 20), MAT.linen);
        ring.rotation.x = Math.PI / 2; ring.position.y = 0.16; g.add(ring);
        cyl(g, 0.4, 0.4, 0.08, MAT.cream, 0, 0.06, 0);
        return g; },
      shelf: () => { const g = new T.Group();
        if(cfg.room==="kitchen"){
          for(const y of [1.57,2.00]){
            roundedPanel(g,.454,.030,.204,MAT.walnut,0,y,.099,.015);
            for(const x of [-.170,.170]){
              box(g,.022,.14,.019,lampMetal,x,y-.076,.012);
              box(g,.022,.014,.151,lampMetal,x,y-.024,.083);
            }
          }
          for(const [x,h,m] of [[-.142,.145,MAT.cream],[-.010,.184,joinery],[.123,.123,potGlaze]]){
            turned(g,[[.001,0],[.046,0],[.053,.012],[.053,h-.018],[.043,h],[.001,h]],m,x,1.585,.098);
            cyl(g,.046,.045,.011,MAT.walnut,x,1.591+h,.098);
          }
          for(let i=0;i<3;i++)turned(g,[[.001,0],[.056,0],[.082,.027],[.083,.033],[.077,.033],[.001,.008]],
            MAT.cream,-.100,2.015+i*.015,.106);
          return g;
        }
        if(cfg.room === "bathroom"){
          roundedPanel(g,.88,.048,.50,MAT.walnut,0,.69,0,.027);
          roundedPanel(g,.82,.035,.43,MAT.walnut,0,.27,0,.022);
          for(const x of [-.39,.39])for(const z of [-.19,.19])
            cyl(g,.018,.023,.68,MAT.walnut,x,.34,z);
          for(let i=0;i<3;i++)
            cushion(g,.43,.056,.29,i===1?MAT.bedding:bathTextile,-.08,.315+i*.048,.017);
          return g;
        }
        // Real side panels and a recessed back let each board cast onto the tier below.
        for (const x of [-.43, .43]) box(g, .04, 1.6, .3, MAT.walnut, x, .8, 0);
        box(g, .82, 1.52, .018, shelfBacking, 0, .80, -.14);
        for (const y of [.065, .52, 1.02, 1.575])
          box(g, .82, .045, .285, MAT.walnut, 0, y, .008);
        return g; },
      clock: () => { const g = new T.Group();
        const dial=new T.Group();dial.position.y=1.90;g.add(dial);
        const casing=cyl(dial,.30,.287,.06,MAT.walnut,0,0,0,64);
        casing.rotation.x=Math.PI/2;
        const face=new T.Mesh(new T.CircleGeometry(.269,64),clockFace);
        face.position.z=.031;face.receiveShadow=true;dial.add(face);
        const bezel=new T.Mesh(new T.TorusGeometry(.276,.010,10,64),MAT.gold);
        bezel.position.z=.034;dial.add(bezel);
        // The hands share an axle but sit at separate depths over the printed dial.
        for(const [angle,length,width,z] of [[-Math.PI/3,.135,.018,.046],[Math.PI/3.75,.197,.011,.056]]){
          const hand=new T.Group();hand.rotation.z=-angle;dial.add(hand);
          box(hand,width,length,.006,MAT.dark,0,length/2-.019,z);
        }
        const pin=cyl(dial,.013,.013,.012,MAT.gold,0,0,.065);
        pin.rotation.x=Math.PI/2;
        return g; },
      painting: () => { const g = new T.Group();
        box(g, 0.9, 0.65, 0.05, MAT.gold, 0, 1.9, 0);
        box(g, 0.80, 0.55, 0.02, artPrint, 0, 1.9, 0.04);
        return g; },
      mirror: () => { const g = new T.Group();
        const bath=cfg.room==="bathroom";
        framedMirror(g,bath ? .75 : .70,bath ? 1.02 : 1.30,bath ? 1.69 : 1.70,0,bath);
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
    const speakerCone = surface(0x50443b, .90, finish("fabric", .0015));
    const hornBrass = new T.MeshStandardMaterial({color:0xb88c50,metalness:.66,roughness:.39,side:T.DoubleSide});
    const speakerRubber = surface(0x292728, .86);
    const deckPaint = surface(0x484d43, .52, {metalness:.20,...finish("enamel", .001)});
    // Grooves, track breaks and the offset label mark share a single rotating surface.
    function recordFace() {
      const disc=document.createElement("canvas");
      disc.width=disc.height=512;
      const ctx=disc.getContext("2d");
      ctx.translate(256,256);
      ctx.fillStyle="#26252a";ctx.fillRect(-256,-256,512,512);
      for(let r=76;r<253;r+=2){
        ctx.beginPath();ctx.arc(0,0,r,0,Math.PI*2);
        ctx.strokeStyle=(r%38<5)?"#17181c":(r%8<4?"#34353a":"#2d2d33");
        ctx.lineWidth=.9;ctx.stroke();
      }
      ctx.beginPath();ctx.arc(0,0,74,0,Math.PI*2);ctx.fillStyle="#bf7452";ctx.fill();
      ctx.beginPath();ctx.arc(0,0,67,.08*Math.PI,.88*Math.PI);ctx.lineWidth=3;ctx.strokeStyle="#edcf96";ctx.stroke();
      ctx.fillStyle="#f0d8a7";ctx.beginPath();ctx.arc(-3,-34,10,0,Math.PI*2);ctx.fill();
      ctx.fillRect(-20,29,40,2);ctx.fillRect(-11,34,22,1.5);
      const map=new T.CanvasTexture(disc);map.colorSpace=T.SRGBColorSpace;
      map.anisotropy=Math.min(4,renderer.capabilities.getMaxAnisotropy());
      return surface(0xffffff,.36,{map,metalness:.17});
    }
    const vinylFace=recordFace();
    let turntable=null;
    FB.speaker = () => {
      const g=new T.Group();
      // A common wooden cabinet carries the amplifier and the isolated motor deck.
      for(const x of [-.192,.192])for(const z of [-.146,.146]){
        const foot=cyl(g,.034,.023,.107,MAT.walnut,x,.055,z,20);
        foot.rotation.z=-Math.sign(x)*.10;
      }
      roundedPanel(g,.518,.478,.399,MAT.walnut,0,.344,0,.023);
      roundedPanel(g,.502,.014,.387,speakerRubber,0,.589,0,.016);
      roundedPanel(g,.537,.040,.418,MAT.walnut,0,.614,0,.021);
      roundedPanel(g,.505,.006,.391,deckPaint,0,.635,0,.018);
      box(g,.466,.350,.014,MAT.cavity,0,.305,.201);
      // Visible recessed bass and treble cones, with a rolled surround and dust cap.
      for(const [x,y,r] of [[-.060,.306,.124],[.123,.364,.047]]){
        const profile=[[0,.010],[.15,.018],[.31,.014],[.37,.002],[.78,.018],[.86,.025],[.93,.030],[1,.020]];
        const cone=new T.Mesh(new T.LatheGeometry(profile.reverse().map(([radius,z])=>new T.Vector2(r*radius,z)),48),speakerCone);
        cone.rotation.x=Math.PI/2;cone.position.set(x,y,.208);cone.receiveShadow=true;g.add(cone);
        const surround=new T.Mesh(new T.TorusGeometry(r,.007,8,48),speakerRubber);
        surround.position.set(x,y,.229);g.add(surround);
      }
      const port=cyl(g,.024,.024,.006,speakerRubber,.124,.231,.212,28);
      port.rotation.x=Math.PI/2;
      box(g,.467,.064,.014,deckPaint,0,.526,.202);
      for(const [x,r] of [[-.18,.018],[.171,.025]]){
        const dial=cyl(g,r,r,.019,lampMetal,x,.526,.221,32);dial.rotation.x=Math.PI/2;
        const mark=box(g,.002,r*.53,.002,MAT.cavity,x,.526+r*.48,.231);
        dial.userData.cueRecord=mark.userData.cueRecord=x>0;
      }
      const pilot=cyl(g,.006,.006,.004,MAT.gold,-.138,.526,.213,16);pilot.rotation.x=Math.PI/2;

      const rotor=new T.Group();rotor.name="record-platter";rotor.position.set(-.054,.639,0);g.add(rotor);
      cyl(rotor,.161,.159,.012,MAT.metal,0,.006,0,80);
      cyl(rotor,.157,.157,.005,speakerRubber,0,.014,0,80);
      const face=new T.Mesh(new T.CircleGeometry(.153,96),vinylFace);
      face.rotation.x=-Math.PI/2;face.position.y=.018;face.receiveShadow=true;rotor.add(face);
      cyl(rotor,.003,.003,.009,MAT.metal,0,.022,0,16);

      cyl(g,.027,.032,.028,lampMetal,.168,.653,-.116,32);
      const pivot=new T.Group();pivot.name="tonearm-bearing";pivot.position.set(.168,.671,-.116);g.add(pivot);
      const arm=new T.Group();pivot.add(arm);
      bentTube(arm,[[0,.008,-.044],[0,.008,0],[0,.008,.094],[-.010,.008,.145],[-.024,.008,.173]],.0045,MAT.metal);
      const weight=cyl(arm,.016,.016,.035,speakerRubber,0,.008,-.035,28);weight.rotation.x=Math.PI/2;
      box(arm,.020,.012,.032,lampMetal,-.024,.006,.179);
      box(arm,.010,.011,.016,speakerRubber,-.024,-.004,.187);
      cyl(arm,.0013,.0005,.007,MAT.metal,-.024,-.010,.190,8);
      cyl(g,.008,.010,.027,MAT.metal,.162,.653,.005,16);
      box(g,.029,.006,.012,speakerRubber,.162,.669,.005);
      // The acoustic horn rises from the rear corner before flaring over the deck.
      const throat=new T.CatmullRomCurve3([
        new T.Vector3(-.215,.65,-.15),new T.Vector3(-.223,.81,-.17),
        new T.Vector3(-.184,.94,-.152),new T.Vector3(-.115,1.02,-.08),
        new T.Vector3(-.025,1.085,.039)
      ]);
      const ribs=48,rings=24,hornVertices=[],hornIndices=[],rim=[];
      const frames=throat.computeFrenetFrames(rings,false);
      for(let i=0;i<=rings;i++){
        const t=i/rings,center=throat.getPointAt(t);
        for(let j=0;j<ribs;j++){
          const a=j/ribs*Math.PI*2;
          const radius=(.018+.022*t+.175*t**3.6)*(1+.042*t*t*Math.cos(8*a));
          const point=center.clone().addScaledVector(frames.normals[i],radius*Math.cos(a))
            .addScaledVector(frames.binormals[i],radius*Math.sin(a));
          hornVertices.push(point.x,point.y,point.z);
          if(i===rings)rim.push(point);
          if(i<rings){
            const n=i*ribs+j,k=i*ribs+(j+1)%ribs;
            hornIndices.push(n,k,k+ribs,n,k+ribs,n+ribs);
          }
        }
      }
      const shell=new T.BufferGeometry();
      shell.setAttribute("position",new T.Float32BufferAttribute(hornVertices,3));
      shell.setIndex(hornIndices);shell.computeVertexNormals();
      const bell=new T.Mesh(shell,hornBrass);
      bell.name="gramophone-horn";bell.castShadow=bell.receiveShadow=true;g.add(bell);
      const lip=new T.Mesh(new T.TubeGeometry(new T.CatmullRomCurve3(rim,true),96,.0035,6,true),MAT.gold);
      g.add(lip);
      cyl(g,.029,.034,.022,lampMetal,-.215,.648,-.15,24);
      turntable={rotor,pivot,arm,playing:false,armed:false,attempt:0,cue:0,speed:0,last:0};
      return g;
    };

    // Resume the audio device inside the tap. Only the stylus contact starts a source.
    let recordContext=null, recordBuffer=null, recordLoad=null, loadNumber=0;
    let recordSource=null, recordOffset=0, recordStarted=0;
    function loadRecord() {
      if(recordBuffer)return Promise.resolve(recordBuffer);
      if(recordLoad)return recordLoad.promise;
      const id=++loadNumber;
      let resolve,reject;
      const promise=new Promise((ok,failed)=>{resolve=ok;reject=failed;});
      recordLoad={id,promise,resolve,reject,chunks:[]};
      send("record:load:"+id);
      return promise;
    }
    window.roomRecordData=async (id,chunk,last)=>{
      const job=recordLoad;
      if(!job || job.id!==id)return;
      try{
        if(chunk===null)throw new Error("record unavailable");
        job.chunks.push(chunk);
        if(!last)return;
        const bytes=Uint8Array.from(atob(job.chunks.join("")),c=>c.charCodeAt(0));
        job.chunks.length=0;
        recordBuffer=await recordContext.decodeAudioData(bytes.buffer);
        job.resolve(recordBuffer);
      }catch(error){job.reject(error);}
      if(recordLoad===job)recordLoad=null;
    };
    function liftNeedle(park=false) {
      if(turntable){
        turntable.playing=false;
        turntable.armed=false;
        ++turntable.attempt;
        if(park){
          turntable.cue=turntable.speed=0;
          turntable.arm.rotation.x=turntable.pivot.rotation.y=0;
        }
      }
      if(recordSource){
        recordOffset=(recordOffset+recordContext.currentTime-recordStarted)%recordBuffer.duration;
        recordSource.stop();recordSource.disconnect();recordSource=null;
        roomAudio.record(false);
      }
    }
    function recordError() {
      liftNeedle();
      if(focusKey==="speaker")$("result").textContent=cfg.recordAudioError;
      invalidate();
    }
    async function cueRecord(deck) {
      if(deck.playing){liftNeedle();invalidate();return;}
      deck.playing=true;deck.armed=false;deck.last=performance.now();
      const attempt=++deck.attempt;
      invalidate();
      let timer,job;
      try{
        if(!recordContext){
          recordContext=new (window.AudioContext || window.webkitAudioContext)();
          recordContext.onstatechange=()=>{
            if(recordContext.state!=="running" && recordSource){liftNeedle(true);invalidate();}
          };
        }
        const resume=recordContext.resume();
        const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>reject(new Error("record timed out")),12000);});
        const track=loadRecord();
        job=recordLoad;
        await Promise.race([Promise.all([resume,track]),timeout]);
        if(turntable!==deck || deck.attempt!==attempt)return;
        deck.armed=true;
        invalidate();
      }catch(_){
        if(turntable===deck && deck.attempt===attempt){
          if(job && recordLoad===job)recordLoad=null;
          recordError();
        }
      }finally{clearTimeout(timer);}
    }
    function soundNeedle() {
      if(recordSource)return;
      if(recordContext.state!=="running"){recordError();return;}
      try{
        const source=recordContext.createBufferSource();
        source.buffer=recordBuffer;source.loop=true;source.connect(recordContext.destination);
        recordStarted=recordContext.currentTime;
        source.start(recordStarted,recordOffset);
        recordSource=source;
        roomAudio.record(true);
        completeFixture("speaker");
      }catch(_){recordError();}
    }
    function moveRecord(dt) {
      const deck=turntable;
      if(!deck)return false;
      if(!deck.playing && deck.speed===0 && deck.cue===0)return false;
      const target=deck.playing?(deck.armed?1:.78):0;
      if(cfg?.still){
        deck.cue=target;deck.speed=0;
      }else{
        const direction=deck.playing?1:-1;
        deck.speed=T.MathUtils.clamp(deck.speed+direction*dt*1.7,0,1);
        deck.cue=T.MathUtils.clamp(deck.cue+direction*dt,0,deck.playing?target:1);
        deck.rotor.rotation.y-=dt*deck.speed*(2*Math.PI*33.333/60);
      }
      const sweep=T.MathUtils.smoothstep(deck.cue,.14,.85);
      deck.pivot.rotation.y=-.35*sweep;
      // Lift before swinging across the record, then lower the stylus onto its outer grooves.
      deck.arm.rotation.x=-.115*Math.sin(Math.PI*deck.cue);
      if(deck.playing && deck.armed && deck.cue===1)soundNeedle();
      return !cfg?.still && (deck.playing || deck.speed>0 || deck.cue>0);
    }
    FB.game = () => { const g = new T.Group();
      roundedPanel(g,.405,.058,.264,MAT.dark,0,.029,0,.039);
      roundedPanel(g,.415,.064,.270,MAT.cream,0,.074,0,.044);
      roundedPanel(g,.343,.011,.202,MAT.enamel,0,.109,-.004,.033);
      // Cartridge in a recessed slot, rear ventilation, and physical power key.
      roundedPanel(g,.215,.012,.042,MAT.cavity,-.028,.116,.019,.011);
      const socket=new T.Group();socket.name="cartridge-slot";socket.position.set(-.028,.118,.019);g.add(socket);
      for(let i=0;i<6;i++) box(g,.077,.002,.004,MAT.cavity,.069,.116,-.078+i*.007);
      cyl(g,.014,.014,.009,MAT.gold,-.14,.118,.063);
      box(g,.030,.005,.003,MAT.blue,.137,.079,.136);
      const pad=new T.Group();pad.position.set(.295,.022,.099);pad.rotation.y=-.24;g.add(pad);
      cushion(pad,.197,.036,.101,MAT.dark,0,0,0,.42);
      for(const sign of [-1,1]){
        const grip=cushion(pad,.052,.036,.088,MAT.dark,sign*.069,-.002,.030,.55);
        grip.rotation.y=sign*.27;
      }
      box(pad,.043,.009,.012,MAT.cream,-.054,.018,-.004);
      box(pad,.012,.010,.039,MAT.cream,-.054,.019,-.004);
      for(const [x,z,m] of [[.054,-.016,MAT.gold],[.071,0,MAT.blue]]){
        cyl(pad,.009,.009,.008,m,x,.021,z);
      }
      for(const x of [-.015,.008])box(pad,.013,.006,.006,MAT.metal,x,.020,.008);
      return g; };
    FB.armchair = () => {
      const g=new T.Group();
      for(const sign of [-1,1]){
        const x=sign*.357;
        timberPost(g,[sign*.392,0,.362],[x,.59,.239],.029,.020);
        timberPost(g,[sign*.386,0,-.363],[x,.56,-.223],.030,.022);
        timberPost(g,[x,.28,-.21],[x,.857,-.332],.023,.032);
        const rail=roundedPanel(g,.068,.055,.665,MAT.walnut,x,.584,.018,.03);
        rail.rotation.x=-.052;
        roundedPanel(g,.042,.084,.598,MAT.walnut,x,.278,-.002,.018);
      }
      for(const z of [-.239,.222])
        roundedPanel(g,.736,.076,.045,MAT.walnut,0,.292,z,.017);
      const seat=tailoredPad(g,.662,.147,.634,oatCloth,0,.385,.046,.019);
      seat.rotation.x=-.07;
      const back=tailoredPad(g,.664,.15,.53,oatCloth,0,.651,-.234,.034);
      back.rotation.x=Math.PI/2-.22;
      const lumbar=tailoredPad(g,.466,.115,.178,mossCloth,0,.491,-.087,.016);
      lumbar.rotation.x=Math.PI/2-.26;
      return g;
    };
    FB.side = () => { const g = new T.Group();
      cyl(g, 0.34, 0.34, 0.06, MAT.walnut, 0, 0.5, 0);
      cyl(g, 0.04, 0.04, 0.48, MAT.walnut, 0, 0.26, 0);
      cyl(g, 0.26, 0.26, 0.04, MAT.walnut, 0, 0.03, 0);
      return g; };
    FB.tablelamp = () => { const g = new T.Group();
      cyl(g, 0.14, 0.14, 0.03, MAT.gold, 0, 0.02, 0);
      cyl(g, 0.02, 0.02, 0.38, MAT.gold, 0, 0.21, 0);
      const sh = new T.Mesh(new T.CylinderGeometry(0.2, 0.13, 0.24, 14, 1, true), MAT.shade);
      sh.position.y = 0.52; sh.castShadow = true; g.add(sh);
      ball(g, 0.07, MAT.lamp, 0, 0.46, 0);
      return g; };
    FB.nightstand = () => { const g = new T.Group();
      for(const x of [-.21,.21])for(const z of [-.17,.17])cyl(g,.022,.017,.143,MAT.walnut,x,.072,z,16);
      for(const x of [-.235,.235])box(g,.034,.394,.42,MAT.walnut,x,.33,0);
      box(g,.452,.35,.016,MAT.walnut,0,.337,-.203);
      roundedPanel(g,.505,.033,.438,MAT.walnut,0,.154,0,.022);
      roundedPanel(g,.530,.037,.455,MAT.walnut,0,.530,0,.028);
      box(g,.447,.126,.374,MAT.walnut,0,.450,-.003);
      box(g,.444,.123,.028,headFabric,0,.45,.19);
      box(g,.092,.014,.028,lampMetal,0,.449,.214);
      roundedPanel(g,.19,.025,.126,deskPad,-.045,.184,.018,.008);
      const dish=new T.Mesh(new T.LatheGeometry([[.001,0],[.055,0],[.082,.021],[.081,.026],
        [.073,.024],[.048,.009],[.001,.009]].map(([r,y])=>new T.Vector2(r,y)),32),MAT.cream);
      dish.position.set(.102,.550,.051);g.add(dish);
      return g; };
    FB.vanity = () => { const g = new T.Group();
      if (cfg.room === "bathroom") {
        return bathroom.build("vanity",g,bathGlass);
      } else {
        box(g, 1.1, 0.1, 0.5, MAT.walnut, 0, 0.75, 0);
        for (const x of [-0.48, 0.48]) box(g, 0.06, 0.72, 0.45, MAT.walnut, x, 0.38, 0);
        if(!cfg.furniture.some(item=>item.key==="mirror")){
          framedMirror(g,.8,.65,1.25,-.15);
        }
      }
      return g; };
    FB.cabinet = () => { const g = new T.Group();
      if(cfg.room==="kitchen"){
        kitchenBase(g,1.24,!cfg.furniture.some(item=>item.key==="sink"));
        return g;
      }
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
    const kitchen=createKitchen(T,{box,cyl,ball,turned,MAT,animateView,send,invalidate,
      result:message=>{$("result").textContent=message;}});
    window.roomKitchenResult=kitchen.response;
    FB.micro = () => { const g = new T.Group();
      roundedPanel(g,.532,.020,.368,hobIron,0,.010,0,.025);
      for(const y of [.035,.313])roundedPanel(g,.548,.028,.387,MAT.cream,0,y,0,.018);
      for(const x of [-.260,.259])box(g,.026,.26,.361,MAT.cream,x,.174,0);
      box(g,.512,.252,.018,MAT.dark,0,.174,-.170);
      cyl(g,.115,.116,.008,MAT.metal,-.044,.057,0,40).name="microwave-platter";
      box(g,.089,.267,.366,MAT.cream,.217,.174,.002);
      for(const x of [-.251,.145])box(g,.026,.257,.016,hobIron,x,.174,.187);
      for(const y of [.058,.289])box(g,.393,.022,.016,hobIron,-.052,y,.187);
      box(g,.372,.208,.005,applianceGlass,-.052,.174,.191);
      box(g,.014,.151,.033,MAT.metal,.144,.174,.21);
      const keys=new T.Mesh(new T.PlaneGeometry(.038,.150),microwaveMarkings);
      keys.position.set(.217,.202,.188);g.add(keys);
      const dial=cyl(g,.020,.022,.017,lampMetal,.217,.083,.193,22);dial.rotation.x=Math.PI/2;
      return g; };
    FB.shower = () => bathroom.build("shower",new T.Group(),bathGlass);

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
        armchair:[.17,-.19,-.92], side:[-0.345,-0.1,0], tablelamp:[-0.345,-0.1,0],
        speaker:[-.175,-.39,.20], game:[-.050,-.080,0], plant:[-0.42,0.34,0], petbed:[.145,.17,Math.PI/2],
        shelf:[0.29,-0.4,0], lamp:[0.425,-0.11,0], cabinet:[0.3,0.36,0],
        // Wall centre-lines. The fourth value lifts each model to its mounting height.
        painting:[-.024,-.5,0,.25], clock:[.17,-.5,0,.81], mirror:[-.5,-.43,Math.PI/2,-.12]
      },
      bedroom: {
        bed:[.025,-.304,0], nightstand:[-.153,-.411,0], wardrobe:[.344,-.429,0],
        desk:[-.318,-.415,0], chair:[-.312,-.333,Math.PI-.08], bookshelf:[-.464,-.085,Math.PI/2],
        rug:[.025,-.028,0], vanity:[-.45,.180,Math.PI/2], cabinet:[.392,-.195,-Math.PI/2],
        plant:[-.381,.407,0], lamp:[-.36,-.205,0],
        painting:[.033,-.5,0,.045], clock:[-.092,-.5,0,.40], mirror:[-.5,.180,Math.PI/2,-.04]
      },
      kitchen: {
        stove:[-.012,-.418,0], fridge:[.121,-.417,0], table:[.035,.052,-.065],
        chair:[.172,.068,-1.68], sink:[-.327,-.418,0], micro:[-.158,-.418,0],
        cabinet:[-.327,-.418,0], shelf:[-.115,-.487,0], bin:[-.448,-.273,.20],
        plant:[-.424,.144,0], rug:[.073,.057,-.065],
        painting:[-.5,-.099,Math.PI/2,.12], clock:[.131,-.5,0,.55]
      },
      bathroom: {
        bathtub:[.179,.06,-.24], shower:[.325,-.366,0], sink:[-.36,-.416,0],
        vanity:[-.035,-.416,0], toilet:[-.42,-.027,1.47], washer:[-.192,-.416,0],
        shelf:[.137,-.419,0], bin:[-.442,.115,0], rug:[-.075,-.20,0], cabinet:[.08,.39,Math.PI],
        plant:[.137,-.419,0], mirror:[-.035,-.5,0,-.035], painting:[.137,-.5,0,.13]
      },
    };
    function placeFurniture(rc, roomId, petOnly = false) {
      const { w, d } = rc;
      const items = (cfg && cfg.furniture) || [];
      const table = LAYOUT[roomId] || {};
      let wallSeq = 0; // 挂墙件横向错位，避免重叠
      for (const f of items) {
        const key = f.key || "";
        if (petOnly && key !== "petbed") continue;
        // The pet furniture owns its table, divider and floor shadows as one removable unit.
        const parent = roomId === "living" && key === "petbed" ? new T.Group() : roomGroup;
        if (parent !== roomGroup) roomGroup.add(parent);
        const make = FB[key] || FB._fallback;
        const g = make();
        const wallMount = key === "painting" || key === "clock" || key === "mirror";
        const pos = table[key];
        let px, pz, rot, wallLift = 0;
        if (wallMount && pos) {
          // Seat the back of the frame against the inner face of the 12 cm wall.
          rot = pos[2];
          const offset = .06 + (key === "clock" ? .03 : .025);
          px = pos[0] * w + Math.sin(rot) * offset;
          pz = pos[1] * d + Math.cos(rot) * offset;
          wallLift = pos[3] ?? 0;
        } else if (wallMount) {
          px = .18 * w;
          pz = -d / 2 + .10;
          rot = 0;
          wallLift = .22;
        } else if (pos) {
          px = pos[0] * w; pz = pos[1] * d; rot = pos[2];
        } else {
          // 未列入布局表的家具：靠北墙依次排开，不堆在中心
          px = (-0.3 + (wallSeq++ % 4) * 0.2) * w;
          pz = -d / 2 + 0.45;
          rot = 0;
        }
        if(roomId==="kitchen" && key==="cabinet" && items.some(item=>item.key==="sink")){
          px=-w/2+.42;pz=-.63;rot=Math.PI/2;
        }
        g.rotation.y = rot;
        g.position.set(px, wallMount ? wallLift : 0.03, pz);
        const benchPlant = roomId==="bathroom" && key==="plant" && items.some(item=>item.key==="shelf");
        if(benchPlant){
          g.scale.setScalar(.76);
          g.position.y=.03+.714;
          contact(parent,px,pz,.40,.38,.48,g.position.y+.002);
        }
        if(roomId==="living" && key==="petbed"){
          const stand=g.getObjectByName("terrariumTable");
          if(stand){
            const wallX=.61, thickness=.105;
            const length=2.80, end=d/2, z=end-length/2, height=.75;
            // Local +Z faces east after rotation. Keep two centimetres at the back.
            const back=stand.position.z + stand.userData.backEdge;
            px=wallX+thickness/2+.02-back;
            pz=z+stand.position.x;
            g.position.set(px,.03,pz);
            const divider=new T.Group();
            divider.name="entry-half-wall";parent.add(divider);
            box(divider,thickness,height,length,MAT.plaster,wallX,height/2,z);
            box(divider,.13,.036,length+.02,MAT.walnut,wallX,height+.018,z);
            // The short return meets the open front boundary on the cutaway side.
            box(divider,.47,height,thickness,MAT.plaster,wallX-.2875,height/2,end-thickness/2);
            box(divider,.48,.036,.13,MAT.walnut,wallX-.295,height+.018,end-thickness/2);
            box(divider,.012,.090,length,skirting,wallX+thickness/2+.006,.06,z);
          }
        }
        parent.add(g);
        if(roomId==="kitchen" && key==="micro"){
          const counter=new T.Group();counter.name="prep-counter";
          counter.position.set(px,.03,pz);parent.add(counter);
          kitchenBase(counter,1.10,false);
          g.position.set(px-.209,.884,pz-.072);
          roundedPanel(counter,.357,.022,.265,MAT.walnut,.274,.866,.104,.026);
        }
        const gameOnCoffee = roomId==="living" && key==="game" && items.some(item=>item.key==="coffee");
        if(gameOnCoffee) g.position.y=.03+.4785;
        if(key==="tablelamp") g.position.y=.53; // 桌面台灯落在边几几面（2026-11-30 重叠核对）
        if (!wallMount && !(roomId==="kitchen" && key==="shelf") && !benchPlant && !gameOnCoffee && !g.userData.petHabitatLayout &&
            key !== "tablelamp" && key !== "micro" && key !== "rug") {
          const bounds = new T.Box3().setFromObject(g);
          const size = bounds.getSize(new T.Vector3());
          const centre = bounds.getCenter(new T.Vector3());
          contact(parent, centre.x, centre.z, size.x + .26, size.z + .22, .60);
        }
        g.userData.key = key;
        g.userData.name = f.name || key;
        g.userData.action = f.action || null;

        furnitureMeshes.push(g);
      }
    }

    let viewOverride=null;
    let viewVersion = 0, lookYaw = 0, viewMoving = false;
    const upright = new T.Vector3(0,1,0);
    function animateView(to,ms=650,done) {
      const version = ++viewVersion;
      const rc=ROOM_CFG[cfg?.room] || ROOM_CFG.living;
      const from=viewOverride || rc, fromLook=lookYaw;
      if(document.body.classList.contains("still")) { lookYaw=0; viewMoving=false; viewOverride=to; updateView(); invalidate(); done?.(); return; }
      viewMoving=true;
      const t0=performance.now();
      const step=now=>{
        if (version !== viewVersion) return;
        const k=Math.min(1,(now-t0)/ms), e=1-Math.pow(1-k,3);
        lookYaw=fromLook*(1-e);
        viewMoving=k<1;
        viewOverride={
          focus:from.focus.map((v,i)=>v+(to.focus[i]-v)*e),
          dist:from.dist+(to.dist-from.dist)*e,
          yaw:from.yaw+Math.atan2(Math.sin(to.yaw-from.yaw),Math.cos(to.yaw-from.yaw))*e,
          pitch:from.pitch+(to.pitch-from.pitch)*e,
        };
        updateView(); invalidate();
        if(k<1) requestAnimationFrame(step);else done?.();
      };
      requestAnimationFrame(step);
    }
    function resetView() {
      ++viewVersion;
      viewMoving=false;
      if(!viewOverride && !lookYaw) return;
      lookYaw=0;
      viewOverride=null; updateView(); invalidate();
    }
    function updateView() {
      const rc=ROOM_CFG[cfg?.room] || ROOM_CFG.living;
      const pose=(cartridgePicker.aligned && cartridgePicker.tvPose()) || viewOverride || rc;
      const focus=new T.Vector3(...pose.focus);
      const {yaw,pitch}=pose;
      const distance=pose.dist*(camera.aspect<.6?1.12:1);
      camera.position.set(
        focus.x+Math.sin(yaw)*Math.cos(pitch)*distance,
        focus.y+Math.sin(pitch)*distance,
        focus.z+Math.cos(yaw)*Math.cos(pitch)*distance
      );
      camera.lookAt(focus);
      if(lookYaw)camera.rotateOnWorldAxis(upright,lookYaw);
    }

    function resize() {
      const w = canvas.clientWidth || window.innerWidth;
      const h = canvas.clientHeight || window.innerHeight;
      if (canvas.width !== Math.floor(w * renderer.getPixelRatio()) ||
          canvas.height !== Math.floor(h * renderer.getPixelRatio())) {
        renderer.setSize(w, h, false);
        camera.aspect = w / Math.max(1, h);
        camera.fov = camera.aspect < 0.7 ? (ROOM_CFG[cfg?.room] || ROOM_CFG.living).fov : 46;
        camera.updateProjectionMatrix();
        if(focusedPet && !returning){++viewVersion;viewMoving=false;viewOverride=petPose(focusedPet.home);}
        updateView();
        invalidate();
      }
    }

    const cartridgePicker=createCartridgePicker({T,scene,camera,renderer,canvas,MAT,box,roundedPanel,
      send,invalidate,animateView,still:()=>!!cfg?.still,
      focus:()=>{focusKey="game-cartridges";$("hint").hidden=true;$("result").textContent="";},
      restore:()=>{$("hint").hidden=false;overview();},
      error:message=>{$("result").textContent=message;}
    });
    window.roomCartridges=(id,games,message)=>cartridgePicker.catalog(id,games,message);
    window.roomCartridgeExit=()=>cartridgePicker.cancel();
    window.roomCartridgeReturned=id=>cartridgePicker.returned(id);
    let weatherFrame=0;
    let pending = false;
    function invalidate() {
      if (pending || paused) return;
      pending = true;
      requestAnimationFrame(() => {
        pending = false;
        if (paused) return;
        resize();
        const now=performance.now();
        const drifting=weatherGlass?.tick(now,cfg?.still);
        if((gardenSky.tick(now,cfg?.still)||drifting) && !weatherFrame)
          weatherFrame=setTimeout(()=>{weatherFrame=0;invalidate();},50);
        const petMoving=petModels.tick(now,!!cfg?.still);
        if(petModels.homes.size && !cfg?.still && !idlePetTimer && !petMoving){
          idlePetTimer=setTimeout(()=>{idlePetTimer=0;invalidate();},focusedPet?65:155);
        }
        const turning=guestBook?.tick(now);
        const opening=kitchen.tick(now);
        const flowing=bathroom.tick(now);
        const spinning=turntable && moveRecord(Math.min(.05,(now-turntable.last)/1000));
        if(turntable)turntable.last=now;
        renderMirrors();
        if(!cartridgePicker.render())renderer.render(scene,camera);
        projectHotspots();if(petMoving || turning || opening || flowing || spinning)invalidate();
      });
    }

    const gardenSky=gardenWeather(Object.values(windowViews));
    function applyDaylight(state) {
      gardenSky.apply(state.climate);
      weatherGlass?.apply(state.climate);
      roomAudio.weather(state.climate);
      const {light,night}=state, lamps=1-light;
      scene.environment=windowEnvironment(night);
      tintDaylight(hemi.color,0xb2c7e7,0xe0ebf2,0xf4c8af,state);
      tintDaylight(hemi.groundColor,0x90715b,0x9b8470,0xb28c75,state);
      hemi.intensity=.32+.39*light;sun.intensity=.075+2.95*light*(1-state.climate.shade);
      floorBounce.intensity=1.85*light;
      tintDaylight(sun.color,0xa6bedc,0xffe2ba,0xffb478,state);
      for(const view of Object.values(windowViews))
        tintDaylight(view.color,0x485d7e,0xdce5d5,state.morning?0xffd6ab:0xf5b09f,state);
      for(const {light:fixture,power} of fixtureLights){
        fixture.visible=lamps>.01;fixture.intensity=power*lamps;
      }
      litShade.emissiveIntensity=1.3*lamps;MAT.lamp.emissiveIntensity=0;
      tintDaylight(scene.background,0x25282b,0xc8ba9e,0xbf9386,state);
      invalidate();
    }
    watchHouseDaylight(applyDaylight);

    window.roomPetAsset = petModels.receive;
    function replacePetFurniture(rc) {
      const i = furnitureMeshes.findIndex(o => o.userData.key === "petbed");
      if (i < 0) return;
      const zone = furnitureMeshes.splice(i,1)[0].parent;
      const nextPets = cfg.pets || [];
      for (const [id,h] of petModels.homes) {
        if (nextPets.some(p => p.id === id && p.species === h.pet.species)) {
          h.home.removeFromParent();
        } else {
          h.rig.skin.skeleton.dispose();
          petModels.homes.delete(id);
          if (petRequest?.h === h) petRequest = null;
        }
      }
      zone.removeFromParent();
      disposeRoomMeshes(zone);
      placeFurniture(rc, "living", true);
      if (focusKey === "petbed") {
        if (focusedPet && petModels.homes.get(focusedPet.pet.id) === focusedPet) {
          animateView(petPose(focusedPet.home));
        } else overview();
      }
      renderer.shadowMap.needsUpdate = true;
    }
    function refreshRoom(previous, petsMoved) {
      const changed = key => JSON.stringify(previous[key]) !== JSON.stringify(cfg[key]);
      if (petsMoved) replacePetFurniture(ROOM_CFG.living);
      if (cfg.room === "kitchen") kitchen.updateConfig(cfg);
      if (petsMoved || ["pets","furniture","labels","townDoorLabel","petCareLabels"].some(changed)) {
        const metadata = new Map(cfg.furniture.map(f => [f.key,f]));
        for (const object of furnitureMeshes) {
          const f = metadata.get(object.userData.key);
          object.userData.name = f.name || f.key;
          object.userData.action = f.action || null;
        }
        for (const p of cfg.pets || []) {
          const h = petModels.homes.get(p.id);
          if (h) h.pet = p;
        }
        hotspots.length = 0;
        $("hotspots").replaceChildren();
        addHotspots();
      }
      if (window.RoomKeys?.isOpen() && (changed("rooms") || changed("pickerTitle"))) {
        hideRoomPicker(); showRoomPicker();
      }
      invalidate();
    }
    let configurationVersion = 0;
    window.roomConfigure = async (json) => {
      const version = ++configurationVersion;
      try {
        const next = typeof json === "string" ? JSON.parse(json) : json;
        const upcoming = next || {};
        const previous = cfg;
        const firstRoom = !previous;
        const changedRoom = !firstRoom && previous.room !== upcoming.room;
        const sameKeys = previous?.furniture?.length === upcoming.furniture?.length &&
          (upcoming.furniture || []).every((f,i) => f.key === previous?.furniture?.[i].key);
        const keepRoom = !firstRoom && !changedRoom && sameKeys;
        const petLayout = config => (config?.pets || []).map(p => [p.id,p.species]);
        const petsMoved = upcoming.room === "living" &&
          JSON.stringify(petLayout(previous)) !== JSON.stringify(petLayout(upcoming));
        if ((!keepRoom || petsMoved) && (upcoming.room || "living") === "living" &&
            upcoming.furniture?.some(item => item?.key === "petbed")) {
          await petModels.prepare((upcoming.pets || []).slice(0, 3).map(pet => pet?.species));
        }
        if (version !== configurationVersion) return;
        const petToRestore = !changedRoom && !returning ? focusedPet?.pet.id : null;
        const resumeExit = !changedRoom && (returning || petToRestore != null) && !!viewOverride;
        cfg = upcoming;
        roomAudio.enable(cfg.ambientSound!==false);
        roomAudio.room(cfg.room || "living");
        $("hint").textContent = cfg.hint || "";
        document.body.classList.toggle("still", !!cfg.still);
        if (keepRoom) {
          refreshRoom(previous, petsMoved);
          return;
        }
        hideRoomPicker();
        const roomId = cfg.room || "living";
        if (!windowViews[roomId]?.map) throw new Error("Room window texture is not ready");
        const rc = ROOM_CFG[roomId] || ROOM_CFG.living;
        clear();
        buildShell(rc, windowViews[roomId] ? roomId : "living");
        placeFurniture(rc, roomId);
        if(roomId==="kitchen")kitchen.setup(cfg,furnitureMeshes);
        addHotspots();

        camera.fov=camera.aspect<.7?rc.fov:46;
        camera.updateProjectionMatrix();
        applyDaylight(houseDaylight());
        const pet = petModels.homes.get(petToRestore);
        if (pet) {
          focusedPet = pet;
          focusKey = "petbed";
          viewOverride = petPose(pet.home);
          send("focus:in");
        } else if (resumeExit) overview();
        else resetView();
        if(cfg.restoreKeys && (firstRoom || changedRoom))showRoomPicker();
        updateView();
        renderer.shadowMap.needsUpdate = true;
        document.body.style.opacity="";
        if(changedRoom && !cfg.still)document.body.animate([{opacity:.08},{opacity:1}],{duration:300,easing:"ease-out"});
        invalidate();
      } catch (e) { if (version === configurationVersion) { console.error(e); send("failed"); } }
    };

    window.roomSetWindowTexture = (roomId) => {
      const name = "window-" + roomId + ".webp";
      if (!windowViews[roomId] || windowViews[roomId].map || !window.lifeRoomTextures?.[name]) return;
      windowViews[roomId].map = loadMap(name, true);
    };

    window.roomPause = (v) => {
      paused = !!v;
      roomAudio.pause(paused);
      if(paused){liftNeedle(true);kitchen.suspend();}else invalidate();
    };

    // 交互：点击家具 / 返回
    canvas.addEventListener("pointerdown",e=>{
      if(!e.isPrimary)return;
      tapStart={x:e.clientX,y:e.clientY,look:lookYaw,dragged:false,card:cartridgePicker.cardAt(e.clientX,e.clientY)};
      canvas.setPointerCapture(e.pointerId);
    });
    canvas.addEventListener("pointermove",e=>{
      if(cartridgePicker.active){cartridgePicker.drag(tapStart,e);return;}
      if(!e.isPrimary || !tapStart || returning || pendingKey || viewMoving)return;
      const dx=e.clientX-tapStart.x,dy=e.clientY-tapStart.y;
      if(!tapStart.dragged && Math.hypot(dx,dy)<=9)return;
      tapStart.dragged=true;
      lookYaw=T.MathUtils.clamp(tapStart.look+dx/canvas.clientWidth*.95,-1.0,1.0);
      updateView();invalidate();
    });
    canvas.addEventListener("pointercancel",()=>{tapStart=null;cartridgePicker.stopDrag();});
    function hideRoomPicker() {
      window.RoomKeys?.close();
    }

    // 「选择房间」钥匙盘：与主场景共用同一份（assets/room_keys/room_keys.js），
    // 房间列表与标题由宿主下发；挑中哪间就 send("room:<id>")，由 Flutter 走 3D 热换
    // （「主卧」那格不是小家的房，宿主收到后退回主场景）。
    function showRoomPicker() {
      const rooms = cfg?.rooms || [];
      const current = cfg?.room || "living";
      if (!rooms.length || window.RoomKeys?.isOpen()) return;
      send("focus:in");
      window.RoomKeys.open({
        rooms,
        current,
        title: cfg?.pickerTitle, exitMotion:!cfg?.still, onClose:()=>send("focus:out"),
        onPick: (id) => {
          send("focus:out");
          if(id===current)return;
          if(cfg.still){send("room:"+id);return;}
          returning=true;
          const fade=document.body.animate([{opacity:1},{opacity:.08}],{duration:190,easing:"ease-in"});
          fade.onfinish=()=>{document.body.style.opacity=".08";send("room:"+id);};
        },
      });
    }

    // 点空白：有房间列表就唤出选择浮层，否则沿用「离开」（独立入口 ?room= 的旧语义）
    function tapBlank() {
      if (returning) return;
      if(cartridgePicker.active){cartridgePicker.cancel();return;}
      if (focusKey) overview();
      else if ((cfg?.rooms || []).length) showRoomPicker();
      else send("back");
    }

    canvas.addEventListener("pointerup",e=>{
      if(!e.isPrimary)return;
      const start=tapStart;tapStart=null;
      if(!start)return;
      if(cartridgePicker.active){cartridgePicker.pointer(start,e);return;}
      if(start.dragged || Math.hypot(e.clientX-start.x,e.clientY-start.y)>9)return;
      const rect=canvas.getBoundingClientRect();
      pointer.set((e.clientX-rect.left)/rect.width*2-1,1-(e.clientY-rect.top)/rect.height*2);
      ray.setFromCamera(pointer,camera);
      if (returning) return;
      const operable=({object})=>{
        for(let n=object;n;n=n.parent){
          if(focusKey){
            if(n.userData.bathControl || n.userData.ingredient || n.userData.diningPlate || n.userData.kitchenCard)return n;
            if(n===turntable?.rotor || n===turntable?.pivot || n.userData.cueRecord || n===guestBook?.root)return n;
          }
          if(n===townDoor)return n;
          if(furnitureMeshes.includes(n)){
            if(!focusKey)return (n.userData.action||["game","petbed"].includes(n.userData.key)) && n;
            return n.userData.key===focusKey && !["speaker","bookshelf","stove","micro","table","chair","fridge","bathtub","vanity","sink","shower"].includes(focusKey) && n;
          }
        }
      };
      const front=housePick.nearby(ray,[roomGroup],canvas,camera,e.clientX,e.clientY,operable,e.pointerType);
      let owner = front?.object;
      while (owner && !furnitureMeshes.includes(owner)) owner=owner.parent;
      const selected = owner?.userData.key;
      // Dining from the chair exposes the physical recipe card on the table.
      const hit = !focusKey || selected===focusKey ||
        (cfg.room==="kitchen" && focusKey==="chair" && selected==="table" && front && operable(front))
        ? front : null;
      if(pendingKey && !(focusKey==="speaker" && turntable?.playing)){
        if(cfg.room==="bathroom" && pendingKey===focusKey && hit)bathroom.pick(hit.object,true);
        return;
      }
      if(cfg?.room==="kitchen" && kitchen.picked(hit))return;
      if(hit && focusKey && bathroom.pick(hit.object))return;
      if (hit && housePick.belongs(hit.object,townDoor)) send("town-door");
      else if (hit && owner) {
        const object=owner;
        if(focusKey==="speaker" && turntable && !hit.object.userData.cueRecord &&
          !housePick.belongs(hit.object,turntable.rotor) && !housePick.belongs(hit.object,turntable.pivot))return;
        if(object.userData.key==="petbed" && petModels.homes.size){
          let h=null,action=null;
          for(let n=hit.object;n && n!==object;n=n.parent){
            if(n.userData.petCare)action=n.userData.petCare;
            if(n.userData.petId!=null){h=petModels.homes.get(n.userData.petId);break;}
          }
          if(h && h===focusedPet && action)petCare(h,action);
          else if(h)selectObject(object,false,h);
          return;
        }
        if(object.userData.key==="bookshelf" && guestBook){
          let part=hit.object;
          while(part && part!==guestBook.root)part=part.parent;
          if(part || !focusKey)selectObject(object,!!part);
        }else selectObject(object);
      }
      else if(cfg?.tapBlankToLeave)tapBlank();
    });
    window.addEventListener("keydown",e=>{
      if(cartridgePicker.key(e))return;
      if(e.key!=="Escape")return;
      if(window.RoomKeys?.isOpen())return;  // 钥匙盘自己收（捕获阶段先处理）
      if(cfg?.tapBlankToLeave)tapBlank();
    });
    window.roomFocusBack=()=>{
      if(window.RoomKeys?.isOpen())window.RoomKeys.dismiss();
      else if(focusKey||returning)tapBlank();
    };
    window.addEventListener("resize", () => { resize(); updateView(); });
    document.addEventListener("visibilitychange",()=>{if(document.hidden){liftNeedle(true);kitchen.suspend();}else invalidate();});
    window.addEventListener("pagehide",()=>liftNeedle(true));

    send("ready");
  } catch (e) { send("failed"); }
})();
