/* Living-room pet and habitat models. +Z faces the room. */
globalThis.createLifePetModels = function (T, contactShadow) {
  function group(parent, x = 0, y = 0, z = 0, yaw = 0) {
    const g = new T.Group();
    g.position.set(x, y, z);
    g.rotation.y = yaw;
    parent.add(g);
    return g;
  }
  // Hard points measured on each Blender furnishing, in glTF coordinates (Y up).
  const placements = {
    cat: [0, .132, 0, -.34],
    dog: [0, .155, .045, .20],
    rabbit: [.174, .062, .070, -.32],
    hamster: [-.006, .100, .140, .29],
    chinchilla: [.138, .754, .114, -.08],
    parrot: [.026, .955, 0, 0],
    snake: [.035, .117, .069, .22],
    gecko: [-.14, .136, -.067, -.24],
    turtle: [.187, .247, .106, .23],
    hedgehog: [.025, .090, .047, .45],
  };
  const loader = new globalThis.lifePetGltf.GLTFLoader();
  const assetChunks = new Map();
  const pendingAssets = new Map();
  const templates = new Map();
  const stockBodies = {
    cat: [.50, .56],
    dog: [.38, .57],
    hamster: [.205, .23],
    chinchilla: [.24, .29],
    snake: [.255, .27],
    gecko: [.295, .29],
    turtle: [.285, .225],
    hedgehog: [.257, .28],
    rabbit: [.42, .52],
    // The tail hangs below the feet. Match the claws to the rod instead of the bounds.
    parrot: [.22, .38, [0, -.743, .25]],
  };

  function decodeChunk(chunk) {
    const raw = atob(chunk);
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes;
  }

  function receive(key, chunk, complete) {
    if (pendingAssets.has(key) || templates.has(key)) return;
    const chunks = assetChunks.get(key) || [];
    chunks.push(decodeChunk(chunk));
    if (!complete) {
      assetChunks.set(key, chunks);
      return;
    }
    assetChunks.delete(key);
    const size = chunks.reduce((total, part) => total + part.length, 0);
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const part of chunks) {
      bytes.set(part, offset);
      offset += part.length;
    }
    pendingAssets.set(key, bytes.buffer);
  }

  // Habitat furniture is authored separately from the animals. Keep the
  // upstream animal materials and existing habitat maps intact.
  const finishes = [
    [/hedgehog sage running drum/, "enamel", .003],
    [/hedgehog running surface/, "grip", .003],
    [/ceramic|stoneware|dish/, "glaze", .002],
    [/cotton|canvas|linen|twill|cover|binding|piping|felt|padded/, "fabric", .005],
    [/metal/, "brushed", .003],
    [/leaf|moss/, "leaf", .004],
    [/slate|stone|rock|refuge|river shelf/, "stone", .006],
    [/sand|soil|earth|hay|bedding/, "earth", .006],
    [/wood|birch|ash|cork|wheel|shelter|tray|root|hide|casing/, "wood", .004],
  ];

  function projectHabitatUVs(geometry) {
    geometry.computeBoundingBox();
    const bounds = geometry.boundingBox;
    const span = bounds.getSize(new T.Vector3());
    const position = geometry.attributes.position;
    // Use the two longest local axes on assets that were exported without UVs.
    const axes = ["x", "y", "z"].sort((a, b) => span[b] - span[a]);
    const uv = new Float32Array(position.count * 2);
    const point = new T.Vector3();
    for (let i = 0; i < position.count; i++) {
      point.fromBufferAttribute(position, i);
      for (let j = 0; j < 2; j++) {
        const axis = axes[j];
        uv[i * 2 + j] = (point[axis] - bounds.min[axis]) / Math.max(span[axis], .001);
      }
    }
    geometry.setAttribute("uv", new T.BufferAttribute(uv, 2));
  }

  function finishHabitat(root) {
    const textured = new Set();
    root.traverse(item => {
      if (!item.isMesh) return;
      for (const material of Array.isArray(item.material) ? item.material : [item.material]) {
        if (textured.has(material)) {
          if (!item.geometry.hasAttribute("uv")) projectHabitatUVs(item.geometry);
          continue;
        }
        if (!material?.isMeshStandardMaterial || material.transparent ||
            material.map || material.bumpMap || material.normalMap ||
            material.emissive.getHex() !== 0 || /glass|water/.test(material.name.toLowerCase())) continue;
        const match = finishes.find(([pattern]) => pattern.test(material.name.toLowerCase()));
        if (!match) continue;
        if (!item.geometry.hasAttribute("uv")) projectHabitatUVs(item.geometry);
        Object.assign(material, sceneFinishes(T, match[1], match[2], true));
        textured.add(material);
      }
    });
  }

  function asset(key) {
    if (!templates.has(key)) {
      const data = pendingAssets.get(key);
      if (!data) throw new Error("Missing pet asset: " + key);
      templates.set(key, loader.parseAsync(data, "").then(model => {
        if (key.endsWith("-body")) {
          const adjusted = new Set();
          model.scene.traverse(item => {
            const material = item.material;
            if (!item.isMesh || !material?.isMeshStandardMaterial || adjusted.has(material)) return;
            adjusted.add(material);
            material.metalness = 0;
            material.normalScale.multiplyScalar(.72);
            material.envMapIntensity = .55;
          });
        } else {
          finishHabitat(model.scene);
        }
        return model;
      }));
      pendingAssets.delete(key);
    }
    return templates.get(key);
  }

  async function prepare(species) {
    const keys = new Set();
    for (const name of species) {
      if (!Object.hasOwn(placements, name)) continue;
      keys.add(name);
      keys.add(name + "-body");
    }
    await Promise.all([...keys].map(async key => {
      const model = await asset(key);
      scenes.set(key, model);
    }));
  }
  const scenes = new Map();

  function prepareMeshes(root) {
    root.traverse(item => {
      if (!item.isMesh) return;
      item.userData.sharedPetGeometry = true;
      item.castShadow = !item.material.transparent;
      item.receiveShadow = true;
    });
  }

  const shadowDepthLimits = { cat: .56, dog: .58, chinchilla: .31, gecko: .235, turtle: .265 };

  function addStockBody(slot, species) {
    const model = scenes.get(species + "-body").scene.clone();
    model.updateMatrixWorld(true);
    const bounds = new T.Box3().setFromObject(model);
    const span = bounds.getSize(new T.Vector3());
    const center = bounds.getCenter(new T.Vector3());
    const [width, depth, perchContact] = stockBodies[species];
    const origin = perchContact ?? [center.x, bounds.min.y, center.z];
    const scale = Math.min(width / span.x, depth / span.z);
    model.scale.setScalar(scale);
    model.position.set(...origin.map(value => -value * scale));
    const rig = rigPetBody(T, model.getObjectByProperty("isMesh", true), species);
    prepareMeshes(model);
    slot.add(model);
    // The bird grips a curved perch, so use only its real cast shadow there.
    if (!perchContact) {
      const depth = Math.min(span.z * scale * 1.40, shadowDepthLimits[species] ?? Infinity);
      contactShadow(slot, 0, 0, span.x * scale * 1.48, depth, .92, .005);
    }
    return {rig,model};
  }

  const homes = new Map();
  const materials = new Map();
  function prop(parent, geometry, color, x, y, z) {
    if (!materials.has(color)) materials.set(color, new T.MeshStandardMaterial({color,roughness:.64}));
    const mesh = new T.Mesh(geometry,materials.get(color));
    mesh.position.set(x,y,z); mesh.castShadow=true; mesh.receiveShadow=true;
    parent.add(mesh); return mesh;
  }
  function careTools(home, bounds, species) {
    const width = Math.min(.86,bounds.max.x-bounds.min.x);
    const rack = group(home, (bounds.min.x+bounds.max.x)/2,.058,bounds.max.z+.045);
    prop(rack,new T.BoxGeometry(width,.055,.16),0x815737,0,0,0);
    const tools = {};
    for (const [i,action] of ["feed","play","clean"].entries()) {
      const tool=group(rack,(i-1)*width*.34,.032,0);
      tool.userData.petCare=action; tools[action]=tool;
    }
    const profile=[[.006,0],[.047,0],[.074,.041],[.073,.049],[.066,.049],[.043,.013],[.006,.012]];
    prop(tools.feed,new T.LatheGeometry(profile.map(p=>new T.Vector2(...p)),24),0x91ada3,0,0,0);
    for(let i=0;i<9;i++) {
      const a=i*2.4, r=.014*Math.sqrt(i);
      prop(tools.feed,new T.IcosahedronGeometry(.012,0),0xb58147,Math.cos(a)*r,.028,Math.sin(a)*r);
    }
    const ball=group(tools.play,0,.048,0);
    if(species==="parrot"){
      prop(ball,new T.LatheGeometry([[.008,.04],[.025,.025],[.038,-.023],[.035,-.027]]
        .map(p=>new T.Vector2(...p)),20),0xb99954,0,0,0);
      prop(ball,new T.SphereGeometry(.011,10,8),0x805c34,0,-.024,0);
    } else if(["snake","gecko","turtle"].includes(species)){
      const cork=prop(ball,new T.CylinderGeometry(.024,.026,.092,12),0xad835a,0,0,0);
      cork.rotation.z=1.43;
      for(const x of [-.033,.031])prop(ball,new T.TorusGeometry(.025,.003,6,16),0x76573c,x,0,0).rotation.y=1.57;
    } else {
      prop(ball,new T.SphereGeometry(.048,16,12),0xb06f53,0,0,0);
      prop(ball,new T.TorusGeometry(.047,.004,6,24),0xf1c88d,0,0,0);
    }
    const serving=prop(home,new T.IcosahedronGeometry(.014,1),0xa78453,0,0,0);
    serving.position.copy(rack.position);serving.visible=false;
    const brush=group(tools.clean,0,.012,0);
    prop(brush,new T.BoxGeometry(.089,.014,.046),0xa67a54,-.01,.018,0);
    prop(brush,new T.CylinderGeometry(.008,.011,.08,10),0x644634,.063,.025,0).rotation.z=-1.48;
    for(let i=0;i<6;i++) prop(brush,new T.BoxGeometry(.009,.022,.042),0xc8ad83,-.046+i*.014,.004,0);
    return {tools,ball,brush,rack,serving};
  }
  function tick(now, still) {
    let moving=false;
    for(const h of homes.values()){
      const elapsed=h.action?Math.min(1,(now-h.start)/1550):0;
      const pulse=Math.sin(Math.PI*elapsed);
      h.rig.pose(now/1000,h.action,elapsed,still);
      h.ball.position.y=.048+(h.action==="play"?pulse*Math.abs(Math.sin(elapsed*8))*.10:0);
      h.ball.position.x=h.action==="play"?pulse*Math.sin(elapsed*9)*.08:0;
      if(h.action==="feed" && !still){
        const travel=T.MathUtils.smoothstep(elapsed,.04,.52);
        const head=h.home.worldToLocal(h.rig.skin.skeleton.getBoneByName("head").getWorldPosition(new T.Vector3()));
        const bowl=h.home.worldToLocal(h.tools.feed.getWorldPosition(new T.Vector3()));
        h.serving.position.lerpVectors(bowl,head,travel);
        h.serving.position.y+=.034*(1-travel)+Math.sin(travel*Math.PI)*.075;
        h.serving.visible=elapsed>.04 && elapsed<.62;
      } else h.serving.visible=false;
      h.brush.position.set(
        h.action==="clean"?pulse*(Math.sin(elapsed*15)*.075-.05):0,
        .012+(h.action==="clean"?pulse*.055:0),
        h.action==="clean"?-pulse*.13:0);
      h.brush.rotation.z=h.action==="clean"?pulse*.22:0;
      h.tools.feed.rotation.x=h.action==="feed"?pulse*-.16:0;
      if(elapsed>=1 || still)h.action=null;
      moving ||= !!h.action;
    }
    return moving;
  }

  function habitat(pet) {
    const species=pet.species;
    const home = new T.Group();
    if (!Object.hasOwn(placements, species)) return home;
    const fixture = scenes.get(species).scene.clone();
    prepareMeshes(fixture);
    home.add(fixture);
    const body=addStockBody(group(home, ...placements[species]), species);
    const care=careTools(home,new T.Box3().setFromObject(fixture),species);
    home.userData.petId=pet.id;
    homes.set(pet.id,{pet,home,fixture,...body,...care,action:null});

    return home;
  }

  return {
    habitat, receive, prepare, homes, tick,
    clear(){for(const h of homes.values())h.rig.skin.skeleton.dispose();homes.clear();},
    species: Object.keys(placements),
  };
};
