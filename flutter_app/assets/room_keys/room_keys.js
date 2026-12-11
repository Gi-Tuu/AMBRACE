/* 房间钥匙盘（3D 建模版）—— 主场景（window_home）与小家（life_room3d）共用的「选择房间」入口。
 *
 * 2026-12-10 统一：原来两处各有一套（主场景是深色胶囊列表、小家是门卡格子），后来合到这一个组件；
 * 木托盘内嵌织物衬底，各房间有自己的匙柄、齿口与系绳名牌。
 *
 * 用法：
 *   RoomKeys.open({ rooms:[{id,name}], current, title, onPick(id), onClose() })
 *   RoomKeys.close() / RoomKeys.isOpen()
 *
 * 自己开一个透明 WebGL 画布盖在场景上（不碰两个场景各自的相机与渲染循环），
 * 渲染器只建一次、反复复用；点盘子外或按 Esc 收起，点某枚钥匙先收起再回调 onPick。
 */
(function () {
  if (window.RoomKeys) return;

  // 遮罩只压暗、不做背景模糊：WebView 里 backdrop-filter 会把同层的 WebGL 画布一起卷进
  // 模糊管线，整只盘子跟着糊掉（2026-12-10 用户反馈「回到主卧后界面很模糊」）。
  const CSS = `
.rk-mask{position:fixed;inset:0;z-index:80;display:flex;align-items:center;justify-content:center;
  background:rgba(14,10,7,.74);animation:rk-fade .22s ease-out;}
.rk-stage{display:block;width:min(96vw,520px);height:min(70vh,calc(min(96vw,520px)*0.86));
  filter:drop-shadow(0 18px 26px rgba(0,0,0,.62));touch-action:none;}
.rk-a11y{position:absolute;width:1px;height:1px;margin:-1px;padding:0;overflow:hidden;
  clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap;border:0;}
@keyframes rk-fade{from{opacity:0}to{opacity:1}}
@media (prefers-reduced-motion:reduce){.rk-mask{animation:none}}
`;

  // 托盘尺寸（场景单位，够摆六把钥匙）
  const TRAY_W = 3.8;
  const TRAY_D = 2.65;
  const FLOOR_T = 0.08;
  const FLOOR_TOP = FLOOR_T / 2;
  // Each pose includes the tag so the leather ties do not cross neighbouring names.
  const LAYOUT = [
    [-1.34,-.47,.91, -1.23,-.93,.12], [-1.35,.44,1.96, -1.09,.91,-.13],
    [.04,-.55,1.13, .21,-.99,.09], [1.42,-.19,-2.58, 1.31,.25,-.19],
    [-.08,.09,.40, -.45,-.29,.25], [1.34,.84,-1.91, .71,.98,-.09],
  ];
  const WARDS = {
    living:  [3,1,2,0,3], kitchen: [2,0,3,1,2], bathroom: [3,2,0,2,1],
    bedroom: [1,3,1,0,3], master: [2,1,3,1,3], attic: [3,0,1,3,2],
  };

  let styleEl = null;
  let renderer = null;
  let canvas = null;
  let session = null;

  function ensureStyle() {
    if (styleEl && styleEl.isConnected) return;
    styleEl = document.createElement("style");
    styleEl.id = "room-keys-style";
    styleEl.textContent = CSS;
    document.head.appendChild(styleEl);
  }

  function ensureRenderer() {
    if (renderer) return renderer;
    canvas = document.createElement("canvas");
    canvas.className = "rk-stage";
    renderer = new THREE.WebGLRenderer({
      canvas,
      alpha: true,
      antialias: true,
      powerPreference: "low-power",
    });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFShadowMap;
    if (THREE.ACESFilmicToneMapping !== undefined) {
      renderer.toneMapping = THREE.ACESFilmicToneMapping;
      renderer.toneMappingExposure = 1.12;
    }
    return renderer;
  }

  function markColorSpace(texture) {
    if (THREE.SRGBColorSpace) texture.colorSpace = THREE.SRGBColorSpace;
    else if (THREE.sRGBEncoding) texture.encoding = THREE.sRGBEncoding;
    return texture;
  }

  // 深色胡桃木纹：底色渐变 + 细长木纹
  function woodTexture() {
    const c = document.createElement("canvas");
    c.width = 512;
    c.height = 512;
    const g = c.getContext("2d");
    const base = g.createLinearGradient(0, 0, 0, 512);
    base.addColorStop(0, "#6b4630");
    base.addColorStop(0.5, "#4c2f1d");
    base.addColorStop(1, "#37210f");
    g.fillStyle = base;
    g.fillRect(0, 0, 512, 512);
    for (let i = 0; i < 90; i++) {
      const y = (i * 37) % 512;
      g.fillStyle = i % 3 ? "rgba(0,0,0,.10)" : "rgba(255,214,170,.05)";
      g.fillRect(0, y, 512, 1 + (i % 4));
    }
    const t = new THREE.CanvasTexture(c);
    t.wrapS = t.wrapT = THREE.RepeatWrapping;
    return markColorSpace(t);
  }

  // 刻字木牌：浅木底 + 穿绳孔 + 阴刻房间名
  function tagTexture(text) {
    const c = document.createElement("canvas");
    c.width = 256;
    c.height = 160;
    const g = c.getContext("2d");
    const base = g.createLinearGradient(0, 0, 0, 160);
    base.addColorStop(0, "#e6c595");
    base.addColorStop(0.6, "#c99c66");
    base.addColorStop(1, "#ab7e4a");
    g.fillStyle = base;
    g.fillRect(0, 0, 256, 160);
    for (let i = 0; i < 26; i++) {
      g.fillStyle = i % 2 ? "rgba(90,58,28,.10)" : "rgba(255,240,214,.10)";
      g.fillRect(0, (i * 23) % 160, 256, 2);
    }
    g.strokeStyle = "rgba(94,63,34,.85)";
    g.lineWidth = 6;
    g.strokeRect(3, 3, 250, 154);
    g.font = '600 60px Georgia,"Noto Serif SC","Songti SC","Noto Sans CJK SC",serif';
    g.textAlign = "center";
    g.textBaseline = "middle";
    g.fillStyle = "rgba(255,240,210,.6)";
    g.fillText(text, 129, 84, 220);
    g.fillStyle = "#3b2412";
    g.fillText(text, 128, 83, 220);
    const t = new THREE.CanvasTexture(c);
    t.anisotropy = 4;
    return markColorSpace(t);
  }

  // 铜铭牌
  function plateTexture(text) {
    const c = document.createElement("canvas");
    c.width = 512;
    c.height = 112;
    const g = c.getContext("2d");
    const base = g.createLinearGradient(0, 0, 0, 112);
    base.addColorStop(0, "#f3d68f");
    base.addColorStop(1, "#b98a36");
    g.fillStyle = base;
    g.fillRect(0, 0, 512, 112);
    g.strokeStyle = "rgba(90,60,20,.7)";
    g.lineWidth = 5;
    g.strokeRect(8, 8, 496, 96);
    g.font = '600 58px Georgia,"Noto Serif SC","Songti SC","Noto Sans CJK SC",serif';
    g.textAlign = "center";
    g.textBaseline = "middle";
    g.fillStyle = "rgba(255,248,224,.6)";
    g.fillText(text, 257, 59);
    g.fillStyle = "#3a2610";
    g.fillText(text, 256, 58);
    const t = new THREE.CanvasTexture(c);
    t.anisotropy = 4;
    return markColorSpace(t);
  }

  // 发光光晕（径向渐变，叠加混合）
  function glowTexture() {
    const c = document.createElement("canvas");
    c.width = c.height = 128;
    const g = c.getContext("2d");
    const grad = g.createRadialGradient(64, 64, 4, 64, 64, 64);
    grad.addColorStop(0, "rgba(255,214,140,.95)");
    grad.addColorStop(0.45, "rgba(255,176,84,.35)");
    grad.addColorStop(1, "rgba(255,160,60,0)");
    g.fillStyle = grad;
    g.fillRect(0, 0, 128, 128);
    return markColorSpace(new THREE.CanvasTexture(c));
  }

  // 给金属一点可反射的环境：一张上亮下暗的渐变图过 PMREM，失败就不用
  function environmentFor(scene) {
    try {
      const c = document.createElement("canvas");
      c.width = 64;
      c.height = 32;
      const g = c.getContext("2d");
      const grad = g.createLinearGradient(0, 0, 0, 32);
      grad.addColorStop(0, "#fff3da");
      grad.addColorStop(0.5, "#8a6a48");
      grad.addColorStop(1, "#24170d");
      g.fillStyle = grad;
      g.fillRect(0, 0, 64, 32);
      const equirect = markColorSpace(new THREE.CanvasTexture(c));
      equirect.mapping = THREE.EquirectangularReflectionMapping;
      const pmrem = new THREE.PMREMGenerator(renderer);
      const target = pmrem.fromEquirectangular(equirect);
      scene.environment = target.texture;
      equirect.dispose();
      pmrem.dispose();
      return target;
    } catch (error) {
      console.warn("RoomKeys: 环境反射不可用，退回纯灯光", error);
      return null;
    }
  }

  function roundRect(w, d, radius, Path = THREE.Shape) {
    const p = new Path(), x = w / 2, z = d / 2;
    p.moveTo(-x + radius, -z);
    p.lineTo(x - radius,-z); p.quadraticCurveTo(x,-z,x,-z + radius);
    p.lineTo(x,z - radius); p.quadraticCurveTo(x,z,x - radius,z);
    p.lineTo(-x + radius,z); p.quadraticCurveTo(-x,z,-x,z - radius);
    p.lineTo(-x,-z + radius); p.quadraticCurveTo(-x,-z,-x + radius,-z);
    return p;
  }

  function casting(parent, shape, depth, bevel, material, x, y, z) {
    const geometry = new THREE.ExtrudeGeometry(shape, {
      depth, bevelEnabled: true, bevelThickness: bevel, bevelSize: bevel,
      bevelSegments: 2, curveSegments: 8, steps: 1,
    });
    geometry.rotateX(-Math.PI / 2);
    const part = new THREE.Mesh(geometry, material);
    part.position.set(x,y,z);
    part.castShadow = part.receiveShadow = true;
    parent.add(part);
    return part;
  }

  function buildTray(wood, brass) {
    const tray = new THREE.Group();
    tray.name = "lined-key-tray";
    casting(tray,roundRect(TRAY_W,TRAY_D,.19),FLOOR_T,.021,wood,0,-.074,0);
    const lip = roundRect(TRAY_W,TRAY_D,.19);
    lip.holes.push(roundRect(TRAY_W-.20,TRAY_D-.23,.126,THREE.Path));
    casting(tray,lip,.132,.024,wood,0,-.002,0);
    const inlay = roundRect(TRAY_W-.075,TRAY_D-.075,.155);
    inlay.holes.push(roundRect(TRAY_W-.101,TRAY_D-.101,.142,THREE.Path));
    casting(tray,inlay,.002,.0015,brass,0,.154,0);
    const felt = new THREE.MeshStandardMaterial({
      color: 0x435853, roughness: .98, ...sceneFinishes(THREE,"fabric",.002),
    });
    casting(tray,roundRect(TRAY_W-.21,TRAY_D-.24,.123),.026,.002,felt,0,.012,0);
    return tray;
  }

  function wornBrass(bumpScale) {
    return {
      ...sceneFinishes(THREE, "brushed", bumpScale),
      roughnessMap: sceneFinishes(THREE, "brassWear", 0).bumpMap,
    };
  }

  function buildKey(room, index) {
    const [x,z,angle,tx,tz,tilt] = LAYOUT[index % LAYOUT.length];
    const pattern = Object.keys(WARDS).indexOf(room.id);
    const style = pattern < 0 ? index % 6 : pattern;
    const brass = new THREE.MeshStandardMaterial({
      color: [0xab8857,0xa78965,0x998b78,0xb09265,0xad804e,0x93856f][style],
      metalness: .77, roughness: .46, ...wornBrass(.0025),
      emissive: 0xc88949, emissiveIntensity: 0,
    });
    const key = new THREE.Group();
    // Different pierced bows: oval, fluted, cushion-shaped or scalloped.
    const outline = new THREE.Shape(), hole = new THREE.Path();
    const lobes = [2,4,3,6,4,3][style], relief = [.034,.11,.14,.07,.18,.09][style];
    for (let i=0; i<=64; i++) {
      const a = i * Math.PI / 32;
      const swell = 1 + relief * Math.cos(lobes * a);
      const px = Math.cos(a) * .163 * swell, py = Math.sin(a) * .143 * swell;
      if (i) outline.lineTo(px,py); else outline.moveTo(px,py);
    }
    outline.closePath();
    hole.absellipse(0,0,.099,.077,0,2*Math.PI,true);
    outline.holes.push(hole);
    casting(key,outline,.032,.009,brass,0,-.016,0);
    const profile = [[.019,.116],[.037,.143],[.047,.154],[.047,.170],[.035,.181],
      [.043,.20],[.043,.21],[.027,.223],[.027,.567],[.035,.577],[.035,.593],
      [.026,.602],[.026,.753],[.019,.771],[0,.771]];
    const shaft = new THREE.Mesh(new THREE.LatheGeometry(profile.map(([r,h])=>new THREE.Vector2(r,h)),24),brass);
    shaft.rotation.x = Math.PI/2;
    shaft.castShadow = true;
    key.add(shaft);
    const bit = new THREE.Shape(), teeth = WARDS[room.id] || WARDS.living;
    bit.moveTo(.014,-.608);
    teeth.forEach((height,i) => {
      const end = .608 + .026*i, reach = .05 + height*.021;
      bit.lineTo(reach,-end); bit.lineTo(reach,-end-.026);
    });
    bit.lineTo(.014,-.738); bit.closePath();
    casting(key,bit,.022,.003,brass,0,-.011,0);
    key.position.set(x, FLOOR_TOP + .048, z);
    key.rotation.y = angle;

    const tagTop = new THREE.MeshStandardMaterial({
      map: tagTexture(room.name || room.id),
      roughness: 0.72,
      metalness: 0.02,
    });
    const tagSide = new THREE.MeshStandardMaterial({
      color: 0xa97c48,
      roughness: 0.8,
    });
    const tag = new THREE.Group();
    tag.name = "room-name-tag";
    tag.position.set(tx,FLOOR_TOP + .004,tz);
    tag.rotation.y = tilt;
    const holeX = x < tx ? -.317 : .317;
    const tagShape = roundRect(.79,.327,.054), eye = new THREE.Path();
    eye.absarc(holeX,0,.026,0,Math.PI*2,true);
    tagShape.holes.push(eye);
    casting(tag,tagShape,.025,.004,tagSide,0,0,0);
    const label = new THREE.Mesh(new THREE.PlaneGeometry(.599,.275),tagTop);
    label.rotation.x = -Math.PI/2; label.position.set(-Math.sign(holeX)*.060,.030,0);
    label.receiveShadow = true;
    tag.add(label);
    const eyelet = new THREE.Mesh(new THREE.TorusGeometry(.027,.006,8,20),brass);
    eyelet.rotation.x = Math.PI/2; eyelet.position.set(holeX,.030,0); tag.add(eyelet);
    // A closed leather loop runs through the tag eye and the pierced key bow.
    const cord = new THREE.MeshStandardMaterial({color:0x755238,roughness:.94});
    const V = THREE.Vector3;
    const eyeCenter = tag.localToWorld(new V(holeX,.03,0));
    const bowCenter = key.localToWorld(new V(0,0,-.045));
    const mid = eyeCenter.clone().lerp(bowCenter,.51);
    const pts = [eyeCenter.clone().add(new V(0,-.022,0)),
      eyeCenter.clone().add(new V(.023,.008,0)), mid.clone().add(new V(.035,-.014,.019)),
      bowCenter.clone().add(new V(.027,-.025,.003)), bowCenter.clone().add(new V(-.002,.012,0)),
      bowCenter.clone().add(new V(-.112,.018,.025)), mid.clone().add(new V(-.04,-.014,-.014)),
      eyeCenter.clone().add(new V(-.046,.012,.003))];
    const tie = new THREE.Mesh(new THREE.TubeGeometry(new THREE.CatmullRomCurve3(pts,true),40,.009,7,true),cord);
    tie.castShadow = true;
    const group = new THREE.Group();
    group.add(key,tag,tie);
    group.userData.id = room.id;
    return { group, brass };
  }

  function disposeScene(scene) {
    scene.traverse((obj) => {
      obj.geometry?.dispose?.();
      const mats = Array.isArray(obj.material)
        ? obj.material
        : obj.material
          ? [obj.material]
          : [];
      for (const m of mats) {
        m.map?.dispose?.();
        m.dispose?.();
      }
    });
  }

  function close() {
    if (!session) return;
    const s = session;
    session = null;
    s.exit?.cancel();cancelAnimationFrame(s.raf);
    window.removeEventListener("resize", s.onResize);
    if (canvas) {
      canvas.onpointermove = null;
      canvas.onpointerdown = null;
      canvas.onpointerup = null;
      canvas.onpointercancel = null;
      canvas.style.cursor = "default";
    }
    s.env?.dispose?.();
    disposeScene(s.scene);
    s.mask.remove();
  }

  function open(options) {
    const opts = options || {};
    const rooms = (opts.rooms || []).filter((r) => r && r.id);
    if (!rooms.length || typeof THREE === "undefined") return;
    close();
    ensureStyle();
    ensureRenderer();

    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(34, 1 / 0.82, 0.1, 40);
    const env = environmentFor(scene);

    scene.add(new THREE.HemisphereLight(0xfff1d6, 0x2a1c12, 0.75));
    const sun = new THREE.DirectionalLight(0xfff0d8, 1.9);
    sun.position.set(-2.4, 5, 2.2);
    sun.castShadow = true;
    sun.shadow.mapSize.set(1024, 1024);
    sun.shadow.camera.left = -2.6;
    sun.shadow.camera.right = 2.6;
    sun.shadow.camera.top = 2.2;
    sun.shadow.camera.bottom = -2.2;
    sun.shadow.camera.near = 1;
    sun.shadow.camera.far = 12;
    scene.add(sun);
    const back = new THREE.DirectionalLight(0xffd9a8, 0.5);
    back.position.set(3, 2.5, -3);
    scene.add(back);

    const wood = new THREE.MeshStandardMaterial({
      map: woodTexture(),
      roughness: 0.68,
      metalness: 0.04,
    });
    const plateBrass = new THREE.MeshStandardMaterial({
      color: 0xc9973b,
      metalness: 0.85,
      roughness: 0.70,
      ...wornBrass(.004),
    });
    scene.add(buildTray(wood, plateBrass));

    // 铜铭牌：平放在盘子前缘
    const plateTop = new THREE.MeshStandardMaterial({
      map: plateTexture(opts.title || ""),
      metalness: 0.55,
      roughness: 0.4,
    });
    const plate = new THREE.Mesh(
      new THREE.BoxGeometry(.94,.015,.131),
      [plateBrass, plateBrass, plateTop, plateBrass, plateBrass, plateBrass],
    );
    plate.position.set(0, .162, 1.245);
    plate.rotation.y = 0;
    plate.receiveShadow = true;
    scene.add(plate);

    const keys = rooms.map((room, i) => {
      const built = buildKey(room, i);
      scene.add(built.group);
      return { id: room.id, name: room.name, ...built };
    });

    // 当前所在房间：钥匙发光（自发光 + 一盏暖光 + 一圈光晕）
    const current = keys.find((k) => k.id === opts.current) || null;
    const glow = new THREE.PointLight(0xffc36b, 0, 2.4, 1.6);
    const halo = new THREE.Sprite(
      new THREE.SpriteMaterial({
        map: glowTexture(),
        blending: THREE.AdditiveBlending,
        depthWrite: false,
        transparent: true,
        opacity: 0,
      }),
    );
    halo.userData.passPointer=true;
    halo.scale.set(1.13, 1.13, 1);
    if (current) {
      const p = current.group.children[0].position;
      glow.position.set(p.x, p.y + 0.45, p.z);
      halo.position.set(p.x, p.y + 0.12, p.z);
      scene.add(glow, halo);
    }

    const mask = document.createElement("div");
    mask.className = "rk-mask";
    mask.appendChild(canvas);
    const a11y = document.createElement("div");
    a11y.className = "rk-a11y";
    for (const k of keys) {
      const b = document.createElement("button");
      b.type = "button";
      b.textContent = k.name;
      b.dataset.roomId = k.id;
      b.setAttribute("aria-label", [opts.title, k.name].filter(Boolean).join(" · "));
      b.onclick = (event) => {
        event.stopPropagation();
        pick(k.id);
      };
      a11y.appendChild(b);
    }
    mask.appendChild(a11y);
    function dismiss(after=opts.onClose){
      const s=session;if(!s||s.exit)return;
      const finish=()=>{if(session!==s)return;close();after?.();};
      if(!opts.exitMotion||reduceMotion||!mask.animate){finish();return;}
      s.exit=mask.animate([{opacity:1},{opacity:0}],{duration:250,easing:"ease-in",fill:"forwards"});
      canvas.animate([{transform:"translateY(0) scale(1)"},{transform:"translateY(7vh) scale(.92)"}],
        {duration:250,easing:"ease-in"});
      s.exit.onfinish=finish;
    }
    // A touch that opens the tray can still dispatch a click after pointerup.
    // Dismissing requires a fresh gesture that starts on this mask.
    let outsidePress = null;
    mask.onpointerdown = event => {
      if (event.isPrimary && event.target === mask) {
        outsidePress = { id: event.pointerId, x: event.clientX, y: event.clientY };
      }
    };
    mask.onpointerup = event => {
      if (!event.isPrimary) return;
      const start = outsidePress;
      outsidePress = null;
      if (event.target === mask && start?.id === event.pointerId &&
          Math.hypot(event.clientX - start.x, event.clientY - start.y) <= 9) dismiss();
    };
    mask.onpointercancel = () => { outsidePress = null; };
    document.body.appendChild(mask);

    const raycaster = new THREE.Raycaster();
    const pointer = new THREE.Vector2();
    let hover = null;
    let dirty = true;

    function hitAt(event) {
      const rect = canvas.getBoundingClientRect();
      pointer.set(
        ((event.clientX - rect.left) / rect.width) * 2 - 1,
        1 - ((event.clientY - rect.top) / rect.height) * 2,
      );
      raycaster.setFromCamera(pointer, camera);
      const keyOf=({object})=>{for(let n=object;n;n=n.parent)if(n.userData.id)return n;};
      let node=housePick.nearby(raycaster,[scene],canvas,camera,event.clientX,event.clientY,keyOf,event.pointerType)?.object;
      while (node && !node.userData.id) node = node.parent;
      return node?.userData.id ?? null;
    }

    function pick(id) {
      dismiss(()=>opts.onPick?.(id));
    }

    canvas.onpointermove = (event) => {
      const id = hitAt(event);
      if (id === hover) return;
      hover = id;
      canvas.style.cursor = id ? "pointer" : "default";
      dirty = true;
    };
    // 用 pointerdown/up 自己判一下轻点（不依赖 click 事件，WebView 里更稳）
    let press = null;
    canvas.onpointerdown = (event) => {
      if (event.isPrimary) press = { x: event.clientX, y: event.clientY, id: hitAt(event) };
    };
    canvas.onpointerup = (event) => {
      if (!event.isPrimary) return;
      const start = press;
      press = null;
      if (!start || Math.hypot(event.clientX - start.x, event.clientY - start.y) > 9) return;
      const id = hitAt(event);
      if (id !== start.id) return;
      if (id) pick(id); else dismiss();
    };
    canvas.onpointercancel = () => {
      press = null;
    };

    // 画布尺寸：量不到（页面刚回来、还没排好版）就先不设，下一帧再量；
    // 每帧顺手比一下 CSS 尺寸，变了就重设，免得画面被拉伸糊掉。
    let appliedW = 0;
    let appliedH = 0;
    let appliedRatio = 0;
    function resize() {
      const w = canvas.clientWidth;
      const h = canvas.clientHeight;
      if (w < 2 || h < 2) return false;
      const ratio = Math.min(window.devicePixelRatio || 1, 2);
      if (w === appliedW && h === appliedH && ratio === appliedRatio) return true;
      appliedW = w;
      appliedH = h;
      appliedRatio = ratio;
      renderer.setPixelRatio(ratio);
      renderer.setSize(w, h, false);
      camera.aspect = w / h;
      // 相机距离按盘子外廓取：俯视约 55°，保证整只盘子都在画面里
      const half = Math.tan((camera.fov * Math.PI) / 360);
      const needH = (TRAY_D * 0.9 + 0.5) * 1.12;
      const needW = (TRAY_W + 0.3) * 1.03;
      const dist = Math.max(
        needH / (2 * half),
        needW / (2 * half * camera.aspect),
      );
      const dir = new THREE.Vector3(0, 0.82, 0.57).normalize();
      camera.position.copy(dir.multiplyScalar(dist));
      camera.lookAt(0, 0.04, 0.06);
      camera.updateProjectionMatrix();
      dirty = true;
      return true;
    }

    const reduceMotion =
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false;
    function frame(now) {
      if (!session) return;
      if (canvas.clientWidth !== appliedW || canvas.clientHeight !== appliedH) {
        resize();
      }
      if (current) {
        const wave = reduceMotion ? 0.5 : 0.5 + 0.5 * Math.sin(now / 520);
        current.brass.emissiveIntensity = .46 + .23 * wave;
        glow.intensity = 1.12 + .65 * wave;
        halo.material.opacity = .32 + .15 * wave;
      }
      for (const k of keys) {
        if (k === current) continue;
        const want = k.id === hover ? 0.22 : 0;
        if (k.brass.emissiveIntensity !== want) k.brass.emissiveIntensity = want;
      }
      if (appliedW > 0 && !document.hidden && (dirty || (current && !reduceMotion))) {
        renderer.render(scene, camera);
        dirty = false;
      }
      session.raf = requestAnimationFrame(frame);
    }

    session = { mask, scene, raf: 0, env, onResize: resize, dismiss };
    window.addEventListener("resize", resize);
    resize();
    session.raf = requestAnimationFrame(frame);
  }

  // Esc 收起：捕获阶段先于各场景自己的 keydown 处理，避免一次按键触发两套逻辑。
  document.addEventListener(
    "keydown",
    (event) => {
      if (event.key !== "Escape" || !session) return;
      event.stopPropagation();
      session.dismiss();
    },
    true,
  );

  window.RoomKeys = {
    open,
    close,
    dismiss:()=>session?.dismiss(),isOpen: () => !!session,
  };
})();
