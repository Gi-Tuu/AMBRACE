// Room coordinates are metres. The window is in the left wall, shelves on the back wall.
(() => {
  "use strict";
  const send = (value) => window.RoomBridge?.postMessage(value);
  try {
    const T = THREE,
      V = (x, y, z) => new T.Vector3(x, y, z);
    const canvas = document.querySelector("canvas");
    const renderer = new T.WebGLRenderer({
      canvas,
      antialias: true,
      alpha: false,
      powerPreference: "low-power",
    });
    renderer.setPixelRatio(Math.min(devicePixelRatio, 1.7));
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = T.PCFShadowMap;
    renderer.shadowMap.autoUpdate = false;
    renderer.toneMapping = T.ACESFilmicToneMapping;
    const scene = new T.Scene(),
      camera = new T.PerspectiveCamera(46, 1, 0.035, 30);
    const loader = new T.TextureLoader();
    function texture(name, color = false) {
      const t = loader.load(
        window.roomTextures?.[name] || name,
        invalidate,
        undefined,
        () => send("failed"),
      );
      t.colorSpace = color ? T.SRGBColorSpace : T.NoColorSpace;
      t.wrapS = t.wrapT = T.RepeatWrapping;
      t.anisotropy = Math.min(4, renderer.capabilities.getMaxAnisotropy());
      return t;
    }
    function surface(color, roughness = 0.85, options = {}) {
      return new T.MeshStandardMaterial({ color, roughness, ...options });
    }
    const finish = (name, depth, tint) => sceneFinishes(T, name, depth, tint);
    function scanned(name, color, roughness, repeat) {
      const map = texture(name + "-color.webp", true),
        normalMap = texture(name + "-normal.webp"),
        roughnessMap = texture(name + "-rough.webp");
      for (const t of [map, normalMap, roughnessMap]) t.repeat.set(...repeat);
      return surface(color, roughness, {
        map,
        normalMap,
        normalScale: new T.Vector2(0.45, 0.45),
        roughnessMap,
      });
    }
    const windowEnvironment = windowReflections(T, -1, 0);
    scene.environment = windowEnvironment(false);
    function canvasMap(width, size, draw) {
      const c = document.createElement("canvas");
      c.width = width;
      c.height = size;
      draw(c.getContext("2d"));
      return new T.CanvasTexture(c);
    }
    const contactMap = canvasMap(96, 96, (ctx) => {
      const falloff = ctx.createRadialGradient(48, 48, 0, 48, 48, 48);
      falloff.addColorStop(0, "rgba(32,19,9,.62)");
      falloff.addColorStop(0.46, "rgba(32,19,9,.36)");
      falloff.addColorStop(1, "rgba(32,19,9,0)");
      ctx.fillStyle = falloff;
      ctx.fillRect(0, 0, 96, 96);
    });
    function contact(parent, x, y, z, w, d, alpha) {
      const shade = new T.Mesh(
        new T.PlaneGeometry(w, d),
        new T.MeshBasicMaterial({
          map: contactMap,
          transparent: true,
          opacity: alpha,
          depthWrite: false,
          polygonOffset: true,
          polygonOffsetFactor: -1,
        }),
      );
      shade.rotation.x = -Math.PI / 2;
      shade.position.set(x, y, z);
      shade.raycast = () => {};
      parent.add(shade);
    }
    const wood = scanned("walnut", 0xe9c7a6, 0.78, [1.4, 0.85]),
      cloth = scanned("linen", 0xc3b89d, 0.98, [3, 3]);
    const aged = wood.clone();
    aged.color.set(0xd1b398);
    const plaster = scanned("plaster", 0xf4e6d4, 0.95, [2, 1.45]),
      trim = surface(0xefebe3, 0.63, {
        map: texture("painted-frame.webp", true),
      }),
      ivory = surface(0xe8dac2, 0.98, finish("enamel", .00023, true)),
      paper = surface(0xfff7e7, 1, {
        metalness: 0,
        map: texture("stationery.webp", true),
      }),
      brass = surface(0x967447, 0.35, { metalness: 0.55, ...finish("brushed", .00034) }),
      ink = surface(0x594038),
      wax = surface(0x78433d, 0.32);
    paper.map.repeat.set(3.2, 3.2);
    paper.bumpMap = paper.map;
    paper.bumpScale = 0.00035;
    trim.bumpMap = trim.map;
    trim.bumpScale = 0.00055;
    plaster.normalScale.set(0.1, 0.1);
    // Smooth limewash: keep the scanned relief, reduce its high-contrast staining.
    plaster.onBeforeCompile = (shader) => {
      shader.fragmentShader = shader.fragmentShader.replace(
        "#include <map_fragment>",
        "#include <map_fragment>\ndiffuseColor.rgb = mix(vec3(.60,.54,.45), diffuseColor.rgb, .32);",
      );
    };
    wood.onBeforeCompile = aged.onBeforeCompile = (shader) => {
      shader.fragmentShader = shader.fragmentShader.replace(
        "#include <roughnessmap_fragment>",
        "#include <roughnessmap_fragment>\nroughnessFactor = max(.31, roughnessFactor);",
      );
    };
    const room = new T.Group();
    scene.add(room);
    function group(parent, x, y, z) {
      const g = new T.Group();
      parent.add(g);
      g.position.set(x, y, z);
      return g;
    }
    function mesh(parent, geo, mat, x, y, z) {
      const m = new T.Mesh(geo, mat);
      m.position.set(x, y, z);
      m.castShadow = m.receiveShadow = true;
      parent.add(m);
      return m;
    }
    function box(p, m, x, y, z, w, h, d) {
      return mesh(p, new T.BoxGeometry(w, h, d), m, x, y, z);
    }
    function cylinder(p, m, x, y, z, r1, r2, h) {
      return mesh(p, new T.CylinderGeometry(r1, r2, h, 28), m, x, y, z);
    }
    function rod(p, m, a, b, r) {
      const start = V(...a),
        end = V(...b),
        v = end.clone().sub(start);
      const c = cylinder(p, m, 0, 0, 0, r, r, v.length());
      c.position.copy(start.add(end).multiplyScalar(0.5));
      c.quaternion.setFromUnitVectors(V(0, 1, 0), v.normalize());
      return c;
    }
    function curve(p, m, points, r) {
      return mesh(
        p,
        new T.TubeGeometry(
          new T.CatmullRomCurve3(points.map((a) => V(...a))),
          24,
          r,
          9,
          false,
        ),
        m,
        0,
        0,
        0,
      );
    }
    function slab(p, m, x, y, z, w, d, h, r) {
      const shape = new T.Shape();
      const a = -w / 2,
        b = -d / 2;
      shape.moveTo(a + r, b);
      shape.lineTo(-a - r, b);
      shape.quadraticCurveTo(-a, b, -a, b + r);
      shape.lineTo(-a, -b - r);
      shape.quadraticCurveTo(-a, -b, -a - r, -b);
      shape.lineTo(a + r, -b);
      shape.quadraticCurveTo(a, -b, a, -b - r);
      shape.lineTo(a, b + r);
      shape.quadraticCurveTo(a, b, a + r, b);
      const geo = new T.ExtrudeGeometry(shape, {
        depth: h,
        bevelEnabled: true,
        bevelSegments: 2,
        steps: 1,
        bevelSize: Math.min(0.003, h * 0.2),
        bevelThickness: Math.min(0.003, h * 0.2),
        curveSegments: 5,
      });
      geo.rotateX(-Math.PI / 2);
      return mesh(p, geo, m, x, y, z);
    }
    // Thin double-sided triangles for procedural feather vanes. One mesh per
    // shade keeps the draw calls low and needs no texture asset.
    function featherBarbs(parent, material, quads) {
      const positions = [];
      for (const triangle of quads) positions.push(...triangle.flat());
      const geometry = new T.BufferGeometry();
      geometry.setAttribute(
        "position",
        new T.Float32BufferAttribute(positions, 3),
      );
      geometry.computeVertexNormals();
      const vane = mesh(parent, geometry, material, 0, 0, 0);
      vane.raycast = () => {};
      return vane;
    }
    // The wall has a real aperture so sunlight and shadows pass through the sash.
    const floor = scanned("floor", 0xc9b99e, 0.88, [3.7, 3.7]);
    box(room, floor, 0, -0.045, 0, 6, 0.08, 6);
    box(room, plaster, 0.57, 1.65, -1.04, 4.07, 3.3, 0.12);
    for (const [y, z, h, d] of [
      [0.41, 0.1, 0.82, 5],
      [2.92, 0.1, 0.76, 5],
      [1.68, -1.06, 1.72, 0.6],
      [1.68, 1.98, 1.72, 1.62],
    ])
      box(room, plaster, -1.4, y, z, 0.13, h, d);
    const landscape = texture("garden.webp", true);
    const outside = mesh(
      room,
      new T.PlaneGeometry(5.1, 3.25),
      new T.MeshBasicMaterial({ map: landscape, color: 0xfaf4dd }),
      -2.4,
      1.62,
      -1.2,
    );
    outside.rotation.y = Math.PI / 2;
    outside.castShadow = false;
    outside.receiveShadow = false;
    // The bough enters from above the lintel. All forks and leaf stalks
    // start on the curve of their parent, including while the wind is moving.
    const branch = group(room, -2.19, 3.12, .98);
    branch.name = "garden-bough";
    const gardenSprays = [];
    const bark = surface(0x75694d, .94, finish("wood", .00065));
    const youngBark = surface(0x808254, .84);

    function taperedStem(parent, path, radius, tip, material, segments) {
      const tube = new T.TubeGeometry(path, segments, radius, 7, false);
      const pos = tube.attributes.position, p = V();
      for (let i=0; i<=segments; i++) {
        const t = i / segments, axis = path.getPointAt(t);
        const factor = T.MathUtils.lerp(1, tip / radius, t);
        for (let j=0; j<=7; j++) {
          const k = 8*i+j;
          p.fromBufferAttribute(pos,k).sub(axis).multiplyScalar(factor).add(axis);
          pos.setXYZ(k,p.x,p.y,p.z);
        }
      }
      tube.computeVertexNormals();
      return mesh(parent,tube,material,0,0,0);
    }
    const trunkPath = new T.CatmullRomCurve3([
      V(0,0,0), V(.045,-.32,-.22), V(.12,-.55,-.48),
      V(.19,-.68,-.73), V(.21,-.81,-.97), V(.18,-.84,-1.10),
    ]);
    taperedStem(branch,trunkPath,.031,.001,bark,28);

    // A curved blade with a raised midrib, sagging tip and fine lateral veins.
    const skin = document.createElement("canvas");skin.width=128;skin.height=64;
    const veins = skin.getContext("2d");
    const wash = veins.createLinearGradient(0,0,0,64);
    for(const [at,color] of [[0,"#8f9d58"],[.44,"#688544"],[.52,"#95a760"],[1,"#798d4c"]])
      wash.addColorStop(at,color);
    veins.fillStyle=wash;veins.fillRect(0,0,128,64);
    for(let j=1;j<10;j++)for(const side of [-1,1]){
      veins.strokeStyle="rgba(208,215,139,.32)";veins.lineWidth=.7;
      veins.beginPath();veins.moveTo(j*11,32);
      veins.quadraticCurveTo(j*11+9,32+6*side,j*11+16,32+30*side);veins.stroke();
    }
    veins.strokeStyle="#b3bd78";veins.lineWidth=1;
    veins.beginPath();veins.moveTo(0,32);veins.quadraticCurveTo(76,32,124,31);veins.stroke();
    const leafMap=new T.CanvasTexture(skin);leafMap.colorSpace=T.SRGBColorSpace;
    const leafSkin=surface(0xffffff,.69,{map:leafMap,side:T.DoubleSide});
    const coords=[],tex=[],indices=[];
    for(let i=0;i<=12;i++){
      const t=i/12,span=Math.pow(Math.sin(Math.PI*t),.8)*(.024-.009*t);
      for(let j=0;j<5;j++){
        const side=(j-2)/2;
        coords.push(.088*t,.009*Math.sin(Math.PI*t)-.014*t*t-.006*Math.abs(side)*Math.sin(Math.PI*t),
          span*side+.004*t*t);
        tex.push(t,j/4);
        if(i && j){const k=i*5+j;indices.push(k-6,k-1,k,k-6,k,k-5);}
      }
    }
    const leafBlade=new T.BufferGeometry();
    leafBlade.setAttribute("position",new T.Float32BufferAttribute(coords,3));
    leafBlade.setAttribute("uv",new T.Float32BufferAttribute(tex,2));
    leafBlade.setIndex(indices);leafBlade.computeVertexNormals();
    for(let i=0;i<8;i++){
      const base=trunkPath.getPointAt(.32+i*.088),side=i%2?1:-1;
      const spray=group(branch,base.x,base.y,base.z);
      spray.name="garden-spray";
      const spread=(.25+.08*Math.sin(i*2.1))*(1-i*.045);
      const path=new T.CatmullRomCurve3([V(),V(side*spread*.34,-.019,-.065),
        V(side*spread*.78,-.054,-.14),V(side*spread,-.115+.038*Math.cos(i),-.21)]);
      taperedStem(spray,path,.0048-i*.00034,.0006,youngBark,12);
      const leaves=new T.InstancedMesh(leafBlade,leafSkin,6), pose=new T.Object3D();
      for(let j=0;j<6;j++){
        const root=path.getPointAt(.18+j*.15);
        const angle=i*.79+j*2.52, dir=V(Math.cos(angle),-.18+.28*Math.sin(i+j),Math.sin(angle)).normalize();
        const stalk=.012+.004*Math.cos(i*j);
        const end=root.clone().addScaledVector(dir,stalk);
        rod(spray,youngBark,root.toArray(),end.toArray(),.00085);
        pose.position.copy(end);
        pose.quaternion.setFromUnitVectors(V(1,0,0),dir);
        pose.rotateX(.32+.72*Math.sin(j*2.1+i));
        pose.scale.setScalar(.70+.27*Math.sin(i*2.3+j*.83));
        pose.updateMatrix();leaves.setMatrixAt(j,pose.matrix);
        leaves.setColorAt(j,new T.Color().setHSL(.12+.025*Math.sin(i+j),.18,.74+.12*Math.cos(i*2+j)));
      }
      leaves.computeBoundingSphere();spray.add(leaves);gardenSprays.push(spray);
    }
    const farFocus = { value: 0 }, gardenWind={value:0};
    outside.material.onBeforeCompile = (shader) => {
      shader.uniforms.farFocus = farFocus;
      shader.uniforms.gardenWind = gardenWind;
      shader.fragmentShader =
        "uniform float farFocus; uniform float gardenWind;\n" +
        shader.fragmentShader.replace(
          "#include <map_fragment>",
          `vec4 base=texture2D(map,vMapUv);
        float foliage=smoothstep(.012,.13,base.g-max(base.r*.92,base.b))*smoothstep(.41,.69,vMapUv.y);
        vec2 uv=vMapUv+foliage*gardenWind*.0019*vec2(sin(vMapUv.y*18.),cos(vMapUv.x*13.));
        vec2 d=vec2(.0021,.0029)*(.3+.7*farFocus);
        vec4 scenic=texture2D(map,uv)*.44;
        scenic+=(texture2D(map,uv+vec2(d.x,0.))+texture2D(map,uv-vec2(d.x,0.))+
                 texture2D(map,uv+vec2(0.,d.y))+texture2D(map,uv-vec2(0.,d.y)))*.14;
        diffuseColor*=scenic;`,
        );
    };
    // The jambs and the two leaves share one datum at the centre of the aperture.
    const windowJoinery = group(room, -1.34, 0.84, 0.2);
    windowJoinery.name = "study-window";
    box(windowJoinery, aged, 0.05, -0.025, 0, 0.29, 0.06, 2.03);
    const jamb = 0.04, clearWidth = 1.92 - jamb, clearHeight = 1.7 - jamb;
    for (const z of [-0.96, 0.96])
      box(windowJoinery, trim, 0, 0.85, z, 0.085, 1.74, jamb);
    for (const y of [0, 1.7])
      box(windowJoinery, trim, 0, y, 0, 0.085, jamb, 1.96);
    const glazing = new T.MeshPhysicalMaterial({
      color: 0xbcd4d1, roughness: 0.1, metalness: 0,
      clearcoat: 1, transparent: true, opacity: 0.085,
      depthWrite: false, side: T.DoubleSide,
    });
    const weatherGlass=windowDetails(T,windowJoinery,clearWidth,clearHeight,-.02,.022,0,Math.PI/2);
    box(windowJoinery,aged,-.15,-.009,0,.16,.06,1.96);
    let gardenSash;
    const movingCloth = [];
    const sashWidth = clearWidth / 2 - 0.004, stile = 0.042;
    for (const side of [-1, 1]) {
      const leaf = group(windowJoinery, -0.02, jamb / 2, side * clearWidth / 2);
      leaf.name = "study-casement-" + side;
      if (side < 0) gardenSash = leaf;
      // The garden-side leaf is cracked open outwards, clear of the indoor voile.
      leaf.rotation.y = side < 0 ? -0.15 : 0;
      const middle = -side * sashWidth / 2;
      for (const z of [-side * stile / 2, -side * (sashWidth - stile / 2)])
        box(leaf, trim, 0, clearHeight / 2, z, 0.047, clearHeight, stile);
      for (const [y, thickness] of [[stile / 2, stile], [clearHeight * 0.77, 0.023], [clearHeight - stile / 2, stile]])
        box(leaf, trim, 0, y, middle, 0.038, thickness, sashWidth - 2 * stile);
      const pane = mesh(leaf, new T.PlaneGeometry(sashWidth - 2 * stile, clearHeight - 2 * stile),
        glazing, -0.004, clearHeight / 2, middle);
      pane.rotation.y = Math.PI / 2;
      pane.castShadow = pane.receiveShadow = false;
      weatherGlass.pane(pane,sashWidth-2*stile,clearHeight-2*stile);
      const latchZ = -side * (sashWidth - stile / 2);
      box(leaf, brass, 0.028, 0.78, latchZ, 0.012, 0.075, 0.02);
      rod(leaf, brass, [0.032, 0.80, latchZ], [0.052, 0.80, latchZ], 0.006);
      rod(leaf, brass, [0.052, 0.80, latchZ], [0.052, 0.736, latchZ + side * 0.009], 0.007);
    }
    const railY = 1.77, railX = 0.14;
    rod(windowJoinery, brass, [railX, railY, -1.095], [railX, railY, 1.095], 0.013);
    // Woven linen scatters the light. Keep the surface depth-writing so
    // overlapping pleats occlude one another and take the window frame's shadow.
    const drapery = new T.MeshPhysicalMaterial({
      color: 0xece2ce, map: cloth.map, normalMap: cloth.normalMap,
      normalScale: new T.Vector2(0.13, 0.13), roughness: 0.97,
      sheen: 0.32, sheenRoughness: 0.92, sheenColor: 0xe5d9c4, side: T.DoubleSide,
    });
    const cord = surface(0xa6977c, 0.96, finish("fabric", 0.0004));
    for (const side of [-1, 1]) {
      rod(windowJoinery, brass, [-0.005, railY, side * 1.065], [railX, railY, side * 1.065], 0.012);
      const tieDrop = side < 0 ? 0.61 : 0.65;
      const eyelets = [0, 0.091, 0.206, 0.303, 0.438, 0.537];
      function clothPoint(u, down) {
        const pleat = Math.min(4, Math.floor(u * 5)), span = u * 5 - pleat;
        const along = T.MathUtils.lerp(eyelets[pleat], eyelets[pleat + 1], span);
        const diff = down - tieDrop;
        const gather = Math.exp(-(Math.abs(diff / (diff < 0 ? 0.28 : 0.23)) ** 1.45));
        const free = 1 - gather;
        const skew = down * free * (0.28 * Math.sin(7 * u + side) + 0.16 * Math.sin(13 * u));
        const phase = Math.PI * 2 * (5 * u + skew);
        const width = (0.537 + 0.064 * down) * free + 0.125 * gather;
        const bulge = (0.032 + 0.021 * down + 0.012 * Math.sin(8 * u + side) * down) * free + 0.014 * gather;
        const fold = Math.cos(phase);
        // Compress the hanging folds into a rounded bundle where the cord grips.
        // The curved cross sections and overlapping returns make deep pockets.
        const x = railX + bulge * (fold - 0.21 * Math.sin(2 * phase))
          + gather * 0.026 * Math.sin(Math.PI * u)
          + free * down * 0.022 * Math.sin(9 * u + side);
        const y = railY - 0.03 - 1.707 * down
          - 0.016 * (1 - fold) * free * (0.55 + 0.45 * down)
          - 0.07 * gather * (1 - u) * u + 0.009 * down * Math.sin(8 * u + side);
        const z = 1.025 - width * along / 0.537
          + (0.012 + 0.011 * down) * Math.sin(phase) * free;
        return [x, y, side * z];
      }
      const geo = new T.PlaneGeometry(1, 1, 85, 48);
      const pos = geo.attributes.position, uv = geo.attributes.uv;
      for (let i = 0; i < pos.count; i++) {
        const u = uv.getX(i), down = 1 - uv.getY(i);
        pos.setXYZ(i, ...clothPoint(u, down));
        uv.setXY(i, u * 0.7, (1 - down) * 2.1);
      }
      // Relative morphs keep the rings and the tied waist pinned. Build the same
      // field on the sewn return so the two edges stay together as the hem moves.
      function windFold(geometry) {
        const a = geometry.attributes.position, deltas = new Float32Array(a.count * 3);
        for (let i = 0; i < a.count; i++) {
          const lower = T.MathUtils.smoothstep((railY - a.getY(i)) / 1.74, tieDrop + .04, 1);
          const width = .74 + .26 * Math.sin(15 * a.getZ(i));
          deltas[3*i] = .029 * lower * width;
          deltas[3*i+1] = .002 * lower;
          deltas[3*i+2] = .009 * side * lower * width;
        }
        geometry.morphTargetsRelative = true;
        geometry.morphAttributes.position = [new T.BufferAttribute(deltas, 3)];
      }
      windFold(geo);
      geo.computeVertexNormals();
      const panel = mesh(windowJoinery, geo, drapery, 0, 0, 0);
      panel.name = "study-curtain-" + side;
      // Fold the bottom hem back over itself to give the edge a sewn return.
      const hem = new T.PlaneGeometry(1, 1, 85, 3);
      for (let i = 0; i < hem.attributes.position.count; i++) {
        const u = hem.attributes.uv.getX(i), turn = hem.attributes.uv.getY(i);
        const [x, y, z] = clothPoint(u, 1 - turn * 0.013);
        hem.attributes.position.setXYZ(i, x - 0.0035 * turn, y - 0.002 * Math.sin(turn * Math.PI), z);
        hem.attributes.uv.setXY(i, u * 0.7, turn * 0.0273);
      }
      hem.computeVertexNormals();
      windFold(hem);
      const sewnEdge = mesh(panel, hem, drapery, 0, 0, 0);
      movingCloth.push({panel, sewnEdge, side});
      const ringGeo = new T.TorusGeometry(0.026, 0.0033, 6, 16);
      for (let k = 0; k < eyelets.length; k++) {
        const [x, y, z] = clothPoint(k / 5, 0);
        mesh(windowJoinery, ringGeo, brass, railX, railY - 0.005, z);
        rod(windowJoinery, drapery, [x, y, z], [railX + 0.023, railY - 0.017, z], 0.004);
      }
      // Soft braided loop, anchored at the outer reveal and below the ring rail.
      const tieY = railY - 0.03 - 1.707 * tieDrop - 0.007;
      const hook = [0.088, tieY + 0.014, side * 1.044];
      rod(windowJoinery, brass, [-0.01, hook[1], hook[2]], hook, 0.007);
      curve(windowJoinery, cord, [hook, [0.144,tieY + 0.005,side * 1.038],
        [0.18,tieY - 0.018,side * 0.966], [0.166,tieY - 0.012,side * 0.912],
        [0.14,tieY,side * 0.889], [0.115,tieY + 0.005,side * 0.934], hook], 0.0045);
    }
    // Joinery and shelf contents.
    const shelving = group(room, -0.67, 0, 0);
    box(shelving, aged, 0.5, 1.65, -0.967, 1.16, 0.88, 0.012);
    for (const y of [1.23, 1.63, 2.07])
      box(shelving, aged, 0.5, y, -0.86, 1.16, 0.037, 0.24);
    for (const x of [-0.09, 1.09])
      box(shelving, aged, x, 1.65, -0.86, 0.033, 0.88, 0.24);
    const shellStrand = group(shelving, 0.070, 1.212, -0.773);
    shellStrand.name = "mirror-shell-strand";
    const twine = surface(0x8a6b51, 0.98, finish("fabric", .00018, true));
    const nacreFinish = { side: T.DoubleSide, ...finish("shell", .00013, true) };
    const nacre = [
      surface(0xf1dfc3, 0.48, nacreFinish),
      surface(0xd0a892, 0.52, nacreFinish),
      surface(0xe8cead, 0.44, nacreFinish),
    ];
    const shellDrops = [0.037, 0.074, 0.111, 0.158];
    const cordEnd = shellDrops.at(-1);
    rod(shellStrand, twine, [0, -0.004, 0], [0, -cordEnd, 0], 0.0012);
    cylinder(shelving, brass, shellStrand.position.x, shellStrand.position.y-.004, shellStrand.position.z, .004, .004, .011);
    function scallop(radius) {
      const positions = [], uvs = [], indices = [], slices = 36, rings = 9;
      for (let ring = 0; ring <= rings; ring++) {
        const t = (ring + 0.04) / (rings + 0.04);
        for (let i = 0; i <= slices; i++) {
          const angle = (i / slices - 0.5) * 2.55;
          const rib = Math.cos(i * Math.PI / 2);
          const r = radius * t * (1 + 0.025 * rib);
          positions.push(r * Math.sin(angle), -r * Math.cos(angle),
            radius * (0.36 * Math.sin(Math.PI * t) * Math.cos(angle / 1.35) + 0.075 * t * rib));
          uvs.push(i / slices, t);
          if (ring && i) {
            const a = ring * (slices + 1) + i;
            const b = a - slices - 1;
            indices.push(a, b - 1, a - 1, a, b, b - 1);
          }
        }
      }
      const geometry = new T.BufferGeometry();
      geometry.setAttribute("position", new T.Float32BufferAttribute(positions, 3));
      geometry.setAttribute("uv", new T.Float32BufferAttribute(uvs, 2));
      geometry.setIndex(indices);
      geometry.computeVertexNormals();
      return geometry;
    }
    let shellHome = null;
    for (const [i, drop] of shellDrops.entries()) {
      const y = -drop;
      cylinder(shellStrand, twine, 0, y, 0, 0.0021, 0.0021, 0.003);
      rod(shellStrand, twine, [0, y, 0], [0, y - 0.004, 0.004], 0.0008);
      const shell = mesh(shellStrand, scallop(i === 3 ? 0.024 : 0.017 + i * 0.001),
        nacre[i % nacre.length], 0, y - 0.004, 0.004);
      shell.rotation.set(0.12, i % 2 ? 0.26 : -0.35, i % 2 ? 0.09 : -0.12);
      // 最下面那只大贝壳托着琉璃花。
      if (i === 3) shellHome = shell;
    }
    shellStrand.visible = false;
    shellStrand.traverse((object) => { object.castShadow = false; });
    // ===== 八瓣琉璃花（2026-12-08）=====
    // 贝壳上的小花按真实状态长短变化（不是死物）；点贝壳时八瓣依次飞到屏幕中间
    // 组成一朵花、房间虚化，拖花瓣改数值、松手即存；退出时花瓣飞回贝壳。
    const FLOWER_LAYER = 10,
      PETALS = 8,
      // 八种情绪各一色：都压到低饱和、偏暖灰，融进木色与纸色里。
      flowerTints = [
        0xd8aaa2, 0xe0b790, 0xd6a4b8, 0xbba6cc,
        0xa5b4d2, 0x9fc4c9, 0xa9cbae, 0xd2c792,
      ],
      flowerHomeScale = 0.029,
      flowerSeatScale = 0.05,
      flowerMin = 0.34;
    const flowerGroup = new T.Group();
    scene.add(flowerGroup);
    // Blown glass: a closed shell with a narrow foot, asymmetric shoulders
    // and a slightly twisted lip. Each radial lane keeps air between petals.
    function glassPetal(index) {
      const rings = 26, sides = 16, vertices = [], faces = [];
      const phase = index * 2.39996;
      const tip = V(.065 * Math.sin(phase), 1, .14 + .08 * Math.cos(phase));
      for (let j = 0; j <= rings; j++) {
        const t = j / rings, belly = Math.pow(Math.sin(Math.PI*t), .85);
        const center = tip.x*t*t + .035*Math.sin(phase+.8)*belly*t;
        const width = (.067 + .23*t) * belly;
        const ridge = tip.z*t*t + .074*Math.sin(2*Math.PI*t + .32*Math.sin(phase))*belly;
        const twist = (.22 + .24*Math.sin(phase))*t;
        for (let k = 0; k < sides; k++) {
          const angle = k*2*Math.PI/sides, side = Math.cos(angle);
          const x = width*side*(1 + .14*side*Math.sin(phase+3*t));
          const z = .054*belly*Math.sin(angle) + .20*side*side*width;
          vertices.push(center + x*Math.cos(twist)-z*Math.sin(twist), t,
            ridge + z*Math.cos(twist)+x*Math.sin(twist));
          if (j === rings) continue;
          const a = j*sides+k, b = j*sides+(k+1)%sides;
          faces.push(a,a+sides,b, b,a+sides,b+sides);
        }
      }
      const geo = new T.BufferGeometry();
      geo.setAttribute("position",new T.Float32BufferAttribute(vertices,3));
      geo.setIndex(faces); geo.computeVertexNormals();
      geo.userData.tip = tip;
      return geo;
    }
    const flowerPetals = flowerTints.map((tint, index) => {
      const glass = new T.MeshPhysicalMaterial({
        color: tint, roughness:.13, metalness:0, clearcoat:1,
        clearcoatRoughness:.07, ior:1.52, specularIntensity:1,
        envMapIntensity:1.8, transparent:true, opacity:.76, depthWrite:false,
      });
      // The room is already composited behind the glass on a separate render layer.
      // Keep it visible through the face, with a denser rim at grazing angles.
      glass.onBeforeCompile = shader => {
        shader.fragmentShader = shader.fragmentShader.replace("#include <opaque_fragment>",
          `float rim = pow(1. - abs(dot(normalize(normal), normalize(vViewPosition))), 2.);
           diffuseColor.a = .64 + .32*rim;
           outgoingLight += vec3(.14,.12,.095)*rim;
           #include <opaque_fragment>`);
      };
      const petal = mesh(flowerGroup, glassPetal(index), glass, 0, 0, 0);
      petal.name = "glass-petal-" + index;
      petal.castShadow = petal.receiveShadow = false;
      return petal;
    });
    const coreGeo = new T.SphereGeometry(0.084, 24, 16);
    const flowerCoreHome = mesh(flowerGroup, coreGeo, brass, 0, 0, 0);
    const flowerCoreSeat = mesh(flowerGroup, coreGeo, brass, 0, 0, 0);
    flowerCoreHome.castShadow = flowerCoreSeat.castShadow = false;
    const flowerHome = { pos: V(0, 0, 0), quat: new T.Quaternion(), scale: flowerHomeScale },
      flowerSeat = { pos: V(0, 0, 0), quat: new T.Quaternion(), scale: flowerSeatScale };
    let flowerClock = 0,
      flowerMotion = null,
      flowerOpen = false,
      flowerLayerReady = false,
      flowerValues = new Array(PETALS).fill(50);
    const flowerZ = V(0, 0, 1),
      flowerSpin = new T.Quaternion(),
      flowerQuatA = new T.Quaternion(),
      flowerQuatB = new T.Quaternion();
    const petalLength = (value) =>
      T.MathUtils.lerp(flowerMin, 1, T.MathUtils.clamp(value, 0, 100) / 100);
    const petalWidth = (value) =>
      petalLength(value);
    function flowerFrames() {
      shellHome.updateWorldMatrix(true, false);
      // 落在最大那只贝壳的壳面上：壳的扇面中心、略高于壳面。
      flowerHome.pos.set(0, -0.015, 0.014).applyMatrix4(shellHome.matrixWorld);
      shellHome.getWorldQuaternion(flowerHome.quat);
      const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
      const aspect = canvas.clientWidth / Math.max(1, canvas.clientHeight);
      // 竖屏按宽度收：整朵花（含花瓣尖）不超过屏宽八成。
      const fit = Math.min(0.62, 0.8 * aspect);
      flowerSeat.quat.copy(camera.quaternion);
      flowerSeat.pos
        .copy(camera.position)
        .addScaledVector(
          camera.getWorldDirection(V(0, 0, 0)),
          (2 * flowerSeatScale) / (fit * 2 * halfHeight),
        );
    }
    function layoutFlower(now) {
      if (flowerMotion) {
        const u = Math.min(1, (now - flowerMotion.start) / flowerMotion.ms);
        flowerClock =
          flowerMotion.from +
          (flowerMotion.to - flowerMotion.from) * (u * u * (3 - 2 * u));
        if (u === 1) {
          flowerClock = flowerMotion.to;
          flowerMotion = null;
        } else invalidate();
      }
      const lifted = flowerClock > 0.001;
      flowerGroup.visible = shellStrand.visible;
      flowerFrames();
      if (lifted && !flowerLayerReady) {
        flowerLayerReady = true;
        scene.traverse((node) => {
          if (node.isLight) node.layers.enable(FLOWER_LAYER);
        });
      }
      const forward = camera.getWorldDirection(V(0, 0, 0));
      const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
      for (let i = 0; i < PETALS; i++) {
        const petal = flowerPetals[i];
        const value = flowerValues[i];
        petal.layers.set(lifted ? FLOWER_LAYER : 0);
        flowerQuatA
          .copy(flowerHome.quat)
          .multiply(flowerSpin.setFromAxisAngle(flowerZ, (i / PETALS) * Math.PI * 2));
        if (!lifted) {
          petal.position.copy(flowerHome.pos);
          petal.quaternion.copy(flowerQuatA);
          petal.scale.set(
            flowerHome.scale * petalWidth(value),
            flowerHome.scale * petalLength(value),
            flowerHome.scale,
          );
          continue;
        }
        // 八瓣错开起飞，落位时转成正面朝镜头。
        flowerQuatB
          .copy(flowerSeat.quat)
          .multiply(flowerSpin.setFromAxisAngle(flowerZ, (i / PETALS) * Math.PI * 2));
        const local = T.MathUtils.clamp((flowerClock - i * 0.04) / 0.62, 0, 1);
        const t = local * local * (3 - 2 * local);
        petal.position
          .copy(flowerHome.pos)
          .lerp(flowerSeat.pos, t)
          .addScaledVector(up, Math.sin(Math.PI * t) * 0.014);
        petal.quaternion.copy(flowerQuatA).slerp(flowerQuatB, t);
        petal.scale.set(
          T.MathUtils.lerp(flowerHome.scale, flowerSeat.scale, t) * petalWidth(value),
          T.MathUtils.lerp(flowerHome.scale, flowerSeat.scale, t) * petalLength(value),
          T.MathUtils.lerp(flowerHome.scale, flowerSeat.scale, t),
        );
      }
      // 花心：贝壳上那粒一直留着，镜头前这粒等花瓣落位才冒出来。
      flowerCoreHome.layers.set(0);
      flowerCoreHome.position.copy(flowerHome.pos);
      flowerCoreHome.quaternion.copy(flowerHome.quat);
      flowerCoreHome.scale.setScalar(flowerHome.scale);
      const pop = smooth(0.62, 1, flowerClock);
      flowerCoreSeat.visible = pop > 0.001;
      flowerCoreSeat.layers.set(FLOWER_LAYER);
      flowerCoreSeat.position.copy(flowerSeat.pos).addScaledVector(forward, -0.0016);
      flowerCoreSeat.quaternion.copy(flowerSeat.quat);
      flowerCoreSeat.scale.setScalar(flowerSeat.scale * pop);
    }
    function openFlower() {
      if (mode !== "mirror" || transition || inputLocked) return;
      if (flowerOpen || flowerMotion) return;
      flowerOpen = true;
      flowerMotion = {
        from: flowerClock,
        to: 1,
        start: performance.now(),
        ms: cfg.still ? 1 : 920,
      };
      document.body.classList.add("flower-open");
      send("state:open");
      invalidate();
    }
    function closeFlower() {
      if (!flowerOpen) return;
      flowerOpen = false;
      flowerMotion = {
        from: flowerClock,
        to: 0,
        start: performance.now(),
        ms: cfg.still ? 1 : 640,
      };
      document.body.classList.remove("flower-open");
      invalidate();
    }
    // 指针落在花面（镜头前那朵花的平面）上的位置：返回花瓣序号或 -1。
    function flowerPoint(clientX, clientY) {
      const ray = new T.Raycaster();
      housePick.aim(ray, canvas, camera, clientX, clientY);
      const plane = new T.Plane().setFromNormalAndCoplanarPoint(
        camera.getWorldDirection(V(0, 0, 0)),
        flowerSeat.pos,
      );
      const point = ray.ray.intersectPlane(plane, V(0, 0, 0));
      if (!point) return null;
      const local = point.sub(flowerSeat.pos);
      const x = local.dot(V(1, 0, 0).applyQuaternion(camera.quaternion));
      const y = local.dot(V(0, 1, 0).applyQuaternion(camera.quaternion));
      return { r: Math.hypot(x, y), angle: Math.atan2(-x, y) };
    }
    function flowerPick(clientX, clientY) {
      const ray = new T.Raycaster();
      housePick.aim(ray, canvas, camera, clientX, clientY);
      ray.layers.set(FLOWER_LAYER);
      const front = housePick.nearby(ray,[flowerGroup],canvas,camera,clientX,clientY,h=>flowerPetals.includes(h.object) && h.object)?.object;
      return flowerPetals.indexOf(front);
    }
    // 花瓣尖跟着手指走：尖到花心的距离反推数值。
    function flowerValueAt(clientX, clientY) {
      const hit = flowerPoint(clientX, clientY);
      if (!hit) return null;
      const ratio = hit.r / flowerSeat.scale;
      return Math.round(
        T.MathUtils.clamp((ratio - flowerMin) / (1 - flowerMin), 0, 1) * 100,
      );
    }
    window.roomFlowerSet = (values) => {
      if (!Array.isArray(values) || values.length !== PETALS) return;
      for (let i = 0; i < PETALS; i++)
        flowerValues[i] = T.MathUtils.clamp(Math.round(Number(values[i]) || 0), 0, 100);
      invalidate();
    };
    // 关系网：房间整屏虚化压暗，麻绳与拍立得由 Flutter 浮层挂出来（浮层在场景之上）。
    let relationClock = 0,
      relationMotion = null,
      relationOpen = false;
    function layoutRelation(now) {
      if (!relationMotion) return;
      const u = Math.min(1, (now - relationMotion.start) / relationMotion.ms);
      relationClock =
        relationMotion.from +
        (relationMotion.to - relationMotion.from) * (u * u * (3 - 2 * u));
      if (u === 1) {
        relationClock = relationMotion.to;
        relationMotion = null;
      } else invalidate();
    }
    function openRelation() {
      if (mode !== "mirror" || transition || inputLocked) return;
      if (relationOpen) return;
      relationOpen = true;
      relationMotion = {
        from: relationClock,
        to: 1,
        start: performance.now(),
        ms: cfg.still ? 1 : 420,
      };
      send("relation:open");
      document.body.classList.add("relation-open");
      invalidate();
    }
    window.roomRelation = (open) => {
      if (open) {
        openRelation();
        return;
      }
      if (!relationOpen) return;
      relationOpen = false;
      document.body.classList.remove("relation-open");
      relationMotion = {
        from: relationClock,
        to: 0,
        start: performance.now(),
        ms: cfg.still ? 1 : 340,
      };
      invalidate();
    };

    // 个人描述＝贴在镜面左下角的一张手撕便签：平时就贴在镜子上，点它才揭下来
    // 飞到镜头前（420ms），落定后由 Flutter 那张纸接管写字；按图钉保存后纸
    // 沿原路贴回镜面（400ms）。房间始终不虚化。
    const BIO_DIST = 0.22;
    let bioState = "idle"; // idle | flying | open | returning
    let bioFly = 0; // 0＝贴在镜面上 1＝落在镜头前
    let bioMotion = null;
    let bioFrom = null;
    // 落定位置：屏幕正中、占屏宽 58%（宽高比与那张纸一致 1:1.16）。
    function bioSeatRect() {
      const w = canvas.clientWidth, h = canvas.clientHeight;
      const nw = Math.round(T.MathUtils.clamp(w * 0.58, 170, 300));
      return [
        Math.round((w - nw) / 2),
        Math.round(h * 0.5 - (nw * 1.16) / 2),
        nw,
        Math.round(nw * 1.16),
      ];
    }
    // 落点：纸面正对镜头、离镜头 22cm，纸宽对齐屏幕上那块矩形。
    function bioSeat() {
      const w = canvas.clientWidth, h = canvas.clientHeight;
      const rect = bioSeatRect();
      const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
      const unit = (2 * BIO_DIST * halfHeight) / h;
      const forward = camera.getWorldDirection(V(0, 0, 0));
      const right = V(1, 0, 0).applyQuaternion(camera.quaternion);
      const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
      const cx = rect[0] + rect[2] / 2, cy = rect[1] + rect[3] / 2;
      const seat = camera.position
        .clone()
        .addScaledVector(forward, BIO_DIST)
        .addScaledVector(right, (cx - w / 2) * unit)
        .addScaledVector(up, (h / 2 - cy) * unit);
      // 和 Flutter 那张纸一样微斜一点（旋 -0.03），交接时不跳。
      const quat = camera.quaternion
        .clone()
        .multiply(new T.Quaternion().setFromAxisAngle(V(0, 0, 1), -0.03));
      return { seat, scale: (rect[2] * unit) / BIO_W, quat, rect };
    }
    // 记下便签此刻在镜面上的位置/朝向/大小：揭下来、贴回去都以它为起点和终点。
    function captureBioFrom() {
      bioNote.updateWorldMatrix(true, false);
      bioFrom = {
        position: bioNote.getWorldPosition(V(0, 0, 0)),
        quaternion: bioNote.getWorldQuaternion(new T.Quaternion()),
        scale: bioNote.getWorldScale(V(0, 0, 0)),
      };
    }
    function settleBioHome() {
      if (!bioFrom) return;
      const mirrorQuat = mirror.getWorldQuaternion(new T.Quaternion());
      bioNote.position.copy(mirror.worldToLocal(bioFrom.position.clone()));
      bioNote.quaternion.copy(mirrorQuat.invert().multiply(bioFrom.quaternion));
      bioNote.scale.copy(bioFrom.scale);
    }
    function openBio() {
      if (mode !== "mirror" || transition || inputLocked) return;
      if (bioState !== "idle") return;
      captureBioFrom();
      bioState = "flying";
      bioMotion = {
        from: 0,
        to: 1,
        start: performance.now(),
        ms: cfg.still ? 1 : 420,
      };
      document.body.classList.add("bio-open");
      // 房间暂停时没有逐帧推进：直接落到屏幕前，让卡片照常打开。
      if (paused) {
        bioMotion = null;
        bioFly = 1;
        bioState = "open";
        send("bio:open:" + JSON.stringify(bioSeatRect()));
      }
      invalidate();
    }
    function closeBio(fromRoom) {
      if (bioState !== "open" && bioState !== "flying") return;
      // 场景侧主动收（镜头要离开镜子）：让 Flutter 的便签卡一起关掉。
      if (fromRoom && bioState === "open") send("card:dismiss");
      bioState = "returning";
      // 晚 90ms 再飞回：卡片本身有 180ms 淡出，先让它淡完再动纸。
      bioMotion = {
        from: bioFly,
        to: 0,
        start: performance.now() + 90,
        ms: cfg.still ? 1 : 400,
      };
      if (paused) {
        bioMotion = null;
        bioFly = 0;
        bioState = "idle";
        document.body.classList.remove("bio-open");
        settleBioHome();
        invalidate();
      }
    }
    // 每帧：推进揭下/贴回的补间，便签朝镜头转、沿视线落到眼前。
    function layoutBioNote(now) {
      if (bioState === "idle") return;
      if (bioMotion) {
        const u = Math.min(
          1,
          Math.max(0, (now - bioMotion.start) / bioMotion.ms),
        );
        const k = u * u * (3 - 2 * u);
        bioFly = bioMotion.from + (bioMotion.to - bioMotion.from) * k;
        if (u === 1) {
          bioFly = bioMotion.to;
          bioMotion = null;
          if (bioState === "flying") {
            // 落定后才让 Flutter 开便签：纸已经在这个位置上。
            bioState = "open";
            send("bio:open:" + JSON.stringify(bioSeat().rect));
          } else if (bioState === "returning") {
            bioState = "idle";
            document.body.classList.remove("bio-open");
            settleBioHome();
            return;
          }
        } else invalidate();
      }
      const s = bioSeat();
      const travel = smooth(0, 0.9, bioFly);
      const turn = smooth(0.05, 0.9, bioFly);
      const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
      const mirrorQuat = mirror.getWorldQuaternion(new T.Quaternion());
      const localQuat = mirrorQuat.invert().multiply(s.quat);
      const point = bioFrom.position
        .clone()
        .lerp(s.seat, travel)
        .addScaledVector(up, Math.sin(Math.PI * bioFly) * 0.012);
      bioNote.position.copy(mirror.worldToLocal(point));
      bioNote.quaternion.copy(bioFrom.quaternion).slerp(localQuat, turn);
      bioNote.scale.setScalar(
        bioFrom.scale.x + (s.scale - bioFrom.scale.x) * travel,
      );
    }
    // 树上语言气泡在屏幕上的矩形：气泡挂在树冠正上方，尾巴朝下指着树冠。
    function islandBubbleRect() {
      const w = canvas.clientWidth,
        h = canvas.clientHeight;
      const v = islandTree.localToWorld(V(-0.014, 0.095, 0.02)).project(camera);
      const x = ((v.x + 1) * w) / 2,
        y = ((1 - v.y) * h) / 2;
      const bw = T.MathUtils.clamp(w * 0.46, 150, 220),
        bh = 46;
      return [
        Math.round(T.MathUtils.clamp(x - bw / 2, 8, Math.max(8, w - bw - 8))),
        Math.round(T.MathUtils.clamp(y - 12 - bh, 8, Math.max(8, h - bh - 8))),
        Math.round(bw),
        Math.round(bh),
      ];
    }
    window.roomBio = (open) => {
      if (open) openBio();
      else closeBio();
    };
    const jackets = [0x76564d, 0x626b58, 0xb79f80, 0x4d595e, 0xa27957].map(
      (c) => surface(c, .85, finish("fabric", .0004, true)),
    );
    const bindings = texture("bindings.webp", true);
    function printPatch(geo, u, v, w, h) {
      const uv = geo.attributes.uv;
      for (let i = 0; i < uv.count; i++)
        uv.setXY(i, u + uv.getX(i) * w, v + uv.getY(i) * h);
      return geo;
    }
    const printed = surface(0xffffff, 0.96, { metalness: 0, map: bindings });
    function volume(p, x, y, z, w, h, d, i) {
      const g = group(p, x, y, z);
      box(g, ivory, 0, h / 2, 0, w * 0.86, h - 0.012, d - 0.014);
      for (const side of [-1, 1])
        box(g, jackets[i % 5], side * w * 0.48, h / 2, 0, 0.006, h, d);
      box(g, jackets[i % 5], 0, h / 2, d / 2, w, h, 0.009);
      mesh(
        g,
        printPatch(
          new T.PlaneGeometry(w * 0.98, h * 0.995),
          ((i % 8) + 0.015) / 8,
          0.505,
          0.97 / 8,
          0.49,
        ),
        printed,
        0,
        h / 2,
        d / 2 + 0.005,
      );
      return g;
    }
    const albumScale = 0.25;
    const album = group(shelving, 0, 1.25 + albumScale * 0.46, -0.752);
    for (let shelf = 0; shelf < 2; shelf++) {
      let x = -0.015;
      for (let i = 0; i < (shelf ? 9 : 6); i++) {
        const w = 0.052 + 0.011 * (i % 3);
        if (shelf === 0 && i === 3) {
          album.position.x = x;
          x += w + 0.01;
          continue;
        }
        volume(
          shelving,
          x,
          1.25 + shelf * 0.4,
          -0.845,
          w,
          0.22 + 0.025 * ((i * 7) % 4),
          0.16,
          i + shelf,
        );
        x += w + 0.01;
      }
    }
    const desk = group(room, -0.12, 0, -0.37);
    slab(desk, wood, 0, 0.747, 0.105, 2.16, 1.12, 0.042, 0.025);
    box(desk, aged, 0, 0.683, 0.54, 1.99, 0.098, 0.05);
    for (const x of [-0.95, 0.95])
      for (const z of [-0.32, 0.54])
        rod(desk, wood, [x, 0.73, z], [x * 1.02, 0.025, z * 1.08], 0.035);
    const chair = group(room, -0.27, 0, 0.51);
    chair.rotation.y = -0.34;
    slab(chair, aged, 0, 0.42, 0, 0.46, 0.44, 0.036, 0.1);
    // Squared pillow, shallow sitting hollow and creases pulled inward from the welt.
    const cushion = new T.SphereGeometry(1, 64, 32);
    const vertices = cushion.attributes.position;
    const rounded = (n) => Math.sign(n) * Math.pow(Math.abs(n), 0.58);
    for (let i = 0; i < vertices.count; i++) {
      const x = vertices.getX(i),
        y = vertices.getY(i),
        z = vertices.getZ(i);
      const u = rounded(x),
        v = rounded(z);
      const folds =
        0.009 * Math.sin(25 * u + 9 * v) * Math.exp(-9 * (1 - Math.abs(v))) +
        0.006 * Math.sin(32 * v - 6 * u) * Math.exp(-8 * (1 - Math.abs(u)));
      const hollow = 0.014 * Math.exp(-3 * (u * u + v * v));
      vertices.setXYZ(
        i,
        0.22 * u,
        0.038 * rounded(y) + Math.max(0, y) * (folds - hollow),
        0.209 * v,
      );
    }
    cushion.computeVertexNormals();
    mesh(chair, cushion, cloth, 0, 0.49, 0);
    const welt = [];
    for (let i = 0; i <= 64; i++) {
      const a = (i * Math.PI) / 32;
      welt.push(
        V(0.22 * rounded(Math.cos(a)), 0, 0.209 * rounded(Math.sin(a))),
      );
    }
    mesh(
      chair,
      new T.TubeGeometry(new T.CatmullRomCurve3(welt), 72, 0.002, 6, false),
      cloth,
      0,
      0.49,
      0,
    );
    for (const x of [-0.16, 0.16])
      for (const z of [-0.15, 0.15])
        rod(chair, aged, [x, 0.43, z], [x * 1.38, 0.015, z * 1.34], 0.021);
    const hoopPoints = [
      [-0.195, 0.43, 0.13],
      [-0.223, 0.69, 0.18],
      [-0.207, 0.88, 0.203],
      [-0.14, 0.965, 0.221],
      [0, 0.995, 0.238],
      [0.14, 0.965, 0.221],
      [0.207, 0.88, 0.203],
      [0.223, 0.69, 0.18],
      [0.195, 0.43, 0.13],
    ];
    curve(
      chair,
      wood,
      hoopPoints,
      0.025,
    );
    // 靠背立柱上下都要接实：顶端取样顶圈中心线落点（管径相交），
    // 底端插进座板（座板顶 0.456），不再悬空留缝。
    const hoopSamples = new T.CatmullRomCurve3(
      hoopPoints.map((a) => V(...a)),
    ).getPoints(240);
    for (const x of [-0.12, 0, 0.12]) {
      let top = hoopSamples[0];
      for (const p of hoopSamples)
        if (Math.abs(p.x - x) < Math.abs(top.x - x)) top = p;
      curve(
        chair,
        aged,
        [
          [x, 0.44, 0.17],
          [x, 0.7, 0.215],
          [top.x, top.y, top.z],
        ],
        0.01,
      );
    }
    // Brushed metal frame, black glass and a dim OLED standby face.
    const pocket = group(desk, -0.045, 0.795, 0.33);
    pocket.rotation.y = 0.32;
    const phoneFrame = surface(0x6d655c, 0.3, { metalness: 0.66, ...finish("brushed", .00022) });
    const phoneGlass = new T.MeshPhysicalMaterial({
      color: 0x161d1b,
      roughness: 0.16,
      clearcoat: 1,
      clearcoatRoughness: 0.16,
    });
    slab(pocket, phoneFrame, 0, 0, 0, 0.089, 0.18, 0.008, 0.013);
    slab(pocket, phoneGlass, 0, 0.008, 0, 0.085, 0.176, 0.0015, 0.012);
    // 待机屏只在 Flutter 卡片边缘露出一线；旧绿色会读成手机壳配色，压成中性暗玻璃。
    const standby = surface(0x141b1a, 0.32, {
      emissive: 0x0d1312,
      emissiveIntensity: 0.6,
    });
    slab(pocket, standby, 0, 0.0097, 0, 0.075, 0.163, 0.0008, 0.009);
    box(pocket, phoneGlass, 0, 0.011, -0.068, 0.028, 0.001, 0.006);
    box(pocket, phoneFrame, 0.045, 0.005, -0.036, 0.002, 0.004, 0.024);
    contact(pocket, 0, -0.001, 0, 0.106, 0.202, 0.72);
    // Brass label, hinged lid and three objects inside the wall box.
    const settingsBox = group(room, -0.98, 1.48, -0.953);
    box(settingsBox, aged, 0, 0, 0.031, 0.34, 0.245, 0.062);
    for (const x of [-0.164, 0.164])
      box(settingsBox, wood, x, 0, 0.09, 0.014, 0.245, 0.13);
    for (const y of [-0.117, 0.117])
      box(settingsBox, wood, 0, y, 0.09, 0.34, 0.014, 0.13);
    const lid = group(settingsBox, 0, 0.122, 0.154);
    box(lid, wood, 0, -0.116, 0, 0.34, 0.237, 0.024);
    box(lid, brass, 0, -0.151, 0.015, 0.116, 0.013, 0.018);
    const settingsProps = group(settingsBox, 0, 0, 0.09);
    // 体验＝上下浮空的方块空岛：泥土底座（减少动效）＋方块树（语言气泡）＋
    // 方块云（降低模糊）＋方块太阳/月亮。
    const dial = group(settingsProps, -0.103, 0.018, 0);
    const islandSoil = surface(0x6b4a2f, 0.92, finish("earth", .00065, true));
    const islandGrass = surface(0x6f8b52, 0.94, finish("leaf", .00035, true));
    const islandLeaf = surface(0x5d7d48, 0.94);
    // 泥土底座：点一下把空岛按住、停止浮动（减少动效），再点松开。
    const islandBase = group(dial, 0, 0, 0);
    box(islandBase, islandSoil, 0, 0, 0, 0.070, 0.016, 0.055);
    box(islandBase, islandGrass, 0, 0.010, 0, 0.070, 0.006, 0.055);
    box(islandBase, islandSoil, 0, -0.016, 0, 0.048, 0.017, 0.038);
    box(islandBase, islandSoil, 0, -0.031, 0, 0.026, 0.014, 0.022);
    // 方块树：树冠上挂像素语言气泡，点开选要说的语言。
    // 树干带根部外扩和一根小枝；树冠三层叠上去，底暗顶亮，两侧各鼓出一块。
    const islandTree = group(dial, 0, 0, 0);
    box(islandTree, wood, -0.014, 0.036, 0, 0.008, 0.052, 0.008);
    box(islandTree, wood, -0.014, 0.016, 0, 0.014, 0.008, 0.012);
    box(islandTree, wood, -0.006, 0.046, 0, 0.012, 0.004, 0.004);
    const islandLeafDark = surface(0x4c6a3c, 0.94);
    const islandLeafLight = surface(0x7c9a58, 0.94);
    box(islandTree, islandLeafDark, -0.014, 0.060, 0, 0.040, 0.014, 0.034);
    box(islandTree, islandLeaf, -0.014, 0.073, 0, 0.032, 0.014, 0.028);
    box(islandTree, islandLeafLight, -0.014, 0.085, 0, 0.020, 0.010, 0.020);
    box(islandTree, islandLeaf, -0.034, 0.064, 0.004, 0.014, 0.012, 0.016);
    box(islandTree, islandLeaf, 0.006, 0.066, -0.004, 0.014, 0.012, 0.016);
    box(islandTree, islandLeafLight, -0.019, 0.092, 0.004, 0.010, 0.006, 0.010);
    const roomAudio=createRoomAudio();
    const chimes=group(islandTree,.003,.046,.013);
    box(chimes,wood,0,.004,0,.016,.002,.003);
    for(const [x,length] of [[-.005,.012],[0,.017],[.005,.014]]){
      box(chimes,brass,x,.003-length/2,0,.0024,length,.0024);
    }
    const labelSprig = group(islandTree, -.034, .056, .017);
    box(labelSprig, wood, -.001,0,.001, .0017,.010,.0017);
    const labelFruit = group(labelSprig, -.001,-.009,.001);
    const appleRed = surface(0xbc4934,.74);
    box(labelFruit,appleRed,0,0,0,.011,.009,.009);
    box(labelFruit,appleRed,0,-.005,0,.007,.002,.006);
    box(labelFruit,islandLeafLight,.0028,.0055,0,.005,.002,.004);
    const labelBloom = group(labelSprig,-.001,-.009,.002);
    const blossomMat = surface(0xffddca,.73);
    for (const [x,y] of [[-1,0],[0,1],[1,0],[0,-1]]) {
      box(labelBloom,blossomMat,.0044*x,.0044*y,0,.0047,.0047,.0035);
    }
    box(labelBloom,surface(0xefb850,.70),0,0,.0015,.0048,.0048,.004);
    const islandOrbMat = surface(0xf2c45a, 0.86);
    const islandOrb = box(dial, islandOrbMat, 0.022, 0.062, -0.004,
      0.014, 0.014, 0.014);
    // 方块云：毛玻璃的"糊"用雾实体化；降低模糊＝云散一半、变淡。
    const islandCloud = group(dial, 0.052, 0.045, 0.012);
    const cloudMat = surface(0xf3ecdc, 0.95, { transparent: true, opacity: 0.92 });
    const cloudFar = group(islandCloud, -0.018, 0.012, -0.012);
    box(cloudFar, cloudMat, 0, 0, 0, 0.020, 0.012, 0.016);
    box(cloudFar, cloudMat, 0.013, -0.002, 0.004, 0.012, 0.008, 0.012);
    const cloudNear = group(islandCloud, 0.016, -0.012, 0.014);
    box(cloudNear, cloudMat, 0, 0, 0, 0.018, 0.011, 0.014);
    // 空岛近景：岛自己从收纳盒里飞到镜头正前方，房间整屏虚化只留岛清晰
    // （照抱枕那套：独立图层 + 离屏虚化背景）。
    const ISLAND_LAYER = 11;
    const islandHome = dial.position.clone();
    let islandClock = 0,
      islandMotion = null,
      islandLayerReady = false,
      reportedIslandRect = "";
    function layoutIsland(now) {
      if (!islandMotion) return;
      const u = Math.min(1, (now - islandMotion.start) / islandMotion.ms);
      islandClock =
        islandMotion.from +
        (islandMotion.to - islandMotion.from) * (u * u * (3 - 2 * u));
      if (u === 1) {
        islandClock = islandMotion.to;
        islandMotion = null;
        // 落定后才上报气泡矩形：飞的过程中岛还在动，报早了气泡会错位。
        if (mode === "island" && !transition) {
          send("island:open:" + JSON.stringify(islandBubbleRect()));
        }
      } else invalidate();
    }
    // 系统＝一大一小两枚咬合齿轮，在同一块控制面板里持续运转。
    const files = group(settingsProps, 0, -0.009, 0);
    files.name = "cabinet-clockwork";
    const patina = surface(0x41534f,.55,finish("brushed",.00014));
    function plate(w,h,r,d,m,z) {
      const geo = new T.ExtrudeGeometry(roundedFace(w,h,r),{
        depth:d,bevelEnabled:true,bevelSize:.00065,bevelThickness:.00065,bevelSegments:2});
      return mesh(files,geo,m,0,0,z);
    }
    plate(.076,.098,.006,.009,aged,-.005);
    plate(.072,.094,.005,.002,brass,.0046);
    plate(.069,.091,.004,.002,patina,.0068);
    for (const x of [-.029,.029]) for (const y of [-.039,.039]) {
      cylinder(files,brass,x,y,.0101,.00185,.00185,.0016).rotation.x=Math.PI/2;
      box(files,ink,x,y,.011,.0023,.00034,.0003).rotation.z=x*y*510;
    }
    const gearBig=buildSettingsCog(T,.0186,12,.004,brass,patina,brass);
    const gearSmall=buildSettingsCog(T,.0124,8,.004,ivory,patina,brass);
    files.add(gearBig,gearSmall);
    gearBig.position.set(-.0105,-.0105,.013);
    gearSmall.position.set(.0143,.0081,.013);
    // 关于＝抱枕：正面印拥爱 logo 与版本号。抱枕前面右边的爱心＝支持作者、
    // 左边的卷轴＝用户协议，抱枕后面左边的喇叭＝更新公告；抱枕本身仍进「关于」页。
    function pillowSurface(w, h, t, seg, side) {
      const positions = [],
        uvs = [],
        indices = [],
        row = seg + 1;
      for (let j = 0; j <= seg; j++) {
        for (let i = 0; i <= seg; i++) {
          const u = (i / seg) * 2 - 1,
            v = (j / seg) * 2 - 1;
          // 四边中部被缝线收一点、四角留尖；鼓面在缝线处归零，正反两片在边上合缝。
          const bulge = Math.sqrt(Math.max(0, (1 - u * u) * (1 - v * v)));
          positions.push(
            (w / 2) * u * (1 - 0.1 * (1 - v * v)),
            (h / 2) * v * (1 - 0.1 * (1 - u * u)),
            side * (t / 2) * bulge,
          );
          uvs.push(i / seg, j / seg);
        }
      }
      for (let j = 0; j < seg; j++) {
        for (let i = 0; i < seg; i++) {
          const a = j * row + i,
            b = a + 1,
            c = a + row,
            d = c + 1;
          if (side > 0) indices.push(a, b, d, a, d, c);
          else indices.push(a, d, b, a, c, d);
        }
      }
      const geometry = new T.BufferGeometry();
      geometry.setAttribute(
        "position",
        new T.Float32BufferAttribute(positions, 3),
      );
      geometry.setAttribute("uv", new T.Float32BufferAttribute(uvs, 2));
      geometry.setIndex(indices);
      geometry.computeVertexNormals();
      return geometry;
    }
    const pillowCanvas = document.createElement("canvas");
    pillowCanvas.width = 384;
    pillowCanvas.height = 512;
    const pillowContext = pillowCanvas.getContext("2d");
    const pillowTexture = new T.CanvasTexture(pillowCanvas);
    pillowTexture.colorSpace = T.SRGBColorSpace;
    pillowTexture.anisotropy = Math.min(
      4,
      renderer.capabilities.getMaxAnisotropy(),
    );
    // 应用图标当抱枕正面的 logo，贴图由 window_home.dart 内联成 data URI。
    let pillowVersion = "";
    const pillowLogo = new Image();
    pillowLogo.onload = () => drawPillow(pillowVersion);
    pillowLogo.src = window.roomTextures?.["pillow-logo.webp"] || "";

    function drawPillow(version) {
      pillowVersion = version;
      const ctx = pillowContext,
        w = pillowCanvas.width,
        h = pillowCanvas.height;
      ctx.fillStyle = "#e4d8be";
      ctx.fillRect(0, 0, w, h);
      // 拥爱 logo：直接印用户给的应用图标。图标自带一圈留白，走 multiply 让白底
      // 融进布料、只留蓝色标记；标记约占图标宽 0.78，所以整图放到 2.55u。
      const cx = w / 2,
        cy = h * 0.36,
        u = w * 0.28;
      if (pillowLogo.complete && pillowLogo.naturalWidth) {
        const side = u * 2.55;
        ctx.globalCompositeOperation = "multiply";
        ctx.drawImage(pillowLogo, cx - side / 2, cy - side / 2, side, side);
        ctx.globalCompositeOperation = "source-over";
      }
      // 版本号印在 logo 下方，字号按宽度自动收。
      if (version) {
        let size = 34;
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        do {
          ctx.font = `600 ${size}px "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif`;
          size -= 2;
        } while (size >= 18 && ctx.measureText(version).width > w * 0.84);
        ctx.fillStyle = "#5c4738";
        ctx.fillText(version, cx, h * 0.62, w * 0.72);
      }
      pillowTexture.needsUpdate = true;
    }
    drawPillow("");
    const pillow = group(settingsProps, 0.109, 0.006, 0.012);
    pillow.rotation.x = -0.09;
    const pillowCloth = {
      metalness: 0,
      normalMap: cloth.normalMap,
      roughnessMap: cloth.roughnessMap,
    };
    mesh(pillow, pillowSurface(0.06, 0.082, 0.032, 20, 1),
      surface(0xffffff, 0.98, { ...pillowCloth, map: pillowTexture }), 0, 0, 0);
    mesh(pillow, pillowSurface(0.06, 0.082, 0.032, 20, -1),
      surface(0xe4d8be, 0.98, pillowCloth), 0, 0, 0);
    // The welt follows the pinched pillow edge on all four sides.
    const weltPoints=[];
    for (let edge=0;edge<4;edge++) for (let j=0;j<20;j++) {
      const t=-1+j/10;
      const [u,v]=[[t,-1],[1,t],[-t,1],[-1,-t]][edge];
      weltPoints.push(V(.030*u*(1-.10*(1-v*v)),.041*v*(1-.10*(1-u*u)),0));
    }
    mesh(pillow,new T.TubeGeometry(new T.CatmullRomCurve3(weltPoints,true),100,.00068,8,true),
      surface(0xb99d76,.95,finish("fabric",.00012)),0,0,0);
    // 爱心＝支持作者：挤出的心形，摆在抱枕前面右边。
    const supportHeart = group(settingsProps, 0.127, -0.044, 0.029);
    supportHeart.rotation.set(-0.2, -0.16, 0.05);
    {
      // Two stuffed faces meet at a bound seam. The cleft and lobes are in the silhouette.
      const shape=new T.Shape();
      shape.moveTo(0,-.021);
      shape.bezierCurveTo(-.006,-.014,-.021,-.006,-.020,.007);
      shape.bezierCurveTo(-.020,.021,-.006,.025,0,.013);
      shape.bezierCurveTo(.009,.026,.022,.019,.020,.006);
      shape.bezierCurveTo(.019,-.004,.010,-.012,0,-.021);
      const outline=shape.getSpacedPoints(80).slice(0,-1);
      const heartCloth=surface(0xb7524a,.83,finish("fabric",.00025,true));
      const vertices=[],indices=[],rings=18,n=outline.length;
      for (let j=0;j<=rings;j++) {
        const a=Math.PI*j/rings, f=Math.max(.001,Math.sin(a));
        for (let i=0;i<n;i++) {
          vertices.push(outline[i].x*f,outline[i].y*f,.0085*Math.cos(a));
          if (j<rings) {
            const k=j*n+i,next=j*n+(i+1)%n;
            indices.push(k,next,next+n,k,next+n,k+n);
          }
        }
      }
      const shell=new T.BufferGeometry();
      shell.setAttribute("position",new T.Float32BufferAttribute(vertices,3));
      shell.setIndex(indices);shell.computeVertexNormals();
      mesh(supportHeart,shell,heartCloth,0,0,0);
      const seam=outline.map(p=>V(p.x,p.y,0));
      mesh(supportHeart,new T.TubeGeometry(new T.CatmullRomCurve3(seam,true),96,.00052,7,true),
        surface(0x913c38,.91),0,0,0);
      const stitches=[];
      for (let i=0;i<n;i+=2) for (const p of [outline[i],outline[i+1]]) stitches.push(p.x*.963,p.y*.963,.00235);
      const stitching=new T.BufferGeometry();
      stitching.setAttribute("position",new T.Float32BufferAttribute(stitches,3));
      supportHeart.add(new T.LineSegments(stitching,new T.LineBasicMaterial({color:0xd9947e})));
    }
    // 卷轴＝用户协议：纸缠在两根木杆上，两头露出杆头与黄铜帽。
    // 收着时两卷纸上下贴在一起；点开后就是这一件东西飞到屏幕前、
    // 两卷分开把纸放出来（卷上的纸越放越少，最后露出木杆），收起时卷回去再飞回抱枕旁。
    const AGREEMENT_LP = 0.03, // 纸宽（也是每卷纸的长度）
      AGREEMENT_RC = 0.0042, // 收着时每卷纸的半径
      AGREEMENT_RR = 0.0011; // 木杆半径
    const agreementScroll = group(settingsProps, 0.072, -0.047, 0.029);
    agreementScroll.rotation.set(-0.28, 0.1, -0.07);
    const scrollPaper = surface(0xf3e2c0, 1, {
      metalness: 0,
      map: texture("parchment.webp", true),
      side: T.DoubleSide,
    });
    const scrollRod = surface(0x6b4a2a, 0.7, finish("wood", .00018, true));
    // 铜帽：比房间通用黄铜亮一档，展开后两头才看得出是黄铜帽。
    const scrollBrass = surface(0xa67434, 0.43, { metalness: 0.34, ...finish("brushed", .00024) });
    // 一卷：木杆贯穿（两头露头）＋缠在杆上的纸卷＋两端铜帽。
    function agreementRoll() {
      const g = new T.Group();
      agreementScroll.add(g);
      cylinder(g, scrollRod, 0, 0, 0, AGREEMENT_RR, AGREEMENT_RR, AGREEMENT_LP * 1.12)
        .rotation.z = Math.PI / 2;
      const paperRoll = cylinder(
        g, scrollPaper, 0, 0, 0, AGREEMENT_RC, AGREEMENT_RC, AGREEMENT_LP);
      paperRoll.rotation.z = Math.PI / 2;
      // 卷层：沿卷身两道略深的细环，跟着纸卷一起变细
      for (const y of [-0.008, 0.008])
        cylinder(paperRoll, aged, 0, y, 0,
          AGREEMENT_RC * 1.03, AGREEMENT_RC * 1.03, 0.0006);
      for (const sign of [-1,1]) {
        const pts=[];
        for(let i=0;i<=64;i++) {
          const t=i/64,r=.0014+.0027*t,a=t*Math.PI*5;
          pts.push(V(r*Math.cos(a),sign*(AGREEMENT_LP/2+.00006),r*Math.sin(a)));
        }
        mesh(paperRoll,new T.TubeGeometry(new T.CatmullRomCurve3(pts),64,.00011,5,false),
          scrollRod,0,0,0);
        cylinder(g,scrollRod,sign*AGREEMENT_LP*.55,0,0,.0023,.0023,.0016).rotation.z=Math.PI/2;
      }
      // 铜帽扣在杆头（纸卷之外露出的那一截）
      for (const side of [-1, 1])
        cylinder(g, scrollBrass, side * (AGREEMENT_LP * 0.56 + 0.0006), 0, 0,
          0.0014, 0.0014, 0.0011).rotation.z = Math.PI / 2;
      return { group: g, paper: paperRoll };
    }
    const agreementTopRoll = agreementRoll();
    const agreementBotRoll = agreementRoll();
    // 展开后两卷之间的那张纸：宽＝纸宽，高跟着两卷的间距走。
    const agreementSheet = mesh(
      agreementScroll, new T.PlaneGeometry(1, 1), scrollPaper, 0, 0, 0);
    agreementSheet.visible = false;
    agreementTopRoll.group.position.y = AGREEMENT_RC;
    agreementBotRoll.group.position.y = -AGREEMENT_RC;
    // 喇叭＝更新公告：铜喇叭口朝左，从抱枕后面探出半截。
    const announceHorn = group(settingsProps, 0.074, 0.016, -0.011);
    announceHorn.rotation.set(0, 0.2, -0.16);
    // Revolve the inner and outer bell in one shell, leaving the mouth hollow.
    const bellProfile=[[-.024,.0175],[-.023,.0179],[-.021,.0168],[-.017,.0128],
      [-.009,.0081],[.002,.0052],[.012,.0046],[.017,.0038],[.017,.0028],
      [.002,.0041],[-.009,.0071],[-.017,.0119],[-.021,.0158],[-.024,.0168],[-.024,.0175]];
    mesh(announceHorn,new T.LatheGeometry(bellProfile.reverse().map(([x,r])=>new T.Vector2(r,-x)),48),
      brass,0,0,0).rotation.z=Math.PI/2;
    for (const [x,r,h] of [[-.023,.0175,.00085],[.005,.0052,.0008],[.014,.0047,.001]]) {
      mesh(announceHorn,new T.TorusGeometry(r,h,8,48),brass,x,0,0).rotation.y=Math.PI/2;
    }
    cylinder(announceHorn,ink,.016,0,0,.0029,.0029,.0007).rotation.z=Math.PI/2;
    curve(announceHorn,aged,[[.010,-.0034,0],[.012,-.009,0],[.005,-.014,0],[-.003,-.013,0],[-.005,-.007,0]],.0016);
    // 三件伴随物不在盒子里单摆：点「关于」/抱枕后，抱枕飞到屏幕中间，它们才围上来。
    supportHeart.visible = agreementScroll.visible = announceHorn.visible = false;
    const aboutItems = [
      { root: supportHeart, size: [0.95, 0.95, 0.95], at: [0.032, -0.026, -0.026] },
      { root: agreementScroll, size: [1.1, 1.1, 1.1], at: [-0.032, -0.031, -0.024] },
      { root: announceHorn, size: [1, 1, 1], at: [-0.031, 0.002, 0.024] },
    ];
    for (const item of aboutItems) {
      item.home = {
        position: item.root.position.clone(),
        quaternion: item.root.quaternion.clone(),
      };
    }
    // 「关于」近景那几件（抱枕/爱心/卷轴）换成自己的透明材质副本：
    // 打开更新公告时它们在清晰层里按进度淡出，自动融进虚化与压暗。
    // （brass / aged / paper 是全屋共用的材质，不能直接改它们的透明度。）
    const aboutFade = [];
    {
      const own = new Map();
      [pillow, supportHeart, agreementScroll].forEach((root) =>
        root.traverse((node) => {
          if (!(node.isMesh || node.isLineSegments) || !node.material) return;
          let copy = own.get(node.material);
          if (!copy) {
            copy = node.material.clone();
            copy.transparent = true;
            own.set(node.material, copy);
            aboutFade.push(copy);
          }
          node.material = copy;
        }),
      );
    }
    function fadeAbout(opacity) {
      for (const m of aboutFade) m.opacity = opacity;
    }
    const aboutHome = {
      position: pillow.position.clone(),
      quaternion: pillow.quaternion.clone(),
    };
    const ABOUT_LAYER = 8;

    // ===== 更新公告：点喇叭，喇叭沿左弧线飞到屏幕前、喇叭口朝右，喷出近几次更新的小纸条 =====
    // 点喇叭再喷一条更早的；点纸条由 Flutter 把那张纸条飞到屏幕前展开成详情。
    const ANNOUNCE_LAYER = 12;
    const hornItem = aboutItems.find((item) => item.root === announceHorn);
    let announceClock = 0,
      announceMotion = null,
      announceFrom = null,
      announceOpen = false,
      announceLayerReady = false,
      announceDetail = false,
      announceDetailT = 0,
      reportedAnnounce = "";
    function layoutAnnounce(now) {
      if (!announceMotion) return;
      const u = Math.min(1, (now - announceMotion.start) / announceMotion.ms);
      announceClock =
        announceMotion.from +
        (announceMotion.to - announceMotion.from) * (u * u * (3 - 2 * u));
      if (u === 1) {
        announceClock = announceMotion.to;
        announceMotion = null;
      } else invalidate();
    }
    // 喇叭落定后：喇叭口在屏幕上的位置、喇叭口朝向、画布尺寸；
    // 纸条由 Flutter 从喇叭口喷出去，再按重力掉到下方。
    function announceView() {
      const w = canvas.clientWidth,
        h = canvas.clientHeight;
      announceHorn.updateWorldMatrix(true, false);
      const a = announceHorn.localToWorld(V(-0.0236, 0, 0)).project(camera);
      const b = announceHorn.localToWorld(V(-0.0336, 0, 0)).project(camera);
      let dx = (b.x - a.x) * w,
        dy = -(b.y - a.y) * h;
      const len = Math.hypot(dx, dy) || 1;
      dx /= len;
      dy /= len;
      return {
        mouth: [Math.round(((a.x + 1) * w) / 2), Math.round(((1 - a.y) * h) / 2)],
        dir: [Math.round(dx * 1000) / 1000, Math.round(dy * 1000) / 1000],
        width: w,
        height: h,
      };
    }
    function openAnnounce() {
      if (mode !== "cabinet" || transition || inputLocked) return;
      if (!aboutOpen || announceOpen || announceMotion) return;
      announceOpen = true;
      announceDetail = false;
      reportedAnnounce = "";
      // 起点＝喇叭此刻在抱枕旁的姿态（关于近景里它已经不在货架原位了），
      // 用原位当起点会先跳到右边再飞回来。
      announceHorn.updateWorldMatrix(true, false);
      announceFrom = {
        position: announceHorn.getWorldPosition(V(0, 0, 0)),
        quaternion: announceHorn.quaternion.clone(),
      };
      announceMotion = {
        from: announceClock,
        to: 1,
        start: performance.now(),
        ms: cfg.still ? 1 : 760,
      };
      document.body.classList.add("announce-open");
      invalidate();
    }
    function closeAnnounce() {
      if (!announceOpen) return;
      announceOpen = false;
      announceDetail = false;
      reportedAnnounce = "";
      document.body.classList.remove("announce-open");
      send("announce:close");
      announceMotion = {
        from: announceClock,
        to: 0,
        start: performance.now(),
        ms: cfg.still ? 1 : 480,
      };
      invalidate();
    }
    // 纸条详情开着时，点纸外（或按返回）只收详情，喇叭和其余纸条留着。
    function closeAnnounceDetail() {
      if (!announceDetail) return;
      announceDetail = false;
      send("announce:outside");
      invalidate();
    }
    window.roomAnnounce = (open) => (open ? openAnnounce() : closeAnnounce());
    window.roomAnnounceDetail = (on) => {
      announceDetail = !!on;
      invalidate();
    };

    // ===== 用户协议：点卷轴，这一卷自己飞到屏幕前，两卷分开把纸放出来 =====
    // 收着时它就是抱枕旁那一卷；展开、卷起都是同一件东西在动，
    // 不再是「架子上那卷消失、屏幕上另冒出一张纸」。
    const AGREEMENT_LAYER = 13;
    let agreementState = "idle"; // idle | flying | open | returning
    let agreementFly = 0; // 0＝在抱枕旁 1＝落到屏幕前
    let agreementMotion = null;
    let agreementFrom = null;
    let agreementPose = null; // Flutter 卡片给的 [中心x, 中心y, 宽, 高, 展开度]
    let agreementOpenT = 0;
    let agreementLayerReady = false;
    // 落点：纸面正对镜头、离镜头 20cm（在抱枕之前），纸宽对齐卡片给的宽。
    function agreementSeat() {
      const w = canvas.clientWidth,
        h = canvas.clientHeight;
      const pose = agreementPose;
      const cx = pose ? pose[0] : w / 2;
      const cy = pose ? pose[1] : h * 0.42;
      const pw = pose ? pose[2] : w * 0.82;
      const ph = pose ? pose[3] : h * 0.66;
      const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
      const dist = 0.2;
      const unit = (2 * dist * halfHeight) / h; // 该距离上 1 像素对应的世界长度
      const forward = camera.getWorldDirection(V(0, 0, 0));
      const right = V(1, 0, 0).applyQuaternion(camera.quaternion);
      const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
      const seat = camera.position
        .clone()
        .addScaledVector(forward, dist)
        .addScaledVector(right, (cx - w / 2) * unit)
        .addScaledVector(up, (h / 2 - cy) * unit);
      return {
        seat,
        scale: (pw * unit) / AGREEMENT_LP,
        // 纸的平整部分在局部单位下的高度（整张纸高按纸宽比例换算）
        paperH: (ph / pw) * AGREEMENT_LP,
        quat: camera.quaternion.clone(),
      };
    }
    // 两卷与纸的摆位：收着时两卷贴在一起；展开时两卷分开、纸从中间放出来，
    // 卷上的纸按面积守恒变细（r² 随剩余纸长线性变），放完就露出木杆。
    function layoutAgreementParts(open, paperH) {
      const e = Math.max(0, Math.min(1, open));
      const rodIn = AGREEMENT_RR * 0.94;
      const r = Math.sqrt(
        rodIn * rodIn + (AGREEMENT_RC * AGREEMENT_RC - rodIn * rodIn) * (1 - e),
      );
      const half = paperH / 2 + r;
      for (const [roll, sign] of [[agreementTopRoll, 1], [agreementBotRoll, -1]]) {
        roll.group.position.y = sign * half;
        roll.group.rotation.x = sign * e * Math.PI * 3;
        roll.paper.scale.set(r / AGREEMENT_RC, 1, r / AGREEMENT_RC);
      }
      agreementSheet.visible = e > 0.01;
      agreementSheet.scale.set(AGREEMENT_LP, Math.max(1e-5, half * 2), 1);
    }
    // 记下卷轴此刻在世界里的位置/朝向/大小：飞出去、飞回来都以它为起点和终点。
    function captureAgreementFrom() {
      agreementScroll.updateWorldMatrix(true, false);
      agreementFrom = {
        position: agreementScroll.getWorldPosition(V(0, 0, 0)),
        quaternion: agreementScroll.quaternion.clone(),
        scale: agreementScroll.scale.clone(),
      };
    }
    function openAgreement() {
      if (mode !== "cabinet" || transition || inputLocked) return;
      if (!aboutOpen || agreementState !== "idle") return;
      captureAgreementFrom();
      agreementState = "flying";
      agreementMotion = {
        from: agreementFly,
        to: 1,
        start: performance.now(),
        ms: cfg.still ? 1 : 460,
      };
      document.body.classList.add("agreement-open");
      // 房间暂停时没有逐帧推进：直接落到屏幕前，让卡片照常打开。
      if (paused) {
        agreementMotion = null;
        agreementFly = 1;
        agreementState = "open";
        send("agreement");
      }
      invalidate();
    }
    function closeAgreement(fromRoom) {
      if (agreementState !== "open" && agreementState !== "flying") return;
      // 场景侧主动收（例如镜头要离开收纳盒）：让 Flutter 的协议卡片一起关掉。
      if (fromRoom && agreementState === "open") send("card:dismiss");
      agreementState = "returning";
      agreementMotion = {
        from: agreementFly,
        to: 0,
        start: performance.now(),
        ms: cfg.still ? 1 : 420,
      };
      if (paused) {
        // 房间暂停时没有逐帧推进：直接把卷轴放回抱枕旁，重绘一次。
        agreementMotion = null;
        agreementFly = 0;
        agreementOpenT = 0;
        agreementState = "idle";
        document.body.classList.remove("agreement-open");
        settleAgreementHome();
        repaintAgreement();
        return;
      }
      invalidate();
    }
    // 卷轴回到抱枕旁：两卷收拢、位置朝向大小复原、图层还给「关于」那层。
    function settleAgreementHome() {
      layoutAgreementParts(0, 0);
      if (agreementFrom) {
        agreementScroll.position.copy(
          settingsProps.worldToLocal(agreementFrom.position.clone()),
        );
        agreementScroll.quaternion.copy(agreementFrom.quaternion);
        agreementScroll.scale.copy(agreementFrom.scale);
      }
      agreementScroll.traverse((node) => node.layers.set(ABOUT_LAYER));
    }
    // 每帧：推进飞行、按展开度摆两卷与纸、换图层。
    function layoutAgreement(now) {
      if (agreementState === "idle") return;
      if (agreementMotion) {
        const u = Math.min(1, (now - agreementMotion.start) / agreementMotion.ms);
        const k = u * u * (3 - 2 * u);
        agreementFly =
          agreementMotion.from + (agreementMotion.to - agreementMotion.from) * k;
        if (u === 1) {
          agreementFly = agreementMotion.to;
          agreementMotion = null;
          if (agreementState === "flying") {
            // 落定后才让 Flutter 开协议卡片：卡片一开，展开度就由它推。
            agreementState = "open";
            send("agreement");
          } else if (agreementState === "returning") {
            // 飞回抱枕旁：两卷收拢、卷轴放回原位，然后收工。
            agreementState = "idle";
            document.body.classList.remove("agreement-open");
            settleAgreementHome();
            return;
          }
        } else invalidate();
      }
      // 展开度跟着卡片走；卡片收起后（pose 没了）就是卷着的。
      agreementOpenT = agreementPose
        ? Math.max(0, Math.min(1, Number(agreementPose[4]) || 0))
        : 0;
      const s = agreementSeat();
      const travel = smooth(0, 0.92, agreementFly);
      const turn = smooth(0.06, 0.94, agreementFly);
      const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
      const localQuat = settingsProps
        .getWorldQuaternion(new T.Quaternion())
        .invert()
        .multiply(s.quat);
      const point = agreementFrom.position
        .clone()
        .lerp(s.seat, travel)
        .addScaledVector(up, Math.sin(Math.PI * agreementFly) * 0.012);
      agreementScroll.position.copy(settingsProps.worldToLocal(point));
      agreementScroll.quaternion.copy(agreementFrom.quaternion).slerp(localQuat, turn);
      agreementScroll.scale.set(
        agreementFrom.scale.x + (s.scale - agreementFrom.scale.x) * travel,
        agreementFrom.scale.y + (s.scale - agreementFrom.scale.y) * travel,
        agreementFrom.scale.z + (s.scale - agreementFrom.scale.z) * travel,
      );
      layoutAgreementParts(agreementOpenT, s.paperH * agreementOpenT);
      if (!agreementLayerReady) {
        agreementLayerReady = true;
        scene.traverse((node) => {
          if (node.isLight) node.layers.enable(AGREEMENT_LAYER);
        });
      }
      agreementScroll.traverse((node) => node.layers.set(AGREEMENT_LAYER));
    }

    // ===== 支持作者：点爱心后爱心居中放大，8 个官方媒体图标绕其在水平面公转 =====
    const SUPPORT_LAYER = 9;
    const BRAND_ICONS = [
    {key:'wechat', color:'#087740', path:'M8.691 2.188C3.891 2.188 0 5.476 0 9.53c0 2.212 1.17 4.203 3.002 5.55a.59.59 0 0 1 .213.665l-.39 1.48c-.019.07-.048.141-.048.213 0 .163.13.295.29.295a.326.326 0 0 0 .167-.054l1.903-1.114a.864.864 0 0 1 .717-.098 10.16 10.16 0 0 0 2.837.403c.276 0 .543-.027.811-.05-.857-2.578.157-4.972 1.932-6.446 1.703-1.415 3.882-1.98 5.853-1.838-.576-3.583-4.196-6.348-8.596-6.348zM5.785 5.991c.642 0 1.162.529 1.162 1.18a1.17 1.17 0 0 1-1.162 1.178A1.17 1.17 0 0 1 4.623 7.17c0-.651.52-1.18 1.162-1.18zm5.813 0c.642 0 1.162.529 1.162 1.18a1.17 1.17 0 0 1-1.162 1.178 1.17 1.17 0 0 1-1.162-1.178c0-.651.52-1.18 1.162-1.18zm5.34 2.867c-1.797-.052-3.746.512-5.28 1.786-1.72 1.428-2.687 3.72-1.78 6.22.942 2.453 3.666 4.229 6.884 4.229.826 0 1.622-.12 2.361-.336a.722.722 0 0 1 .598.082l1.584.926a.272.272 0 0 0 .14.047c.134 0 .24-.111.24-.247 0-.06-.023-.12-.038-.177l-.327-1.233a.582.582 0 0 1-.023-.156.49.49 0 0 1 .201-.398C23.024 18.48 24 16.82 24 14.98c0-3.21-2.931-5.837-6.656-6.088V8.89c-.135-.01-.27-.027-.407-.03zm-2.53 3.274c.535 0 .969.44.969.982a.976.976 0 0 1-.969.983.976.976 0 0 1-.969-.983c0-.542.434-.982.97-.982zm4.844 0c.535 0 .969.44.969.982a.976.976 0 0 1-.969.983.976.976 0 0 1-.969-.983c0-.542.434-.982.969-.982z'},
    {key:'aifadian', color:'#6a41a7', path:'M9 14.234a.567.567 0 1 0 0 1.134.567.567 0 0 0 0-1.134m5.351 1.705a.567.567 0 1 0 0 1.135.567.567 0 0 0 0-1.135m8.401 1.436c-.189.095-.461.1-.713.013-.169-.06-.352-.116-.534-.172-.339-.104-.904-.276-1.011-.407a.533.533 0 1 0-.853.643c.059.08.139.146.22.209-.816 1.131-4.398 3.382-9.464 2.273-2.283-.5-3.819-1.413-4.444-2.639-.451-.885-.348-1.797-.133-2.293.62-1.29 5.097-4.261 7.955-5.943a.537.537 0 0 0 .188-.733c-.149-.254-.49-.356-.73-.189-.231.135-1.015.601-2.015 1.236-.338-.227-.923-.508-1.86-.6-1.486-.148-4.92-.805-6.029-1.275C2.535 7.162.731 6.27 1.131 5.267c.092-.234.527-.613 1.47-.974a8.5 8.5 0 0 1 1.995-.492l-.212.103c-.642.312-1.343.662-1.813 1.075-.034-.022-.07-.044-.094-.069a.527.527 0 0 0-.754-.017.533.533 0 0 0-.017.756c.19.2.471.35.829.465l.039.014c1.245.383 3.458.336 6.578.211 1.345-.052 2.615-.102 3.674-.082 3.512.07 6.152 1.469 8.07 4.279 1.178 1.725.753 3.426.079 4.903a1.4 1.4 0 0 1-.231-.222.54.54 0 0 0-.75-.085.535.535 0 0 0-.086.751c.109.137.665.778 1.355.724l.037-.002c.021-.003.042.001.064-.003.472-.086.768-.063 1.045.111.367.232.547.37.511.485-.021.073-.076.125-.168.177M8.19 11.418l-.315.231a1.6 1.6 0 0 1-.243-.32c.123-.038.33.007.558.089m14.733 4.356a1.9 1.9 0 0 0-.81-.27c.632-1.544 1.034-3.565-.336-5.572-2.096-3.072-5.101-4.668-8.93-4.744-1.091-.022-2.377.029-3.737.083-1.58.063-3.683.145-5.112.027.285-.155.588-.304.851-.431 1.006-.49 1.797-.872 1.535-1.548-.137-.396-.547-.603-1.219-.618C3.748 2.669.688 3.489.138 4.872c-.31.779-.361 2.282 2.775 3.61 1.29.548 4.934 1.216 6.341 1.355.397.039.701.119.931.205a75 75 0 0 0-.986.664c-.577-.329-1.521-.718-2.226-.237a.94.94 0 0 0-.435.768c-.01.385.224.763.486 1.066-1.038.83-1.877 1.634-2.175 2.253-.332.762-.467 2.008.153 3.224.786 1.544 2.524 2.62 5.166 3.199 3.454.755 6.437.075 8.411-.966 1.099-.579 1.878-1.27 2.257-1.887l.356.113c.169.051.338.103.496.159.522.181 1.1.157 1.545-.068l.025-.013c.336-.177.577-.46.683-.803.285-.922-.528-1.432-1.018-1.74'},
    {key:'douyin', color:'#161823', path:'M12.525.02c1.31-.02 2.61-.01 3.91-.02.08 1.53.63 3.09 1.75 4.17 1.12 1.11 2.7 1.62 4.24 1.79v4.03c-1.44-.05-2.89-.35-4.2-.97-.57-.26-1.1-.59-1.62-.93-.01 2.92.01 5.84-.02 8.75-.08 1.4-.54 2.79-1.35 3.94-1.31 1.92-3.58 3.17-5.91 3.21-1.43.08-2.86-.31-4.08-1.03-2.02-1.19-3.44-3.37-3.65-5.71-.02-.5-.03-1-.01-1.49.18-1.9 1.12-3.72 2.58-4.96 1.66-1.44 3.98-2.13 6.15-1.72.02 1.48-.04 2.96-.04 4.44-.99-.32-2.15-.23-3.02.37-.63.41-1.11 1.04-1.36 1.75-.21.51-.15 1.07-.14 1.61.24 1.64 1.82 3.02 3.5 2.87 1.12-.01 2.19-.66 2.77-1.61.19-.33.4-.67.41-1.06.1-1.79.06-3.57.07-5.36.01-4.03-.01-8.05.02-12.07z'},
    {key:'qq', color:'#05698e', path:'M21.395 15.035a40 40 0 0 0-.803-2.264l-1.079-2.695c.001-.032.014-.562.014-.836C19.526 4.632 17.351 0 12 0S4.474 4.632 4.474 9.241c0 .274.013.804.014.836l-1.08 2.695a39 39 0 0 0-.802 2.264c-1.021 3.283-.69 4.643-.438 4.673.54.065 2.103-2.472 2.103-2.472 0 1.469.756 3.387 2.394 4.771-.612.188-1.363.479-1.845.835-.434.32-.379.646-.301.778.343.578 5.883.369 7.482.189 1.6.18 7.14.389 7.483-.189.078-.132.132-.458-.301-.778-.483-.356-1.233-.646-1.846-.836 1.637-1.384 2.393-3.302 2.393-4.771 0 0 1.563 2.537 2.103 2.472.251-.03.581-1.39-.438-4.673'},
    {key:'github', color:'#24292F', path:'M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12'},
    {key:'x', color:'#000000', path:'M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z'},
    {key:'telegram', color:'#146899', path:'M11.944 0A12 12 0 0 0 0 12a12 12 0 0 0 12 12 12 12 0 0 0 12-12A12 12 0 0 0 12 0a12 12 0 0 0-.056 0zm4.962 7.224c.1-.002.321.023.465.14a.506.506 0 0 1 .171.325c.016.093.036.306.02.472-.18 1.898-.962 6.502-1.36 8.627-.168.9-.499 1.201-.82 1.23-.696.065-1.225-.46-1.9-.902-1.056-.693-1.653-1.124-2.678-1.8-1.185-.78-.417-1.21.258-1.91.177-.184 3.247-2.977 3.307-3.23.007-.032.014-.15-.056-.212s-.174-.041-.249-.024c-.106.024-1.793 1.14-5.061 3.345-.48.33-.913.49-1.302.48-.428-.008-1.252-.241-1.865-.44-.752-.245-1.349-.374-1.297-.789.027-.216.325-.437.893-.663 3.498-1.524 5.83-2.529 6.998-3.014 3.332-1.386 4.025-1.627 4.476-1.635z'},
    {key:'discord', color:'#444fb4', path:'M20.317 4.3698a19.7913 19.7913 0 00-4.8851-1.5152.0741.0741 0 00-.0785.0371c-.211.3753-.4447.8648-.6083 1.2495-1.8447-.2762-3.68-.2762-5.4868 0-.1636-.3933-.4058-.8742-.6177-1.2495a.077.077 0 00-.0785-.037 19.7363 19.7363 0 00-4.8852 1.515.0699.0699 0 00-.0321.0277C.5334 9.0458-.319 13.5799.0992 18.0578a.0824.0824 0 00.0312.0561c2.0528 1.5076 4.0413 2.4228 5.9929 3.0294a.0777.0777 0 00.0842-.0276c.4616-.6304.8731-1.2952 1.226-1.9942a.076.076 0 00-.0416-.1057c-.6528-.2476-1.2743-.5495-1.8722-.8923a.077.077 0 01-.0076-.1277c.1258-.0943.2517-.1923.3718-.2914a.0743.0743 0 01.0776-.0105c3.9278 1.7933 8.18 1.7933 12.0614 0a.0739.0739 0 01.0785.0095c.1202.099.246.1981.3728.2924a.077.077 0 01-.0066.1276 12.2986 12.2986 0 01-1.873.8914.0766.0766 0 00-.0407.1067c.3604.698.7719 1.3628 1.225 1.9932a.076.076 0 00.0842.0286c1.961-.6067 3.9495-1.5219 6.0023-3.0294a.077.077 0 00.0313-.0552c.5004-5.177-.8382-9.6739-3.5485-13.6604a.061.061 0 00-.0312-.0286zM8.02 15.3312c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9555-2.4189 2.157-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.9555 2.4189-2.1569 2.4189zm7.9748 0c-1.1825 0-2.1569-1.0857-2.1569-2.419 0-1.3332.9554-2.4189 2.1569-2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332-.946 2.4189-2.1568 2.4189Z'},
    ];
    // 用官方 SVG path 画到 canvas 生成纹理（单色剪影，圆底品牌色）。
    function brandTexture(icon) {
      const c = document.createElement("canvas");
      c.width = c.height = 128;
      const g = c.getContext("2d");
      g.clearRect(0, 0, 128, 128);
      // 品牌色圆底（_icon 泡泡）
      g.fillStyle = icon.color;
      g.beginPath();
      g.arc(64, 64, 60, 0, Math.PI * 2);
      g.fill();
      // 官方单色 path 画白色剪影
      const p = new Path2D(icon.path);
      g.save();
      g.translate(64, 64);
      g.scale(96 / 24, 96 / 24);
      g.translate(-12, -12);
      g.fillStyle = "#ffffff";
      g.fill(p);
      g.restore();
      const tex = new T.CanvasTexture(c);
      tex.colorSpace = T.SRGBColorSpace;
      tex.needsUpdate = true;
      return tex;
    }
    const supportOrbit = new T.Group();
    supportOrbit.visible = false;
    scene.add(supportOrbit);
    const brandMeshes = BRAND_ICONS.map((icon) => {
      const mat = new T.SpriteMaterial({
        map: brandTexture(icon), transparent: true, depthWrite: false, toneMapped: false, fog: false,
        depthTest: false, opacity: 1,
      });
      const sp = new T.Sprite(mat);
      sp.scale.set(0.012, 0.012, 1);
      supportOrbit.add(sp);
      return sp;
    });
    // 图标的点击全部由这层透明按钮接：focus 时每帧盖到图标的投影位置上。
    // 无障碍标签随语言由 roomConfigure 写入（cfg.supportLabels）。
    const supportHits = BRAND_ICONS.map((icon, i) => {
      const b = document.createElement('button');
      b.className = 'support-hit';
      b.style.cssText = 'position:fixed;transform:translate(-50%,-50%);border:0;background:transparent;'
        + 'padding:0;margin:0;cursor:pointer;z-index:2147483000;display:none;border-radius:50%;';
      b.onclick = (ev) => {
        ev.stopPropagation();
        openReward(i);
      };
      document.body.appendChild(b);
      return b;
    });
    let supportFocus = 0,
      supportMotion = null,
      supportOpen = false,
      supportTurn = 0,        // 图标环的公转角度：拖动、点选、松手吸附都改它
      supportTurnTween = null, // 点选与吸附的缓动 {from, to, start, ms}
      supportFront = 0,       // 环上离镜头最近的角度，每帧随相机重算
      supportCamBase = null,
      supportFocusPoint = null,
      supportFlight = null,   // 曲线飞行：起终点/控制点/相机起终点/起始姿态
      supportAboutPose = null; // focus 前抱枕与伴随物的世界摆位，用于冻结背景

    // The chosen enamel badge widens into a card; its logo rides the same
    // projected surface all the way from the orbit to the upper-left corner.
    const rewardCanvas=document.createElement("canvas");
    rewardCanvas.width=768; rewardCanvas.height=816;
    const rewardMap=new T.CanvasTexture(rewardCanvas);
    rewardMap.colorSpace=T.SRGBColorSpace;
    const rewardFace=new T.MeshBasicMaterial({map:rewardMap,transparent:true,depthWrite:false,
      depthTest:false,toneMapped:false,fog:false});
    const badgeAspect={value:1}, badgeCorner={value:.5}, badgeReveal={value:0};
    const badgeColour={value:new T.Color()};
    rewardFace.onBeforeCompile=shader=>{
      Object.assign(shader.uniforms,{badgeAspect,badgeCorner,badgeReveal,badgeColour});
      shader.fragmentShader="uniform float badgeAspect,badgeCorner,badgeReveal; uniform vec3 badgeColour;\n"+shader.fragmentShader;
      shader.fragmentShader=shader.fragmentShader.replace("#include <map_fragment>",[
        "#include <map_fragment>",
        "vec2 halfSize=vec2(0.5*badgeAspect,0.5);",
        "vec2 delta=abs((vMapUv-0.5)*2.0*halfSize)-halfSize+badgeCorner;",
        "float edge=length(max(delta,0.0))+min(max(delta.x,delta.y),0.0)-badgeCorner;",
        "diffuseColor.a*=1.0-smoothstep(-fwidth(edge),fwidth(edge),edge);",
        "diffuseColor.rgb=mix(badgeColour,diffuseColor.rgb,badgeReveal);"
      ].join("\n"));
    };
    const rewardCard=new T.Mesh(new T.PlaneGeometry(1,1),rewardFace);
    rewardCard.layers.set(SUPPORT_LAYER);
    rewardCard.renderOrder=8;
    rewardCard.visible=false;
    scene.add(rewardCard);
    let rewardT=0,rewardMotion=null,rewardOpen=false,rewardIndex=0;
    let rewardActionBox=null;
    const rewardImage=new Image();
    rewardImage.onload=()=>{if(rewardOpen && BRAND_ICONS[rewardIndex].key==="wechat") paintReward();invalidate();};
    rewardImage.src=window.roomTextures?.["reward-qrcode.webp"] || "";
    const rewardAction=document.createElement("button");
    rewardAction.className="support-action";
    rewardAction.style.cssText="position:fixed;display:none;background:transparent;border:0;padding:0;cursor:pointer;z-index:2147483001;";
    rewardAction.onclick=event=>{
      event.stopPropagation();
      if(rewardOpen && !rewardMotion && rewardActionBox) send("support:tap:"+BRAND_ICONS[rewardIndex].key);
    };
    document.body.appendChild(rewardAction);
    function paintReward(){
      const {key,color}=BRAND_ICONS[rewardIndex];
      const photo=key==="wechat", copy=key==="qq" || key==="douyin";
      const text=(cfg.supportValues?.[key] || "").trim();
      let validLink=false;
      if(text && !copy){
        try {validLink=["https:","http:"].includes(new URL(text).protocol);} catch (_) {}
      }
      const actionable=!!text && (copy || validLink);
      const w=768,h=photo?816:380;
      const g=rewardCanvas.getContext("2d");
      g.setTransform(1,0,0,rewardCanvas.height/h,0,0);
      g.fillStyle="#fff8e9";g.fillRect(0,0,w,h);
      g.fillStyle="#362b20";g.font="600 42px sans-serif";g.textBaseline="middle";
      g.fillText(cfg.supportLabels?.[key] || key,145,77,w-180);
      g.fillStyle=color;g.fillRect(40,144,w-80,3);
      rewardActionBox=null;
      if(photo){
        if(rewardImage.naturalWidth){
          const fit=Math.min((w-72)/rewardImage.naturalWidth,(h-190)/rewardImage.naturalHeight);
          const iw=rewardImage.naturalWidth*fit,ih=rewardImage.naturalHeight*fit;
          g.drawImage(rewardImage,(w-iw)/2,160+(h-180-ih)/2,iw,ih);
        }
      }else{
        const label=actionable?text:(text?cfg.supportInvalid:cfg.supportUnavailable) || "";
        g.font="500 37px sans-serif";g.fillStyle=actionable?"#204e64":"#5f554b";
        const lines=[];let line="";
        for(const c of label){
          if(line && g.measureText(line+c).width>w-88){lines.push(line);line="";}
          line+=c;
        }
        lines.push(line);
        const lineH=Math.min(53,160/lines.length), y=(h+144)/2-(lines.length-1)*lineH/2;
        let widest=0;
        for(const [i,row] of lines.entries()){
          const cy=y+lineH*i, width=g.measureText(row).width;
          g.fillText(row,42,cy); widest=Math.max(widest,width);
          if(actionable)g.fillRect(42,cy+19,width,2);
        }
        if(actionable){
          rewardActionBox={x:30/w,y:(y-34)/h,w:Math.min(w-42,widest+28)/w,h:(lineH*(lines.length-1)+72)/h};
          rewardAction.setAttribute("role",copy?"button":"link");
          rewardAction.setAttribute("aria-label",copy?(cfg.supportCopy+" "+text):text);
        }
      }
      badgeColour.value.set(color);
      rewardMap.needsUpdate=true;
    }

    // The router sits on the top board; health state comes from the host.
    const router = group(shelving, 0.055, 2.091, -0.865);
    const routerBody = surface(0x586762, 0.55, finish("plastic", .00035, true));
    const routerTrim = surface(0x353f3c, 0.48, finish("plastic", .00024));
    slab(router, routerBody, 0, .004, 0, .28, .173, .017, .015);
    const ledWidth = .231, ledDepth = .056, ledZ = .021, ledY = .032;
    const rear = ledZ - ledDepth / 2, front = ledZ + ledDepth / 2;
    for (const x of [-.127, .127])
      box(router, routerBody, x, .029, 0, .024, .019, .151);
    box(router, routerBody, 0, .029, (rear-.081)/2, .231, .019, rear+.081);
    box(router, routerBody, 0, .029, (front+.081)/2, .231, .019, .081-front);
    for (const z of [rear-.001, front+.001])
      box(router, routerTrim, 0, .035, z, .231, .007, .002);
    box(router, routerTrim, 0, .027, ledZ, .231, .007, .056);
    const panelGlow = new T.PointLight(0xa6f386, .04, .19, 2);
    panelGlow.position.set(0, .066, ledZ);
    panelGlow.visible = false;
    router.add(panelGlow);
    const ledCanvas = document.createElement("canvas");
    ledCanvas.width = 152;
    ledCanvas.height = 18;
    const ledContext = ledCanvas.getContext("2d");
    const ledTexture = new T.CanvasTexture(ledCanvas);
    ledTexture.colorSpace = T.SRGBColorSpace;
    ledTexture.magFilter = ledTexture.minFilter = T.NearestFilter;
    const ledScreen = new T.Mesh(new T.PlaneGeometry(ledWidth, ledDepth),
      new T.MeshBasicMaterial({map:ledTexture, toneMapped:false}));
    ledScreen.position.set(0, ledY, ledZ);
    ledScreen.rotation.x = -Math.PI / 2;
    router.add(ledScreen);
    function drawAddress(value, caret = null) {
      const context = ledContext;
      const width = ledCanvas.width;
      context.fillStyle = "#243a21";
      context.fillRect(0, 0, width, 18);
      context.fillStyle = "#739d5d";
      context.fillRect(0, 0, width, 1);
      context.fillRect(0, 17, width, 1);
      context.font = "bold 10px monospace";
      context.textBaseline = "middle";
      const label = value || (caret === null ? "HTTP://" : "");
      const caretX = context.measureText(value.slice(0, caret ?? 0)).width;
      const left = caret === null ? 4 : 4 - Math.max(0, caretX - width + 11);
      context.shadowColor = "#9bff60";
      context.shadowBlur = 3;
      context.fillStyle = "#e3ffb9";
      context.fillText(label, left, 9,
        caret === null && label.length <= 30 ? width - 8
          : Math.max(width, context.measureText(label).width));
      if (caret !== null) {
        context.fillRect(Math.min(width - 5, left + caretX + 1), 3, 1, 12);
      }
      context.shadowBlur = 0;
      ledTexture.needsUpdate = true;
    }
    for (const x of [-0.095, 0.095])
      rod(
        router,
        routerBody,
        [x, 0.026, -0.062],
        [x * 1.15, 0.139, -0.075],
        0.007,
      );
    const routerLED = new T.MeshBasicMaterial({
      color: 0xeb543f,
      toneMapped: false,
    });
    box(router, routerLED, .083, .031, .083, .022, .009, .004);
    // Round glass sits in a closed brass frame. The curved neck ends
    // inside the wooden rear housing and never crosses the glass plane.
    const mirror = group(desk, -0.63, 0.792, -0.36);
    mirror.rotation.y = 0.18;
    const mirrorY = 0.172, mirrorRadius = 0.108, glassZ = 0.018;
    slab(mirror, aged, 0, 0, -0.024, 0.21, 0.14, 0.019, 0.04);
    contact(mirror, 0, -0.002, -0.024, 0.23, 0.16, 0.64);
    curve(mirror, brass, [
      [0, 0.018, -0.058], [0, 0.067, -0.082],
      [0, 0.118, -0.074], [0, 0.156, -0.018],
    ], 0.008);
    const mirrorHousing = cylinder(mirror, aged, 0, mirrorY, 0.001, 0.111, 0.111, 0.022);
    mirrorHousing.rotation.x = Math.PI / 2;
    mesh(mirror, new T.TorusGeometry(0.110, 0.005, 12, 64),
      brass, 0, mirrorY, glassZ);
    const mirrorFace = mesh(
      mirror,
      new T.CircleGeometry(mirrorRadius, 64),
      new T.MeshStandardMaterial({
        color: 0xd6e5db,
        metalness: 0.58,
        roughness: 0.38,
        envMapIntensity: 0.42,
      }),
      0,
      mirrorY,
      glassZ - 0.002,
    );
    const reflectionCanvas = document.createElement("canvas");
    reflectionCanvas.width = reflectionCanvas.height = 512;
    const reflectionContext = reflectionCanvas.getContext("2d");
    const reflectionTexture = new T.CanvasTexture(reflectionCanvas);
    reflectionTexture.colorSpace = T.SRGBColorSpace;
    const reflectedPortrait = mesh(mirror, mirrorFace.geometry,
      new T.MeshBasicMaterial({
        map: reflectionTexture, transparent: true, opacity: 0,
        depthWrite: false, toneMapped: false,
      }), 0, mirrorY, glassZ - 0.0015);
    reflectedPortrait.castShadow = reflectedPortrait.receiveShadow = false;
    reflectedPortrait.visible = false;
    let mirrorAvatarSource = "", mirrorAvatar = null;
    function paintMirror() {
      const ctx = reflectionContext, size = reflectionCanvas.width;
      const tint = ctx.createRadialGradient(size * 0.33, size * 0.29, 0,
        size * 0.33, size * 0.29, size * 0.83);
      tint.addColorStop(0, "#dedcc6");
      tint.addColorStop(1, "#777d6f");
      ctx.fillStyle = tint;
      ctx.fillRect(0, 0, size, size);
      if (mirrorAvatar) {
        const { naturalWidth, naturalHeight } = mirrorAvatar;
        const crop = Math.min(naturalWidth, naturalHeight);
        ctx.drawImage(mirrorAvatar, (naturalWidth - crop) / 2, (naturalHeight - crop) / 2,
          crop, crop, 0, 0, size, size);
      } else {
        ctx.font = "156px Georgia, serif";
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        ctx.fillStyle = "#273631";
        ctx.fillText(Array.from(cfg.nickname || "")[0] || "•", size / 2, size / 2);
      }
      reflectionTexture.needsUpdate = true;
      invalidate();
    }
    // 一道极淡的斜向高光：看得出是镜子，但不压住镜中头像文字。
    const mirrorGlint = mesh(
      mirror,
      new T.PlaneGeometry(0.038, 0.18),
      new T.MeshBasicMaterial({
        color: 0xffffff,
        transparent: true,
        opacity: 0.075,
        depthWrite: false,
      }),
      -0.042,
      mirrorY + 0.01,
      glassZ + 0.0015,
    );
    mirrorGlint.rotation.z = -0.42;
    mirrorGlint.castShadow = mirrorGlint.receiveShadow = false;
    const instantPhoto = group(mirror, 0.107, mirrorY + 0.013, glassZ + 0.0058);
    instantPhoto.rotation.z = -0.13;
    box(instantPhoto, surface(0xf5eedf, 0.87, finish("paper", .00018, true)), 0, 0, 0, 0.057, 0.068, 0.0015);
    mesh(instantPhoto, new T.PlaneGeometry(0.046, 0.046),
      surface(0xd0baa0, 0.78, { map: landscape }), 0, 0.007, 0.001);
    const photoTape = box(instantPhoto, surface(0xc5ae83, 0.94, finish("fabric", .00012, true)),
      0.001, 0.021, 0.002, 0.024, 0.011, 0.0006);
    photoTape.rotation.z = 0.38;
    instantPhoto.visible = false;
    instantPhoto.traverse((object) => { object.castShadow = false; });
    // 个人描述＝贴在镜面左下角的一张手撕便签（2026-12-09）：这件东西本来就贴在镜子上，
    // 任何视角都看得见；点它才揭下来飞到镜头前写字，写完按图钉再贴回原处。
    const BIO_W = 0.052, BIO_H = BIO_W * 1.16;
    // 便签贴在镜框上：中心落在左下弧外侧，上半搭在框环上、下半垂到框外，
    // 不再浮在玻璃中央压住镜里的字。
    const bioNote = group(mirror, -0.088, mirrorY - 0.088, glassZ + 0.0072);
    bioNote.rotation.z = 0.07;
    const bioShape = new T.Shape();
    {
      // 手撕边：四边各几段小折线，幅度不到 1mm；种子固定，形状每帧一致。
      let seed = 23;
      const rnd = () => {
        seed = (seed * 1103515245 + 12345) % 2147483648;
        return (seed / 2147483648) * 2 - 1;
      };
      const w2 = BIO_W / 2, h2 = BIO_H / 2, a = 0.0008;
      bioShape.moveTo(-w2 + rnd() * a, -h2 + rnd() * a);
      for (let i = 1; i <= 4; i++)
        bioShape.lineTo(-w2 + (BIO_W * i) / 4, -h2 + rnd() * a);
      for (let i = 1; i <= 5; i++)
        bioShape.lineTo(w2 + rnd() * a, -h2 + (BIO_H * i) / 5);
      for (let i = 1; i <= 4; i++)
        bioShape.lineTo(w2 - (BIO_W * i) / 4, h2 + rnd() * a);
      for (let i = 1; i <= 5; i++)
        bioShape.lineTo(-w2 + rnd() * a, h2 - (BIO_H * i) / 5);
      bioShape.closePath();
    }
    mesh(bioNote, new T.ExtrudeGeometry(bioShape, {
      depth: 0.0008, bevelEnabled: false,
    }), surface(0xf6ecd8, 0.92, finish("paper", .00022, true)), 0, 0, 0);
    // 横线格：与 Flutter 那张纸同一版式（标题下一行起，四条淡棕细线）。
    const bioRule = surface(0x6d5a44, 0.95, { metalness: 0 });
    for (let i = 1; i <= 5; i++)
      box(bioNote, bioRule, 0, 0.013 - i * 0.008, 0.0009,
        BIO_W * 0.74, 0.0005, 0.0002);
    // 黄铜图钉穿在纸顶中央：钉身一道、钉头一枚。
    const bioPinBody = cylinder(bioNote, brass, 0, BIO_H / 2 - 0.004, 0.0016,
      0.0040, 0.0040, 0.0062);
    bioPinBody.rotation.x = Math.PI / 2;
    const bioPinHead = cylinder(bioNote, brass, 0, BIO_H / 2 - 0.004, 0.0044,
      0.0056, 0.0048, 0.0018);
    bioPinHead.rotation.x = Math.PI / 2;
    bioNote.traverse((object) => { object.castShadow = object.receiveShadow = false; });
    const vanity = group(desk, -0.55, 0.791, -0.292);
    const amber = new T.MeshPhysicalMaterial({
      color: 0x896344, roughness: 0.23, clearcoat: 0.7,
    });
    const porcelainJar = surface(0xdddbca, 0.44, finish("glaze", .00024));
    const rubberCap = surface(0x504b40, 0.48);
    const ointmentAluminium = surface(0xafb2a4, 0.47, { metalness: 0.30, ...finish("brushed", .00025) });
    const perfume = group(vanity, 0.075, 0, 0.003);
    slab(perfume, amber, 0, 0.008, 0, 0.067, 0.05, 0.084, 0.009);
    cylinder(perfume, brass, 0, 0.096, 0, 0.012, 0.012, 0.013);
    cylinder(perfume, rubberCap, 0, 0.114, 0, 0.017, 0.017, 0.028);
    box(perfume, ivory, 0, 0.046, 0.0255, 0.032, 0.021, 0.001);
    contact(perfume, 0, 0, 0, 0.088, 0.071, 0.66);
    const lotion = group(vanity, -0.066, 0, 0.018);
    cylinder(lotion, porcelainJar, 0, 0.018, 0, 0.033, 0.034, 0.036);
    cylinder(lotion, brass, 0, 0.039, 0, 0.035, 0.035, 0.009);
    contact(lotion, 0, 0, 0, 0.085, 0.083, 0.60);
    const ointment = group(vanity, 0.002, 0.001, 0.100);
    ointment.rotation.y = -0.42;
    slab(ointment, ointmentAluminium, 0, 0, 0, 0.035, 0.072, 0.012, 0.005);
    box(ointment, ivory, 0, 0.012, 0.003, 0.026, 0.0006, 0.031);
    const tubeCap = cylinder(ointment, rubberCap, 0, 0.009, -0.04,
      0.009, 0.009, 0.017);
    tubeCap.rotation.x = Math.PI / 2;
    contact(ointment, 0, 0, 0, 0.052, 0.107, 0.48);
    // 拥爱身份证（2026-12-01 四批）：化妆品左边的编辑资料入口，纯几何建模无贴图。
    // 移到镜子前白色罐子（lotion）的正前方，桌面近景就能看到并点进编辑资料。
    const idcard = group(desk, -0.63, 0.792, -0.18);
    idcard.rotation.y = -0.12;
    const cardInk = surface(0x6b5a47, 0.88, { metalness: 0 });
    slab(idcard, ivory, 0, 0.012, 0, 0.092, 0.058, 0.004, 0.003);
    // 细边框＋四角铜点，近景更像一张正式证件。
    box(idcard, cardInk, 0, 0.0166, -0.026, 0.082, 0.0008, 0.001);
    box(idcard, cardInk, 0, 0.0166, 0.026, 0.082, 0.0008, 0.001);
    for (const x of [-0.041, 0.041]) {
      box(idcard, cardInk, x, 0.0166, 0, 0.001, 0.0008, 0.052);
      for (const z of [-0.023, 0.023])
        cylinder(idcard, brass, x, 0.0172, z, 0.0016, 0.0016, 0.0008);
    }
    // 头像片平贴卡面：浅凹底＋铜圈＋肩影，不再像立起的硬币。
    cylinder(idcard, surface(0xb9c9bd, 0.82), -0.026, 0.0172, -0.010,
      0.0132, 0.0132, 0.0016);
    const portraitRing = mesh(idcard, new T.TorusGeometry(0.0134, 0.0009, 6, 24),
      brass, -0.026, 0.0182, -0.010);
    portraitRing.rotation.x = Math.PI / 2;
    cylinder(idcard, surface(0x7f8e87, 0.9), -0.026, 0.0182, -0.013,
      0.0044, 0.0044, 0.0007);
    box(idcard, surface(0x7f8e87, 0.9), -0.026, 0.0182, -0.001,
      0.012, 0.0007, 0.006);
    // 右侧四行资料条：宽窄不同，读起来像 ID / 姓名 / 昵称 / 生日。
    const identityMarkings = group(idcard, 0, 0, 0);
    for (const [i, w] of [0.033, 0.027, 0.030, 0.022].entries())
      box(identityMarkings, i === 0 ? brass : cardInk, 0.014, 0.017,
        -0.019 + i * 0.012, w, 0.0008, 0.0014);
    cylinder(identityMarkings, surface(0x9a4a3c, 0.72), 0.034, 0.0172, 0.022,
      0.0035, 0.0035, 0.0008);
    contact(idcard, 0, 0, 0, 0.1, 0.07, 0.42);
    // An actual page and hinged flap share a local pose on the desktop.
    const letter = group(desk, -0.535, 0.797, 0.41);
    letter.rotation.y = -0.27;
    // 笔墨（2026-12-01 起独立创建好友热点）：入口从读信面板移回物件本身，
    // 墨水瓶摆在信封堆左上角外侧，羽毛笔斜搁在桌面上、不压信封。
    const writing = group(desk, -0.67, 0.797, 0.25);
    writing.rotation.y = 0.9;
    // 桌面墨水瓶与信纸卡同款：半透明玻璃壳＋深色墨液＋黄铜口圈＋木塞。
    const glassInk = new T.MeshPhysicalMaterial({
      color: 0x1b353b,
      roughness: 0.12,
      metalness: 0.05,
      transparent: true,
      opacity: 0.58,
      depthWrite: false,
      clearcoat: 1,
      clearcoatRoughness: 0.08,
      envMapIntensity: 1.1,
      side: T.DoubleSide,
    });
    const inkLiquid = surface(0x0d2026, 0.35),
      corkMat = surface(0xad8157, 0.86, finish("earth", .00025, true));
    mesh(
      writing,
      new T.LatheGeometry([
        [.022, 0], [.029, .008], [.030, .032], [.020, .041],
        [.012, .045], [.012, .052],
      ].map((a) => new T.Vector2(...a)), 24),
      glassInk,
      0, 0, 0,
    );
    mesh(
      writing,
      new T.LatheGeometry([
        [.019, .004], [.026, .010], [.026, .030], [.017, .036],
        [.009, .039],
      ].map((a) => new T.Vector2(...a)), 20),
      inkLiquid,
      0, 0, 0,
    );
    const inkLip = mesh(writing, new T.TorusGeometry(0.013, 0.002, 8, 24),
      brass, 0, 0.052, 0);
    inkLip.rotation.x = Math.PI / 2;
    cylinder(writing, corkMat, 0, 0.062, 0, 0.0115, 0.0105, 0.018);
    // 桌面羽毛笔改成与信纸笔同款：深色笔尖、分段羽轴、20 对分色羽枝，纯几何无贴图。
    const quill = group(writing, 0.052, 0.008, 0.008);
    quill.rotation.y = 2.66;
    const nibMat = surface(0x3f2a1a, 0.6),
      rachisMat = surface(0x8a6641, 0.75),
      rootMat = surface(0x5f4028, 0.92, {
        side: T.DoubleSide,
        flatShading: true,
      }),
      tipMat = surface(0x7b5535, 0.92, {
        side: T.DoubleSide,
        flatShading: true,
      }),
      downMat = surface(0x6b472c, 0.94, { side: T.DoubleSide });
    const nib = mesh(
      quill,
      new T.CylinderGeometry(0.003, 0.0004, 0.038, 10),
      nibMat,
      0,
      0.002,
      -0.066,
    );
    nib.rotation.x = Math.PI / 2;
    const rachis = mesh(
      quill,
      new T.CylinderGeometry(0.0006, 0.0022, 0.14, 10),
      rachisMat,
      0,
      0.0028,
      0.015,
    );
    rachis.rotation.x = Math.PI / 2;
    const roots = [],
      tips = [],
      down = [];
    for (let i = 0; i < 20; i++) {
      const t = (i + 0.5) / 20;
      const z = -0.028 + 0.112 * t;
      const env = Math.pow(Math.sin(Math.PI * t), 0.78);
      const sweep = 0.032 - 0.014 * t;
      const thick = 0.0014 + 0.0007 * env;
      for (const sign of [-1, 1]) {
        const w = 0.025 * env * (sign > 0 ? 1 : 0.82);
        const p0 = [0, 0.0028, z];
        const p1 = [sign * w * 0.46, 0.0024, z + sweep * 0.46];
        const p2 = [sign * w, 0.0016, z + sweep - 0.0012];
        const q0 = [0, 0.0032, z + thick];
        const q1 = [sign * w * 0.46, 0.0028, z + sweep * 0.46 + thick * 0.8];
        const q2 = [sign * w * 0.9, 0.002, z + sweep - 0.0012 + thick * 0.5];
        roots.push([p0, p1, q1], [p0, q1, q0]);
        tips.push([p1, p2, q2], [p1, q2, q1]);
      }
    }
    for (let i = 0; i < 3; i++) {
      const z = -0.046 + 0.009 * i;
      const w = 0.004 + 0.002 * i;
      for (const sign of [-1, 1]) {
        const a = [0, 0.0028, z];
        const b = [sign * w, 0.0022, z + 0.008];
        const c = [sign * w * 0.9, 0.0022, z + 0.0068];
        const d = [0, 0.0032, z + 0.0018];
        down.push([a, b, c], [a, c, d]);
      }
    }
    featherBarbs(quill, rootMat, roots);
    featherBarbs(quill, tipMat, tips);
    featherBarbs(quill, downMat, down);
    contact(quill, 0, -0.0075, 0, 0.082, 0.18, 0.3);
    const parchment = texture("parchment.webp", true);
    const stamp = texture("seal.webp", true);
    const stampedWax = surface(0xffe8e4, 0.42, {
      map: stamp, bumpMap: stamp, bumpScale: 0.0009,
    });
    const envelopeTemplate = buildLetterEnvelope(T, roundedFace, paper, [wax, stampedWax, wax]);
    const desktopEnvelope = envelopeTemplate.clone();
    desktopEnvelope.scale.setScalar(0.285);
    desktopEnvelope.rotation.x = -Math.PI / 2;
    desktopEnvelope.traverse((object) => {
      if (object.isMesh) object.castShadow = object.receiveShadow = true;
    });
    letter.add(desktopEnvelope);
    const page = slab(letter, paper, 0, 0.004, 0, 0.261, 0.157, 0.0006, 0.001);
    page.name = "letter-sheet";
    letter.visible = false;
    const letterStack = group(desk, ...letter.position.toArray());
    const emptyEnvelope = letter.clone();
    emptyEnvelope.getObjectByName("letter-sheet").visible = false;
    emptyEnvelope.visible = false;
    emptyEnvelope.position.set(0, 0.001, 0);
    letterStack.add(emptyEnvelope);
    const envelopes = new Map();
    let addressSheet = null, addressedId = null, envelopeSlide = null;
    function stepEnvelope(step) {
      const letters = cfg.letters || [];
      if (mode !== "letters" || transition || inputLocked || letters.length < 2) return;
      const index = letters.findIndex(({id}) => id === addressedId);
      showEnvelope(letters, (index + step + letters.length) % letters.length);
      if (!cfg.still && addressSheet) envelopeSlide = {model: addressSheet, step, start: performance.now()};
      invalidate();
    }
    function showEnvelope(letters, index) {
      envelopeSlide = null;
      const selected = letters[index];
      addressedId = selected?.id ?? null;
      addressSheet = selected ? envelopes.get(selected.id).model : null;
      letterChoices.replaceChildren();
      if (!selected) return;
      letters.forEach(({id}, i) => {
        const entry = envelopes.get(id);
        const depth = (index - i + letters.length) % letters.length;
        entry.base.y = (letters.length - 1 - depth) * Math.min(.013,.13/letters.length);
        if (entry !== activeLetter) entry.model.position.copy(entry.base);
      });
      const turn = (step, label) => {
        const tab = button(letterChoices, () => stepEnvelope(step));
        tab.textContent = step < 0 ? "‹" : "›";
        tab.className = "envelope-turn"; tab.setAttribute("aria-label", label);
      };
      if (letters.length > 1) turn(-1, cfg.letterPrevious);
      const sender = button(letterChoices, () => chooseLetter(envelopes.get(selected.id)));
      sender.className = "sender";
      const name = document.createElement("span");
      name.textContent = selected.name;
      sender.appendChild(name);
      if (letters.length > 1) {
        const count = document.createElement("small");
        count.textContent = (index + 1) + " / " + letters.length;
        sender.appendChild(count);
      }
      if (letters.length > 1) turn(1, cfg.letterNext);
    }
    const ageTint = new T.Color(0xc39b59);
    function reconcileLetters(letters) {
      emptyEnvelope.visible = letters.length === 0;
      const ids = new Set(letters.map((item) => item.id));
      for (const [id, entry] of envelopes) {
        if (ids.has(id) || activeLetter === entry) continue;
        letterStack.remove(entry.model);
        entry.tint.dispose();
        envelopes.delete(id);
      }

      letters.forEach(({ id, unread }) => {
        let entry = envelopes.get(id);
        if (!entry) {
          const model = letter.clone();
          model.visible = true;
          const sheet = model.getObjectByName("letter-sheet");
          const flap = model.getObjectByName("envelope-flap");
          sheet.visible = false;
          model.rotation.y = (Math.random() - 0.5) * 0.66;
          const tint = paper.clone();
          model.traverse((object) => {
            if (object.material === paper && object !== sheet) object.material = tint;
          });
          const base = V(
            (Math.random() - 0.5) * 0.036,
            0,
            (Math.random() - 0.5) * 0.028,
          );
          entry = { id, model, sheet, flap, tint, base };
          envelopes.set(id, entry);
          letterStack.add(model);
        }
        entry.tint.color
          .copy(paper.color)
          .lerp(ageTint, 0.43 * (1 - Math.exp(-Math.max(0, unread) / 7)));
      });
      const index = letters.findIndex(item => item.id === addressedId);
      showEnvelope(letters, index >= 0 ? index : letters.length - 1);
    }
    // 记忆本（2026-12-01 新建模，暂不贴图）：硬壳封面＋圆书脊＋分层书口＋丝带。
    // 单位开本宽 1.0、深 0.92；互动区域从 bookTextAreas 投影到屏幕。
    // 封皮和纸叠固定在桌上，单张活动纸独立翻动，
    // 近景靠机位垂直俯视＋up 向量对齐书本 yaw 来摆正画面。
    const bookCloth = surface(0x6a4632, 0.66, finish("fabric", .00048, true)),
      bookEdge = surface(0xefe2c6, 0.98, finish("paper", .00026, true)),
      bookLeaf = surface(0xfffaef, 1, finish("paper", .00019, true)),
      bookRibbon = surface(0x8d4a3e, 0.72, finish("fabric", .00018, true));
    const bookRestTurn = 0.18, bookScale = 0.44;
    const bookTextAreas = [
      [[-0.475, -0.435], [-0.028, -0.435], [-0.028, 0.435], [-0.475, 0.435]],
      [[0.028, -0.435], [0.475, -0.435], [0.475, 0.435], [0.028, 0.435]],
    ];
    function buildBook(parent, scale, cloth = bookCloth, hinge = null) {
      const g = group(parent, 0, 0, 0);
      g.scale.setScalar(scale);
      for (const sign of [-1, 1]) {
        const leaf = sign < 0 && hinge ? group(hinge, 0, -hinge.position.y / scale, 0) : g;
        slab(leaf, cloth, sign * 0.2515, 0.008, 0, 0.4925, 0.92, 0.016, 0.012);
        slab(leaf, bookEdge, sign * 0.2475, 0.034, 0, 0.465, 0.88, 0.034, 0.005);
        for (let i = 0; i < 3; i++)
          slab(leaf, bookLeaf, sign * 0.2475, 0.02 + i * 0.012, 0,
            0.467 - i * 0.005, 0.882 - i * 0.006, 0.0015, 0.004);
        const sheet = new T.PlaneGeometry(0.469, 0.86, 18, 6);
        sheet.rotateX(-Math.PI / 2);
        const pos = sheet.attributes.position;
        for (let i = 0; i < pos.count; i++) {
          const u = (sign * pos.getX(i) + 0.2345) / 0.469;
          pos.setY(
            i,
            0.052 + 0.008 * Math.sin(Math.PI * u) - 0.004 * Math.exp(-16 * u),
          );
        }
        sheet.computeVertexNormals();
        mesh(leaf, sheet, bookLeaf, sign * 0.2455, 0, 0);
      }
      rod(g, cloth, [0, 0.014, -0.46], [0, 0.014, 0.46], 0.011);
      box(g, bookRibbon, 0.022, 0.05, 0.37, 0.018, 0.002, 0.3);
      return g;
    }
    // 独立双面纸张沿书脊弯曲，合上的书壳保留静态阴影。
    const turningLeafGeometry = new T.PlaneGeometry(0.469, 0.86, 28, 6);
    const turningLeaf = bookLeaf.clone();
    turningLeaf.side = T.DoubleSide;
    const book = group(desk, -0.23, 0.794, 0.03);
    book.rotation.y = bookRestTurn;
    const bookModel = buildBook(book, bookScale);
    const bookLeafMesh = mesh(bookModel, turningLeafGeometry, turningLeaf, 0, 0, 0);
    bookLeafMesh.castShadow = false;
    bookLeafMesh.frustumCulled = false;
    bookLeafMesh.visible = false;

    const albumCloth = surface(0x49654f, 0.72, finish("fabric", .00048, true));
    const albumHinge = group(album, 0, 0.06 * albumScale, 0);
    albumHinge.scale.setScalar(albumScale);
    const albumModel = buildBook(album, albumScale, albumCloth, albumHinge);
    for (const z of [-0.32, 0.32]) {
      box(albumModel, brass, -0.009, 0.041, z, 0.007, 0.047, 0.016);
    }
    const albumSlot = album.position.clone();
    const albumExtracted = albumSlot.clone().add(V(0, 0.025, 0.245));
    const albumReading = V(0.41, 1.015, 0.24);
    const albumUpright = new T.Quaternion().setFromEuler(
      new T.Euler(-Math.PI / 2, Math.PI / 2, 0, "YXZ"),
    );
    const albumFlat = new T.Quaternion();
    function poseAlbum(progress) {
      const carry = smooth(0.28, 0.78, progress);
      const unfolding = smooth(0.63, 1, progress);
      album.position.lerpVectors(albumSlot, albumExtracted, smooth(0, 0.28, progress));
      album.position.lerp(albumReading, carry);
      album.quaternion.slerpQuaternions(albumUpright, albumFlat, carry);
      albumHinge.rotation.z = -Math.PI * (1 - unfolding);
    }
    const isBookView = (view) => view === "book" || view === "album";

    function shapeBookLeaf(progress) {
      const positions = turningLeafGeometry.attributes.position;
      for (let i = 0; i < positions.count; i++) {
        const u = (i % 29) / 28;
        const angle = Math.PI * progress - 0.38 * Math.sin(Math.PI * progress) * u;
        const radius = 0.011 + 0.469 * u;
        positions.setXYZ(i, radius * Math.cos(angle),
          0.064 + radius * Math.sin(angle), 0.43 - 0.86 * Math.floor(i / 29) / 6);
      }
      positions.needsUpdate = true;
      turningLeafGeometry.computeVertexNormals();
    }
    shapeBookLeaf(0);
    // A folded card standing on the wooden sill to the left of the cup.
    const cupMenu = group(room, -1.215, 0.845, -0.125);
    cupMenu.rotation.y = 0.64;
    const menuStock = surface(0xe4cda4, 0.96, finish("paper", .00037, true));
    const menuFront = group(cupMenu, 0, 0.049, 0.0215);
    menuFront.rotation.x = -0.39;
    box(menuFront, menuStock, 0, 0, 0, 0.123, 0.106, 0.004);
    const menuCanvas = document.createElement("canvas");
    menuCanvas.width = 176;
    menuCanvas.height = 152;
    const menuContext = menuCanvas.getContext("2d");
    const menuTexture = new T.CanvasTexture(menuCanvas);
    menuTexture.colorSpace = T.SRGBColorSpace;
    const menuNameScreen = new T.Mesh(new T.PlaneGeometry(0.117, 0.101),
      new T.MeshStandardMaterial({ map: menuTexture, roughness: 0.96 }));
    menuNameScreen.position.set(0, 0, 0.0028);
    menuFront.add(menuNameScreen);
    function drawMenuCard(label) {
      const context = menuContext, width = menuCanvas.width, height = menuCanvas.height;
      context.fillStyle = "#e4cda4";
      context.fillRect(0, 0, width, height);
      let size = 40;
      do {
        context.font = `normal ${size}px HouseScript, HouseDisplayHan, Georgia, serif`;
        size -= 2;
      } while (size >= 12 && context.measureText(label).width > width - 22);
      context.fillStyle = "#2e1d10";
      context.textAlign = "center";
      context.textBaseline = "middle";
      context.fillText(label, width / 2, height / 2, width - 22);
      menuTexture.needsUpdate = true;
    }
    drawMenuCard("");
    const menuBack = box(cupMenu, menuStock, 0, 0.049, -0.0195, 0.123, 0.106, 0.004);
    menuBack.rotation.x = 0.39;
    // Hinge the loose sheet at the ridge of the stationary folded card.
    const cupMenuRestAngle = menuBack.rotation.x;
    const cupMenuOpenAngle = 2 * Math.PI + menuFront.rotation.x;
    const cupMenuHinge = group(cupMenu, 0, 0.098, 0.0052);
    const cupMenuLeaf = group(cupMenuHinge, 0, -0.053, 0);
    const cupRolesCanvas = document.createElement("canvas");
    cupRolesCanvas.width = menuCanvas.width;
    cupRolesCanvas.height = menuCanvas.height;
    const cupRolesContext = cupRolesCanvas.getContext("2d");
    const cupRolesTexture = new T.CanvasTexture(cupRolesCanvas);
    cupRolesTexture.colorSpace = T.SRGBColorSpace;
    const cupRolesInk = new T.MeshStandardMaterial({ map: cupRolesTexture, roughness: 0.96 });
    const cupMenuPaper = box(cupMenuLeaf, [
      menuStock, menuStock, menuStock, menuStock, cupRolesInk, menuNameScreen.material,
    ], 0, 0, 0, 0.123, 0.106, 0.0016);
    cupMenuPaper.visible = false;
    cupMenuHinge.rotation.x = cupMenuRestAngle;
    contact(cupMenu, -0.003, 0.001, 0, 0.108, 0.091, 0.32);

    const cup = group(desk, -0.91, 0.795, 0.325);
    const plainGlaze = new T.MeshPhysicalMaterial({
      color: 0xede5ca,
      roughness: 0.22,
      clearcoat: 0.8,
      clearcoatRoughness: 0.14,
    });
    // A turned foot, upturned lip and recessed well catch different parts of the window.
    const saucerProfile = [
      [0.001, 0.003],
      [0.032, 0.003],
      [0.034, 0.001],
      [0.04, 0.001],
      [0.042, 0.004],
      [0.086, 0.008],
      [0.104, 0.013],
      [0.105, 0.016],
      [0.1, 0.017],
      [0.068, 0.01],
      [0.04, 0.007],
      [0.001, 0.007],
    ];
    mesh(
      cup,
      new T.LatheGeometry(
        saucerProfile.map((a) => new T.Vector2(...a)),
        56,
      ),
      plainGlaze,
      0,
      0,
      0,
    );
    const glaze = texture("porcelain.webp", true);
    glaze.repeat.set(2, 1);
    glaze.offset.x = 0.32;
    const ceramic = new T.MeshPhysicalMaterial({
        color: 0xfffaf1,
        map: glaze,
        roughness: 0.3,
        clearcoat: 0.75,
        clearcoatRoughness: 0.17,
      }),
      profile = [
        [0.034, 0],
        [0.039, 0.004],
        [0.052, 0.019],
        [0.062, 0.083],
        [0.06, 0.089],
        [0.055, 0.089],
        [0.05, 0.046],
      ];
    const cupWall = new T.LatheGeometry(
      profile.map((a) => new T.Vector2(...a)),
      56,
    );
    const cupUV = cupWall.attributes.uv;
    for (let i = 0; i < cupUV.count; i++)
      cupUV.setY(i, cupWall.attributes.position.getY(i) / 0.089);
    mesh(cup, cupWall, ceramic, 0, 0.009, 0);
    const tea = new T.MeshPhysicalMaterial({
      color: 0x5e2911,
      roughness: 0.095,
      ior: 1.333,
      specularIntensity: 1,
    });
    const meniscus = [
      [0.001, 0],
      [0.049, 0],
      [0.053, 0.0004],
      [0.054, 0.0013],
    ];
    mesh(
      cup,
      new T.LatheGeometry(
        meniscus.reverse().map((a) => new T.Vector2(...a)),
        56,
      ),
      tea,
      0,
      0.081,
      0,
    );
    curve(
      cup,
      plainGlaze,
      [
        [0.056, 0.079, 0],
        [0.091, 0.078, 0],
        [0.093, 0.049, 0],
        [0.049, 0.031, 0],
      ],
      0.006,
    );
    // 三个茶包（2026-12-01）＝AI生活/兴趣与目标/产物库三个 tab 的切换器：
    // 红茶包倚杯，绿茶包与荞麦茶包在杯碟前方的桌面。纯色零贴图。
    const teaBags = {},
      teaBagBodies = {};
    // 三类茶包各用一种轮廓：时间线＝扁纸袋、兴趣＝束口圆袋、产物＝三角包。
    function buildTeaBag(key, color, x, y, z, rx, ry, rz) {
      const g = group(cup, x, y, z);
      g.rotation.set(rx, ry, rz);
      const body = surface(color, 0.92, finish("paper", .00031, true));
      teaBagBodies[key] = body;
      const cord = surface(0xd8cdb8, 0.94);
      const tag = (mark) => {
        slab(g, ivory, 0, 0.013, 0.031, 0.015, 0.018, 0.0012, 0.003);
        if (mark === "line")
          box(g, ink, 0, 0.0144, 0.031, 0.008, 0.0006, 0.0015);
        if (mark === "dot") {
          const dot = cylinder(g, ink, 0, 0.0144, 0.031, 0.003, 0.003, 0.0008);
          dot.rotation.x = Math.PI / 2;
        }
        if (mark === "bars") {
          const print = surface(0x8a6a3f, 0.94);
          box(g, print, 0, 0.0162, 0.031, 0.010, 0.0012, 0.001);
          box(g, print, -0.002, 0.0126, 0.031, 0.006, 0.0012, 0.001);
        }
      };
      const string = (height, edge) => curve(g, cord, [
        [0, height, edge],
        [0.004, height + 0.002, edge + 0.012],
        [0, 0.013, 0.024],
      ], 0.0008);
      if (key === "timeline") {
        slab(g, body, 0, 0, 0, 0.046, 0.056, 0.009, 0.006);
        slab(g, body, 0, 0.010, -0.024, 0.046, 0.009, 0.003, 0.002);
        box(g, ivory, 0, 0.0116, -0.019, 0.038, 0.0006, 0.001);
        string(0.012, 0.024);
        tag("line");
      } else if (key === "profile") {
        const pouch = mesh(g, new T.SphereGeometry(1, 20, 12), body,
          0, 0.011, 0);
        pouch.scale.set(0.023, 0.011, 0.025);
        cylinder(g, body, 0, 0.021, 0, 0.008, 0.010, 0.006);
        for (let i = 0; i < 5; i++) {
          const a = (i / 5) * Math.PI * 2;
          rod(g, ivory, [0, 0.021, 0], [
            Math.sin(a) * 0.019, 0.009, Math.cos(a) * 0.021,
          ], 0.00035);
        }
        string(0.024, 0.018);
        tag("dot");
      } else {
        const pyramid = mesh(g, new T.ConeGeometry(0.027, 0.022, 3), body,
          0, 0.011, 0);
        pyramid.rotation.y = Math.PI / 6;
        // 提线从锥顶出发；吊牌用两道细印代替那个像破洞的深色三角。
        string(0.022, 0.002);
        tag("bars");
      }
      teaBags[key] = g;
      return g;
    }
    buildTeaBag("timeline", 0x7a4030, 0, 0.022, 0.082, 0.26, 0.12, 0);
    const greenTea = buildTeaBag("profile", 0x5d7a4a, -0.06, -0.0007, 0.136, 0, -0.09, 0);
    buildTeaBag("artifacts", 0x9a7b4f, 0.05, 0.0022, 0.13, 0, 0.6, 0);
    contact(cup, 0, 0.014, 0.082, 0.05, 0.06, 0.3);
    contact(cup, greenTea.position.x, -0.0028, greenTea.position.z, 0.06, 0.07, 0.35);
    contact(cup, 0.05, 0.0012, 0.13, 0.06, 0.07, 0.35);
    // A single continuously feathered steam volume projected toward the camera.
    const steam = group(cup, 0, 0.1, 0);
    const steamUniforms = {
      uTime: { value: 0 },
      uLean: { value: 0 },
      uDim: { value: 1 },
    };
    const steamMaterial = new T.ShaderMaterial({
      uniforms: steamUniforms,
      transparent: true,
      depthWrite: false,
      vertexShader: "varying vec2 vUv;void main(){vUv=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.0);}",
      fragmentShader: [
        "varying vec2 vUv;",
        "uniform float uTime,uDim,uLean;",
        "float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}",
        "float noise(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);",
        "return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1,1)),f.x),f.y);}",
        "float fbm(vec2 p){float v=0.0,a=0.5;for(int i=0;i<4;i++){v+=a*noise(p);p*=2.03;a*=0.5;}return v;}",
        "void main(){float h=vUv.y;vec2 p=vUv*vec2(4.0,5.0);p.y-=uTime*0.5;",
        "float sway=(fbm(vec2(h*3.0-uTime*0.25,8.1))-0.5)*0.26;",
        "float center=0.5+sway+uLean*h*h;float halfW=mix(0.085,0.29,h);",
        "float column=1.0-smoothstep(halfW*0.25,halfW,abs(vUv.x-center));",
        "float edge=smoothstep(0.0,0.16,vUv.x)*(1.0-smoothstep(0.84,1.0,vUv.x));",
        "float rise=smoothstep(0.0,0.15,h)*(1.0-smoothstep(0.48,1.0,h));",
        "float density=mix(fbm(p),fbm(p*0.76+vec2(5.2,9.1)),h);",
        "float alpha=density*density*column*edge*rise*(0.42+0.38*uDim);",
        "vec3 tint=mix(vec3(0.72,0.76,0.83),vec3(0.97,0.97,0.96),uDim);",
        "gl_FragColor=vec4(tint,alpha);}",
      ].join(""),
    });
    const steamCloud = mesh(steam, new T.PlaneGeometry(0.30, 0.39), steamMaterial, 0, 0.195, 0);
    steamCloud.userData.passPointer = true;
    steamCloud.renderOrder = 5;
    steam.visible = false;
    const vase = group(desk, -0.85, 0.795, -0.405);
    mesh(
      vase,
      new T.LatheGeometry(
        [
          [0.037, 0],
          [0.05, 0.018],
          [0.057, 0.098],
          [0.027, 0.14],
          [0.024, 0.18],
        ].map((a) => new T.Vector2(...a)),
        32,
      ),
      new T.MeshPhysicalMaterial({
        color: 0xd5e4d7,
        roughness: 0.11,
        metalness: 0.1,
        clearcoat: 1,
        transparent: true,
        opacity: 0.38,
        depthWrite: false,
      }),
      0,
      0,
      0,
    );
    const lip = mesh(
      vase,
      new T.TorusGeometry(0.024, 0.002, 8, 32),
      ivory,
      0,
      0.18,
      0,
    );
    lip.rotation.x = Math.PI / 2;
    const water = surface(0x91a898, 0.14, {
      transparent: true,
      opacity: 0.42,
      depthWrite: false,
    });
    cylinder(vase, water, 0, 0.039, 0, 0.052, 0.04, 0.066);
    vase.name = "desk-bouquet";
    const sage = surface(0x718057),
      foliage = surface(0x849562, 0.84, { side: T.DoubleSide, vertexColors: true }),
      petals = surface(0xfffaf0, 0.82, { side: T.DoubleSide, vertexColors: true }),
      pollen = surface(0xdca83f, 0.9, { vertexColors: true });
    // Each blade is one folded surface. The ridge and colour follow the same
    // centreline, even where the leaf curls away from its stem.
    const blade = new T.PlaneGeometry(1, 1, 4, 12);
    const bladePos = blade.attributes.position, bladeUv = blade.attributes.uv, bladeColors = [];
    for (let i = 0; i < bladePos.count; i++) {
      const t = bladeUv.getY(i), w = 2 * bladeUv.getX(i) - 1;
      const width = 0.008 * Math.sin(Math.PI * t) ** 0.9 * (1.3 - 0.6 * t);
      bladePos.setXYZ(i, t * 0.052, 0.018 * Math.sin(Math.PI * t * 0.85)
        - 0.009 * t * t + Math.abs(w) * width * 0.39, w * width + 0.004 * t * t);
      const light = w === 0 ? 1 : 0.63 + 0.12 * t;
      bladeColors.push(light, light, light * 0.89);
    }
    blade.setAttribute("color", new T.Float32BufferAttribute(bladeColors, 3));
    blade.computeVertexNormals();
    const flowerSprigs = [];
    function stemBend(height, tipHeight) {
      // Below the vase lip the stem is held in place by the neck and water.
      const free = Math.max(0, height - .17);
      return .062 * free * free / (tipHeight - .17);
    }
    function flowerStem(x, y, z) {
      const points = [[x * 0.07, 0.018, z * 0.07], [x * 0.13, 0.137, z * 0.13],
        [x * 0.17, 0.18, z * 0.17], [x * 0.63, 0.18 + (y - 0.18) * 0.55, z * 0.53], [x, y, z]];
      const path = new T.CatmullRomCurve3(points.map(point => V(...point)));
      const tube = new T.TubeGeometry(path, 20, .00155, 6, false);
      const pos = tube.attributes.position, delta = new Float32Array(pos.count * 3);
      for (let i=0; i<pos.count; i++) {
        const offset = stemBend(pos.getY(i), y);
        delta[i*3] = offset; delta[i*3+2] = .28 * offset;
      }
      tube.morphTargetsRelative = true;
      tube.morphAttributes.position = [new T.BufferAttribute(delta, 3)];
      const stem = mesh(vase, tube, sage, 0, 0, 0);
      const sprig = {path, stem, height:y, parts:[]};
      flowerSprigs.push(sprig);
      return sprig;
    }
    function followStem(sprig, part) {
      sprig.parts.push({part, x:part.position.x, z:part.position.z, roll:part.rotation.z,
        travel:stemBend(part.position.y,sprig.height),
        tilt:.124 * Math.max(0,part.position.y-.17)/(sprig.height-.17)});
    }
    // Broad, shallowly notched rays grow from narrow warm throats. Bake the
    // lobes into one indexed mesh per bloom instead of drawing each separately.
    function corolla(seed, layers) {
      const positions = [], colors = [], indices = [];
      for (let row = 0; row < layers; row++) {
        const count = row ? 6 : 9;
        for (let j = 0; j < count; j++) {
          const angle = 2 * Math.PI * (j + row * 0.46) / count + 0.055 * Math.sin(seed + j * 8);
          const length = (row ? 0.023 : 0.036) * (1 + 0.09 * Math.sin(3 * j + seed));
          const idx = positions.length / 3;
          for (let k = 0; k <= 9; k++) {
            const t = k / 9;
            const width = (row ? 0.008 : 0.0125) * Math.sin(Math.PI * (0.035 + t * 0.91)) ** 0.68 * (0.48 + 0.65 * t);
            for (let col = 0; col <= 6; col++) {
              const w = (col - 3) / 3;
              const r = 0.003 + t * length - 0.0017 * t ** 5 * Math.cos(w * 6);
              const across = w * width + 0.002 * Math.sin(j + seed) * t * t;
              const y = 0.002 + row * 0.002 + t * (row ? 0.014 : 0.008)
                - 0.004 * Math.sin(Math.PI * t) + 0.003 * w * w * Math.sin(Math.PI * t)
                + 0.0025 * t * t * Math.sin(4 * w + j);
              positions.push(r * Math.cos(angle) - across * Math.sin(angle), y, r * Math.sin(angle) + across * Math.cos(angle));
              const ridge = 0.95 + 0.04 * Math.cos(w * 8);
              colors.push(ridge, ridge * (0.82 + 0.18 * t), ridge * (0.58 + 0.42 * t));
              if (k < 9 && col < 6) {
                const v = idx + 7 * k + col;
                indices.push(v, v + 1, v + 7, v + 1, v + 8, v + 7);
              }
            }
          }
        }
      }
      const geo = new T.BufferGeometry();
      geo.setIndex(indices);
      geo.setAttribute("position", new T.Float32BufferAttribute(positions, 3));
      geo.setAttribute("color", new T.Float32BufferAttribute(colors, 3));
      geo.computeVertexNormals();
      return geo;
    }
    // Seed florets form a low spiral dome. One shared mesh supplies the fine
    // silhouette and highlights without a draw call for each floret.
    const disc = new T.BufferGeometry(), discPoints = [], discColors = [];
    for (let i = 0; i < 68; i++) {
      const r = Math.sqrt((i + 0.5) / 68), angle = 2.39996 * i;
      const x = 0.008 * r * Math.cos(angle), z = 0.008 * r * Math.sin(angle);
      const y = 0.006 * Math.sqrt(1 - r * r);
      for (let j = 0; j < 5; j++) {
        const a = angle + j * 2 * Math.PI / 5, b = a + 2 * Math.PI / 5;
        discPoints.push(x + 0.0014 * Math.cos(b), y, z + 0.0014 * Math.sin(b),
          x + 0.0014 * Math.cos(a), y, z + 0.0014 * Math.sin(a), x, y + 0.0016, z);
        discColors.push(0.71, 0.56, 0.42, 0.8, 0.75, 0.55, 1, 1, 0.85);
      }
    }
    disc.setAttribute("position", new T.Float32BufferAttribute(discPoints, 3));
    disc.setAttribute("color", new T.Float32BufferAttribute(discColors, 3));
    disc.computeVertexNormals();
    const calyxGeo = new T.SphereGeometry(1, 12, 8);
    const sprays = [
      [-0.105, 0.348, 0.016, 0.64, 0.42, 1.04], [-0.057, 0.281, 0.071, 0.98, 0.15, 0.80],
      [-0.012, 0.317, -0.035, 0.42, -0.2, 0.87], [0.04, 0.368, 0.006, 0.64, -0.28, 1.00],
      [0.1, 0.285, 0.041, 0.85, -0.52, 0.94],
    ];
    sprays.forEach(([x, h, z, tilt, lean, scale], i) => {
      const sprig = flowerStem(x, h, z);
      for (let k = 0; k < 3; k++) {
        const root = sprig.path.getPoint(0.57 + k * 0.12);
        const leaf = mesh(vase, blade, foliage, root.x, root.y, root.z);
        leaf.rotation.set(0.22 * Math.sin(i + k), i * 2.4 + k * 2.6, 0.18 + 0.14 * k, "YXZ");
        leaf.scale.setScalar(1.13 - k * 0.2);
        followStem(sprig, leaf);
      }
      const head = group(vase, x, h, z);
      head.name = "white-bloom-" + i;
      head.rotation.set(tilt, i * 0.08, lean, "ZXY");
      head.scale.setScalar(scale);
      followStem(sprig, head);
      const calyx = mesh(head, calyxGeo, sage, 0, -0.002, 0);
      calyx.scale.set(0.009, 0.005, 0.009);
      mesh(head, corolla(i, i % 3 === 1 ? 1 : 2), petals, 0, 0, 0);
      mesh(head, disc, pollen, 0, 0.0035, 0);
    });
    const budCream = surface(0xf0ead2, 0.84);
    for (const [x, h, z] of [[-0.087, 0.238, 0.05], [0.073, 0.319, -0.044]]) {
      const sprig = flowerStem(x, h, z);
      const tip = group(vase, x, h, z);
      tip.rotation.z = x > 0 ? -0.45 : 0.5;
      followStem(sprig, tip);
      const bud = mesh(tip, calyxGeo, budCream, 0, 0.005, 0);
      bud.scale.set(0.0065, 0.011, 0.0065);
      const sepals = mesh(tip, calyxGeo, sage, 0, -0.0015, 0);
      sepals.scale.set(0.007, 0.007, 0.007);
    }
    contact(cup, 0, 0.001, 0, 0.23, 0.22, 0.76);
    contact(book, 0, -0.001, 0, 0.5, 0.46, 0.78);
    contact(letter, 0, -0.001, 0, 0.34, 0.22, 0.57);
    contact(vase, 0, 0.001, 0, 0.17, 0.16, 0.65);
    contact(chair, 0, 0.002, 0, 0.79, 0.76, 0.85);
    // Soft canopy shadows are projected through the same aperture as the sun.
    const canopy = canvasMap(256, 256, (ctx) => {
      ctx.fillStyle = "#fff";
      ctx.fillRect(0, 0, 256, 256);
      let seed = 813;
      const rand = () =>
        (seed = (1664525 * seed + 1013904223) >>> 0) / 4294967296;
      ctx.filter = "blur(3px)";
      for (let cluster = 0; cluster < 23; cluster++) {
        const cx = rand() * 256,
          cy = rand() * 256;
        for (let i = 0; i < 14; i++) {
          ctx.fillStyle = "rgba(40,49,37,.52)";
          ctx.beginPath();
          ctx.ellipse(
            cx + (rand() - 0.5) * 55,
            cy + (rand() - 0.5) * 40,
            3 + rand() * 6,
            2 + rand() * 3,
            rand() * Math.PI,
            0,
            2 * Math.PI,
          );
          ctx.fill();
        }
      }
    });
    const sky = new T.HemisphereLight(0xffefd9, 0x857060, 1.28);
    scene.add(sky);
    const sun = new T.SpotLight(0xffdeb0, 3.1, 0, 0.63, 0.3, 0);
    sun.map = canopy;
    // Preserve the baked canopy. Shift the existing projector cookie without
    // moving the sun, its window-frame shadows or any receiving geometry.
    const leafPattern = document.createElement("canvas");
    leafPattern.width = leafPattern.height = 256;
    leafPattern.getContext("2d").drawImage(canopy.image, 0, 0);
    const canopyInk = canopy.image.getContext("2d");
    let shadowShift = 0, nextShadowSample = 0;
    function moveCanopy(amount, now) {
      if (amount && now < nextShadowSample) return;
      const x = Math.round(amount * 5 * 4) / 4;
      if (x === shadowShift) return;
      shadowShift = x; nextShadowSample = now + 100;
      canopyInk.fillStyle = "#fff"; canopyInk.fillRect(0, 0, 256, 256);
      canopyInk.drawImage(leafPattern, x, x * .32);
      canopy.needsUpdate = true;
    }
    sun.position.set(-3.6, 3.16, 1.26);
    sun.target.position.set(0.1, 0.65, -0.36);
    scene.add(sun, sun.target);
    sun.castShadow = true;
    sun.shadow.mapSize.set(1024, 1024);
    sun.shadow.radius = 2.4;
    Object.assign(sun.shadow.camera, {
      left: -2.4,
      right: 2.4,
      top: 2.3,
      bottom: -2.3,
      near: 0.15,
      far: 10,
    });
    sun.shadow.normalBias = 0.002;
    const lamp = new T.SpotLight(0xffcf93, 0, 6, 1.08, 0.85, 2);
    lamp.position.set(0.56, 1.89, 0.08);
    lamp.target.position.set(-0.42, 0.74, -0.38);
    lamp.castShadow = true;
    lamp.shadow.mapSize.set(512, 512);
    lamp.shadow.normalBias = 0.0015;
    lamp.shadow.camera.near = 0.1;
    lamp.shadow.camera.far = 6;
    scene.add(lamp, lamp.target);

    // The desk corner and bedroom share the floor. This wing is staged
    // behind the home camera and is enabled as the chair view turns.
    const bedroom = group(room, 0, 0, 0);
    bedroom.visible = false;
    box(bedroom, plaster, 0.55, 1.64, 2.93, 4.02, 3.28, 0.12);
    box(bedroom, plaster, 2.53, 1.64, 1.48, 0.13, 3.28, 2.90);
    box(bedroom, aged, 0.55, 0.065, 2.855, 4.02, 0.13, 0.032);
    box(bedroom, aged, 2.451, 0.065, 1.48, 0.032, 0.13, 2.82);

    const bed = group(bedroom, -0.41, 0, 1.96);
    bed.name = "main-bedroom-bed";
    const cotton = surface(0xf1e6d2,.94,finish("fabric",.00022,true));
    const sageQuilt = surface(0x889788,.94,{...finish("fabric",.00038,true),side:T.DoubleSide});
    const mainBedding = createBedTextiles(T,1.32,1.60,.475,cotton,sageQuilt);
    mainBedding.rotation.y = Math.PI;
    mainBedding.position.z = -.072;
    bed.add(mainBedding);
    for (const x of [-.624,.624]) {
      box(bed,aged,x,.274,-.074,.052,.164,1.66);
      for (const z of [-.84,.733]) {
        const upright = z > 0 ? .915 : .34;
        cylinder(bed,wood,x,upright/2,z,.029,.023,upright);
      }
    }
    box(bed,wood,0,.268,-.87,1.30,.168,.056);
    box(bed,aged,0,.385,.735,1.28,.17,.055);
    // A bowed crest connects the turned posts. The spaces between the spindles
    // let the wall show through at the bedside instead of forming a solid block.
    curve(bed,wood,[[-.624,.891,.733],[-.35,.943,.739],[0,.958,.744],
      [.35,.943,.739],[.624,.891,.733]],.030);
    for(let i=-5;i<=5;i++){
      const x=i*.106, crown=.96-.067*(x/.624)**2;
      rod(bed,aged,[x,.453,.733],[x,crown-.018,.739],.012);
    }
    contact(bed, 0, 0.002, -0.04, 1.73, 1.90, 0.82);

    const nightstand = group(bedroom, 0.45, 0, 2.55);
    box(nightstand, aged, 0, 0.266, 0, 0.34, 0.42, 0.34);
    for (const y of [0.124, 0.255, 0.386]) {
      box(nightstand, wood, 0, y, -0.177, 0.321, 0.111, 0.021);
      rod(nightstand, brass, [-0.055, y, -0.197], [0.055, y, -0.197], 0.006);
    }
    slab(nightstand, aged, 0, 0.474, 0, 0.38, 0.39, 0.028, 0.021);
    contact(nightstand, 0, 0.002, 0, 0.49, 0.51, 0.69);
    const linenShade = surface(0xe3ceb1, 0.89, {emissive: 0xffc177, ...finish("fabric", .00034, true)});
    cylinder(nightstand, brass, 0, 0.513, 0, 0.087, 0.091, 0.023);
    rod(nightstand, brass, [0, 0.52, 0], [0, 0.82, 0], 0.014);
    cylinder(nightstand, linenShade, 0, 0.827, 0, 0.087, 0.135, 0.17);
    const bedsideLight = new T.PointLight(0xffc58f, 0, 3, 2);
    bedsideLight.position.set(0, 0.746, 0);
    nightstand.add(bedsideLight);

    // 床头手账（2026-12-09 重做）：摊开平放在床头柜上，左页「日记」、右页「备忘录」，
    // 点哪页进哪页。皮面封皮露出一圈边，纸页自书脊向两侧鼓起，书口处看得见页边厚度；
    // 书脊垂一条红丝带，铅笔搁在右页页边。整体 0.142×0.100，贴台面左前角摆，
    // 避开台灯底座（r≈0.09）与台面圆角。
    const journalCover = surface(0x6e4f38, 0.58, finish("fabric", .0005, true));
    const journal = group(nightstand, -0.112, 0.503, -0.137);
    journal.rotation.y = Math.PI + 0.06;
    const journalPageTop = 0.0115; // 摊平处的纸面高度，文字投影与格线都贴着它
    const journalGutter = 0.0035;
    box(journal, journalCover, 0, 0.0015, 0, 0.142, 0.003, 0.100);
    // 纸页剖面：自书脊向两侧先陡后平地鼓起来，再整块沿 z 挤出成实心。
    const journalHalf = 0.067;
    const journalHeight = (x) => {
      const u = Math.min(1, Math.abs(x) / 0.016);
      return 0.003 + journalGutter +
        (journalPageTop - 0.003 - journalGutter) * (1 - (1 - u) * (1 - u));
    };
    const journalProfile = new T.Shape();
    journalProfile.moveTo(-journalHalf, 0.003);
    journalProfile.lineTo(journalHalf, 0.003);
    for (let i = 0; i <= 24; i++) {
      const x = journalHalf - (2 * journalHalf * i) / 24;
      journalProfile.lineTo(x, journalHeight(x));
    }
    journalProfile.closePath();
    // 纸页沿用信纸的纸纹，但把底色提亮、纹理压淡，免得斑驳盖过铅笔字。
    const journalPaper = paper.clone();
    journalPaper.onBeforeCompile = (shader) => {
      shader.fragmentShader = shader.fragmentShader.replace(
        "#include <map_fragment>",
        "#include <map_fragment>\ndiffuseColor.rgb = mix(vec3(.94,.89,.79), diffuseColor.rgb, .28);",
      );
    };
    mesh(journal, new T.ExtrudeGeometry(journalProfile, { depth: 0.092, bevelEnabled: false }),
      journalPaper, 0, 0, -0.046);
    // 书口页边：朝镜头那侧与两侧外缘各压几道细线，读得出「一叠纸」而不是一块板。
    const journalEdge = surface(0xcbb998, 0.95, finish("paper", .00022, true));
    for (const y of [0.0048, 0.0064, 0.008]) {
      box(journal, journalEdge, -0.0355, y, 0.0462, 0.062, 0.0004, 0.0006);
      box(journal, journalEdge, 0.0355, y, 0.0462, 0.062, 0.0004, 0.0006);
      box(journal, journalEdge, -0.0672, y, 0, 0.0006, 0.0004, 0.09);
      box(journal, journalEdge, 0.0672, y, 0, 0.0006, 0.0004, 0.09);
    }
    // 书脊谷底压一道暗线；红丝带顺着谷底铺下来，越过书口垂到台面上。
    box(journal, surface(0xb9a585, 0.95), 0, 0.0072, 0, 0.0012, 0.0003, 0.092);
    const journalRibbon = surface(0x9a4a3c, 0.85, finish("fabric", .00018, true));
    const journalRibbonRun = group(journal, 0.0035, 0.0089, 0);
    journalRibbonRun.rotation.z = 0.41;
    box(journalRibbonRun, journalRibbon, 0, 0, 0, 0.0042, 0.0005, 0.092);
    const ribbonTail = new T.Shape();
    ribbonTail.moveTo(-0.0021, 0);
    ribbonTail.lineTo(0.0021, 0);
    ribbonTail.lineTo(0.0021, 0.0155);
    ribbonTail.lineTo(0, 0.0125);
    ribbonTail.lineTo(-0.0021, 0.0155);
    ribbonTail.closePath();
    const ribbonTailGeo = new T.ExtrudeGeometry(ribbonTail, { depth: 0.0005, bevelEnabled: false });
    ribbonTailGeo.rotateX(Math.PI / 2);
    const journalRibbonTail = group(journal, 0.0035, 0.0086, 0.0455);
    journalRibbonTail.rotation.set(0.62, 0, 0.12);
    mesh(journalRibbonTail, ribbonTailGeo, journalRibbon, 0, 0, 0);
    // 两页各五道横线格，标题与日期写在格子上方。
    const journalRule = surface(0xa8957a, 0.95);
    for (const z of [-0.010, 0.001, 0.012, 0.023, 0.034]) {
      box(journal, journalRule, -0.039, journalPageTop + 0.0006, z, 0.048, 0.0003, 0.0006);
      box(journal, journalRule, 0.039, journalPageTop + 0.0006, z, 0.048, 0.0003, 0.0006);
    }
    // 铅笔搁在右页外侧，笔尖朝向书口；上端避开页首标题。
    const journalPencil = group(journal, 0.043, journalPageTop + 0.0026, 0.012);
    journalPencil.rotation.y = 0.20;
    for (const [geo, mat, z] of [
      [new T.CylinderGeometry(0.0026, 0.0026, 0.048, 6), surface(0x2f2a26, 0.55), 0],
      [new T.CylinderGeometry(0.0005, 0.0026, 0.009, 6), surface(0xd7b98c, 0.8), 0.0285],
      [new T.CylinderGeometry(0.0002, 0.0007, 0.002, 6), surface(0x3a3432, 0.5), 0.0338],
      [new T.CylinderGeometry(0.0028, 0.0028, 0.005, 12), brass, -0.0265],
      [new T.CylinderGeometry(0.0026, 0.0026, 0.004, 12), surface(0xb5644f, 0.9), -0.031],
    ])
      mesh(journalPencil, geo, mat, 0, 0, z).rotation.x = Math.PI / 2;
    contact(journal, 0, 0.0005, 0, 0.166, 0.124, 0.42);

    const door = group(bedroom, 1.04, 0, 2.838);
    box(door, aged, -0.46, 1.12, 0, 0.09, 2.24, 0.081);
    box(door, aged, 0.46, 1.12, 0, 0.09, 2.24, 0.081);
    box(door, aged, 0, 2.22, 0, 0.96, 0.085, 0.081);
    box(door, wood, 0, 1.08, -0.02, 0.84, 2.16, 0.047);
    for (const y of [0.61, 1.59]) {
      box(door, aged, 0, y, -0.049, 0.67, 0.82, 0.025);
      box(door, wood, 0, y, -0.064, 0.61, 0.76, 0.011);
    }
    rod(door, brass, [0.25, 1.04, -0.078], [0.15, 1.04, -0.113], 0.016);

    const wardrobe = group(bedroom, 2.025, 0, 2.59);
    wardrobe.rotation.y = Math.PI;
    wardrobe.scale.x = 0.70;
    box(wardrobe, aged, 0, 1.10, 0, 1.31, 2.10, 0.49);
    slab(wardrobe, wood, 0, 2.16, 0, 1.36, 0.53, 0.048, 0.035);
    slab(wardrobe, wood, 0, 0.037, 0, 1.36, 0.53, 0.069, 0.025);
    for (const x of [-0.318, 0.318]) {
      box(wardrobe, wood, x, 1.25, 0.252, 0.617, 1.78, 0.034);
      box(wardrobe, aged, x, 1.25, 0.276, 0.49, 1.54, 0.016);
      rod(wardrobe, brass, [x * 0.31, 1.03, 0.294], [x * 0.31, 1.24, 0.294], 0.009);
    }
    box(wardrobe, wood, 0, 0.213, 0.253, 1.23, 0.24, 0.04);
    rod(wardrobe, brass, [-0.10, 0.219, 0.29], [0.10, 0.219, 0.29], 0.009);
    contact(wardrobe, 0, 0.002, 0, 1.43, 0.66, 0.72);

    const runner = cloth.clone();
    runner.color.set(0xb7a58f);
    slab(bedroom, runner, 0.83, 0.002, 1.84, 0.59, 1.40, 0.008, 0.027);
    const printFrame = group(bedroom, -0.41, 1.53, 2.852);
    box(printFrame, aged, 0, 0, 0, 0.48, 0.31, 0.025);
    box(printFrame, ivory, 0, 0, -0.015, 0.434, 0.266, 0.006);
    const print = mesh(printFrame, new T.PlaneGeometry(0.37, 0.20),
      new T.MeshBasicMaterial({ map: landscape, color: 0xd6c7aa }), 0, 0, -0.019);
    print.rotation.y = Math.PI;

    // Integrate skylight from four patches of the actual window. The hemisphere
    // only supplies room bounce. The desktop blocks paths to the floor below.
    const skyRadiance = { value: 1 };
    const opaque = new Set();
    room.traverse(({ material }) => {
      for (const mat of Array.isArray(material) ? material : [material]) {
        if (mat?.isMeshStandardMaterial) opaque.add(mat);
      }
    });
    for (const mat of opaque) {
      const previous = mat.onBeforeCompile;
      const key = mat.customProgramCacheKey();
      mat.customProgramCacheKey = () => key + "-aperture";
      mat.onBeforeCompile = function (shader, renderer) {
        previous.call(this, shader, renderer);
        shader.uniforms.skyRadiance = skyRadiance;
        shader.vertexShader =
          "varying vec3 roomPosition;\n" +
          shader.vertexShader.replace(
            "#include <project_vertex>",
            "#include <project_vertex>\nroomPosition=(modelMatrix*vec4(transformed,1.)).xyz;",
          );
        shader.fragmentShader =
          "varying vec3 roomPosition; uniform float skyRadiance;\n" +
          shader.fragmentShader.replace(
            "#include <lights_fragment_end>",
            `#include <lights_fragment_end>
            vec3 roomNormal=inverseTransformDirection(normal,viewMatrix);
            float apertureLight=0.;
            for(int wy=0;wy<2;wy++)for(int wz=0;wz<2;wz++){
              vec3 delta=vec3(-1.34,1.265+.85*float(wy),-.28+.96*float(wz))-roomPosition;
              float dist2=max(dot(delta,delta),.04);
              vec3 dir=delta*inversesqrt(dist2);
              float visibility=1.;
              if(roomPosition.y<.745){
                vec2 crossAtDesk=roomPosition.xz+delta.xz*(.766-roomPosition.y)/max(.01,delta.y);
                vec2 margin=vec2(1.08,.56)-abs(crossAtDesk-vec2(-.12,-.265));
                visibility=1.-smoothstep(-.08,.08,min(margin.x,margin.y));
              }
              apertureLight+=visibility*max(dot(roomNormal,dir),0.)*max(-dir.x,0.)*.815/(dist2+.22);
            }
            reflectedLight.indirectDiffuse+=diffuseColor.rgb*vec3(1.,.94,.82)*
                min(apertureLight,2.3)*skyRadiance*RECIPROCAL_PI;
          `,
          );
      };
    }
    // Composite a sharp, modelled object over a low-resolution room pass.
    const foregroundScene = new T.Scene();
    const foregroundCamera = new T.OrthographicCamera(-1, 1, 1, -1, 0.1, 10);
    foregroundCamera.position.z = 3;
    const liftedPaperGeometry = new T.PlaneGeometry(1, 1, 38, 42);
    const paperVertices = liftedPaperGeometry.attributes.position;
    for (let i = 0; i < paperVertices.count; i++) {
      const x = paperVertices.getX(i),
        y = paperVertices.getY(i);
      const fold =
        0.009 * Math.exp(-Math.abs(x) * 35) * Math.cos(y * 5) +
        0.006 * Math.exp(-Math.abs(y + 0.12) * 42) * Math.sin(x * 7);
      paperVertices.setZ(i, fold);
    }
    liftedPaperGeometry.computeVertexNormals();
    const liftedPaper = new T.Mesh(
      liftedPaperGeometry,
      new T.MeshStandardMaterial({
        map: parchment,
        roughness: 1,
        side: T.DoubleSide,
      }),
    );
    const letterBackProps = buildLetterBackProps(T, surface, scene.environment);
    const paperPropLayer = 1;
    // 阴影单独一层先画，透明面就不会盖在道具身上把它糊灰。
    const paperShadowLayer = 2;
    let propsDrawn = 0;
    let letterTurnFinished = false;
    for (const [index, entry] of Object.values(letterBackProps).entries()) {
      const { root, size } = entry;
      // 道具本体：新版建模会额外给出 body，老版只有 root 里的那一层 object。
      const shape = entry.body || root.children[0];
      root.rotation.y = Math.PI;
      root.visible = false;
      // 投影用道具自身的形状压平后沿光照方向错开两层：影子跟着物件的轮廓走，
      // 近处实、远处虚，不再是一张铺满整块的径向渐变，糊成一片。
      for (const [offsetX, offsetY, alpha] of [[.045, -.040, .11], [.110, -.095, .04]]) {
        const shadeMat = new T.MeshBasicMaterial({
          color: 0x46301b, transparent: true, opacity: alpha,
          depthWrite: false, depthTest: false,
        });
        const ghost = shape.clone(true);
        ghost.traverse((object) => {
          if (object.isMesh || object.isLine) {
            object.material = shadeMat;
            object.renderOrder = -2;
            object.castShadow = false;
            object.visible = true;
            object.layers.set(paperShadowLayer);
          }
        });
        ghost.scale.z = .02;
        ghost.position.set(offsetX, offsetY, .004);
        root.add(ghost);
      }
      shape.traverse((object) => {
        object.layers.set(paperPropLayer);
        if (object.isMesh && !object.material.transparent) {
          object.onAfterRender = () => { propsDrawn |= 1 << index; };
        }
      });
      liftedPaper.add(root);
    }
    const liftedPhone = new T.Group();
    function roundedFace(width, height, radius) {
      const x = width / 2,
        y = height / 2,
        path = new T.Shape();
      path.moveTo(-x + radius, -y);
      path.lineTo(x - radius, -y);
      path.quadraticCurveTo(x, -y, x, -y + radius);
      path.lineTo(x, y - radius);
      path.quadraticCurveTo(x, y, x - radius, y);
      path.lineTo(-x + radius, y);
      path.quadraticCurveTo(-x, y, -x, y - radius);
      path.lineTo(-x, -y + radius);
      path.quadraticCurveTo(-x, -y, -x + radius, -y);
      return path;
    }
    const phoneCase = mesh(
      liftedPhone,
      new T.ExtrudeGeometry(roundedFace(1, 1, 0.052), {
        depth: 0.03,
        bevelEnabled: true,
        bevelSegments: 2,
        bevelSize: 0.007,
        bevelThickness: 0.008,
      }),
      phoneFrame,
      0,
      0,
      0,
    );
    const phoneScreen = mesh(
      liftedPhone,
      new T.ShapeGeometry(roundedFace(0.96, 0.98, 0.047)),
      standby,
      0,
      0,
      0.04,
    );
    phoneCase.castShadow = phoneScreen.castShadow = false;
    foregroundScene.add(
      liftedPaper,
      liftedPhone,
      new T.HemisphereLight(0xfff3dc, 0xa3988c, 2.0),
    );
    const paperLamp = new T.DirectionalLight(0xfff6df, 1.5);
    paperLamp.position.set(-2, 1, 2);
    foregroundScene.add(paperLamp);
    for (const child of foregroundScene.children) {
      if (child.isLight) child.layers.enable(paperPropLayer);
    }
    const blurTarget = new T.WebGLRenderTarget(1, 1, { depthBuffer: true });
    const blurScene = new T.Scene();
    const blurPass = new T.ShaderMaterial({
      uniforms: {
        image: { value: blurTarget.texture },
        spacing: { value: new T.Vector2() },
        strength: { value: 0 },
        dim: { value: 1 },
      },
      vertexShader: `varying vec2 uv1;void main(){uv1=uv;gl_Position=vec4(position.xy,0.,1.);}`,
      fragmentShader: `varying vec2 uv1;uniform sampler2D image;uniform vec2 spacing;uniform float strength;
        uniform float dim;
        void main(){vec2 d=spacing*strength;vec4 col=texture2D(image,uv1)*.28;
        col+=(texture2D(image,uv1+vec2(d.x,0.))+texture2D(image,uv1-vec2(d.x,0.))+
              texture2D(image,uv1+vec2(0.,d.y))+texture2D(image,uv1-vec2(0.,d.y)))*.13;
        col+=(texture2D(image,uv1+d)+texture2D(image,uv1-d))*.10;
        col.rgb*=dim;
        gl_FragColor=col;
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
        }`,
      depthTest: false,
      depthWrite: false,
    });
    blurScene.add(new T.Mesh(new T.PlaneGeometry(2, 2), blurPass));

    const draft = buildRoomDraft(T, foregroundScene, envelopeTemplate, parchment, contactMap, send);
    const editCassetteLayer = 3;
    let editCassettePose = null;
    for (const child of foregroundScene.children) {
      if (child.isLight) child.layers.enable(editCassetteLayer);
    }
    window.roomEditCassette = (pose) => {
      editCassettePose = pose;
      if (!pose) {
        draft.releaseEditCassette();
        if (reportedTapeHull) {
          reportedTapeHull = "";
          send("edit:tape:outline:null");
        }
      }
      redrawEditLayers();
    };

    // The raised cassette is rigid. Share its projected outline with Flutter for
    // both picking and masking, including the rounded corners of the casing.
    let reportedTapeHull = "", cachedTapeHull = null;
    const tapeProjection = new T.Matrix4(), lastTapeProjection = new T.Matrix4();
    function tapeHullNormalized() {
      const obj = draft.cassette;
      if (!obj || !obj.visible) return null;
      obj.updateMatrixWorld(true);
      tapeProjection.multiplyMatrices(foregroundCamera.projectionMatrix, foregroundCamera.matrixWorldInverse)
        .multiply(obj.matrixWorld);
      if (cachedTapeHull && lastTapeProjection.equals(tapeProjection)) return cachedTapeHull;
      const pts = [], vertex = new T.Vector3();
      obj.traverseVisible(node => {
        const positions = node.geometry?.attributes.position;
        if (!node.isMesh || !positions) return;
        for (let i = 0; i < positions.count; i++) {
          vertex.fromBufferAttribute(positions, i).applyMatrix4(node.matrixWorld).project(foregroundCamera);
          pts.push([(vertex.x + 1) / 2, (1 - vertex.y) / 2]);
        }
      });
      if (pts.length < 3) return null;
      lastTapeProjection.copy(tapeProjection);
      cachedTapeHull = convexHull(pts).map(([x, y]) =>
        [Math.round(x * 10000) / 10000, Math.round(y * 10000) / 10000]);
      return cachedTapeHull;
    }

    function convexHull(points) {
      const sorted = points.slice().sort((a, b) => a[0] - b[0] || a[1] - b[1]);
      const cross = (o, a, b) =>
        (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
      const build = (list) => {
        const out = [];
        for (const p of list) {
          while (out.length >= 2 &&
            cross(out[out.length - 2], out[out.length - 1], p) <= 0) out.pop();
          out.push(p);
        }
        out.pop();
        return out;
      };
      return build(sorted).concat(build(sorted.reverse()));
    }

    function redrawEditLayers() {
      if (!paused) {
        invalidate();
        return;
      }
      const w = canvas.clientWidth, h = canvas.clientHeight;
      if (!w || !h) return;
      renderRoom(w, h, performance.now());
      renderEditPaper(w, h);
      renderEditCassette(w, h);
    }

    function renderEditCassette(w, h) {
      if (!editCassettePose || mode === "draft") return;
      draft.drawEditCassette(w, h, editCassettePose, editCassetteLayer);
      renderer.autoClear = false;
      renderer.clearDepth();
      foregroundCamera.layers.set(editCassetteLayer);
      renderer.render(foregroundScene, foregroundCamera);
      foregroundCamera.layers.set(0);
      renderer.autoClear = true;
      const hull = tapeHullNormalized();
      const view = hull ? JSON.stringify(hull) : "";
      if (view !== reportedTapeHull) {
        reportedTapeHull = view;
        send("edit:tape:outline:" + (view || "null"));
      }
    }

    // 系统卷轴：独立 layer 渲染 3D 建模，照磁带那套在 paused 时手动重绘。
    const scrollLayer = 4;
    let scrollPose = null, scrollProgress=0, lastScrollFrame=null, scrollFrame=0;
    let scrollClosing=false;
    // Screen-space projection of the actual cabinet pinion, including camera yaw.
    function cabinetPinion(w,h) {
      function project(x,y) {
        const p = gearBig.localToWorld(V(x,y,0)).project(camera);
        return new T.Vector2((1+p.x)*w*.5,(1-p.y)*h*.5);
      }
      const center = project(0,0);
      const radius = Math.max(center.distanceTo(project(.0186,0)),center.distanceTo(project(0,.0186)));
      const small = gearSmall.getWorldPosition(V(0,0,0)).project(camera);
      return {center, width:radius*1.8/.115,
        angle:Math.atan2((1-small.y)*h*.5-center.y,(1+small.x)*w*.5-center.x)};
    }
    function redrawPausedScroll(){
      scrollFrame=0;
      if (!scrollPose || !paused) return;
      const w=canvas.clientWidth,h=canvas.clientHeight;
      if(w&&h) renderScroll(w,h,true);
    }
    for (const child of foregroundScene.children) {
      if (child.isLight) child.layers.enable(scrollLayer);
    }
    window.roomScroll = (pose) => {
      const sameBackdrop = !!scrollPose;
      if (!pose && (!scrollPose || scrollClosing)) return;
      if (pose) {
        if (!scrollPose) scrollProgress=0;
        if (!scrollPose || scrollClosing) lastScrollFrame=null;
        if(scrollPose && scrollPose[4]<=.02 && pose[4]>.02)roomAudio.paper();
        scrollPose=pose;
        scrollClosing=false;
        gearBig.visible=gearSmall.visible=false;
        document.body.classList.add("scroll-open");
      } else {
        // Flutter has dismissed the directory. Keep the last spool pose until both
        // gears reach their mounting points, even when the room is still paused.
        scrollClosing=true;
        lastScrollFrame=null;
      }
      if (paused) {
        const w = canvas.clientWidth, h = canvas.clientHeight;
        if (w && h) renderScroll(w,h,sameBackdrop);
      } else {
        invalidate();
      }
    };
    function renderScroll(w,h,reuseBackdrop=false) {
      if (!scrollPose || mode === "draft") return;
      // On a paused room the backdrop is identical throughout the unrolling pass.
      if (!reuseBackdrop) {
        renderer.setRenderTarget(blurTarget);
        renderer.render(scene,camera);
        renderer.setRenderTarget(null);
      }
      const now=performance.now();
      const previousProgress=scrollProgress;
      if (cfg.still) scrollProgress=scrollClosing ? 0 : 1;
      else if (lastScrollFrame!==null) {
        const step=Math.min(72,now-lastScrollFrame)/880;
        scrollProgress=T.MathUtils.clamp(scrollProgress+(scrollClosing ? -step : step),0,1);
      }
      lastScrollFrame=now;
      if(!scrollClosing && previousProgress<.51 && scrollProgress>=.51)roomAudio.paper();
      if (scrollClosing && scrollProgress===0) {
        scrollPose=null;
        scrollClosing=false;
        gearBig.visible=gearSmall.visible=true;
        document.body.classList.remove("scroll-open");
        draft.releaseScroll();
        renderRoom(w,h,now);
        return;
      }
      const flight=smooth(0,.62,scrollProgress);
      const drop=T.MathUtils.clamp((scrollProgress-.51)/.49,0,1);
      const open=scrollClosing ? smooth(0,1,drop)
        : drop<.74 ? 1.035*smooth(0,.74,drop) : 1+.035*(1-smooth(.74,1,drop));
      blurPass.uniforms.strength.value=cfg.still ? 0 : 1.8*flight;
      blurPass.uniforms.dim.value=1-.38*flight;
      renderer.render(blurScene,foregroundCamera);
      blurPass.uniforms.dim.value=1;
      const pose=scrollPose.slice();
      let originAngle=0;
      if(flight<1) {
        const origin=cabinetPinion(w,h);
        originAngle=-origin.angle;
        // The large gear sits .72 units to the left of the spool centre.
        pose[2]=T.MathUtils.lerp(origin.width,pose[2],flight);
        pose[0]=T.MathUtils.lerp(origin.center.x+.4*origin.width,pose[0],flight);
        pose[1]=T.MathUtils.lerp(origin.center.y,pose[1],flight)-Math.sin(flight*Math.PI)*h*.055;
      }
      draft.drawScroll(w,h,pose,scrollLayer,open,flight,originAngle,gearBig.rotation.z);
      if (scrollClosing || scrollProgress<1) {
        if (!paused) invalidate();
        else if (!scrollFrame) scrollFrame=requestAnimationFrame(redrawPausedScroll);
      }
      renderer.autoClear = false;
      renderer.clearDepth();
      foregroundCamera.layers.set(scrollLayer);
      renderer.render(foregroundScene, foregroundCamera);
      foregroundCamera.layers.set(0);
      renderer.autoClear = true;
    }

    function renderRoom(w, h, now) {
      draft.rig.visible = false;
      if (mode === "draft") {
        renderer.render(scene, camera);
        liftedPaper.visible = liftedPhone.visible = false;
        draft.draw(w, h, now, !transition);
        renderer.autoClear = false;
        renderer.clearDepth();
        renderer.render(foregroundScene, foregroundCamera);
        renderer.autoClear = true;
        return;
      }
      if (relationClock > 0.001) {
        // 关系网浮层：房间整屏虚化压暗，绳子与拍立得由 Flutter 盖在上面。
        renderer.setRenderTarget(blurTarget);
        renderer.render(scene, camera);
        renderer.setRenderTarget(null);
        blurPass.uniforms.strength.value =
          cfg.still ? 0 : 1.7 * smooth(0.05, 0.9, relationClock);
        blurPass.uniforms.dim.value = 1 - 0.52 * smooth(0.05, 0.9, relationClock);
        renderer.render(blurScene, foregroundCamera);
        return;
      }
      if (flowerClock > 0.001) {
        // 琉璃花展示：房间先画进离屏，整屏虚化压暗，再清深度单独画八瓣。
        renderer.setRenderTarget(blurTarget);
        renderer.render(scene, camera);
        renderer.setRenderTarget(null);
        blurPass.uniforms.strength.value =
          cfg.still ? 0 : 1.7 * smooth(0.12, 0.85, flowerClock);
        blurPass.uniforms.dim.value = 1 - 0.5 * smooth(0.1, 0.9, flowerClock);
        renderer.render(blurScene, foregroundCamera);
        renderer.autoClear = false;
        renderer.clearDepth();
        const backdrop = scene.background;
        scene.background = null;
        camera.layers.set(FLOWER_LAYER);
        renderer.render(scene, camera);
        scene.background = backdrop;
        camera.layers.set(0);
        renderer.autoClear = true;
        return;
      }
      if (announceClock > 0.001) {
        // 更新公告：虚化与压暗从「关于」近景的档位接着往上走（不先取消再重走一遍），
        // 抱枕那几件在清晰层里按进度淡出、自动融进虚化与压暗，只把喇叭画清晰。
        const melt = smooth(0.05, 0.9, announceClock);
        const aboutBlur = 1.55 * smooth(0.2, 0.9, aboutClock);
        const aboutDim = 0.55 * smooth(0.15, 1, aboutClock);
        renderer.setRenderTarget(blurTarget);
        if (aboutClock > 0.001) camera.layers.enable(ABOUT_LAYER);
        renderer.render(scene, camera);
        camera.layers.disable(ABOUT_LAYER);
        renderer.setRenderTarget(null);
        blurPass.uniforms.strength.value = cfg.still
          ? 0
          : aboutBlur + (1.7 - aboutBlur) * melt;
        blurPass.uniforms.dim.value =
          1 - (aboutDim + (0.62 + 0.2 * announceDetailT - aboutDim) * melt);
        renderer.render(blurScene, foregroundCamera);
        blurPass.uniforms.dim.value = 1;
        renderer.autoClear = false;
        renderer.clearDepth();
        const backdrop = scene.background;
        scene.background = null;
        // 抱枕/爱心/卷轴：先在清晰层里淡出，同时把深度写进缓冲——
        // 喇叭还在它们后面时照样被挡住，不会穿模。
        const aboutAlpha = 1 - smooth(0.25, 0.85, announceClock);
        if (aboutClock > 0.001 && aboutAlpha > 0.01) {
          fadeAbout(aboutAlpha);
          camera.layers.set(ABOUT_LAYER);
          renderer.render(scene, camera);
          fadeAbout(1);
        }
        camera.layers.set(ANNOUNCE_LAYER);
        renderer.render(scene, camera);
        scene.background = backdrop;
        camera.layers.set(0);
        renderer.autoClear = true;
        return;
      }
      if (aboutClock > 0.001) {
        // 抱枕展示：房间先画进离屏，整屏虚化压暗，再清深度单独画抱枕与三件伴随物。
        // 支持作者 focus 时改画 SUPPORT_LAYER：只留爱心与官方图标。
        // 但背景虚化必须让 ABOUT_LAYER 也进 blurTarget，否则抱枕/协议卷轴/喇叭
        // 在 focus 时「既不在清晰层、也不在虚化背景」，看起来整个不见了。
        const supportLayerOn = supportFocus > 0.001;
        renderer.setRenderTarget(blurTarget);
        if (supportLayerOn && supportCamBase && supportFocusPoint) {
          // 前景爱心用抬高后的 focus 相机（图标环才是椭圆），
          // 背景虚化却要用未抬高的 about 相机画，抱枕/卷轴/喇叭才不会被抬出画面。
          const savedPos = camera.position.clone();
          const savedQuat = camera.quaternion.clone();
          camera.position.copy(supportCamBase);
          camera.lookAt(supportFocusPoint);
          camera.updateMatrixWorld();
          camera.layers.enable(ABOUT_LAYER);
          renderer.render(scene, camera);
          camera.layers.disable(ABOUT_LAYER);
          camera.position.copy(savedPos);
          camera.quaternion.copy(savedQuat);
          camera.updateMatrixWorld();
        } else {
          renderer.render(scene, camera);
        }
        renderer.setRenderTarget(null);
        blurPass.uniforms.strength.value =
          cfg.still ? 0 : 1.55 * smooth(0.2, 0.9, aboutClock);
        blurPass.uniforms.dim.value = 1 - 0.55 * smooth(0.15, 1, aboutClock);
        renderer.render(blurScene, foregroundCamera);
        renderer.autoClear = false;
        renderer.clearDepth();
        const backdrop = scene.background;
        scene.background = null;
        camera.layers.set(supportFocus > 0.001 ? SUPPORT_LAYER : ABOUT_LAYER);
        renderer.render(scene, camera);
        scene.background = backdrop;
        camera.layers.set(0);
        renderer.autoClear = true;
        return;
      }
      if (islandClock > 0.001) {
        // 空岛飞出：房间先画进离屏，整屏虚化压暗，再清深度单独把岛画清晰。
        renderer.setRenderTarget(blurTarget);
        renderer.render(scene, camera);
        renderer.setRenderTarget(null);
        blurPass.uniforms.strength.value =
          cfg.still ? 0 : 1.7 * smooth(0.05, 0.9, islandClock);
        blurPass.uniforms.dim.value = 1 - 0.5 * smooth(0.05, 0.9, islandClock);
        renderer.render(blurScene, foregroundCamera);
        blurPass.uniforms.dim.value = 1;
        renderer.autoClear = false;
        renderer.clearDepth();
        const backdrop = scene.background;
        scene.background = null;
        camera.layers.set(ISLAND_LAYER);
        renderer.render(scene, camera);
        scene.background = backdrop;
        camera.layers.set(0);
        renderer.autoClear = true;
        return;
      }
      blurPass.uniforms.dim.value = 1;
      const lift =
        presented === "letter"
          ? smooth(0.3, 1, presentation)
          : smooth(0.20, 0.98, presentation);
      pocket.visible = presented !== "pocket" || lift < 0.06;
      if (lift < 0.002 || presented === "desk") {
        renderer.render(scene, camera);
        return;
      }
      renderer.setRenderTarget(blurTarget);
      renderer.render(scene, camera);
      renderer.setRenderTarget(null);
      blurPass.uniforms.strength.value = cfg.still ? 0 : lift;
      renderer.render(blurScene, foregroundCamera);
      const aspect = w / h;
      liftedPaper.visible = presented === "letter";
      liftedPhone.visible = presented === "pocket";
      const prop = presented === "letter" ? liftedPaper : liftedPhone;
      const isPaper = presented === "letter";
      const origin =
        isPaper && activeLetter
          ? activeLetter.sheet
              .getWorldPosition(V(0, 0, 0))
              .project(camera)
          : pocket.localToWorld(V(0, 0.012, 0)).project(camera);
      const startSize = isPaper ? 0.17 : Math.abs(
        pocket.localToWorld(V(0.044, 0.012, 0)).project(camera).x -
        pocket.localToWorld(V(-0.044, 0.012, 0)).project(camera).x,
      ) * aspect;
      const height = isPaper ? 1.62 : Math.min(1.46, aspect * 3.07);
      const width = isPaper ? Math.min(aspect * 1.73, 1.04) : height * 0.506;
      prop.scale.set(
        T.MathUtils.lerp(startSize, width, lift),
        T.MathUtils.lerp(startSize * (isPaper ? 0.6 : 2.02), height, lift),
        1,
      );
      prop.position.set(
        origin.x * aspect * (1 - lift),
        T.MathUtils.lerp(origin.y, isPaper ? -0.04 : 0, lift) +
          (isPaper ? 0 : Math.sin(Math.PI * lift) * 0.08),
        0,
      );
      prop.rotation.set(
        (isPaper ? -0.92 : -1.13) * (1 - lift),
        0.22 * (1 - lift),
        -0.08 * (1 - lift),
      );
      if (isPaper) {
        prop.rotation.y += foldAngle;
        // Flutter hit zones use the same CSS-pixel size and corner insets.
        const pixel = 2 / h;
        const buttonWidth = Math.min(108, width / pixel * .42);
        const buttonHeight = Math.min(94, width / pixel * .37);
        for (const [key, { root, size }] of Object.entries(letterBackProps)) {
          root.visible = foldAngle > Math.PI / 2 && lift > .85;
          // 物件沿用原来的尺寸，只保留新的投影；热区仍按下面的按钮尺寸计算。
          const fit = Math.min((buttonWidth - 9) / size.x,
            (buttonHeight - 7) / size.y);
          root.scale.set(fit * pixel / prop.scale.x, fit * pixel / prop.scale.y, fit * pixel);
          root.position.set(
            (key === "scissors" ? 1 : -1) * (.5 - (16 + buttonWidth / 2) * pixel / prop.scale.x),
            -.5 + (4 + buttonHeight / 2) * pixel / prop.scale.y,
            -.006,
          );
        }
      }
      renderer.autoClear = false;
      renderer.clearDepth();
      renderer.render(foregroundScene, foregroundCamera);
      propsDrawn = 0;
      if (isPaper && foldAngle > Math.PI / 2 && lift > .85) {
        // 先铺影子（透明，必须单独一遍），再画道具本体；同一次渲染里透明面会盖住本体。
        renderer.clearDepth();
        foregroundCamera.layers.set(paperShadowLayer);
        renderer.render(foregroundScene, foregroundCamera);
        // Draw the solid tools above the paper while retaining depth within each tool.
        renderer.clearDepth();
        foregroundCamera.layers.set(paperPropLayer);
        renderer.render(foregroundScene, foregroundCamera);
        foregroundCamera.layers.set(0);
      }
      renderer.autoClear = true;
      if (letterTurnFinished) {
        letterTurnFinished = false;
        send(propsDrawn === 3 ? "letter:flipped:props" : "letter:flipped");
      }
    }
    // The sitting pose is unchanged. Standing turns across to the other
    // side of the room using a yaw arc with a short vertical rise.
    // 阁楼（2026-12-01 初建，2026-12-09 重做结构与望远镜）：
    // 抬升式平台＋三角山墙＋坡屋顶＋圆窗＋地平式折射望远镜，织网入口在望远镜。
    const attic = group(room, -0.15, 0, 1.6);
    attic.visible = false;
    attic.name = "observatory-loft";

    // 平台：面板下三根横梁，四角立柱＋脚垫，两侧裙板封住梁头。
    const deckTop = 1.985;
    for (let i = 0; i < 10; i++)
      box(attic, i % 3 ? aged : wood, .865 + i * .19, deckTop - .02, -1.73, .188, .04, 1.52);
    for (const x of [0.92, 1.72, 2.52])
      box(attic, aged, x, 1.895, -1.72, 0.08, 0.10, 1.5);
    box(attic, aged, 1.72, 1.895, -2.445, 1.9, 0.06, 0.07);
    for (const x of [0.85, 2.59])
      for (const z of [-1.0, -2.42]) {
        cylinder(attic, aged, x, 0.9225, z, 0.042, 0.048, 1.845);
        box(attic, aged, x, 0.0175, z, 0.12, 0.035, 0.12);
      }
    for (const x of [0.80, 2.64])
      box(attic, aged, x, 1.6225, -1.72, 0.07, 0.645, 1.5);

    // 三角山墙贴合屋顶坡面；两坡屋顶＋脊梁板。
    const gableShape = new T.Shape();
    gableShape.moveTo(0.77, 2.45);
    gableShape.lineTo(2.67, 2.45);
    gableShape.lineTo(1.72, 3.30);
    gableShape.closePath();
    mesh(attic, new T.ExtrudeGeometry(gableShape, { depth: 0.06, bevelEnabled: false }),
      plaster, 0, 0, -2.61);
    // Continuous pitched boards meet at the ridge; the paired rafters sit below them.
    const roofRun = .97, roofRise = .85, roofPitch = Math.atan2(roofRise, roofRun);
    const roofLength = Math.hypot(roofRun, roofRise);
    for (const side of [-1, 1]) {
      const cx = 1.72 + side * roofRun / 2;
      for (let i = 0; i < 8; i++) {
        const plank = box(attic, i % 3 ? wood : aged, cx, 2.875, -2.52 + i * .215, roofLength, .035, .214);
        plank.rotation.z = -side * roofPitch;
      }
      for (const z of [-2.52, -1.84, -1.12]) {
        const rafter = box(attic, aged, cx, 2.839, z, roofLength, .060, .052);
        rafter.rotation.z = -side * roofPitch;
      }
    }
    box(attic, aged, 1.72, 3.25, -1.77, .073, .092, 1.68);
    box(attic, plaster, 1.72, 2.22, -2.58, 1.90, .46, .06);
    box(attic, wood, 1.72, 2.448, -2.53, 1.90, .024, .034);

    // Set the reveal into the gable and draw the stars in front of the sky.
    const winX = 1.68, winY = 2.925;
    function paintAtticSky(ctx, state) {
      const tone=(dark,day,warm)=>"#"+tintDaylight(new T.Color(),dark,day,warm,state).getHexString();
      const wash = ctx.createLinearGradient(0, 0, 185, 256);
      wash.addColorStop(0,tone(0x111c36,0x5797c6,0x827da2));
      wash.addColorStop(.58,tone(0x263b56,0x9bcadb,0xebae93));
      wash.addColorStop(1,tone(0x4b636d,0xd1e4df,state.morning?0xffdda8:0xf5b182));
      ctx.fillStyle = wash; ctx.fillRect(0, 0, 256, 256);
      ctx.globalAlpha = (1-state.light)**4;
      for (let i = 1; i <= 85; i++) {
        const x = (i * 73 + i * i * 7) % 251, y = (i * 41 + i * i * 5) % 253;
        ctx.fillStyle = i % 5 ? "#94a8bd" : "#f1e0ba";
        ctx.beginPath(); ctx.arc(x, y, i % 5 ? .55 : 1.15, 0, Math.PI * 2); ctx.fill();
      }
      ctx.globalAlpha=1;
    }
    const skyMap=canvasMap(256,256,ctx=>paintAtticSky(ctx,houseDaylight()));
    skyMap.colorSpace = T.SRGBColorSpace;
    mesh(attic, new T.CircleGeometry(.218, 64), new T.MeshBasicMaterial({map: skyMap}), winX, winY, -2.523);
    mesh(attic, new T.TorusGeometry(.234, .023, 12, 64), wood, winX, winY, -2.512);
    mesh(attic, new T.TorusGeometry(.216, .006, 10, 64), brass, winX, winY, -2.50);
    slab(attic, aged, winX, 2.668, -2.492, .54, .125, .024, .021);

    // 斜梯沿平台前沿居中：两条梯梁＋七级踏板，梯梁高出平台一段当扶手。
    for (const lx of [1.10, 1.34])
      rod(attic, aged, [lx, 0.02, -0.35], [lx, 2.24, -1.02], 0.025);
    for (let i = 0; i < 7; i++) {
      const y = 0.20 + i * 0.26;
      const z = -0.35 + ((y - 0.02) / 2.22) * -0.67;
      rod(attic, wood, [1.10, y, z], [1.34, y, z], 0.016);
    }

    // 望远镜：枢轴在平台上 0.70 m，光轴对准圆窗中心，仰角约 34°。
    const pivot = V(1.84, deckTop + 0.70, -1.93);
    const aim = V(winX, winY, -2.55).sub(pivot);
    const telescope = group(attic, pivot.x, pivot.y, pivot.z);
    telescope.name = "observatory-refractor";
    const enamel = surface(0x364c49, .42, finish("enamel", .0002, true));
    // 三脚架：中心柱＋云台＋叉臂＋三条腿＋脚垫＋三角撑盘。
    cylinder(telescope, brass, 0, -0.33, 0, 0.024, 0.026, 0.34);
    cylinder(telescope, brass, 0, -0.125, 0, 0.055, 0.06, 0.07);
    for (const fx of [-0.055, 0.055])
      box(telescope, aged, fx, -0.02, 0, 0.02, 0.16, 0.05);
    for (const a of [0, 2.09, 4.19]) {
      const dx = Math.sin(a), dz = Math.cos(a);
      rod(telescope, aged, [dx * 0.07, -0.16, dz * 0.07],
        [dx * 0.23, -0.70, dz * 0.23], 0.021);
      cylinder(telescope, aged, dx * 0.23, -0.6925, dz * 0.23, 0.03, 0.03, 0.015);
      rod(telescope, aged, [0, -0.30, 0], [dx * 0.13, -0.40, dz * 0.13], 0.010);
    }
    cylinder(telescope, aged, 0, -0.40, 0, 0.15, 0.15, 0.012);
    // 镜筒组：局部 +Y 即光轴，quaternion 对齐枢轴→窗心。
    const tube = group(telescope, 0, 0, 0);
    tube.quaternion.setFromUnitVectors(V(0, 1, 0), aim.clone().normalize());
    cylinder(tube, enamel, 0, 0, 0, 0.052, 0.042, 0.62);
    for (const by of [-.265, -.253, .231, .246])
      cylinder(tube, brass, 0, by, 0, by > 0 ? .053 : .045, by > 0 ? .053 : .045, .005);
    for (const side of [-1, 1]) {
      const wheel = cylinder(telescope, brass, side * .073, -.013, 0, .033, .033, .013);
      wheel.rotation.z = Math.PI / 2;
      const axle = cylinder(telescope, enamel, side * .082, -.013, 0, .012, .012, .009);
      axle.rotation.z = Math.PI / 2;
    }
    for (const by of [-0.13, 0.13])
      cylinder(tube, brass, 0, by, 0, 0.055, 0.055, 0.014);
    cylinder(tube, aged, 0, 0.30, 0, 0.058, 0.056, 0.09);
    const starGlass = surface(0x9fc4e8, 0.2, {emissive: 0x27405e});
    const lens = mesh(tube, new T.CircleGeometry(0.046, 24), starGlass, 0, 0.356, 0);
    lens.rotation.x = -Math.PI / 2;
    const lensRing = mesh(tube, new T.TorusGeometry(0.046, 0.006, 10, 28), brass, 0, 0.356, 0);
    lensRing.rotation.x = -Math.PI / 2;
    // 调焦座＋目镜＋调焦手轮。
    cylinder(tube, brass, 0, -0.335, 0, 0.020, 0.020, 0.045);
    const drawtube = group(tube, 0, 0, 0);
    cylinder(drawtube, aged, 0, -0.375, 0, 0.015, 0.017, 0.055);
    const knob = cylinder(tube, brass, 0.025, -0.335, 0, 0.008, 0.008, 0.016);
    knob.rotation.z = Math.PI / 2;
    box(knob, enamel, .003, .0083, 0, .005, .001, .0013);
    let telescopeFocus = .18;
    function focusEyepiece(value) {
      telescopeFocus = value;
      knob.rotation.y = -value * Math.PI * 1.5;
      knob.rotation.order = "ZXY";
      drawtube.position.y = -.012 * value;
    }
    focusEyepiece(telescopeFocus);
    // 寻星镜：主筒上方平行小筒＋两道环。
    const finder = group(tube, 0.075, 0, 0);
    cylinder(finder, brass, 0, 0, 0, 0.013, 0.013, 0.17);
    for (const fy of [-0.055, 0.055]) {
      const ring = mesh(finder, new T.TorusGeometry(0.015, 0.006, 8, 20), brass, 0, fy, 0);
      ring.rotation.x = -Math.PI / 2;
    }
    for (const fy of [-.055,.055])
      rod(tube, brass, [.035,fy,0], [.071,fy,0], .006);
    cylinder(drawtube, enamel, 0, -.404, 0, .021, .019, .013);
    cylinder(drawtube, starGlass, 0, -.412, 0, .013, .013, .003);
    const finderGlass = mesh(finder, new T.CircleGeometry(0.011, 12), starGlass, 0, 0.086, 0);
    finderGlass.rotation.x = -Math.PI / 2;

    // A field desk sits under the eave with an open, lined case and observing guides.
    const rugMat = cloth.clone();
    rugMat.color.set(0x707e72);
    slab(attic, rugMat, 1.68, deckTop, -1.70, .75, .65, .008, .014);
    const bench = group(attic, 1.30, deckTop, -2.29);
    bench.name = "observing-desk";
    for (const x of [-.268,.268]) {
      for (const z of [-.102,.102])
        box(bench, aged, x,.142,z,.029,.284,.030);
      box(bench, aged, x,.061,0,.025,.025,.218);
    }
    box(bench, wood, 0,.25,0,.548,.055,.20);
    slab(bench, wood, 0,.279,0,.612,.274,.022,.013);
    for (let i = 0; i < 2; i++) {
      const book = group(bench, .116, .304 + i * .030, .009);
      book.rotation.y = i ? .16 : -.04;
      const cover = i ? enamel : ink;
      box(book, cover, 0,.002,0,.164,.004,.116);
      box(book, paper, .002,.014,0,.158,.020,.111);
      box(book, cover, 0,.026,0,.164,.004,.116);
    }
    const eyepieceBox = group(attic, 2.19, deckTop, -2.24);
    eyepieceBox.rotation.y = -.16;
    slab(eyepieceBox, wood, 0,0,0,.250,.170,.027,.012);
    box(eyepieceBox, rugMat, 0,.03,0,.225,.016,.144);
    for (const x of [-.117,.117]) box(eyepieceBox, aged, x,.043,0,.012,.040,.166);
    for (const z of [-.078,.078]) box(eyepieceBox, aged, 0,.043,z,.228,.040,.012);
    const caseLid = group(eyepieceBox, 0,.062,-.079);
    caseLid.rotation.x = -.22;
    box(caseLid, wood, 0,.080,0,.246,.16,.017);
    box(caseLid, rugMat, 0,.081,.010,.222,.134,.006);
    for (const x of [-.066,0,.066]) {
      cylinder(eyepieceBox, brass, x,.056,0,.021,.021,.036);
      cylinder(eyepieceBox, enamel, x,.081,0,.027,.024,.014);
      cylinder(eyepieceBox, starGlass, x,.089,0,.017,.017,.003);
    }
    const lantern = group(bench, -.150,.302,0);
    cylinder(lantern, brass, 0, 0.01, 0, 0.05, 0.055, 0.02);
    for (const x of [-.041,.041]) rod(lantern, brass, [x,.018,0],[x,.149,0],.004);
    curve(lantern, brass, [[-.039,.145,0],[-.033,.191,0],[0,.213,0],[.035,.190,0],[.039,.145,0]],.004);
    const lanternGlass = surface(0xffc177, 0.4, {emissive: 0xffc177});
    cylinder(lantern, lanternGlass, 0, 0.075, 0, 0.036, 0.040, 0.11);
    cylinder(lantern, brass, 0, 0.14, 0, 0.042, 0.036, 0.02);
    const lanternLight = new T.PointLight(0xffc58f, 0.55, 2.2, 2);
    lanternLight.position.set(0, 0.07, 0);
    lantern.add(lanternLight);

    contact(attic, pivot.x, deckTop + 0.013, pivot.z, 0.55, 0.55, 0.5);

    const poses = {
      desk: [[0.96, 1.54, 1.96], [-0.65, 1.09, -0.1], 50],
      cabinet: [[-0.61, 1.52, -0.24], [-0.98, 1.48, -0.83], 45],
      router: [[-.615, 2.54, -.26], [-.615, 2.126, -.86], 48],
      mirror: [[-0.573, 0.924, 0.082], [-0.720, 0.924, -0.728], 43],
      // 拥爱身份证近景：从桌面正上方俯看，卡面留给可编辑资料卡。
      profile: [[-0.75, 1.025, -0.515], [-0.75, 0.811, -0.55], 40],
      pocket: [[0.34, 1.21, 0.58], [-0.16, 0.81, -0.04], 41],
      stand: [[-0.91, 1.64, -0.47], [0.51, 1.01, 2.54], 78],
      // 床头手账近景：压低镜头斜着看摊开的本子，纸页厚度与书口页边才显出来。
      journal: [[0.270, 0.712, 2.257], [0.338, 0.512, 2.413], 40],
      letters: [[-0.495, 1.39, 0.76], [-0.645, 0.82, 0.045], 36],
      draft: [[-0.495, 1.39, 0.76], [-0.645, 0.82, 0.045], 36],
      book: [[-0.35, 1.75, -0.34], [-0.35, 0.819, -0.34], 50],
      album: [[-0.20, 1.595, 0.24], [-0.20, 1.030, 0.24], 42],
      cup: [[-0.91, 1.14, 0.5], [-1.099, 0.942, -0.035], 46],
      letter: [[-0.175, 1.43, 0.75], [-0.655, 0.82, 0.04], 37],
      window: [[-0.32, 1.53, 0.48], [-1.9, 1.63, -0.38], 50],
      attic: [[1.40, 2.15, 1.50], [1.57, 2.66, -0.60], 55],
      // 空岛近景：镜头推到方块空岛前，树气泡/底座/云三个实物开关都在岛上。
      island: [[-0.75, 1.52, -0.30], [-1.07, 1.50, -0.86], 38],
    };
    const routerInput = document.querySelector("#router-address");
    let savedAddress = "";
    const validAddress = value => {
      try {
        const url = new URL(value);
        return /^https?:\/\//i.test(value) && !!url.hostname &&
          !url.username && !url.password && !url.search && !url.hash;
      } catch (_) { return false; }
    };
    function paintRouterInput() {
      if (document.activeElement !== routerInput) return;
      drawAddress(routerInput.value, routerInput.selectionStart);
      invalidate();
    }
    routerInput.addEventListener("input", () => {
      routerInput.setCustomValidity("");
      paintRouterInput();
    });
    for (const event of ["focus", "click", "keyup", "select"]) {
      routerInput.addEventListener(event, paintRouterInput);
    }
    routerInput.addEventListener("blur", () => {
      routerInput.value = savedAddress;
      drawAddress(savedAddress);
      invalidate();
    });
    routerInput.addEventListener("keydown", event => {
      if (event.key !== "Enter") return;
      event.preventDefault();
      if (event.isComposing) return;
      const value = routerInput.value.trim();
      if (!validAddress(value)) {
        routerInput.setCustomValidity(cfg.routerInvalid || "http:// / https://");
        routerInput.reportValidity();
        return;
      }
      send("router:save:" + value);
      routerInput.blur();
    });
    const tags = document.querySelector("#tags"),
      letterChoices = document.querySelector("#letter-choices"),
      bookPages = document.querySelector("#book-pages"),
      bookIndex = document.querySelector("#book-index"),
      bookBookmarks = document.querySelector("#book-bookmarks"),
      cupMenuPanel = document.querySelector("#cup-role-menu"),
      cupMenuTrigger = cupMenuPanel.querySelector("button"),
      cupMenuOptions = document.querySelector("#cup-role-options"),
      cupSteam = document.querySelector("#cup-steam"),
      steamPage = cupSteam.querySelector(".steam-page");
    // 琉璃花展开时，八片花瓣尖上的名字与数值（跟随花瓣投影位置）。
    const petalTags = flowerTints.map((tint) => {
      const el = document.createElement("div");
      el.className = "petal-tag";
      el.hidden = true;
      el.style.setProperty("--tint", "#" + tint.toString(16).padStart(6, "0"));
      tags.appendChild(el);
      return el;
    });
    let selectedBookFriend = null,
      memoryFriendBeforeAlbum = null,
      bookSection = null,
      bookFlip = null,
      reportedBookView = "",
      activeTea = "timeline",
      steamClock = 0,
      gearClock = 0,
      gearPress = null,
      lastNow = 0;
    // The same card changes shape and reveals its own detail in the steam.
    let steamCards = [],
      steamScroll = 0,
      steamScrollTarget = 0,
      steamFocus = -1,
      steamDrag = null,
      steamSuppressClick = false;
    const STEAM_SLOT = 76;
    let cupMenuOpen = false;
    let cupMenuTurn = null;
    let pendingCupFriend = null;
    // CSS uses the same row height and inset for the transparent click targets.
    const cupRoleRowHeight = 46;
    const cupRoleInset = 5;

    function paintCupRoles() {
      const context = cupRolesContext;
      const { width, height } = cupRolesCanvas;
      const scroll = cupMenuOptions.scrollTop;
      context.fillStyle = "#e4cda4";
      context.fillRect(0, 0, width, height);
      context.font = "600 20px Georgia, serif";
      context.textAlign = "center";
      context.textBaseline = "middle";
      const selected = pendingCupFriend?.id ?? cfg.lifeFriendId;
      for (const [index, friend] of (cfg.letters || []).entries()) {
        const top = cupRoleInset + index * cupRoleRowHeight - scroll;
        if (top + cupRoleRowHeight < 0 || top > height) continue;
        if (friend.id === selected) {
          context.fillStyle = "#865b3820";
          context.fillRect(cupRoleInset, top, width - 2 * cupRoleInset, cupRoleRowHeight);
        }
        context.fillStyle = "#2e1d10";
        context.fillText(friend.name, width / 2, top + cupRoleRowHeight / 2, width - 26);
      }
      cupRolesTexture.needsUpdate = true;
      invalidate();
    }
    cupMenuOptions.addEventListener("scroll", paintCupRoles);

    function showCupMenu(open, immediate = false) {
      if (!immediate && cupMenuOpen === open) return;
      cupMenuOpen = open;
      cupMenuTrigger.setAttribute("aria-expanded", String(open));
      cupMenuOptions.inert = true;
      if (open) paintCupRoles();
      const target = open ? cupMenuOpenAngle : cupMenuRestAngle;
      const origin = cupMenuHinge.rotation.x;
      cupMenuTurn = immediate || cfg.still || origin === target
        ? null
        : { origin, target, start: performance.now(),
            duration: 640 * Math.abs(target - origin) / (cupMenuOpenAngle - cupMenuRestAngle) };
      if (!cupMenuTurn) cupMenuHinge.rotation.x = target;
      cupMenuPaper.visible = open || cupMenuTurn !== null;
      invalidate();
    }

    function advanceCupMenu(now) {
      if (!cupMenuTurn) return;
      const { origin, target, start, duration } = cupMenuTurn;
      const t = cfg.still ? 1 : Math.max(0, Math.min(1, (now - start) / duration));
      cupMenuHinge.rotation.x = origin + (target - origin) * smooth(0, 1, t);
      if (t === 1) {
        cupMenuTurn = null;
        cupMenuPaper.visible = cupMenuOpen;
      }
    }

    function toggleCupMenu() {
      if (mode === "cup" && !transition && !inputLocked && cfg.lifeFriendId != null)
        showCupMenu(!cupMenuOpen);
    }
    cupMenuTrigger.onclick = toggleCupMenu;

    function setCupMenuLabel(label) {
      drawMenuCard(label);
      cupMenuTrigger.setAttribute("aria-label", label);
    }

    function renderCupRoles() {
      if (cfg.lifeFriendId == null || cfg.lifeFriendId === pendingCupFriend?.id ||
          (pendingCupFriend && !cfg.letters?.some(({ id }) => id === pendingCupFriend.id))) {
        pendingCupFriend = null;
      }
      setCupMenuLabel(pendingCupFriend?.lifeSpecial ?? cfg.lifeSpecial ?? "");
      cupMenuOptions.setAttribute("aria-label", cfg.lifeChooseFriend || "");
      cupMenuOptions.replaceChildren(...(cfg.letters || []).map((friend) => {
        const row = document.createElement("button");
        row.type = "button";
        row.textContent = friend.name;
        row.setAttribute("aria-pressed", String(friend.id === (pendingCupFriend?.id ?? cfg.lifeFriendId)));
        row.onclick = () => {
          if (mode !== "cup" || transition || inputLocked || !cupMenuOpen || cupMenuTurn) return;
          const changed = friend.id !== (pendingCupFriend?.id ?? cfg.lifeFriendId);
          if (changed) {
            pendingCupFriend = friend;
            setCupMenuLabel(friend.lifeSpecial ?? friend.name);
            cupMenuOptions.querySelector('[aria-pressed="true"]')?.setAttribute("aria-pressed", "false");
            row.setAttribute("aria-pressed", "true");
            paintCupRoles();
          }
          showCupMenu(false);
          cupMenuTrigger.focus({ preventScroll: true });
          if (changed) send("life:friend:" + friend.id);
        };
        return row;
      }));
      paintCupRoles();
      if (cfg.lifeFriendId == null) showCupMenu(false, true);
    }

    const surfaceClip = new T.Matrix4();
    const surfaceOrigin = new T.Vector4();
    const surfaceRight = new T.Vector4();
    const surfaceDown = new T.Vector4();
    function projectSurface(element, model, originPoint, rightStep, downStep, width, height) {
      surfaceClip.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse)
        .multiply(model.matrixWorld);
      const origin = surfaceOrigin.set(...originPoint, 1).applyMatrix4(surfaceClip);
      const right = surfaceRight.set(...rightStep, 0).applyMatrix4(surfaceClip);
      const down = surfaceDown.set(...downStep, 0).applyMatrix4(surfaceClip);
      const column = (v) => [
        (v.x + v.w) * width / (2 * origin.w),
        (v.w - v.y) * height / (2 * origin.w),
        0, v.w / origin.w,
      ];
      element.style.transform = `matrix3d(${[
        ...column(right), ...column(down), 0, 0, 1, 0, ...column(origin),
      ].join(",")})`;
    }

    const journalPages = document.querySelector("#journal-pages");
    const journalSheets = Array.from(journalPages.querySelectorAll("button"));
    const journalSheet = {
      diary: journalSheets.find((el) => el.dataset.entry === "diary"),
      memo: journalSheets.find((el) => el.dataset.entry === "memo"),
      diaryHistory: journalSheets.find((el) => el.dataset.entry === "diary-history"),
      memoHistory: journalSheets.find((el) => el.dataset.entry === "memo-history"),
    };
    function journalToday(lang) {
      try {
        return new Intl.DateTimeFormat(lang || "zh-CN", {
          year: "numeric",
          month: "long",
          day: "numeric",
          weekday: "short",
        }).format(new Date());
      } catch (error) {
        return new Date().toISOString().slice(0, 10);
      }
    }
    for (const item of journalSheets) {
      item.onclick = () => {
        if (mode === "journal" && !transition && !inputLocked) send("journal:" + item.dataset.entry);
      };
    }

    const identityForm = document.querySelector("#identity-face");
    const identityFields = identityForm.querySelector("fieldset");
    const identityStatus = identityForm.querySelector("output");
    const identitySave = document.querySelector("#identity-save");
    const identityRetry = document.querySelector("#identity-retry");
    const identityGender = identityForm.elements.namedItem("gender");
    const identityInputs = Array.from(identityFields.elements);
    let identityRequest = 0, identitySaving = false, identityOriginal = null;

    function setIdentityGender(value) {
      const options = Object.entries(cfg.identity?.genders || {});
      if (value && !options.some(([key]) => key === value)) options.push([value, value]);
      identityGender.replaceChildren(new Option("—", ""),
        ...options.map(([key, label]) => new Option(label, key)));
      identityGender.value = value;
    }

    function configureIdentity() {
      const labels = cfg.identity;
      if (!labels) return;
      identityForm.querySelector("h1").textContent = cfg.profile;
      for (const label of identityForm.querySelectorAll("[data-identity]"))
        label.textContent = labels[label.dataset.identity];
      identityForm.elements.namedItem("birthday").placeholder = labels.birthdayHint;
      identitySave.textContent = labels.save;
      identityRetry.textContent = labels.retry;
      setIdentityGender(identityGender.value);
    }

    function loadIdentity() {
      identityOriginal = null;
      identityFields.disabled = identitySave.disabled = true;
      identityRetry.hidden = true;
      identityStatus.textContent = cfg.identity?.loading || "";
      for (const input of identityInputs) input.value = "";
      send("profile:load:" + ++identityRequest);
    }
    identityRetry.onclick = loadIdentity;
    identityForm.onsubmit = (event) => event.preventDefault();
    identitySave.onclick = () => {
      if (!identityOriginal || identitySaving || inputLocked || !identityForm.reportValidity()) return;
      const changes = {};
      for (const input of identityInputs) {
        if (input.readOnly) continue;
        const previous = identityOriginal[input.name];
        const value = input.value.trim();
        if (value !== String(previous ?? "")) {
          changes[input.name] = input.type === "number"
            ? (value === "" ? null : input.valueAsNumber) : value;
        }
      }
      if (!Object.keys(changes).length) return;
      identitySaving = identityFields.disabled = identitySave.disabled = true;
      identityStatus.textContent = cfg.identity?.saving || "";
      send("profile:save:" + JSON.stringify({request: ++identityRequest, ...changes}));
    };
    window.roomIdentityResult = (request, values, message) => {
      if (mode !== "profile" || request !== identityRequest) return;
      identitySaving = false;
      if (values) {
        identityOriginal = values;
        setIdentityGender(values.gender ?? "");
        for (const input of identityInputs) input.value = values[input.name] ?? "";
      }
      identityFields.disabled = identitySave.disabled = !identityOriginal;
      identityRetry.hidden = !!identityOriginal;
      identityStatus.textContent = message;
    };

    function layoutCupMenu(active, width, height) {
      cupMenuPanel.hidden = !active || cfg.lifeFriendId == null;
      const right = [0.117 / menuCanvas.width, 0, 0];
      const down = [0, -0.101 / menuCanvas.height, 0];
      if (!cupMenuPanel.hidden) {
        projectSurface(cupMenuPanel, menuFront, [-0.0585, 0.0505, 0.003], right, down, width, height);
      }
      const selectable = !cupMenuPanel.hidden && cupMenuOpen && cupMenuTurn === null;
      cupMenuOptions.style.visibility = selectable ? "visible" : "hidden";
      if (!selectable) return;
      cupMenuOptions.inert = false;
      projectSurface(cupMenuOptions, cupMenuLeaf, [-0.0615, 0.053, 0.0008],
        [0.123 / cupRolesCanvas.width, 0, 0], [0, -0.106 / cupRolesCanvas.height, 0], width, height);
    }
    function renderSteam() {
      const tabs = cfg.lifeTabs || [],
        entries = (cfg.lifeEntries || {})[activeTea] || [];
      steamPage.replaceChildren();
      steamPage.classList.remove("has-expanded");
      const head = document.createElement("div");
      head.className = "steam-head";
      head.textContent = tabs.find((tab) => tab.key === activeTea)?.label || "";
      steamPage.appendChild(head);
      steamCards = [];
      steamScroll = steamScrollTarget = 0;
      steamFocus = -1;
      steamDrag = null;
      if (cfg.lifeLoading || !entries.length) {
        const empty = document.createElement("div");
        empty.className = "steam-empty";
        empty.textContent = (cfg.lifeLoading ? cfg.lifeLoadingLabel : cfg.lifeEmpty?.[activeTea]) || "";
        steamPage.appendChild(empty);
      } else {
        entries.forEach((entry, index) => {
          const card = document.createElement("article");
          card.className = "steam-card";
          const toggle = button(card, () => {
            if (steamSuppressClick || mode !== "cup" || transition || inputLocked) return;
            setSteamFocus(steamFocus === index ? -1 : index);
          });
          toggle.className = "steam-toggle";
          toggle.setAttribute("aria-expanded", "false");
          toggle.title = cfg.lifeExpand;
          const label = document.createElement("span");
          label.className = "steam-label";
          label.textContent = entry.label;
          const glyph = document.createElement("span");
          glyph.className = "steam-glyph";
          glyph.setAttribute("aria-hidden", "true");
          toggle.append(label, glyph);
          const details = document.createElement("div");
          details.className = "steam-details";
          details.id = "steam-detail-" + index;
          details.inert = true;
          toggle.setAttribute("aria-controls", details.id);
          card.append(details);
          const body = document.createElement("div");
          body.className = "steam-detail-body";
          body.tabIndex = 0;
          details.append(body);
          if (entry.caption) {
            const caption = document.createElement("small");
            caption.textContent = entry.caption;
            body.append(caption);
          }
          // Timeline bubbles have no separate title. Show the full original text only once.
          const fullText = entry.body && (entry.body !== entry.label || activeTea === "timeline");
          if (fullText) {
            const text = document.createElement("p");
            text.textContent = entry.body;
            body.append(text);
          }
          if (typeof entry.progress === "number") {
            const progress = document.createElement("progress");
            progress.max = 1;
            progress.value = entry.progress;
            progress.setAttribute("aria-label", entry.caption || entry.label);
            body.append(progress);
          }
          let image;
          if (entry.image) {
            image = document.createElement("img");
            image.alt = entry.label;
            image.referrerPolicy = "no-referrer";
            image.addEventListener("error", () => {
              image.hidden = true;
              const error = document.createElement("small");
              error.textContent = cfg.lifeImageError;
              body.append(error);
            }, { once: true });
            body.append(image);
          }
          steamPage.appendChild(card);
          steamCards.push({ el: card, toggle, label, entry, details, image,
            y: 0, scale: 0.6, op: 0 });
        });
      }
      for (const [key, body] of Object.entries(teaBagBodies)) {
        body.emissive.setHex(key === activeTea ? 0x2a1a0e : 0x000000);
        body.emissiveIntensity = key === activeTea ? 0.55 : 0;
      }
    }
    function setSteamFocus(index) {
      if (steamFocus === index) return;
      steamFocus = index;
      steamPage.classList.toggle("has-expanded", index >= 0);
      steamCards.forEach((card, i) => {
        const expanded = i === index;
        card.el.classList.toggle("is-open", expanded);
        card.toggle.setAttribute("aria-expanded", String(expanded));
        card.toggle.title = expanded ? cfg.lifeCollapse : cfg.lifeExpand;
        card.details.inert = !expanded;
        card.label.textContent = expanded && activeTea === "timeline"
          ? (cfg.lifeTabs.find((tab) => tab.key === activeTea)?.label || card.entry.label)
          : card.entry.label;
        if (expanded && card.image && !card.image.hasAttribute("src"))
          card.image.src = card.entry.image;
      });
      invalidate();
    }
    steamPage.addEventListener("wheel", (e) => {
      if (steamFocus >= 0) return;
      e.preventDefault();
      steamScrollTarget = Math.max(0, Math.min(
        (steamCards.length - 1) * STEAM_SLOT, steamScrollTarget + e.deltaY * 0.6));
      invalidate();
    }, { passive: false });
    steamPage.addEventListener("pointerdown", (e) => {
      steamSuppressClick = false;
      if (steamFocus < 0)
        steamDrag = { y: e.clientY, scroll: steamScrollTarget, moved: false };
    });
    steamPage.addEventListener("pointermove", (e) => {
      if (!steamDrag) return;
      const dy = e.clientY - steamDrag.y;
      if (Math.abs(dy) > 6) steamDrag.moved = true;
      if (steamDrag.moved) {
        steamScrollTarget = Math.max(0, Math.min(
          (steamCards.length - 1) * STEAM_SLOT, steamDrag.scroll - dy));
        invalidate();
      }
    });
    steamPage.addEventListener("pointerup", () => {
      steamSuppressClick = !!steamDrag?.moved;
      steamDrag = null;
    });
    steamPage.addEventListener("pointercancel", () => {
      steamDrag = null;
    });
    steamPage.addEventListener("click", (e) => {
      if (steamSuppressClick) {
        steamSuppressClick = false;
        return;
      }
      if (e.target.closest(".steam-card")) return;
      if (steamFocus >= 0) setSteamFocus(-1);
      else previousFocus();
    });
    function layoutSteam(h, t, dt) {
      const k = cfg.still ? 1 : Math.min(1, dt * 9);
      steamScroll += (steamScrollTarget - steamScroll) * k;
      const mid = h / 2;
      steamCards.forEach((c, i) => {
        let ty, ts, to;
        if (steamFocus >= 0) {
          if (i === steamFocus) {
            const anchor = mid + i * STEAM_SLOT - steamScroll;
            ty = T.MathUtils.clamp(anchor, 2, Math.max(2, h - c.el.offsetHeight - 2));
            ts = 1;
            to = 0.75;
          } else {
            ty = mid + (i - steamFocus) * STEAM_SLOT;
            ts = 0.8;
            to = 0;
          }
        } else {
          const base = mid + i * STEAM_SLOT - steamScroll;
          const d = (base - mid) / mid;
          const fade = Math.max(0, 1 - d * d);
          ty = base + (cfg.still ? 0 : Math.sin(t * 1.1 + i * 1.7) * 3 * fade);
          ts = 0.62 + 0.38 * fade;
          to = fade * 0.95;
        }
        c.y += (ty - c.y) * k;
        c.scale += (ts - c.scale) * k;
        c.op += (to - c.op) * k;
        c.el.style.transform =
          "translate(-50%," + c.y.toFixed(1) + "px) scale(" + c.scale.toFixed(3) + ")";
        c.el.style.opacity = c.op.toFixed(3);
        const available = c.op > 0.25 && (steamFocus < 0 || i === steamFocus);
        c.el.style.pointerEvents = available ? "auto" : "none";
        c.el.inert = !available;
      });
    }
    const anchors = {
      window: [room, [-1.33, 1.59, -0.49]],
      life: [cup, [0, 0.15, 0]],
      memory: [book, [0, 0.08, 0]],
      album: [album, [-0.024, 0.022, 0.012]],
      cabinet: [settingsBox, [0, 0, 0.135]],
      router: [router, [-0.033, 0.082, 0.108]],
      experience: [dial, [0, 0.047, 0.04]],
      islandMotion: [islandBase, [0, -0.012, 0.02]],
      islandBlur: [islandCloud, [0, 0, 0]],
      islandSound: [chimes, [.002,-.010,.002]],
      islandLabels: [labelSprig, [-.001,-.009,.003]],
      islandLang: [islandTree, [-0.014, 0.034, 0.02]],
      system: [files, [0, 0.051, 0.05]],
      about: [pillow, [0, 0.056, 0.03]],
      support: [supportHeart, [0, -0.019, 0]],
      agreement: [agreementScroll, [-0.008, -0.017, 0]],
      announcement: [announceHorn, [0.004, 0.019, 0]],
      mirror: [mirror, [0, 0.28, 0.035]],
      profile: [idcard, [0, 0.03, 0.03]],
      // 标签挂在便签下沿外侧，不压住纸上的横线。
      bio: [bioNote, [0, -BIO_H / 2 - 0.007, 0.004]],
      state: [shellStrand, [0, -0.197, 0.008]],
      relationship: [instantPhoto, [0, -0.052, 0.005]],
      door: [door, [0, 1.29, -0.08]],
      pocket: [pocket, [0, 0.032, 0]],
      letter: [letterStack, [0, 0.095, 0.055]],
      createFriend: [writing, [0, 0.06, 0.02]],
      weave: [telescope, [0, 0.05, 0]],
      stand: [chair, [0.12, 0.69, 0.22]],
      journal: [journal, [0, 0.038, 0]],
    };
    gardenRelief(T,outside,V(...poses.desk[0]),2.35);
    const buttons = {};
    // 「选择房间」钥匙盘（与 小家 共用 assets/room_keys/room_keys.js）：房间列表由配置下发
    let exitsRooms = [],
      exitsTitle = "";
    let cfg = {},
      mode = "desk",
      transition = null,
      paused = false,
      frame = 0,
      turn = 0,
      pitch = 0,
      exitsOpen = false;
    let looking = V(...poses.desk[1]),
      open = 0,
      outdoorFocus = 0,
      presentation = 0,
      reflection = 0,
      presented = "desk",
      lidOpen = 0,
      inputLocked = false;
    let aboutClock = 0,
      aboutMotion = null,
      aboutOpen = false,
      aboutLayerReady = false;
    let activeLetter = null;
    let foldTurn = null,
      foldAngle = 0;
    const smooth = (from, to, value) => T.MathUtils.smoothstep(value, from, to);
    poseAlbum(0);
    tags.inert = false;
    camera.position.set(...poses.desk[0]);
    camera.fov = poses.desk[2];
    function invalidate() {
      if (!frame && !paused) frame = requestAnimationFrame(draw);
    }
    const airViews = new Set(["desk", "window", "cup", "mirror"]);
    const windOrigin = (Date.now() - performance.now()) / 1000;
    let airBlend = 0, airAtRest = true;
    let shellAngle = 0, shellSpeed = 0;
    function gust(t) {
      // Two uneven gusts with a quiet stretch between them.
      const phase = (t % 21 + 21) % 21;
      const u = phase < 8 ? phase / 5.6 : (phase - 10.4) / 4.3;
      if (u <= 0 || u >= 1) return 0;
      return (phase < 8 ? 1 : .63) * Math.sin(Math.PI*u)**2 * (.86+.14*Math.sin(3*Math.PI*u));
    }
    const screenRight = V();
    function moveStudyAir(now, dt) {
      const active = !cfg.still && !inputLocked && !flowerOpen && airViews.has(mode);
      airBlend = cfg.still ? 0 : T.MathUtils.damp(airBlend, active ? 1 : 0, 6, dt);
      if (airBlend < .002 && !active) airBlend = 0;
      if (!airBlend && airAtRest && gardenWind.value===0) return;
      const t = windOrigin + now / 1000;
      const phase = (t % 21 + 21) % 21;
      const lull = !airBlend || ((phase > 6.6 && phase < 10.4) || phase > 15.8);
      const drift=airBlend*(.48*Math.sin(t*1.31)+.23*Math.sin(t*2.07));
      gardenWind.value=drift+airBlend*gust(t);
      branch.rotation.x=.045*gardenWind.value;
      for(let i=0;i<gardenSprays.length;i++){
        gardenSprays[i].rotation.x=airBlend*(.041*Math.sin(t*1.26+i*.63)+.072*gust(t-.3*i));
        gardenSprays[i].rotation.z=airBlend*.025*Math.sin(t*1.55+i);
      }
      if (lull && airAtRest && !shellSpeed && !shellAngle) return;
      const crack = T.MathUtils.clamp(Math.abs(gardenSash.rotation.y) / .15, 0, 1);
      const strength = airBlend * crack;
      const inside = strength * gust(t-.28);
      const shellForce = strength * gust(t-.62) * (.83+.17*Math.sin(t*3.1));
      for (const {panel, sewnEdge, side} of movingCloth) {
        const weight = side < 0 ? inside : strength * .27 * gust(t-.57);
        panel.morphTargetInfluences[0] = sewnEdge.morphTargetInfluences[0] = weight;
      }
      for (let i=0; i<flowerSprigs.length; i++) {
        const sprig = flowerSprigs[i], lag = .27 + .055*(i%4);
        const load = strength * (gust(t-lag) + .22*(gust(t-lag-.35)-gust(t-lag)));
        sprig.stem.morphTargetInfluences[0] = load;
        for (const {part,x,z,roll,travel,tilt} of sprig.parts) {
          part.position.x=x+travel*load; part.position.z=z+.28*travel*load;
          part.rotation.z=roll-tilt*load;
        }
      }
      // A short damped pendulum around the shelf pin. The cord stays taut.
      if (!airBlend) shellAngle = shellSpeed = 0;
      else {
        shellSpeed += (48*(.048*shellForce-shellAngle)-4.5*shellSpeed)*dt;
        shellAngle += shellSpeed*dt;
        if (!shellForce && Math.abs(shellSpeed)+Math.abs(shellAngle)<.0001) shellAngle=shellSpeed=0;
      }
      shellStrand.rotation.z = shellAngle;
      shellStrand.rotation.x = -.27 * shellAngle;
      // The shader operates in billboard space. Project the world-space draft
      // onto camera-right so the steam drifts with the flowers in every view.
      screenRight.set(1,0,0).applyQuaternion(camera.quaternion);
      steamUniforms.uLean.value=.17*inside*(screenRight.x+.28*screenRight.z);
      moveCanopy(cfg.night ? 0 : airBlend * gust(t),now);
      airAtRest = lull && !shellSpeed && !shellAngle;
    }
    function draw(now) {
      frame = 0;
      if (paused) return;
      const dt = Math.min(0.05, lastNow ? (now - lastNow) / 1000 : 0.016);
      lastNow = now;
      const drifting=weatherGlass.tick(now,cfg.still);
      if(gardenSky.tick(now,cfg.still)||drifting) invalidate();
      // 常态（未进茶杯近景）水汽也飘，只是升得慢。
      steamClock += dt * (mode === "cup" ? 1 : 0.35);
      labelFruit.visible = cfg.showLabels !== false;
      labelBloom.visible = !labelFruit.visible;
      if (!cfg.still) gearClock += dt;
      if (gearPress !== null) {
        const t = Math.min(1, (now - gearPress) / 310);
        files.position.z = -.005 * Math.sin(Math.PI*t);
        gearClock += dt * 7 * (1-t);
        if (t === 1) {
          gearPress = null;
          if (mode === "cabinet" && !inputLocked) send("system");
        } else invalidate();
      }
      gearBig.rotation.z = gearClock * 0.62;
      gearSmall.rotation.z = -gearClock * 0.93 + .431;
      dial.position.set(
        islandHome.x,
        islandHome.y + (cfg.still ? 0 : Math.sin(now * 0.0016) * 0.004),
        islandHome.z,
      );
      dial.scale.setScalar(1);
      cloudFar.visible = !cfg.blur;
      cloudMat.opacity = cfg.blur ? 0.55 : 0.92;
      islandOrb.material.color.set(cfg.night ? 0xdfe7f2 : 0xf2c45a);
      if (foldTurn) {
        const t = Math.min(1, (now - foldTurn.start) / 560);
        const back = foldTurn.origin === Math.PI;
        const phase = smooth(0, 1, t);
        foldAngle = foldTurn.origin + (back ? -1 : 1) * Math.PI * phase;
        if (t === 1) {
          foldAngle = back ? 0 : Math.PI;
          foldTurn = null;
          letterTurnFinished = true;
        }
      }
      if (bookFlip) {
        const progress = Math.min(1, (now - bookFlip.started) / 580);
        shapeBookLeaf(bookFlip.forward ? smooth(0, 1, progress) : 1 - smooth(0, 1, progress));
        if (progress === 1) {
          const forward = bookFlip.forward;
          bookFlip = null;
          if (forward) go("book");
          else bookLeafMesh.visible = false;
        }
      }
      if (transition) {
        const m = transition,
          u = Math.min(1, (now - m.start) / m.ms),
          t = u * u * (3 - 2 * u);
        camera.position.lerpVectors(m.from, m.to, t);
        camera.position.y += Math.sin(Math.PI * t) * m.arc;
        if (m.turning) {
          const yaw = m.yaw + m.yawDelta * t;
          const tilt = T.MathUtils.lerp(m.tilt, m.endTilt, t);
          looking.copy(camera.position).add(V(
            Math.sin(yaw) * Math.cos(tilt), Math.sin(tilt),
            Math.cos(yaw) * Math.cos(tilt),
          ));
          if (u === 1) looking.copy(m.target);
        } else {
          looking.lerpVectors(m.look, m.target, t);
        }
        if (m.albumMotion) {
          poseAlbum(mode === "album" ? u : 1 - u);
          const follow = 0.82 * Math.sin(Math.PI * u);
          looking.lerp(album.getWorldPosition(V()), follow);
          renderer.shadowMap.needsUpdate = true;
        }
        reflection = T.MathUtils.lerp(m.reflection, mode === "mirror" ? 1 : 0, t);
        camera.fov = m.fov + (m.endFov - m.fov) * t;
        outdoorFocus =
          m.outdoorFocus +
          ((mode === "window" ? 1 : 0) - m.outdoorFocus) * t;
        open = m.open + ((mode === "letter" ? 1 : 0) - m.open) * t;
        presentation =
          m.presentation +
          ((presented === mode && mode !== "desk" ? 1 : 0) - m.presentation) *
            t;
        lidOpen = m.lidOpen + ((mode === "cabinet" || mode === "island" ? 1 : 0) - m.lidOpen) * t;
        camera.up.copy(m.upFrom).lerp(m.upTo, t).normalize();
        if (u === 1) {
          transition = null;
          if (m.restoreKeys) showExits(true);
          if (mode === "letter" && activeLetter) {
            send((foldAngle>Math.PI/2?"chat-back:":"chat:") + activeLetter.id);
          } else if (mode === "pocket") {
            send("pocket");
          } else if (mode === "profile") {
            loadIdentity();
          } else if (mode === "island" && !islandMotion) {
            send("island:open:" + JSON.stringify(islandBubbleRect()));
          }
          if (bedroom.visible && !isBedroomView(mode)) {
            bedroom.visible = false;
            renderer.shadowMap.needsUpdate = true;
          }
          if (attic.visible && mode !== "attic") {
            attic.visible = false;
            renderer.shadowMap.needsUpdate = true;
          }
        }
      }
      farFocus.value = outdoorFocus;
      lid.rotation.x = -1.9 * lidOpen;
      if (envelopeSlide) {
        const {model, step, start} = envelopeSlide;
        const base = envelopes.get(addressedId)?.base;
        if (base && mode === "letters") {
          const t = smooth(0, 240, now - start);
          model.position.copy(base);
          model.position.x += step * .10 * (1 - t);
          model.position.y += .050 * Math.sin(Math.PI * t);
          if (t < 1) invalidate();
          else envelopeSlide = null;
          renderer.shadowMap.needsUpdate = true;
        } else {
          if (base) model.position.copy(base);
          envelopeSlide = null;
        }
      }
      if (activeLetter) {
        const { model, base, sheet, flap } = activeLetter;
        model.position.copy(base);
        model.position.y += 0.055 * smooth(0, 0.24, open);
        model.position.z += 0.12 * smooth(0, 0.48, open);
        flap.rotation.x = Math.PI - 2.12 * smooth(0.08, 0.48, open);
        sheet.position.z = -0.13 * smooth(0.22, 0.72, open);
        sheet.position.y = 0.004 + 0.04 * smooth(0.24, 0.63, open);
        sheet.visible = open > 0.18 && open < 0.4;
        if (mode !== "letter" && !transition) {
          sheet.visible = false;
          activeLetter = null;
        }
      }
      camera.lookAt(looking);
      camera.updateProjectionMatrix();
      camera.updateMatrixWorld();
      moveStudyAir(now, dt);
      layoutAbout(now);
      layoutSupport(now);
      layoutFlower(now);
      layoutRelation(now);
      layoutIsland(now);
      if (islandClock > 0.001) {
        // 岛飞到镜头正前方：竖着占屏高六成左右，窄屏按宽度收。
        if (!islandLayerReady) {
          islandLayerReady = true;
          scene.traverse((node) => {
            if (node.isLight) node.layers.enable(ISLAND_LAYER);
          });
        }
        dial.traverse((node) => node.layers.set(ISLAND_LAYER));
        const lift = islandClock;
        dial.parent.updateWorldMatrix(true, false);
        const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
        const viewH = 2 * halfHeight;
        const islandW = 0.125,
          islandH = 0.135;
        const dist = Math.max(
          islandH / (viewH * 0.62),
          islandW / (viewH * camera.aspect * 0.66),
        );
        const forward = camera.getWorldDirection(V(0, 0, 0));
        const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
        // 飞出后照样上下浮动（减少动效时停住）；岛身右有云左有树冠，整体往左收一点才居中。
        const bob = cfg.still ? 0 : Math.sin(now * 0.0016) * 0.004;
        const seat = camera.position
          .clone()
          .addScaledVector(forward, dist)
          .addScaledVector(up, -0.028 + bob);
        // 从盒口出来先抬一点，别擦着盒沿。
        const flightPoint = seat
          .clone()
          .addScaledVector(up, Math.sin(Math.PI * lift) * 0.04);
        dial.position.lerp(dial.parent.worldToLocal(flightPoint), lift);
        // 气泡跟着岛走：岛在飞、在浮动时都按当前投影上报，矩形变了才发。
        if (mode === "island" && !transition) {
          const view = JSON.stringify(islandBubbleRect());
          if (view !== reportedIslandRect) {
            reportedIslandRect = view;
            send("island:open:" + view);
          }
        }
      } else if (islandLayerReady) {
        dial.traverse((node) => node.layers.set(0));
      }
      // 详情开着时房间再压暗一档：平滑过渡，不跳。
      const detailTarget = announceOpen && announceDetail ? 1 : 0;
      if (Math.abs(detailTarget - announceDetailT) > 0.002) {
        announceDetailT +=
          (detailTarget - announceDetailT) * Math.min(1, dt * 9);
        invalidate();
      } else announceDetailT = detailTarget;
      layoutAnnounce(now);
      if (announceClock > 0.001) {
        // 喇叭沿左弧线飞到屏幕左侧、喇叭口朝右；房间整屏虚化只留喇叭清晰，纸条由 Flutter 挂。
        if (!announceLayerReady) {
          announceLayerReady = true;
          scene.traverse((node) => {
            if (node.isLight) node.layers.enable(ANNOUNCE_LAYER);
          });
        }
        announceHorn.traverse((node) => node.layers.set(ANNOUNCE_LAYER));
        const lift = announceClock;
        settingsProps.updateWorldMatrix(true, false);
        const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
        const halfWidth = halfHeight * camera.aspect;
        // 喇叭身长约 0.042，占屏高 18% 左右；落点要比抱枕正面更靠前，
        // 喇叭口沿才不会被抱枕挡住。
        const dist = 0.042 / (0.185 * 2 * halfHeight);
        const forward = camera.getWorldDirection(V(0, 0, 0));
        const right = V(1, 0, 0).applyQuaternion(camera.quaternion);
        const from = announceFrom || {
          position: settingsProps.localToWorld(hornItem.home.position.clone()),
          quaternion: hornItem.home.quaternion,
        };
        // 落点：屏幕中间偏左。高度沿用起点——整段运动都在水平面里，不抬不落。
        const seat = camera.position
          .clone()
          .addScaledVector(forward, dist)
          .addScaledVector(right, -dist * halfWidth * 0.48);
        seat.y = from.position.y;
        // 喇叭口（自身 -x）转到镜头朝右、略微朝上：绕竖轴水平转半圈，手柄始终朝下。
        // （绕镜头 Z 轴转会把手柄翻到上面去。）
        const mouthQuat = camera.quaternion
          .clone()
          .multiply(new T.Quaternion().setFromAxisAngle(V(0, 0, 1), 0.14))
          .multiply(new T.Quaternion().setFromAxisAngle(V(0, 1, 0), Math.PI));
        const localQuat = settingsProps
          .getWorldQuaternion(new T.Quaternion())
          .invert()
          .multiply(mouthQuat);
        // 水平面里的左弧线（俯视看）：先向左滑出抱枕后面，尾巴离抱枕边沿；
        // 再绕到抱枕正面之前；最后才转身让喇叭口朝右、落回屏幕中间偏左。
        // 全程不抬不落，也不会从抱枕里穿过去。
        const side = Math.sin(Math.PI * Math.pow(lift, 0.7));
        const travel = smooth(0.15, 0.8, lift);
        const turn = smooth(0.62, 1, lift);
        const point = from.position
          .clone()
          .lerp(seat, travel)
          .addScaledVector(right, -side * 0.022);
        announceHorn.position.copy(settingsProps.worldToLocal(point));
        announceHorn.quaternion.copy(from.quaternion).slerp(localQuat, turn);
        // 喇叭口位置只在落定后报一次：飞行途中报会让纸条跟着喇叭乱跑。
        if (announceOpen && !announceMotion && !transition && !reportedAnnounce) {
          reportedAnnounce = "sent";
          send("announce:open:" + JSON.stringify(announceView()));
        }
      }
      const w = canvas.clientWidth,
        h = canvas.clientHeight;
      const mirrorClose = mode === "mirror" && !transition;
      // 贝壳串和拍立得是墙上/镜框上的实物，任何视角都该在，不能只在镜子近景才显示。
      shellStrand.visible = instantPhoto.visible = true;
      const viewChanged = w !== anchorWidth || h !== anchorHeight ||
        !anchorView.equals(camera.matrixWorldInverse) || !anchorProjection.equals(camera.projectionMatrix);
      if (viewChanged) {
        anchorWidth = w; anchorHeight = h;
        anchorView.copy(camera.matrixWorldInverse);
        anchorProjection.copy(camera.projectionMatrix);
      }
      for (const anchor of projectedAnchors) {
        const {key, obj, b, shelfObject, aboutItem, isDoor, isJournal, isProfile,
          mirrorEntry, islandEntry, isCreate, isWeave} = anchor;
        const inView = isDoor || isJournal ? mode === "stand" && !transition && (!isJournal || !exitsOpen)
          : islandEntry ? mode === "island" && !transition
          : isProfile || mirrorEntry ? mirrorClose
          : isCreate ? mode === "letters" && !transition
          : isWeave ? mode === "attic" && !transition
          : shelfObject ? mode === "cabinet" && lidOpen >= 0.86 && aboutClock < 0.08
          : aboutItem ? mode === "cabinet" && !transition && aboutClock > 0.86 && supportFocus < 0.001 && announceClock < 0.05
          : mode === "desk" && !transition?.albumMotion;
        b.modelActive = inView && !(["letter", "memory", "album", "life"].includes(key) && !cfg[key]);
        if (!b.modelActive || cfg.showLabels === false) {
          if (!b.hidden) b.hidden = true;
          anchor.valid = false;
          continue;
        }
        obj.updateWorldMatrix(true, false);
        if (anchor.valid && !viewChanged && anchor.world.equals(obj.matrixWorld)) continue;
        anchor.valid = true;
        anchor.world.copy(obj.matrixWorld);
        anchorPoint.copy(anchor.local).applyMatrix4(obj.matrixWorld).project(camera);
        const x = (anchorPoint.x + 1) * w / 2, y = (1 - anchorPoint.y) * h / 2;
        const hidden = anchorPoint.z > 1 || x < 10 || x > w - 10 || y < 18 || y > h - 18;
        if (b.hidden !== hidden) b.hidden = hidden;
        if (hidden) continue;
        const px = Math.round(x), py = Math.round(y);
        if (px !== anchor.x || py !== anchor.y) {
          b.style.transform = `translate(${px}px,${py}px) translate(-50%,-50%)`;
          anchor.x = px; anchor.y = py;
        }
      }
      // 琉璃花展开：每片花瓣尖上挂名字与数值，跟着花瓣走。
      if (flowerOpen && flowerClock > 0.6) {
        const center = flowerSeat.pos.clone().project(camera);
        const cx = ((center.x + 1) * w) / 2,
          cy = ((1 - center.y) * h) / 2;
        for (let i = 0; i < PETALS; i++) {
          const el = petalTags[i];
          const petal = flowerPetals[i];
          const tip = petal.localToWorld(petal.geometry.userData.tip.clone()).project(camera);
          const tx = ((tip.x + 1) * w) / 2,
            ty = ((1 - tip.y) * h) / 2;
          const dx = tx - cx,
            dy = ty - cy,
            len = Math.hypot(dx, dy) || 1;
          const text = (cfg.stateLabels?.[i] || "") + " " + Math.round(flowerValues[i]);
          if (el.textContent !== text || el.hidden) {
            el.textContent = text;
            el.hidden = false;
            el.labelInset = el.offsetWidth/2 + 4;
          }
          const inset = Math.min(w/2,el.labelInset);
          const x = T.MathUtils.clamp(tx + (dx / len) * 26, inset, w - inset),
            y = T.MathUtils.clamp(ty + (dy / len) * 18, 22, h - 22);
          el.style.transform =
            "translate(" + Math.round(x) + "px," + Math.round(y) + "px) translate(-50%,-50%)";
          el.style.opacity = String(smooth(0.6, 0.95, flowerClock));
          el.hidden = false;
        }
      } else if (petalTags.some((el) => !el.hidden)) {
        for (const el of petalTags) el.hidden = true;
      }
      const journalOpen = mode === "journal" && !transition;
      journalPages.hidden = !journalOpen;
      journalPages.inert = !journalOpen || inputLocked;
      if (journalOpen) {
        // 整页都是入口：左页日记、右页备忘录，标题与日期贴着纸面走。
        const right = [0.062 / 300, 0, 0],
          down = [0, 0, 0.090 / 420];
        projectSurface(journalSheet.diary, journal, [-0.066, journalPageTop + 0.0004, -0.045],
          right, down, w, h);
        projectSurface(journalSheet.memo, journal, [0.004, journalPageTop + 0.0004, -0.045],
          right, down, w, h);
        projectSurface(journalSheet.diaryHistory, journal, [-0.066, journalPageTop + 0.0004, 0.028],
          right, down, w, h);
        projectSurface(journalSheet.memoHistory, journal, [0.004, journalPageTop + 0.0004, 0.028],
          right, down, w, h);
      }
      const identityOpen = mode === "profile" && !transition;
      identityForm.hidden = !identityOpen;
      identityForm.inert = !identityOpen || inputLocked;
      identityMarkings.visible = !identityOpen;
      if (identityOpen) {
        projectSurface(identityForm, idcard, [-0.0405, 0.018, -0.025],
          [0.081 / 360, 0, 0], [0, 0, 0.05 / 220], w, h);
      }
      letterChoices.hidden = mode !== "letters" || !addressSheet || !!transition || inputLocked;
      if (!letterChoices.hidden) {
        const edge = addressSheet.localToWorld(V(0, .018, .103)).project(camera);
        const left = T.MathUtils.clamp((1 + edge.x) * w / 2, 12 + letterChoices.offsetWidth / 2,
          w - 12 - letterChoices.offsetWidth / 2);
        const top = T.MathUtils.clamp((1 - edge.y) * h / 2 + 12, 12, h - letterChoices.offsetHeight - 12);
        letterChoices.style.transform = "translate(" + Math.round(left) + "px," + Math.round(top) + "px) translateX(-50%)";
      }
      const bookOpen = isBookView(mode) && !transition && !bookFlip;
      bookPages.hidden = !bookOpen;
      if (bookOpen) bookPages.setAttribute("aria-label", mode === "album" ? cfg.album : cfg.memoryTitle);
      bookPages.inert = !bookOpen || inputLocked;
      if (bookOpen) {
        const model = mode === "album" ? albumModel : bookModel;
        const projectPoint = (x, y, z) => {
          const point = model.localToWorld(V(x, y, z)).project(camera);
          return { x: (point.x + 1) * w / 2, y: (1 - point.y) * h / 2 };
        };
        const project = (area) => {
          const [tl, tr, br, bl] = area.map(([x, z]) => projectPoint(x, 0.058, z));
          return { left: Math.max(tl.x, bl.x), right: Math.min(tr.x, br.x),
            top: Math.max(tl.y, tr.y), bottom: Math.min(br.y, bl.y) };
        };
        const place = (el, {left, right, top, bottom}) => {
          Object.assign(el.style, {left: left + "px", top: top + "px",
            width: Math.max(0, right - left) + "px",
            height: Math.max(0, bottom - top) + "px"});
        };
        const leftPage = project(bookTextAreas[0]), rightPage = project(bookTextAreas[1]);
        const edge = projectPoint(0.25, 0.016, -0.46).y;
        const bookmarkBottom = Math.min(rightPage.top, Math.max(35, edge + 3));
        const bookmarkBounds = { ...rightPage, top: bookmarkBottom - 33, bottom: bookmarkBottom };
        place(bookIndex, leftPage);
        place(bookBookmarks, bookmarkBounds);
        bookIndex.hidden = bookBookmarks.hidden = !!bookSection;
        if (bookSection && selectedBookFriend !== null) {
          const normalize = ({left, right, top, bottom}) =>
            [left / w, top / h, (right - left) / w, (bottom - top) / h].map((n) =>
              Math.round(n * 10000) / 10000);
          const view = JSON.stringify({
            section: bookSection, friend: selectedBookFriend,
            page: normalize(rightPage), bookmarks: normalize(bookmarkBounds),
          });
          if (view !== reportedBookView) {
            reportedBookView = view;
            send("book:view:" + view);
          }
        }
      }
      if ((!bookOpen || !bookSection) && reportedBookView) {
        reportedBookView = "";
        send("book:closed");
      }
      routerInput.hidden = mode !== "router" || !!transition;
      if (!routerInput.hidden) {
        const corners = [
          [-ledWidth/2,-ledDepth/2], [ledWidth/2,-ledDepth/2],
          [ledWidth/2,ledDepth/2], [-ledWidth/2,ledDepth/2],
        ].map(([x,z]) => {
          const point = router.localToWorld(V(x,ledY,ledZ+z)).project(camera);
          return { x:(point.x+1)*w/2, y:(1-point.y)*h/2 };
        });
        const left = Math.min(...corners.map(point => point.x));
        const right = Math.max(...corners.map(point => point.x));
        const top = Math.min(...corners.map(point => point.y));
        const bottom = Math.max(...corners.map(point => point.y));
        Object.assign(routerInput.style, {
          left:left+"px", top:top+"px", width:(right-left)+"px",
          height:(bottom-top)+"px",
          clipPath:"polygon("+corners.map(point =>
            (point.x-left)+"px "+(point.y-top)+"px").join(",")+")",
        });
      }
      reflectedPortrait.material.opacity = smooth(0.72, 0.98, reflection);
      reflectedPortrait.visible = reflectedPortrait.material.opacity > 0;
      advanceCupMenu(now);
      layoutAgreement(now);
      layoutBioNote(now);
      steam.visible = true;
      steamUniforms.uTime.value = cfg.still ? 0 : steamClock;
      steamCloud.quaternion.copy(camera.quaternion);
      renderRoom(w, h, now);
      renderScroll(w, h);
      renderEditPaper(w, h);
      renderAgreement(w, h);
      // 磁带必须在纸之后画：各层独立 clearDepth，后画的压在上面，
      // 先画磁带会被随后画的纸盖住，看起来像磁带躲在纸后面。
      renderEditCassette(w, h);
      // 茶杯近景：雾片面向相机、噪声随时间上漂；条目覆盖层取相机平行矩形。
      // 卡片开着时覆盖层让位，点空白才能落到场景报 card:dismiss。
      const steaming = mode === "cup" && !transition && !inputLocked;
      cupSteam.hidden = !steaming;
      cupSteam.inert = !steaming;
      layoutCupMenu(steaming, w, h);
      if (steaming) {
        const right = V(1, 0, 0).applyQuaternion(camera.quaternion),
          up = V(0, 1, 0).applyQuaternion(camera.quaternion),
          center = cup.localToWorld(V(0, 0.27, 0)),
          hw = 0.185,
          hh = 0.13;
        const corners = [
          center.clone().addScaledVector(right, -hw).addScaledVector(up, -hh),
          center.clone().addScaledVector(right, hw).addScaledVector(up, -hh),
          center.clone().addScaledVector(right, hw).addScaledVector(up, hh),
          center.clone().addScaledVector(right, -hw).addScaledVector(up, hh),
        ].map((p) => {
          const point = p.project(camera);
          return { x: (point.x + 1) * w / 2, y: (1 - point.y) * h / 2 };
        });
        const projectedLeft = Math.min(...corners.map((p) => p.x)),
          projectedRight = Math.max(...corners.map((p) => p.x));
        const top = T.MathUtils.clamp(Math.min(...corners.map((p) => p.y)), 8, Math.max(8, h - 9)),
          bottom = Math.max(top + 1, Math.min(h - 8, Math.max(...corners.map((p) => p.y))));
        const previewWidth = Math.min(projectedRight - projectedLeft, w * 0.64) * 0.92;
        const width = Math.min(w - 8, previewWidth + Math.min(16, previewWidth * 0.05));
        const centerX = T.MathUtils.clamp((projectedLeft + projectedRight) / 2,
          width / 2 + 4, w - width / 2 - 4);
        const left = centerX - width / 2, right2 = centerX + width / 2;
        Object.assign(steamPage.style, {
          left: left + "px", top: top + "px",
          width: width + "px", height: (bottom - top) + "px",
        });
        steamPage.style.setProperty("--steam-preview-width", previewWidth + "px");
        steamPage.style.setProperty("--steam-detail-height", Math.max(48, bottom - top - 66) + "px");
        layoutSteam(bottom - top, steamClock, dt);
      }
      if (transition || foldTurn || bookFlip || draft.moving || !cfg.still) invalidate();
    }
    // 书本近景：垂直俯视，按屏幕比例调 fov——横向占 96%，竖向不超过 86%。
    function bookFitFov(dest, target) {
      const scale = mode === "album" ? albumScale : bookScale;
      const distance = dest.distanceTo(target);
      const width = bookSection ? 0.49 : 1.0;
      const byWidth = Math.atan((width * scale / 0.94) / (2 * distance * camera.aspect));
      const heightShare = Math.min(0.86, Math.max(0.58, (innerHeight - 86) / innerHeight));
      const byHeight = Math.atan((0.92 * scale / heightShare) / (2 * distance));
      return T.MathUtils.radToDeg(2 * Math.max(byWidth, byHeight));
    }
    function isBedroomView(view) {
      return view === "stand" || view === "journal";
    }
    function fitSurfaceFov(view, width, height) {
      const distance = V(...poses[view][0]).distanceTo(V(...poses[view][1]));
      const span = Math.max(width / camera.aspect, height);
      return T.MathUtils.radToDeg(2 * Math.atan(span / (2 * distance)));
    }
    function cupFitFov() {
      const base = T.MathUtils.degToRad(poses.cup[2] / 2);
      return T.MathUtils.radToDeg(2 * Math.atan(Math.tan(base) * Math.max(1, 0.54 / camera.aspect)));
    }
    const focusTrail = [];
    function previousFocus() {
      if (transition) return;
      let origin = focusTrail.pop();
      if(origin?.external){
        go(origin.mode,false,true);
        send("room:restore");return;
      }
      while(origin?.mode === "letter" && !cfg.letters.some(item=>item.id===origin.id)) origin=focusTrail.pop();
      if(origin?.mode==="letter"){
        activeLetter=envelopes.get(origin.id);
        foldAngle=origin.angle;
      }
      go(origin?.mode ?? "desk",false,true);
      if (origin?.keys && transition) transition.restoreKeys = true;
    }
    function go(next, instant = false, restoring = false) {
      roomAudio.room(next);
      const pose = poses[next];
      if (!pose) return;
      if(mode!==next && !restoring)focusTrail.push({mode,id:activeLetter?.id,angle:foldAngle});
      // 镜头一动，琉璃花先飞回贝壳。
      if (flowerOpen) closeFlower();
      // 离开收纳盒时，纸带先缩回喇叭口；协议卷轴先卷回去再飞回抱枕旁。
      if (announceOpen && next !== "cabinet") closeAnnounce();
      if (agreementState !== "idle" && next !== "cabinet") closeAgreement(true);
      // 离开镜子时，镜面上的便签先贴回去、卡片一起关。
      if (bioState !== "idle" && next !== "mirror") closeBio(true);
      if (mode !== next) send(next === "desk" ? "desk" : "focused");
      if (next === "letter" || next === "pocket") presented = next;
      if (next !== "letter") {
        foldTurn = null;
        foldAngle = 0;
        letterTurnFinished = false;
      }
      if (isBookView(mode) && next !== mode) resetBook();
      const albumMotion = (mode === "album") !== (next === "album");
      if (next === "album") {
        memoryFriendBeforeAlbum = selectedBookFriend;
        bookSection = "album";
        selectBookFriend(cfg.bookDefaultFriend ?? cfg.letters[0]?.id ?? null);
      } else if (mode === "album") {
        const previous = cfg.letters.some(({id}) => id === memoryFriendBeforeAlbum)
          ? memoryFriendBeforeAlbum : cfg.bookDefaultFriend ?? cfg.letters[0]?.id ?? null;
        selectBookFriend(previous);
      }
      if (mode === "cup" && next !== "cup") {
        showCupMenu(false, true);
        setSteamFocus(-1);
      }
      const turning = isBedroomView(mode) !== isBedroomView(next);
      if (isBedroomView(next) && !bedroom.visible) {
        bedroom.visible = true;
        renderer.shadowMap.needsUpdate = true;
      }
      if (next === "attic" && !attic.visible) {
        attic.visible = true;
        renderer.shadowMap.needsUpdate = true;
      }
      if (next !== "router" && mode === "router") routerInput.blur();
      const wasIsland = mode === "island";
      mode = next;
      // 空岛近景：岛自己飞出来；离开时再飞回盒里，气泡跟着收。
      if (next === "island") {
        islandMotion = {
          from: islandClock,
          to: 1,
          start: performance.now(),
          ms: cfg.still ? 1 : 780,
        };
      } else {
        if (wasIsland) {
          send("island:close");
          reportedIslandRect = "";
        }
        if (islandClock > 0.001) {
          islandMotion = {
            from: islandClock,
            to: 0,
            start: performance.now(),
            ms: cfg.still ? 1 : 520,
          };
        }
      }
      // 必须在下面记录转场起点之前：resetSupport 把注视点交给 looking。
      if (next !== "cabinet") resetSupport();
      if (next !== "cabinet" && aboutClock > 0) {
        aboutMotion = null;
        aboutClock = 0;
        aboutOpen = false;
      }
      panelGlow.visible = next === "router";
      showExits(false);
      document.body.classList.toggle("focus", next !== "desk");
      document.body.classList.toggle("standing", next === "stand");
      document.body.classList.toggle("sorting-letters", next === "letters");
      letterChoices.inert = next !== "letters";
      document.body.classList.toggle("cabinet-open", next === "cabinet");
      document.body.classList.toggle("mirror-open", next === "mirror");
      document.body.classList.toggle("attic-open", next === "attic");
      document.body.classList.toggle("island-open", next === "island");
      tags.inert = !["desk", "cabinet", "stand", "mirror", "letters", "attic"].includes(next) && next !== "island";
      const dest = V(...pose[0]),
        target = V(...pose[1]);
      if (isBookView(next) && bookSection) {
        const rightPageCenter = V(0.25, 0.058, -0.025);
        const center = next === "album"
          ? shelving.localToWorld(rightPageCenter.multiplyScalar(albumScale).add(albumReading))
          : bookModel.localToWorld(rightPageCenter);
        dest.x = target.x = center.x;
        dest.z = target.z = center.z;
      }
      if (next === "desk") {
        dest.x += turn;
        dest.z -= turn * 0.58;
        target.y += pitch;
      }
      const startDirection = looking.clone().sub(camera.position).normalize();
      const endDirection = target.clone().sub(dest).normalize();
      const yaw = Math.atan2(startDirection.x, startDirection.z);
      const endYaw = Math.atan2(endDirection.x, endDirection.z);
      transition = {
        albumMotion,
        turning,
        yaw,
        yawDelta: Math.atan2(Math.sin(endYaw - yaw), Math.cos(endYaw - yaw)),
        tilt: Math.asin(startDirection.y),
        endTilt: Math.asin(endDirection.y),
        reflection,
        from: camera.position.clone(),
        look: looking.clone(),
        to: dest,
        target,
        fov: camera.fov,
        endFov: next === "stand" && camera.aspect < 0.55 ? 90
          : next === "mirror" && camera.aspect < 0.48
            ? T.MathUtils.radToDeg(2 * Math.atan(
                Math.tan(T.MathUtils.degToRad(pose[2] / 2)) * 0.48 / camera.aspect))
            : isBookView(next) ? bookFitFov(dest, target)
            : next === "profile" ? fitSurfaceFov(next, 0.112, 0.086)
            : next === "journal" ? fitSurfaceFov(next, 0.168, 0.13)
            : next === "cup" ? cupFitFov() : pose[2],
        open,
        outdoorFocus,
        presentation,
        lidOpen,
        upFrom: camera.up.clone(),
        upTo: next === "book"
          ? V(-Math.sin(bookRestTurn), 0, -Math.cos(bookRestTurn))
          : next === "album" ? V(0, 0, -1) : V(0, 1, 0),
        arc: next === "stand" ? 0.11 : 0,
        start: performance.now(),
        ms: cfg.still || instant ? 1 : albumMotion ? 1180 : turning ? 1050
          : next === "letter" || next === "pocket" ? 1030 : 650,
      };
      invalidate();
    }
    function enableAboutLights() {
      if (aboutLayerReady) return;
      aboutLayerReady = true;
      scene.traverse((node) => {
        if (node.isLight) node.layers.enable(ABOUT_LAYER);
      });
    }
    // 飞行用的临时量：绕自身竖轴水平整转一圈。
    const aboutUpAxis = V(0, 1, 0);
    // 点「关于」或抱枕：镜头一动不动，抱枕自己旋转着飞到屏幕中间。
    function openAbout() {
      if (mode !== "cabinet" || transition || inputLocked) return;
      if (aboutOpen || aboutMotion) return;
      enableAboutLights();
      aboutOpen = true;
      aboutMotion = {
        from: aboutClock,
        to: 1,
        start: performance.now(),
        ms: cfg.still ? 1 : 880,
      };
      invalidate();
    }
    function closeAbout() {
      if (!aboutOpen) return;
      // 抱枕收起时，纸带先缩回喇叭口。
      if (announceOpen) closeAnnounce();
      aboutOpen = false;
      aboutMotion = {
        from: aboutClock,
        to: 0,
        start: performance.now(),
        ms: cfg.still ? 1 : 560,
      };
      invalidate();
    }
    function layoutAbout(now) {
      if (aboutMotion) {
        const u = Math.min(1, (now - aboutMotion.start) / aboutMotion.ms);
        aboutClock =
          aboutMotion.from +
          (aboutMotion.to - aboutMotion.from) * (u * u * (3 - 2 * u));
        if (u === 1) {
          aboutClock = aboutMotion.to;
          aboutMotion = null;
        } else invalidate();
      }
      const lifted = aboutClock > 0.001;
      const owner = (root, on) =>
        root.traverse((node) => node.layers.set(on ? ABOUT_LAYER : 0));
      owner(pillow, lifted);
      for (const item of aboutItems) {
        owner(item.root, lifted);
        item.root.traverse((node) => {
          if (node.isMesh) node.castShadow = !lifted;
        });
      }
      if (!lifted) {
        pillow.position.copy(aboutHome.position);
        pillow.quaternion.copy(aboutHome.quaternion);
        pillow.scale.set(1, 1, 1);
        pillow.updateWorldMatrix(true, true);
        for (const item of aboutItems) {
          item.root.visible = false;
          item.root.position.copy(item.home.position);
          item.root.quaternion.copy(item.home.quaternion);
          item.root.scale.set(1, 1, 1);
          item.root.updateWorldMatrix(true, true);
        }
        return;
      }
      const flight = smooth(0.02, 0.66, aboutClock);
      const itemT = smooth(.54, 1, aboutClock);
      settingsProps.updateWorldMatrix(true, false);
      const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
      const forward = camera.getWorldDirection(V(0, 0, 0));
      // 抱枕竖边占屏幕高度三成：距离由 fov 与屏比推出来，换屏幕也贴着中间。
      const seat = camera.position
        .clone()
        .addScaledVector(forward, 0.082 / (0.3 * 2 * halfHeight));
      const right = V(1, 0, 0).applyQuaternion(camera.quaternion);
      const up = V(0, 1, 0).applyQuaternion(camera.quaternion);
      const localQuat = settingsProps
        .getWorldQuaternion(new T.Quaternion())
        .invert()
        .multiply(camera.quaternion);
      // 从盒口出来先抬一点，别擦着盒沿。
      const flightPoint = seat
        .clone()
        .addScaledVector(up, Math.sin(Math.PI * flight) * 0.05);
      pillow.position
        .copy(aboutHome.position)
        .lerp(settingsProps.worldToLocal(flightPoint), flight);
      pillow.quaternion
        .copy(aboutHome.quaternion)
        .slerp(localQuat, flight);
      const tilt = Math.sin(Math.PI*flight);
      pillow.rotateY(-.54*tilt);
      pillow.rotateZ(.09*tilt);
      pillow.scale.set(1, 1, 1);
      aboutItems.forEach((item, index) => {
        const pop = smooth(
          0,
          1,
          T.MathUtils.clamp((itemT - index * 0.16) / 0.66, 0, 1),
        );
        // 协议卷轴展开时，抱枕旁那一卷就是它自己（已经飞到屏幕前），不是另外一件。
        item.root.visible = pop > 0.001;
        if (!item.root.visible) return;
        const side=Math.sign(item.at[0]);
        const point=seat.clone()
          .addScaledVector(right,item.at[0]*pop)
          .addScaledVector(up,item.at[1]*pop+.005*Math.sin(Math.PI*pop))
          .addScaledVector(forward,item.at[2]*pop+.028*(1-pop));
        item.root.position.copy(settingsProps.worldToLocal(point));
        item.root.quaternion.copy(localQuat);
        item.root.rotateY(side*(.38*(1-pop)+(item.root === announceHorn ? .44 : .08)));
        item.root.rotateZ(side*(.14*(1-pop)+.055));
        item.root.scale.setScalar(item.size[0]*(.87+.13*pop));
      });
      pillow.updateWorldMatrix(true, true);
      for (const item of aboutItems) item.root.updateWorldMatrix(true, true);
    }
    // ===== 支持作者 focus：爱心居中放大 + 官方图标水平环绕 =====
    // 飞行终点：v84 中 focus 落定后爱心所在的屏幕位置（相机前方固定距离）。
    // 用「落定时的相机位姿」算一次并锁死，避免飞行途中相机跟随导致终点漂移。
    function supportSeatAt(camPos, camQuat) {
      const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
      const forward = V(0, 0, -1).applyQuaternion(camQuat);
      return camPos.clone().addScaledVector(forward, 0.070 / (0.3 * 2 * halfHeight));
    }
    function supportSeat() {
      settingsProps.updateWorldMatrix(true, false);
      const halfHeight = Math.tan(T.MathUtils.degToRad(camera.fov / 2));
      const forward = camera.getWorldDirection(V(0, 0, 0));
      // 比抱枕略近，让爱心占屏幕中央一小块。
      return camera.position.clone().addScaledVector(forward, 0.070 / (0.3 * 2 * halfHeight));
    }
    function setSupportLayer(on) {
      supportHeart.traverse((node) => node.layers.set(on ? SUPPORT_LAYER : ABOUT_LAYER));
      supportOrbit.traverse((node) => node.layers.set(on ? SUPPORT_LAYER : ABOUT_LAYER));
      if (on) scene.traverse((node) => { if (node.isLight) node.layers.enable(SUPPORT_LAYER); });
    }
    function openSupport() {
      if (!aboutOpen || supportOpen || supportMotion || inputLocked) return;
      supportOpen = true;
      supportCamBase = camera.position.clone();
      supportFocusPoint = supportSeat();
      // 起点＝爱心在 about 页的当前世界位置；终点＝v84 落定位姿下的屏幕中心位。
      // 终点一次算死并锁住，飞行途中相机跟随不会反过来拖动终点。
      supportHeart.updateWorldMatrix(true, false);
      const from = supportHeart.getWorldPosition(V(0, 0, 0));
      // 冻结 about 页抱枕与三件伴随物的世界摆位：focus 期间 layoutAbout 会按
      // 抬高后的相机把它们重新投影到「新座位」，背景里就看不到原来的陈设了。
      pillow.updateWorldMatrix(true, false);
      supportAboutPose = {
        pillow: {
          pos: pillow.getWorldPosition(V(0, 0, 0)),
          quat: pillow.getWorldQuaternion(new T.Quaternion()),
          scale: pillow.getWorldScale(V(0, 0, 0)),
        },
        // 排除 supportHeart：它要按曲线飞，不能被冻结。
        items: aboutItems.filter((item) => item.root !== supportHeart).map((item) => {
          item.root.updateWorldMatrix(true, false);
          return {
            root: item.root,
            pos: item.root.getWorldPosition(V(0, 0, 0)),
            quat: item.root.getWorldQuaternion(new T.Quaternion()),
            scale: item.root.getWorldScale(V(0, 0, 0)),
          };
        }),
      };
      const landPos = supportCamBase.clone().add(V(0, 0.22, 0.04));
      const landQuat = new T.Quaternion().setFromRotationMatrix(
        new T.Matrix4().lookAt(landPos, supportFocusPoint, camera.up)
      );
      const to = supportSeatAt(landPos, landQuat).add(V(0, 0.025, 0));
      // 侧向弧线：控制点沿相机右方向偏出，爱心从右侧绕一个横向弧飞回中心，
      // 不再是竖向拱起的抛物线；相机只做很小的同向侧移跟随。
      const right = V(1, 0, 0).applyQuaternion(camera.quaternion);
      const ctrl = from.clone().add(to).multiplyScalar(0.5).addScaledVector(right, 0.09);
      const camCtrl = supportCamBase.clone().add(landPos).multiplyScalar(0.5).addScaledVector(right, 0.025);
      supportFlight = {
        from: from, ctrl: ctrl, to: to,
        camFrom: supportCamBase.clone(), camCtrl: camCtrl, camTo: landPos,
      };
      setSupportLayer(true);
      supportOrbit.visible = true;
      supportMotion = { from: supportFocus, to: 1, start: performance.now(), ms: cfg.still ? 1 : 780 };
      invalidate();
    }
    function closeSupport() {
      if (!supportOpen) return;
      supportOpen = false;
      resetReward();
      supportTurnTween = null;
      supportMotion = { from: supportFocus, to: 0, start: performance.now(), ms: cfg.still ? 1 : 700 };
      invalidate();
    }
    // 离开收纳盒时立即收起，不走收起动画：收起动画会逐帧改写相机，
    // 和 go() 的转场抢镜头，结束时还会把相机拉回收纳盒。
    // 镜头留在当前机位，注视点交给 looking，转场就从眼前的画面出发。
    function resetSupport() {
      if (!supportOpen && supportFocus < 0.001) return;
      if (supportFocusPoint) looking.copy(supportFocusPoint);
      supportOpen = false;
      supportMotion = null;
      supportFocus = 0;
      supportTurnTween = null;
      resetReward();
      supportOrbit.visible = false;
      supportHits.forEach((b) => { b.style.display = 'none'; });
      setSupportLayer(false);
      supportCamBase = null;
      supportFocusPoint = null;
      supportFlight = null;
      supportAboutPose = null;
    }
    // 环上角度取与当前最近的等价角，转动时不会多绕一整圈。
    function turnSupportTo(target, ms) {
      const to = supportTurn + Math.atan2(Math.sin(target - supportTurn), Math.cos(target - supportTurn));
      supportTurnTween = { from: supportTurn, to, start: performance.now(), ms: cfg.still ? 1 : ms };
      invalidate();
    }
    // 拖动松手：吸附到最近的一格，让一颗图标正对镜头。
    function snapSupportTurn() {
      const step = (Math.PI * 2) / BRAND_ICONS.length;
      turnSupportTo(supportFront + Math.round((supportTurn - supportFront) / step) * step, 260);
    }
    function openReward(index) {
      if (!supportOpen || supportMotion || rewardOpen || rewardMotion) return;
      rewardOpen = true;
      rewardIndex = index;
      paintReward();
      supportTurnTween = null;
      rewardMotion = { from: rewardT, to: 1, start: performance.now(), ms: cfg.still ? 1 : 820 };
      invalidate();
    }
    function closeReward() {
      if (!rewardOpen) return;
      rewardOpen = false;
      rewardAction.style.display="none";
      rewardMotion = { from: rewardT, to: 0, start: performance.now(), ms: cfg.still ? 1 : 600 };
      invalidate();
    }
    function resetReward() {
      rewardOpen = false;
      rewardMotion = null;
      rewardT = 0;
      rewardCard.visible = false;
      rewardAction.style.display="none";
      rewardActionBox=null;
    }
    function advanceReward(now) {
      if (!rewardMotion) return;
      const u = Math.min(1, (now - rewardMotion.start) / rewardMotion.ms);
      rewardT = rewardMotion.from + (rewardMotion.to - rewardMotion.from) * (u * u * (3 - 2 * u));
      if (u === 1) {
        rewardT = rewardMotion.to;
        rewardMotion = null;
      } else invalidate();
    }
    function layoutReward(heartWorld) {
      const t=rewardT, sp=brandMeshes[rewardIndex];
      rewardCard.visible=t>0;
      if(!rewardCard.visible)return;
      const forward=camera.getWorldDirection(V(0,0,0));
      const right=V(1,0,0).applyQuaternion(camera.quaternion);
      const up=V(0,1,0).applyQuaternion(camera.quaternion);
      const distance=heartWorld.clone().sub(camera.position).dot(forward)*.77;
      const viewHeight=2*distance*Math.tan(T.MathUtils.degToRad(camera.fov/2));
      const faceHeight=BRAND_ICONS[rewardIndex].key==="wechat"?816:380;
      const ratio=rewardCanvas.width/faceHeight;
      const finalW=viewHeight*Math.min(.84*camera.aspect,.74*ratio);
      const iconW=sp.scale.x, width=T.MathUtils.lerp(iconW,finalW,t);
      const height=T.MathUtils.lerp(iconW,finalW/ratio,t);
      rewardCard.position.copy(sp.position).lerp(camera.position.clone().addScaledVector(forward,distance),t);
      rewardCard.quaternion.copy(camera.quaternion);
      rewardCard.scale.set(width,height,1);
      badgeAspect.value=width/height;
      badgeCorner.value=T.MathUtils.lerp(.5,.055,t);
      badgeReveal.value=smooth(.06,.7,t);
      const logo=T.MathUtils.lerp(iconW,finalW*.13,t);
      sp.scale.set(logo,logo,1);
      sp.position.copy(rewardCard.position)
        .addScaledVector(right,-.39*width*t)
        .addScaledVector(up,(.5-77/faceHeight)*height*t);
      sp.material.opacity=supportFocus;
      sp.renderOrder=9;
      if(!rewardActionBox || !rewardOpen || t<1)return;
      const rect=canvas.getBoundingClientRect();
      const px=rect.height/viewHeight, box=rewardActionBox;
      Object.assign(rewardAction.style,{display:"block",
        left:rect.left+rect.width/2+(box.x-.5)*width*px+"px",
        top:rect.top+rect.height/2+(box.y-.5)*height*px+"px",
        width:box.w*width*px+"px",height:box.h*height*px+"px"});
    }
    function layoutSupport(now) {
      if (supportMotion) {
        const u = Math.min(1, (now - supportMotion.start) / supportMotion.ms);
        supportFocus = supportMotion.from + (supportMotion.to - supportMotion.from) * (u * u * (3 - 2 * u));
        if (u === 1) {
          supportFocus = supportMotion.to;
          supportMotion = null;
          if (supportFocus === 0) {
            supportOrbit.visible = false;
            supportHits.forEach((b) => { b.style.display = 'none'; });
            setSupportLayer(false);
            if (supportCamBase) { camera.position.copy(supportCamBase); supportCamBase = null; }
            supportFlight = null;
            supportAboutPose = null;
          }
        } else invalidate();
      }
      if (supportFocus < 0.001) return;
      advanceReward(now);
      supportHeart.traverse((node) => node.layers.set(SUPPORT_LAYER));
      // layoutAbout 刚把抱枕/卷轴/喇叭按抬高后的相机重投影了；
      // focus 期间恢复成 about 页原位，虚化背景里才看得到原来的陈设。
      if (supportAboutPose) {
        const restore = (obj, pose) => {
          obj.position.copy(settingsProps.worldToLocal(pose.pos.clone()));
          obj.quaternion.copy(
            settingsProps.getWorldQuaternion(new T.Quaternion()).invert().multiply(pose.quat)
          );
          obj.scale.copy(pose.scale);
          obj.updateWorldMatrix(true, true);
        };
        restore(pillow, supportAboutPose.pillow);
        supportAboutPose.items.forEach((pose) => restore(pose.root, pose));
      }
      // 曲线飞行：相机与爱心同一条二次贝塞尔，t=1 正好落回 v84 的最终位姿。
      // 注视点始终是 about 的原注视点，镜头随飞行平滑抬高俯视。
      const flying = !!supportFlight && supportFocus < 0.999;
      if (supportCamBase && supportFocusPoint) {
        if (flying) {
          const t = supportFocus,
            q = 1 - t,
            f = supportFlight;
          camera.position.set(
            q * q * f.camFrom.x + 2 * q * t * f.camCtrl.x + t * t * f.camTo.x,
            q * q * f.camFrom.y + 2 * q * t * f.camCtrl.y + t * t * f.camTo.y,
            q * q * f.camFrom.z + 2 * q * t * f.camCtrl.z + t * t * f.camTo.z
          );
        } else {
          camera.position.copy(supportCamBase).add(V(0, 0.22 * supportFocus, 0.04 * supportFocus));
        }
        camera.lookAt(supportFocusPoint);
        camera.updateMatrixWorld();
      }
      const seat = supportSeat();
      const forward = camera.getWorldDirection(V(0, 0, 0));
      let heartWorld;
      if (flying) {
        const t = supportFocus,
          q = 1 - t,
          f = supportFlight;
        heartWorld = V(
          q * q * f.from.x + 2 * q * t * f.ctrl.x + t * t * f.to.x,
          q * q * f.from.y + 2 * q * t * f.ctrl.y + t * t * f.to.y,
          q * q * f.from.z + 2 * q * t * f.ctrl.z + t * t * f.to.z
        );
      } else {
        // 落定后严格走 v84 的屏幕中心算法，飞行与稳定态无跳变。
        heartWorld = seat.clone().add(V(0, 0.025, 0));
      }
      supportHeart.position.copy(settingsProps.worldToLocal(heartWorld.clone()));
      supportHeart.quaternion.copy(
        settingsProps.getWorldQuaternion(new T.Quaternion()).invert().multiply(camera.quaternion)
      );
      // 以 about 页的原始大小起飞，落定处才收到 focus 的 0.72，
      // 飞行途中不再是「从零放大」的小红点。
      const s = 0.95 + (0.72 - 0.95) * supportFocus;
      supportHeart.scale.set(s, s, s);
      supportHeart.visible = true;
      supportHeart.updateWorldMatrix(true, true);
      // 纯水平(XZ)平面环，相机俯视投影成扁椭圆。环的左右两端与爱心同深度，
      // 竖屏手机上可视半宽比环窄，按半宽减去图标半径收小，两端图标不出屏。
      const heartDepth = heartWorld.clone().sub(camera.position).dot(forward);
      const radius = Math.max(0.02, Math.min(0.055,
        heartDepth * Math.tan(T.MathUtils.degToRad(camera.fov / 2)) * camera.aspect - 0.0085));
      if (supportTurnTween) {
        const tween = supportTurnTween,
          u = Math.min(1, (now - tween.start) / tween.ms);
        supportTurn = tween.from + (tween.to - tween.from) * (u * u * (3 - 2 * u));
        if (u === 1) supportTurnTween = null;
        else invalidate();
      }
      // 图标位置＝爱心 + (cos a, 0, sin a)·r，指向相机的那个角度离镜头最近。
      const toCamera = camera.position.clone().sub(heartWorld);
      supportFront = Math.atan2(toCamera.z, toCamera.x);
      const turn = supportTurn;
      const seatDepth = seat.clone().sub(camera.position).dot(forward);
      brandMeshes.forEach((sp, i) => {
        const a = turn + (i / brandMeshes.length) * Math.PI * 2;
        const pos = heartWorld.clone().add(V(Math.cos(a) * radius, 0, Math.sin(a) * radius));
        sp.position.copy(pos);
        const depth = pos.clone().sub(camera.position).dot(forward);
        const pv = pos.clone().project(camera);
        const sx = ((pv.x + 1) / 2) * canvas.clientWidth;
        const sy = ((1 - pv.y) / 2) * canvas.clientHeight;
        const near = T.MathUtils.clamp(1 - (depth - (seatDepth - radius)) / (2 * radius), 0, 1);
        const k = 0.010 + 0.006 * near;
        sp.scale.set(k, k, 1);
        // 图标不做深度测试，会画在纸卡上面；纸卡出来时整环淡出，收回再淡入。
        sp.renderOrder=0;
        sp.material.opacity = supportFocus * (1 - rewardT);
        const hit = supportHits[i];
        if (hit) {
          const rect = canvas.getBoundingClientRect();
          hit.style.left = (rect.left + sx) + 'px';
          hit.style.top = (rect.top + sy) + 'px';
          hit.style.width = hit.style.height = Math.max(28, k / (2 * Math.tan(T.MathUtils.degToRad(camera.fov/2)) * seatDepth) * canvas.clientHeight * 1.2) + 'px';
          hit.style.display =
            supportFocus > 0.5 && !rewardOpen && rewardT < 0.001 ? 'block' : 'none';
        }
      });
      supportOrbit.updateWorldMatrix(true, true);
      layoutReward(heartWorld);
    }
    // 主卧房门那一下：唤出/收起「选择房间」钥匙盘（与 小家 共用同一份组件）。
    // 小家的四间发 room:<id> 交给 Flutter 换房；「主卧」就是当前这间，收起即可；
    // 「阁楼」是这间屋子自己的阁楼，直接镜头过去。
    function showExits(show) {
      exitsOpen = show;
      if (!show) {
        window.RoomKeys?.close();
        return;
      }
      if (!exitsRooms.length || window.RoomKeys?.isOpen()) return;
      window.RoomKeys.open({
        rooms: exitsRooms,
        current: "master",
        title: exitsTitle,
        onPick: (id) => {
          exitsOpen = false;
          if (id === "attic") {
            focusTrail.push({mode, keys:true});
            go("attic", false, true);
          }
          else if (id !== "master") send("room:" + id);
        },
        onClose: () => {
          exitsOpen = false;
        },
      });
    }
    function activate(key) {
      if (inputLocked || transition?.albumMotion) return;
      if (key === "journal") {
        if (mode === "stand" && !transition && !exitsOpen) go("journal");
        return;
      }
      if (key === "door" && mode === "stand" && !transition) {
        showExits(!exitsOpen);
        return;
      }
      if (key === "about") {
        // 「关于」不再开铭牌卡：镜头不动，抱枕飞到屏幕中间，落位后露出三件伴随物。
        openAbout();
        return;
      }
      if (mode === "cabinet" && key === "system") {
        if (cfg.still) send(key);
        else if (gearPress === null) { gearPress = performance.now(); invalidate(); }
        return;
      }
      if (key === "experience") {
        // 体验＝空岛近景：镜头推到空岛上，树气泡选语言、底座按住管动效、云散管模糊。
        if (mode === "cabinet") go("island");
        return;
      }
      if (["islandSound", "islandMotion", "islandBlur", "islandLang", "islandLabels"].includes(key)) {
        if (mode === "island" && !transition) send("island:" + key.slice("island".length).toLowerCase());
        return;
      }
      if (mode === "cabinet" && aboutOpen && key === "support") {
        openSupport();
        return;
      }
      if (mode === "cabinet" && aboutOpen && key === "announcement") {
        // 喇叭不再开白卡页：喇叭飞到镜头上方，吐出一条长纸带。
        openAnnounce();
        return;
      }
      if (mode === "cabinet" && aboutOpen && key === "agreement") {
        // 卷轴自己飞到屏幕前、两卷分开把纸放出来；落定后才让 Flutter 开协议卡片。
        openAgreement();
        return;
      }
      if (key === "profile") {
        // 拥爱身份证＝编辑资料入口：先拉近俯视卡面，落位后通知 Flutter 开资料卡。
        if ((mode === "mirror" || mode === "desk") && !transition) go("profile");
        return;
      }
      if (key === "weave") {
        if (mode === "attic" && !transition) openWeaveSky();
        return;
      }
      if (["bio", "state", "relationship"].includes(key)) {
        if (mode === "mirror" && !transition) {
          // 我的状态＝贝壳上的琉璃花：八瓣飞到屏幕中间，不再开手机里的状态页。
          if (key === "state") openFlower();
          else if (key === "relationship") openRelation();
          else openBio();
        }
        return;
      }
      if (key === "createFriend") {
        // 创建好友只在读信近景内（2026-12-01 二批）：笔墨标签与物件都限 letters。
        if (mode === "letters" && !transition) {
          draft.enter();
          send("draft:enter");
          go("draft");
        }
        return;
      }
      if (mode !== "desk") return;
      if (["letter", "memory", "album", "life"].includes(key) && !cfg[key]) return;
      if (key === "router") {
        go("router");
        send("router:check");
        return;
      }
      if (key === "album" && !cfg.letters?.length) {
        send("album");
        return;
      }
      if (key === "memory") {
        go("book");
        return;
      }
      if (key === "life") {
        // 茶杯近景（2026-12-01）：拉近看水汽，茶包切 tab、条目开卡片。
        go("cup");
        return;
      }
      go(key === "letter" ? "letters" : key);
    }
    function chooseLetter(entry) {
      if (!entry || mode !== "letters" || transition || inputLocked) return;
      activeLetter = entry;
      go("letter");
    }
    function button(parent, click) {
      const el = document.createElement("button");
      el.type = "button";
      el.onclick = click;
      parent.appendChild(el);
      return el;
    }
    const anchorView = new T.Matrix4(), anchorProjection = new T.Matrix4();
    const anchorPoint = V();
    let anchorWidth = 0, anchorHeight = 0;
    const projectedAnchors = Object.entries(anchors).map(([key,[obj,pt]]) => {
      const b = buttons[key] = button(tags, () => activate(key));
      b.className = key === "stand" ? "tag chair-tag" : "tag";
      const shelfObject = ["experience", "system", "about"].includes(key);
      const aboutItem = ["support", "agreement", "announcement"].includes(key);
      const isDoor = key === "door";
      const isJournal = key === "journal";
      const isProfile = key === "profile";
      const mirrorEntry = ["bio", "state", "relationship"].includes(key);
      const islandEntry = ["islandSound", "islandMotion", "islandBlur", "islandLang", "islandLabels"].includes(key);
      const isCreate = key === "createFriend";
      const isWeave = key === "weave";
      b.classList.toggle("cabinet-tag", shelfObject || aboutItem);
      b.classList.toggle("bedroom-tag", isDoor || isJournal);
      b.classList.toggle("mirror-tag", isProfile || mirrorEntry);
      b.classList.toggle("island-tag", islandEntry);
      b.classList.toggle("letter-tag", isCreate);
      b.classList.toggle("attic-tag", isWeave);
      return {key, obj, b, shelfObject, aboutItem, isDoor, isJournal, isProfile,
        mirrorEntry, islandEntry, isCreate, isWeave, local: V(...pt), world: new T.Matrix4(), valid: false};
    });
    window.addEventListener("keydown", (event) => {
      if (mode === "letters" && (event.key === "ArrowLeft" || event.key === "ArrowRight")) {
        stepEnvelope(event.key === "ArrowRight" ? 1 : -1);
        return;
      }
      if (event.key !== "Escape" || mode === "desk" || mode === "draft" || inputLocked) return;
      if (rewardOpen) { closeReward(); return; }
      if (supportOpen) { closeSupport(); return; }
      if (announceOpen) {
        if (announceDetail) closeAnnounceDetail();
        else closeAnnounce();
        return;
      }
      if (aboutOpen) {
        closeAbout();
        return;
      }
      if (flowerOpen) {
        closeFlower();
        return;
      }
      if (cupMenuOpen || cupMenuTurn) {
        showCupMenu(false);
        cupMenuTrigger.focus({ preventScroll: true });
      } else if (exitsOpen) showExits(false);
      else returnFromFocus();
    });
    canvas.addEventListener("webglcontextlost", (e) => {
      e.preventDefault();
      send("failed");
    });
    function supportAt(x, y) {
      const ray = new T.Raycaster();
      housePick.aim(ray, canvas, camera, x, y);
      ray.layers.set(SUPPORT_LAYER);
      return housePick.nearby(ray,[supportOrbit,supportHeart],canvas,camera,x,y,h=>brandMeshes.includes(h.object) && h.object,undefined,h=>
        !h.object.isSprite || Math.hypot(h.uv.x - .5, h.uv.y - .5) <= 60 / 128)?.object;
    }
    let drag = null;
    canvas.onpointerdown = (e) => {
      if (!e.isPrimary || scrollPose || transition?.albumMotion) return;
      if (announceOpen) {
        // 纸带盖着：镜头不转，只记一下松手位置，交给 pointerup 决定收不收纸带。
        drag = {
          id: e.pointerId,
          x: e.clientX,
          y: e.clientY,
          turn,
          pitch,
          supportTurn,
          moved: false,
        };
        canvas.setPointerCapture(e.pointerId);
        return;
      }
      if (flowerOpen) {
        // 琉璃花展开时镜头不动：按在花瓣上＝拖长短，按在花外＝收起。
        drag = {
          id: e.pointerId,
          x: e.clientX,
          y: e.clientY,
          flower: true,
          petal: flowerPick(e.clientX, e.clientY),
          moved: false,
        };
        canvas.setPointerCapture(e.pointerId);
        return;
      }
      drag = {
        id: e.pointerId,
        x: e.clientX,
        y: e.clientY,
        turn,
        pitch,
        supportTurn,
        supportGrip: supportOpen && !!supportAt(e.clientX, e.clientY),
        moved: false,
      };
      canvas.setPointerCapture(e.pointerId);
    };
    canvas.onpointermove = (e) => {
      if (!drag || e.pointerId !== drag.id) return;
      if (announceOpen) {
        // 纸带盖着：拖动只记「动过」，不转镜头。
        if (Math.hypot(e.clientX - drag.x, e.clientY - drag.y) > 10) drag.moved = true;
        return;
      }
      if (drag.flower) {
        if (drag.petal < 0) return;
        if (Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 4 && !drag.moved) return;
        const value = flowerValueAt(e.clientX, e.clientY);
        if (value === null) return;
        drag.moved = true;
        flowerValues[drag.petal] = value;
        invalidate();
        return;
      }
      const dx = e.clientX - drag.x,
        dy = e.clientY - drag.y;
      // 支持作者 focus：水平拖动旋转图标环，不转镜头；赞赏码纸卡展开时环不动。
      if (supportOpen) {
        if (!drag.supportGrip || rewardOpen || rewardMotion) return;
        if (Math.hypot(dx, dy) < 6 && !drag.moved) return;
        drag.moved = true;
        supportTurnTween = null;
        supportTurn = drag.supportTurn + dx * 0.006;
        invalidate();
        return;
      }
      if (mode !== "desk" || cfg.still) return;
      if (Math.hypot(dx, dy) < 8 && !drag.moved) return;
      drag.moved = true;
      turn = Math.max(-0.4, Math.min(0.4, drag.turn - dx * 0.0025));
      pitch = Math.max(-0.1, Math.min(0.16, drag.pitch + dy * 0.001));
      go("desk", true);
    };
    canvas.onpointercancel = e => {
      if (e.pointerId === drag?.id) drag = null;
    };
    canvas.onpointerup = (e) => {
      if (!drag || e.pointerId !== drag.id) return;
      if (drag.flower) {
        const moved =
          drag.moved || Math.hypot(e.clientX - drag.x, e.clientY - drag.y) > 10;
        const petal = drag.petal;
        drag = null;
        if (petal >= 0) {
          // 拉到哪存到哪：松手即把八维数值交给 Flutter 落库。
          if (moved) send("state:save:" + JSON.stringify(flowerValues.map(Math.round)));
        } else if (!moved) closeFlower();
        return;
      }
      const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      const moved = drag.moved || Math.hypot(dx, dy) > 10;
      drag = null;
      if (mode === "letters" && Math.abs(dx) >= 28 && Math.abs(dx) > Math.abs(dy)) {
        stepEnvelope(dx < 0 ? 1 : -1);
        return;
      }
      // 纸条盖在场景上：点喇叭＝再喷一条更早的；详情开着时点纸外先收详情；其余点空白＝全收。
      if (announceOpen) {
        if (!moved) {
          const ray = new T.Raycaster();
          housePick.aim(ray, canvas, camera, e.clientX, e.clientY);
          ray.layers.set(ANNOUNCE_LAYER);
          const onHorn = housePick.belongs(housePick.first(ray, [scene])?.object, announceHorn);
          if (announceDetail) closeAnnounceDetail();
          else if (onHorn) send("announce:more");
          else closeAnnounce();
        }
        return;
      }
      if (agreementState !== "idle") {
        // 协议卷轴开着：纸面由 Flutter 卡片接管（滚动、点纸外关闭）。
        // 场景侧只在卡片没接住点击时兜底：点在纸外就让卡片收起。
        if (!moved && agreementState === "open") {
          const ray = new T.Raycaster();
          housePick.aim(ray, canvas, camera, e.clientX, e.clientY);
          ray.layers.set(AGREEMENT_LAYER);
          if (!housePick.belongs(housePick.first(ray, [scene])?.object, agreementScroll))
            send("card:dismiss");
        }
        return;
      }
      if (supportOpen) {
        // 赞赏码纸卡展开时，点哪里都先收回纸卡。
        if (rewardOpen || rewardMotion) {
          if (!moved) {
            const ray=new T.Raycaster();
            housePick.aim(ray,canvas,camera,e.clientX,e.clientY);
            ray.layers.set(SUPPORT_LAYER);
            if(!ray.intersectObject(rewardCard,false).length) closeReward();
          }
          return;
        }
        if (moved) {
          snapSupportTurn();
          return;
        }
        const best = brandMeshes.indexOf(supportAt(e.clientX, e.clientY));
        if (best >= 0) openReward(best);
        else closeSupport();
        return;
      }
      if (moved) return;
      // 卡片盖在场景上：场景不动，只把「点了卡片外」报给 Flutter 去关键。
      if (inputLocked) {
        send("card:dismiss");
        return;
      }
      if (mode === "draft") return;
      if (mode === "router") {
        const ray = new T.Raycaster();
        housePick.aim(ray, canvas, camera, e.clientX, e.clientY);
        const target = router;
        if (housePick.belongs(housePick.first(ray,[scene])?.object, target)) return;
        previousFocus();
        return;
      }
      if (!["desk", "cabinet", "letters", "stand", "mirror", "book", "album", "cup", "attic", "profile", "journal", "island"].includes(mode)) {
        previousFocus();
        return;
      }
      const ray = new T.Raycaster();
      housePick.aim(ray, canvas, camera, e.clientX, e.clientY);
      const targets=new Set(Object.entries(anchors).filter(([key])=>key!=="window" && buttons[key].modelActive)
        .map(([,entry])=>entry[0]));
      if(mode==="desk")for(const n of [outside,branch,...gardenSprays,windowJoinery])targets.add(n);
      if(mode==="island"){targets.add(labelSprig);targets.add(chimes);}
      if(mode==="mirror")for(const n of [mirror,instantPhoto,shellStrand,flowerGroup,bioNote,idcard])targets.add(n);
      if(mode==="cup")for(const n of [cup,...Object.values(teaBags),cupMenu])targets.add(n);
      if(mode==="letters")for(const item of envelopes.values())targets.add(item.model);
      const owner=h=>{for(let n=h.object;n;n=n.parent)if(targets.has(n))return n;};
      const pick=()=>housePick.nearby(ray,[scene],canvas,camera,e.clientX,e.clientY,owner,e.pointerType);
      let hit;
      if (islandClock > .001 || aboutClock > .001) {
        ray.layers.set(islandClock > .001 ? ISLAND_LAYER : ABOUT_LAYER);
        hit = pick();
        ray.layers.set(0);
      }
      hit ??= pick();
      // Allow a thumb to straddle the seat edge or the spaces between back rails.
      if(mode==="desk" && (!hit || !owner(hit))){
        const nearest=housePick.nearby(ray,[scene],canvas,camera,e.clientX,e.clientY,
          h=>housePick.belongs(h.object,chair)?chair:null,e.pointerType,undefined, e.pointerType==="touch"?22:12);
        if(housePick.belongs(nearest?.object,chair))hit=nearest;
      }
      const on = model => housePick.belongs(hit?.object, model);
      if (mode === "island") {
        if (transition) return;
        if (on(chimes)) { send("island:sound"); return; }
        if (on(labelSprig)) { send("island:labels"); return; }
        if (on(islandTree)) {
          send("island:lang");
          return;
        }
        if (on(islandCloud)) {
          send("island:blur");
          return;
        }
        if (on(islandBase)) {
          send("island:motion");
          return;
        }
        returnFromFocus();
        return;
      }
      if (mode === "profile") {
        if (!transition && !on(idcard)) returnFromFocus();
        return;
      }
      if (mode === "mirror") {
        if (!transition) {
          if (on(instantPhoto)) {
            openRelation();
            return;
          }
          if (on(shellStrand) ||
            (!flowerOpen && on(flowerGroup))) {
            activate("state");
            return;
          }
          // 便签贴在镜面上：必须排在镜子之前，否则点纸会被当成点镜面换头像。
          if (on(bioNote)) {
            openBio();
            return;
          }
          if (on(mirror)) {
            send("avatar");
            return;
          }
          if (on(idcard)) {
            activate("profile");
            return;
          }
        }
        if (transition) return;
        previousFocus();
        return;
      }
      if (isBookView(mode)) {
        if (transition || bookFlip) return;
        if (on(mode === "album" ? album : book)) return;
        returnFromFocus();
        return;
      }
      if (mode === "cup") {
        // 茶包切 tab（场景本地），水汽条目区不收起，点别处回桌边。
        if (transition) return;
        if (cfg.lifeFriendId != null && on(cupMenu)) {
          toggleCupMenu();
          return;
        }
        const bag = hit;
        if (bag) {
          for (const [key, g] of Object.entries(teaBags)) {
            for (let n = bag.object; n; n = n.parent) {
              if (n === g) {
                activeTea = key;
                renderSteam();
                invalidate();
                return;
              }
            }
          }
        }
        if (steamFocus >= 0) { setSteamFocus(-1); return; }
        if (on(cup)) return;
        returnFromFocus();
        return;
      }
      if (mode === "letters") {
        if (transition) return;
        if (on(writing)) {
          activate("createFriend");
          return;
        }
        if (on(letterStack)) {
          chooseLetter(envelopes.get(addressedId));
          return;
        }
        previousFocus();
        return;
      }
      if (mode === "journal") {
        if (!transition && !on(journal)) returnFromFocus();
        return;
      }
      if (mode === "stand") {
        if (!transition && !exitsOpen && on(journal)) {
          activate("journal");
        } else if (!transition && on(door)) activate("door");
        else if (exitsOpen) showExits(false);
        else previousFocus();
        return;
      }
      if (mode === "attic") {
        if (!transition && on(telescope)) activate("weave");
        else previousFocus();
        return;
      }
      if (!hit) {
        if (supportOpen) closeSupport();
        else if (aboutOpen) closeAbout();
        else if (mode === "cabinet") previousFocus();
        return;
      }
      // 命中的网格可能同时挂在多层 anchor 下（收纳盒里的摆件都在 cabinet 组内），
      // 取离命中网格最近的那层，否则外层 anchor 会先把里面的摆件吃掉。
      let picked = null,
        pickedDepth = Infinity;
      for (const [key, [obj]] of Object.entries(anchors)) {
        if (key === "window" || !buttons[key].modelActive || !obj.visible) continue;
        let depth = 0;
        for (let n = hit.object; n; n = n.parent, depth++) {
          if (n === obj) {
            if (depth < pickedDepth) {
              picked = key;
              pickedDepth = depth;
            }
            break;
          }
        }
      }
      if (picked) {
        activate(picked);
        return;
      }
      if (aboutOpen) {
        closeAbout();
        return;
      }
      if (mode === "cabinet") {
        previousFocus();
        return;
      }
      if (
        on(outside) || on(branch) || gardenSprays.some(on) || on(windowJoinery)
      )
        activate("window");
    };
    function resize() {
      const w = innerWidth,
        h = innerHeight;
      renderer.setSize(w, h, false);
      camera.aspect = w / h;
      // 书本近景的 fov 跟屏幕比例走，转屏/改窗口后重新贴合。
      if (isBookView(mode) && !transition) {
        camera.fov = bookFitFov(camera.position, looking);
        camera.updateProjectionMatrix();
      } else if (["cup", "profile", "journal"].includes(mode)) {
        const fov = mode === "cup" ? cupFitFov()
          : mode === "journal" ? fitSurfaceFov(mode, 0.193, 0.156)
          : fitSurfaceFov(mode, 0.112, 0.086);
        if (transition) transition.endFov = fov;
        else {
          camera.fov = fov;
          camera.updateProjectionMatrix();
        }
      }
      foregroundCamera.left = -camera.aspect;
      foregroundCamera.right = camera.aspect;
      foregroundCamera.updateProjectionMatrix();
      blurTarget.setSize(
        Math.max(1, Math.round(w * 0.58)),
        Math.max(1, Math.round(h * 0.58)),
      );
      blurPass.uniforms.spacing.value.set(
        3.5 / blurTarget.width,
        3.5 / blurTarget.height,
      );
      // 空岛近景的气泡矩形跟着屏幕走：转屏/改窗口后重新上报一次。
      if (mode === "island" && !transition && !islandMotion) {
        send("island:open:" + JSON.stringify(islandBubbleRect()));
      }
      // 喇叭口位置同理：喇叭落定后转屏/改窗口，重新按新屏幕算一次。
      if (announceOpen && !announceMotion && !transition) {
        send("announce:open:" + JSON.stringify(announceView()));
      }
      invalidate();
    }
    window.addEventListener("resize", resize);
    // 织网星空（织库）盖在场景上：开着的时候房间自己停渲染，省电。
    let weaveOpen = false;
    let pausedByHost = false;
    function openWeaveSky() {
      if (!window.WeaveSky) {
        send("weave");
        return;
      }
      weaveOpen = true;
      window.roomPause(pausedByHost);
      try {
        window.WeaveSky.open({
          labels: (cfg && cfg.weaveLabels) || {},
          focus: telescopeFocus,
          onFocus: focusEyepiece,
          onRequest: (domain) => send("weave:request:" + (domain === "private" ? "private" : "shared")),
          onLibrary: (domain, character) => {
            if (inputLocked || mode !== "attic" || !weaveOpen) return;
            window.WeaveSky.pauseForLibrary(true);
            send("weave:library:" + domain + ":" + (character ?? ""));
          },
          onClose: () => {
            weaveOpen = false;
            window.roomPause(pausedByHost);
          },
        });
      } catch (_) {
        window.WeaveSky.close(true);
        weaveOpen = false;
        window.roomPause(pausedByHost);
        send("weave");
      }
    }
    window.roomResumeWeaveSky = () => {
      if (weaveOpen && mode === "attic") window.WeaveSky.pauseForLibrary(false);
    };
    window.roomPause = (value) => {
      pausedByHost = !!value;
      paused = pausedByHost || weaveOpen;
      roomAudio.pause(paused);
      if (paused) {
        cancelAnimationFrame(frame);
        frame = 0;
      } else invalidate();
    };
    window.roomOpenCabinet = () => go("cabinet");
    window.roomVisitFromRoom = id => {
      if (id === "master") {
        // 主卧房门属于书桌所在的主场景。选它即结束本次换房。
        focusTrail.length = 0;
        focusTrail.push({mode:"desk"});
        go("stand",false,true);
      } else if (id === "attic") {
        focusTrail.push({mode,external:true});
        go("attic",false,true);
      }
    };
    window.roomVersion = (value) => {
      drawPillow(value || "");
      invalidate();
    };
    window.roomOpenRouter = () => activate("router");
    window.roomReturn = returnFromFocus;
    // 从其他房间原路退回时，恢复选钥匙的那一层。
    window.roomRestoreExits = () => { if(mode==="stand")showExits(true); };
    window.roomLetterToolAt = (request, x, y) => {
      const ray = new T.Raycaster();
      ray.setFromCamera({x: 2*x-1, y: 1-2*y}, foregroundCamera);
      ray.layers.set(paperPropLayer);
      const tools = Object.entries(letterBackProps),rect=canvas.getBoundingClientRect();
      const hit = presented === "letter" && propsDrawn === 3
        && housePick.nearby(ray,tools.map(([,prop])=>prop.root),canvas,foregroundCamera,
          rect.left+x*rect.width,rect.top+y*rect.height,h=>tools.find(([,prop])=>housePick.belongs(h.object,prop.root)));
      const key = tools.find(([, prop]) => housePick.belongs(hit?.object, prop.root))?.[0];
      send("letter:tool:" + request + ":" + (key || ""));
    };
    window.roomDraftPick = (x, y) => {
      if (mode === "draft" && !transition) draft.pick(foregroundCamera, x, y, canvas);
    };
    window.roomDraft = (action) => {
      if (mode !== "draft") return;
      if (action === "leave") previousFocus();
      else if (action === "ready") draft.showPaper();
      else draft.start(action, cfg.still);
      invalidate();
    };

    // 编辑好友的纸面：复用 draft 的 3D 纸模型，在独立层渲染并上报纸面矩形。
    // 不进入写信状态机，不触碰交友的 draft:enter/draft:view 流程。
    const editPaperLayer = 5;
    let editPaperPose = null;
    for (const child of foregroundScene.children) {
      if (child.isLight) child.layers.enable(editPaperLayer);
    }
    window.roomEditPaper = (pose) => {
      editPaperPose = pose;
      if (!pose) {
        draft.releaseEditPaper();
        document.body.classList.remove("edit-paper-open");
      } else {
        document.body.classList.add("edit-paper-open");
      }
      redrawEditLayers();
    };
    function renderEditPaper(w, h) {
      if (!editPaperPose) return;
      draft.drawEditPaper(w, h, editPaperPose, editPaperLayer);
      renderer.autoClear = false;
      renderer.clearDepth();
      foregroundCamera.layers.set(editPaperLayer);
      renderer.render(foregroundScene, foregroundCamera);
      foregroundCamera.layers.set(0);
      renderer.autoClear = true;
    }

    // 用户协议卷轴：卡片只给目标矩形与展开度；卷轴本身在房间里飞、展开、卷回。
    window.roomAgreement = (pose) => {
      if (pose) {
        agreementPose = pose;
        if (agreementState === "idle") {
          // 卡片没经过点卷轴就直接开了：卷轴直接落到屏幕前。
          captureAgreementFrom();
          agreementFly = 1;
          agreementState = "open";
          document.body.classList.add("agreement-open");
        }
        if (paused) repaintAgreement();
        else invalidate();
        return;
      }
      // 卡片收起（点纸外／按返回）：纸卷回去，卷轴飞回抱枕旁。
      agreementPose = null;
      closeAgreement(false);
    };
    function repaintAgreement() {
      const w = canvas.clientWidth,
        h = canvas.clientHeight;
      if (!w || !h) return;
      layoutAgreement(performance.now());
      renderRoom(w, h, performance.now());
      renderAgreement(w, h);
    }
    function renderAgreement(w, h) {
      if (agreementState === "idle") return;
      // 房间整屏虚化压暗（从「关于」近景的档位接着往上走，不先取消再重走一遍），
      // 抱枕那几件留在虚化背景里；卷轴自己单独一层画清晰。
      const melt = smooth(0.05, 0.9, agreementFly);
      renderer.setRenderTarget(blurTarget);
      if (aboutClock > 0.001) camera.layers.enable(ABOUT_LAYER);
      renderer.render(scene, camera);
      camera.layers.disable(ABOUT_LAYER);
      renderer.setRenderTarget(null);
      blurPass.uniforms.strength.value = cfg.still ? 0 : 1.55 + (1.8 - 1.55) * melt;
      blurPass.uniforms.dim.value = 1 - (0.55 + (0.62 - 0.55) * melt);
      renderer.render(blurScene, foregroundCamera);
      blurPass.uniforms.dim.value = 1;
      renderer.autoClear = false;
      renderer.clearDepth();
      const backdrop = scene.background;
      scene.background = null;
      camera.layers.set(AGREEMENT_LAYER);
      renderer.render(scene, camera);
      scene.background = backdrop;
      camera.layers.set(0);
      renderer.autoClear = true;
    }

    // 卡片盖在场景上时锁住场景输入：点卡片外只关键，不把书本收回去。
    window.roomInput = (enabled) => {
      inputLocked = !enabled;
      bookPages.inert = inputLocked || bookPages.hidden;
      if (inputLocked) drag = null;
    };
    window.roomCloseLetter = () => previousFocus();
    window.roomOpenMemory = (id) => {
      if (!(cfg.letters || []).some((friend) => friend.id === id)) return;
      if(mode!=="letter" && mode!=="book"){
        focusTrail.push({mode,id:activeLetter?.id,angle:foldAngle});
        focusTrail.push({mode:"letter",id,angle:Math.PI});
        selectBookFriend(id);go("book",false,true);return;
      }
      selectBookFriend(id);
      go("book");
    };
    window.roomFlipLetter = () => {
      if (mode !== "letter" || foldTurn) return;
      if (cfg.still) {
        foldAngle = foldAngle === 0 ? Math.PI : 0;
        letterTurnFinished = true;
      } else {
        foldTurn = { start: performance.now(), origin: foldAngle };
      }
      invalidate();
    };
    window.roomSetAvatar = (source) => {
      if (mirrorAvatarSource === source) return;
      mirrorAvatarSource = source;
      mirrorAvatar = null;
      paintMirror();
      if (!source) return;
      const image = new Image();
      image.onload = () => {
        if (mirrorAvatarSource !== source) return;
        mirrorAvatar = image;
        paintMirror();
      };
      image.src = source;
    };
    window.roomRouterChecking = (checking, connected) => {
      routerLED.color.set(checking ? 0xf0bd56 : connected ? 0x54ee83 : 0xeb543f);
      routerInput.setAttribute("aria-description", checking ? cfg.routerPending || ""
        : connected ? cfg.routerConnected || "" : cfg.routerDisconnected || "");
      invalidate();
    };
    function returnFromFocus() {
      // 系统返回与 Esc 同一顺序：先收赞赏码，再收支持作者，再收抱枕，再收琉璃花，最后才离开收纳盒。
      if(exitsOpen){showExits(false);return;}
      if (rewardOpen) {
        closeReward();
        return;
      }
      if (supportOpen) {
        closeSupport();
        return;
      }
      if (announceOpen) {
        if (announceDetail) closeAnnounceDetail();
        else closeAnnounce();
        return;
      }
      if (aboutOpen) {
        closeAbout();
        return;
      }
      if (flowerOpen) {
        closeFlower();
        return;
      }
      if (mode === "journal") {
        if (!transition) previousFocus();
        return;
      }
      // 空岛近景是收纳盒里的一层：返回先回到收纳盒，不是直接回桌面。
      if (mode === "island") {
        if (!transition) previousFocus();
        return;
      }
      if (mode === "draft" || (mode === "profile" && identitySaving) || transition?.albumMotion) return;
      if (mode === "cup" && steamFocus >= 0) {
        setSteamFocus(-1);
        return;
      }
      if (mode === "book") {
        if (bookFlip || transition) return;
        if (bookSection) {
          bookSection = null;
          startBookFlip(false);
          go("book");
          return;
        }
      }
      previousFocus();
    }
    function resetBook() {
      bookSection = bookFlip = null;
      bookLeafMesh.visible = false;
    }
    function startBookFlip(forward) {
      bookLeafMesh.visible = true;
      shapeBookLeaf(forward ? 0 : 1);
      if (cfg.still) {
        shapeBookLeaf(forward ? 1 : 0);
        if (forward) go("book");
        else bookLeafMesh.visible = false;
      } else {
        bookFlip = {forward, started: performance.now()};
      }
      invalidate();
    }
    function selectBookFriend(id) {
      if (id === selectedBookFriend) return;
      selectedBookFriend = id;
      for (const tab of bookBookmarks.children) {
        tab.setAttribute("aria-pressed", String(Number(tab.dataset.characterId) === id));
      }
      invalidate();
    }
    window.roomBookSelect = (id) => {
      if (isBookView(mode) && bookSection && !transition && !bookFlip &&
          (cfg.letters || []).some((friend) => friend.id === id)) selectBookFriend(id);
    };
    function configureBook(previous, data) {
      if (!previous || JSON.stringify(previous.letters?.map(({id, name}) => [id, name])) !==
          JSON.stringify(data.letters.map(({id, name}) => [id, name]))) {
        bookBookmarks.replaceChildren();
        for (const {id, name} of data.letters) {
          const tab = button(bookBookmarks, () => {
            if (mode === "book" && !transition && !bookFlip && !inputLocked) selectBookFriend(id);
          });
          tab.dataset.characterId = id;
          tab.textContent = name;
          tab.title = name;
          tab.setAttribute("aria-pressed", "false");
        }
        const preferred = data.letters.some(({id}) => id === selectedBookFriend)
          ? selectedBookFriend : data.bookDefaultFriend ?? data.letters[0]?.id ?? null;
        // Reconcile aria state after rebuilding tabs, without refetching an unchanged reader.
        if (preferred !== selectedBookFriend) selectBookFriend(preferred);
        else for (const tab of bookBookmarks.children) {
          tab.setAttribute("aria-pressed", String(Number(tab.dataset.characterId) === preferred));
        }
        if (preferred === null && isBookView(mode)) previousFocus();
      }
      if (JSON.stringify(previous?.memoryEntries) !== JSON.stringify(data.memoryEntries)) {
        bookIndex.replaceChildren();
        for (const entry of data.memoryEntries) {
          const choice = button(bookIndex, () => {
            if (mode !== "book" || transition || bookFlip || inputLocked || selectedBookFriend === null) return;
            bookSection = entry.key;
            startBookFlip(true);
          });
          choice.textContent = entry.label;
        }
      }
      bookPages.setAttribute("aria-label", data.memoryTitle || "");
      bookBookmarks.setAttribute("aria-label", data.bookCharacters);
      bookIndex.setAttribute("aria-label", data.memoryTitle || "");
    }
    window.roomConfigure = (data) => {
      const previous = cfg;
      cfg = data;
      roomAudio.enable(data.ambientSound!==false);
      steamUniforms.uDim.value = data.night ? 0.35 : 1.0;
      reconcileLetters(data.letters || []);
      configureBook(previous, data);
      journalPages.setAttribute("aria-label", data.journal || "");
      for (const item of journalSheets)
        item.querySelector(".journal-head").textContent = data.journalActions?.[item.dataset.entry] || "";
      journalSheet.diary.querySelector(".journal-date").textContent = journalToday(data.lang);
      if (previous.lang !== data.lang || !previous.identity) configureIdentity();
      if (data.lifeFriendId !== previous.lifeFriendId || data.lifeSpecial !== previous.lifeSpecial ||
          data.lifeChooseFriend !== previous.lifeChooseFriend ||
          JSON.stringify(data.letters) !== JSON.stringify(previous.letters)) renderCupRoles();
      if (["lifeEntries", "lifeTabs", "lifeEmpty", "lifeExpand", "lifeCollapse",
          "lifeFriendId", "lifeLoading", "lifeLoadingLabel"].some(
          (key) => JSON.stringify(data[key]) !== JSON.stringify(previous[key])))
        renderSteam();
      window.roomRouterChecking(data.routerChecking, data.connected);
      savedAddress = data.routerAddress || "";
      routerInput.setAttribute("aria-label", data.routerAddressLabel || "Server address");
      if (document.activeElement !== routerInput) {
        routerInput.value = savedAddress;
        drawAddress(savedAddress);
      }
      document.documentElement.lang = data.lang;
      document.body.classList.toggle("still", !!data.still);
      for (const key of Object.keys(buttons))
        buttons[key].textContent = data[key];
      supportHits.forEach((b, i) =>
        b.setAttribute("aria-label", data.supportLabels?.[BRAND_ICONS[i].key] || ""));
      if(rewardOpen){paintReward();rewardAction.style.display="none";}
      if (previous.version !== data.version) drawPillow(data.version || "");
      // 钥匙盘六格：客厅 / 厨房 / 浴室 / 客卧（小家的卧室）/ 主卧（就是这间）/ 阁楼（这间屋子的阁楼）
      exitsTitle = data.roomPicker || "";
      exitsRooms = ["living", "kitchen", "bathroom", "bedroom", "master", "attic"]
        .filter((key) => data.rooms?.[key])
        .map((key) => ({ id: key, name: data.rooms[key] }));
      if (previous.nickname !== data.nickname || !previous.mirror) paintMirror();
      updateWindowLight(houseDaylight());
    };
    const gardenSky=gardenWeather([outside.material]);
    function updateWindowLight(state){
      gardenSky.apply(state.climate);
      weatherGlass.apply(state.climate);
      roomAudio.weather(state.climate);
      const {light,night}=state, lamps=1-light;
      bedsideLight.intensity=3.1*lamps;linenShade.emissiveIntensity=.72*lamps;
      scene.environment=windowEnvironment(night);
      skyRadiance.value=.11+2.34*light;
      sky.intensity=.31+.34*light;
      tintDaylight(sky.color,0xb2c7e7,0xe0ebf2,0xf3c7ad,state);
      tintDaylight(sky.groundColor,0x90715b,0xb09072,0xac8875,state);
      tintDaylight(sun.color,0xb1caff,0xffdfb1,0xffb57a,state);
      sun.intensity=.035+3.2*light*(1-state.climate.shade);
      tintDaylight(outside.material.color,0x455a82,0xfaf4dd,state.morning?0xffd7af:0xf8b5a4,state);
      paintAtticSky(skyMap.image.getContext("2d"),state);skyMap.needsUpdate=true;
      lamp.intensity=4.1*lamps;lamp.visible=lamps>.01;
      scene.background=tintDaylight(new T.Color(),0x25282b,0xc8ba9e,0xbf9386,state);
      renderer.shadowMap.needsUpdate=true;invalidate();
    }
    watchHouseDaylight(updateWindowLight);
    bookPages.inert = true;
    cupSteam.inert = true;
    resize();
    renderer.shadowMap.needsUpdate = true;
    send("ready");
  } catch (error) {
    console.error(error);
    send("failed");
  }
})();
