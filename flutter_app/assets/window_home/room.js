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
    // A high-dynamic-range window and diffuse room bounce for the PBR materials.
    // Coordinates are the same as the room: the daylight opening faces -X.
    function windowEnvironment() {
      const w = 128,
        h = 64,
        data = new Uint16Array(w * h * 4);
      for (let y = 0; y < h; y++)
        for (let x = 0; x < w; x++) {
          const longitude = ((x + 0.5) / w - 0.5) * 2 * Math.PI;
          const latitude = ((y + 0.5) / h - 0.5) * Math.PI;
          const west = -Math.cos(latitude) * Math.cos(longitude);
          const glazing = west > 0.7 && latitude > -0.12 && latitude < 0.75;
          const rgb = glazing
            ? [3.8, 4.1, 3.65]
            : latitude < 0
              ? [0.16, 0.105, 0.067]
              : [0.32, 0.28, 0.23];
          for (let c = 0; c < 4; c++)
            data[(y * w + x) * 4 + c] = T.DataUtils.toHalfFloat(
              c === 3 ? 1 : rgb[c],
            );
        }
      const env = new T.DataTexture(data, w, h, T.RGBAFormat, T.HalfFloatType);
      env.mapping = T.EquirectangularReflectionMapping;
      env.needsUpdate = true;
      return env;
    }
    scene.environment = windowEnvironment();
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
      ivory = surface(0xe8dac2, 0.98, { metalness: 0 }),
      paper = surface(0xfff7e7, 1, {
        metalness: 0,
        map: texture("stationery.webp", true),
      }),
      brass = surface(0x967447, 0.35, { metalness: 0.55 }),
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
    // Keep a close branch separate from the distant roofs, so the opening
    // can travel past the branch as the viewer nears the window.
    const branch = group(room, -1.86, 2.22, -0.24);
    const nearLeaves = surface(0x748348, 0.87, { side: T.DoubleSide });
    curve(
      branch,
      wood,
      [
        [0, 0.41, 0.49],
        [-0.047, 0.18, 0.19],
        [0.02, 0.023, -0.1],
        [0.035, -0.1, -0.28],
      ],
      0.013,
    );
    const leafShape = new T.Shape();
    leafShape.moveTo(0, 0);
    leafShape.quadraticCurveTo(0.042, 0.015, 0.105, 0);
    leafShape.quadraticCurveTo(0.042, -0.038, 0, 0);
    const leafGeo = new T.ShapeGeometry(leafShape, 8);
    for (let i = 0; i < 16; i++) {
      const t = i / 15,
        z = 0.42 - 0.66 * t,
        y = 0.36 - 0.49 * t;
      const leaf = mesh(
        branch,
        leafGeo,
        nearLeaves,
        Math.sin(i * 3) * 0.034,
        y,
        z,
      );
      leaf.rotation.set(
        0.6 * Math.sin(i),
        0.9 + i * 0.63,
        0.38 * Math.cos(i * 3),
      );
      leaf.scale.setScalar(0.72 + 0.38 * Math.sin(i * 2) ** 2);
      leaf.castShadow = false;
    }
    const farFocus = { value: 0 };
    outside.material.onBeforeCompile = (shader) => {
      shader.uniforms.farFocus = farFocus;
      shader.fragmentShader =
        "uniform float farFocus;\n" +
        shader.fragmentShader.replace(
          "#include <map_fragment>",
          `vec2 d=vec2(.0012,.00165)*farFocus*smoothstep(.39,.83,vMapUv.y);
        vec4 scenic=texture2D(map,vMapUv)*.44;
        scenic+=(texture2D(map,vMapUv+vec2(d.x,0.))+texture2D(map,vMapUv-vec2(d.x,0.))+
                 texture2D(map,vMapUv+vec2(0.,d.y))+texture2D(map,vMapUv-vec2(0.,d.y)))*.14;
        diffuseColor*=scenic;`,
        );
    };
    box(room, aged, -1.29, 0.815, 0.2, 0.29, 0.06, 2.03);
    for (const z of [-0.76, 1.16])
      box(room, trim, -1.34, 1.68, z, 0.074, 1.74, 0.04);
    for (const y of [0.84, 2.54])
      box(room, trim, -1.34, y, 0.2, 0.074, 0.036, 1.98);
    const sash = group(room, -1.32, 0.85, -0.74);
    sash.rotation.y = -0.62;
    for (const z of [0, 0.7]) box(sash, trim, 0, 0.835, z, 0.035, 1.67, 0.026);
    for (const y of [0, 1.67]) box(sash, trim, 0, y, 0.35, 0.035, 0.032, 0.72);
    rod(sash, brass, [0.023, 0.61, 0.665], [0.023, 0.7, 0.665], 0.007);
    // Pleated voile, gathered at the sides rather than hiding the view.
    const voile = surface(0xfff3db, 0.98, {
      side: T.DoubleSide,
      transparent: true,
      opacity: 0.72,
    });
    for (const z0 of [0.29]) {
      const geo = new T.PlaneGeometry(0.24, 1.79, 18, 16),
        pos = geo.attributes.position;
      for (let i = 0; i < pos.count; i++) {
        const x = pos.getX(i),
          y = pos.getY(i);
        pos.setXYZ(
          i,
          x * (1.02 - y * 0.13),
          y,
          0.028 * Math.sin(x * 130) + 0.014 * Math.cos(y * 3 + x * 14),
        );
      }
      geo.computeVertexNormals();
      const v = mesh(room, geo, voile, -1.25, 1.68, z0);
      v.rotation.y = Math.PI / 2;
      v.castShadow = false;
    }
    // Joinery and shelf contents.
    const shelving = group(room, -0.67, 0, 0);
    box(shelving, aged, 0.5, 1.65, -0.967, 1.16, 0.88, 0.012);
    for (const y of [1.23, 1.63, 2.07])
      box(shelving, aged, 0.5, y, -0.86, 1.16, 0.037, 0.24);
    for (const x of [-0.09, 1.09])
      box(shelving, aged, x, 1.65, -0.86, 0.033, 0.88, 0.24);
    const jackets = [0x76564d, 0x626b58, 0xb79f80, 0x4d595e, 0xa27957].map(
      (c) => surface(c),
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
    // 书柜工具盒与记录夹（2026-11-29）：扩展/MCP/桥接与代理运行的入口，摆在顶层
    // 空板上，纯几何建模（无贴图）。
    const toolbox = group(shelving, 0.84, 2.089, -0.845);
    box(toolbox, wood, 0, 0.041, 0, 0.155, 0.112, 0.082);
    slab(toolbox, wood, 0, 0.088, 0, 0.163, 0.118, 0.018, 0.008);
    rod(toolbox, brass, [-0.032, 0.104, 0.056], [0.032, 0.104, 0.056], 0.0055);
    box(toolbox, brass, 0, 0.058, 0.0565, 0.016, 0.018, 0.005);
    box(toolbox, ivory, 0, 0.038, 0.0565, 0.062, 0.024, 0.004);
    contact(toolbox, 0, 0.0005, 0, 0.2, 0.16, 0.4);
    const records = group(shelving, 1.005, 2.089, -0.84);
    box(records, aged, 0, 0.085, 0, 0.128, 0.17, 0.17);
    slab(records, ivory, 0, 0.15, -0.004, 0.1, 0.14, 0.122, 0.004);
    box(records, surface(0x9a4a3c, 0.7), 0, 0.115, 0.0855, 0.055, 0.1, 0.003);
    box(records, aged, 0, 0.168, 0.0845, 0.092, 0.012, 0.004);
    contact(records, 0, 0.0005, 0, 0.17, 0.21, 0.4);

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
    const phoneFrame = surface(0x6d655c, 0.3, { metalness: 0.66 });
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
    // 体验＝带刻度的仪表盘，旋转指针一眼能认出是“体验/手感”。
    const dial = group(settingsProps, -0.103, 0.012, 0);
    const dialFace = cylinder(dial, brass, 0, 0, 0, 0.032, 0.032, 0.045);
    dialFace.rotation.x = Math.PI / 2;
    mesh(dial, new T.CircleGeometry(0.027, 32), ivory, 0, 0, 0.024);
    for (let i = 0; i < 8; i++) {
      const a = (i * Math.PI) / 4;
      const tick = box(dial, ink, Math.sin(a) * 0.021, Math.cos(a) * 0.021,
        0.025, 0.002, 0.005, 0.0012);
      tick.rotation.z = -a;
    }
    const needle = box(dial, surface(0x9a4a3c, 0.78), 0, 0.010, 0.026,
      0.003, 0.022, 0.0012);
    needle.rotation.z = -0.6;
    needle.position.set(Math.sin(0.6) * 0.010, Math.cos(0.6) * 0.010, 0.026);
    const dialPin = cylinder(dial, brass, 0, 0, 0.027, 0.004, 0.004, 0.002);
    dialPin.rotation.x = Math.PI / 2;
    // 系统＝三路拨杆控制面板，不再像三本叠着的书。
    const files = group(settingsProps, 0, -0.009, 0);
    box(files, aged, 0, 0, 0, 0.076, 0.098, 0.012);
    box(files, surface(0x3c4340, 0.7), 0, 0, 0.007, 0.066, 0.086, 0.004);
    for (let i = 0; i < 3; i++) {
      const y = 0.026 - i * 0.026;
      box(files, ivory, -0.022, y, 0.010, 0.018, 0.004, 0.0012);
      const socket = cylinder(files, ink, 0.012, y, 0.010, 0.005, 0.005, 0.002);
      socket.rotation.x = Math.PI / 2;
      rod(files, brass, [0.012, y - 0.008, 0.011],
        [0.012 + 0.003 * i, y + 0.008, 0.012], 0.0022);
    }
    // 关于＝信息牌：一圈铜框＋大写的 i 与两行说明条。
    const manual = group(settingsProps, 0.105, -0.005, 0);
    box(manual, aged, 0, 0, 0.012, 0.072, 0.104, 0.026);
    box(manual, ivory, 0, 0, 0.027, 0.060, 0.090, 0.004);
    box(manual, ink, 0, -0.006, 0.030, 0.006, 0.028, 0.002);
    const infoDot = cylinder(manual, ink, 0, 0.020, 0.030, 0.005, 0.005, 0.002);
    infoDot.rotation.x = Math.PI / 2;
    box(manual, surface(0xa08b6d, 0.94), 0, -0.030, 0.030,
      0.030, 0.002, 0.0012);
    box(manual, surface(0xa08b6d, 0.94), -0.004, -0.037, 0.030,
      0.022, 0.002, 0.0012);

    // The router sits on the top board; health state comes from the host.
    const router = group(shelving, 0.055, 2.091, -0.865);
    const routerBody = surface(0x586762, 0.55);
    const routerTrim = surface(0x353f3c, 0.48);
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
      glassZ,
    );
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
    const vanity = group(desk, -0.55, 0.791, -0.292);
    const amber = new T.MeshPhysicalMaterial({
      color: 0x896344, roughness: 0.23, clearcoat: 0.7,
    });
    const porcelainJar = surface(0xdddbca, 0.44);
    const rubberCap = surface(0x504b40, 0.48);
    const ointmentAluminium = surface(0xafb2a4, 0.47, { metalness: 0.30 });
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
      corkMat = surface(0xad8157, 0.86);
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
      const remembered = letterChoices.scrollTop;
      letterChoices.replaceChildren();
      letters.forEach(({ id, name, unread }, index) => {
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
        entry.base.y =
          index * Math.min(0.013, 0.13 / Math.max(1, letters.length));
        if (entry !== activeLetter) entry.model.position.copy(entry.base);
        const choice = button(letterChoices, () => chooseLetter(entry));
        choice.textContent = name;
        choice.style.setProperty(
          "--paper-age",
          String(Math.min(0.56, Math.max(0, unread) / 22)),
        );
      });
      letterChoices.scrollTop = remembered;
    }
    // 记忆本（2026-12-01 新建模，暂不贴图）：硬壳封面＋圆书脊＋分层书口＋丝带。
    // 单位开本宽 1.0、深 0.92；互动区域从 bookTextAreas 投影到屏幕。
    // 封皮和纸叠固定在桌上，单张活动纸独立翻动，
    // 近景靠机位垂直俯视＋up 向量对齐书本 yaw 来摆正画面。
    const bookCloth = surface(0x6a4632, 0.66),
      bookEdge = surface(0xefe2c6, 0.98, { metalness: 0 }),
      bookLeaf = surface(0xfffaef, 1, { metalness: 0 }),
      bookRibbon = surface(0x8d4a3e, 0.72);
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

    const albumCloth = surface(0x49654f, 0.72);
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
    const menuStock = surface(0xe4cda4, 0.96);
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
        context.font = `600 ${size}px Georgia, "Times New Roman", serif`;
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
      const body = surface(color, 0.92);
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
    // 杯口水汽（2026-12-01）：三片面向相机的程序化噪声雾片，fbm 向上漂，
    // 纯 shader 无贴图；仅茶杯近景可见，条目覆盖层排在雾上。
    const steam = group(cup, 0, 0.1, 0),
      steamUniforms = [];
    {
      const geo = new T.PlaneGeometry(0.22, 0.34);
      for (let i = 0; i < 3; i++) {
        const u = {
          uTime: { value: 0 },
          uSeed: { value: i * 7.3 },
          uAlpha: { value: 0.7 - i * 0.1 },
          uDim: { value: 1 },
        };
        steamUniforms.push(u);
        const mat = new T.ShaderMaterial({
          uniforms: u,
          transparent: true,
          depthWrite: false,
          side: T.DoubleSide,
          vertexShader:
            "varying vec2 vUv;void main(){vUv=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.0);}",
          fragmentShader: [
            "precision mediump float;varying vec2 vUv;",
            "uniform float uTime,uSeed,uAlpha,uDim;",
            "float hash(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}",
            "float noise(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);",
            "return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1,1)),f.x),f.y);}",
            "float fbm(vec2 p){float v=0.0,a=0.5;for(int i=0;i<4;i++){v+=a*noise(p);p*=2.03;a*=0.5;}return v;}",
            "void main(){vec2 p=vUv*vec2(3.0,4.5);p.y-=uTime*0.55;p.x+=sin(uTime*0.35+uSeed)*0.35;",
            "float n=fbm(p+uSeed);",
            // 下窄上宽＋破形：柱宽随高度增大，中心线与边缘宽度被噪声扰动。
            "float sway=(fbm(vec2(vUv.y*2.5+uSeed,uTime*0.22))-0.5)*0.22;",
            "float halfW=mix(0.16,0.40,vUv.y)+(fbm(vec2(vUv.y*4.0,uSeed+uTime*0.15))-0.5)*0.10;",
            "float column=1.0-smoothstep(halfW*0.5,halfW,abs(vUv.x-0.5+sway));",
            "float rise=smoothstep(0.0,0.18,vUv.y)*smoothstep(1.0,0.55,vUv.y);",
            // 水汽是自绘 shader、不吃场景光：夜间靠 uDim 衰减并偏冷色。
            "float a=smoothstep(0.28,0.62,n)*column*rise*uAlpha*(0.45+0.55*uDim);",
            "vec3 tint=mix(vec3(0.72,0.78,0.92),vec3(0.97,0.97,0.96),uDim);",
            "gl_FragColor=vec4(tint*(0.35+0.65*uDim),a);}",
          ].join(""),
        });
        const m = mesh(steam, geo, mat, (i - 1) * 0.035, 0.17 + i * 0.02, (i - 1) * 0.02);
        m.renderOrder = 5;
      }
    }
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
    const sage = surface(0x727d52),
      leafSage = surface(0x6b7747, 0.88, { side: T.DoubleSide }),
      veinSage = surface(0x4f5d38, 0.9);
    // 尖头柳叶形叶片：局部 +X 为叶尖，几何先放平，再按叶柄方向旋转。
    const vaseLeafShape = new T.Shape();
    vaseLeafShape.moveTo(0, 0);
    vaseLeafShape.bezierCurveTo(0.011, 0.009, 0.031, 0.007, 0.047, 0);
    vaseLeafShape.bezierCurveTo(0.031, -0.007, 0.011, -0.009, 0, 0);
    const vaseLeafGeo = new T.ShapeGeometry(vaseLeafShape, 10);
    vaseLeafGeo.rotateX(-Math.PI / 2);
    // 花茎先收在瓶颈内再向外张开，避免穿过玻璃瓶壁。
    function stemPath(x, z, h) {
      return [
        [x * 0.06, 0.018, z * 0.06],
        [x * 0.12, 0.12, z * 0.12],
        [x * 0.18, 0.178, z * 0.18],
        [x * 0.58, 0.245, z * 0.55],
        [x, h, z],
      ];
    }
    function stemAt(points, y) {
      for (let i = 0; i < points.length - 1; i++) {
        const a = points[i],
          b = points[i + 1];
        if (y >= a[1] && y <= b[1]) {
          const t = (y - a[1]) / (b[1] - a[1]);
          return [
            a[0] + (b[0] - a[0]) * t,
            y,
            a[2] + (b[2] - a[2]) * t,
          ];
        }
      }
      return points[points.length - 1];
    }
    for (let i = 0; i < 5; i++) {
      const x = (i - 2) * 0.053,
        h = 0.29 + 0.06 * Math.cos(i * 2),
        z = Math.sin(i) * 0.065,
        path = stemPath(x, z, h);
      curve(vase, sage, path, 0.0018);
      // 叶柄从主茎实际位置伸出，叶尖顺势上扬；左右互生、自下而上变小。
      for (let k = 0; k < 3; k++) {
        const f = 0.18 + k * 0.29,
          y = 0.215 + (h - 0.215) * f,
          root = stemAt(path, y),
          sign = (i + k) % 2 ? 1 : -1,
          angle = Math.atan2(z, x) + sign * (1.02 - 0.12 * k),
          dirX = Math.cos(angle),
          dirZ = Math.sin(angle),
          petiole = 0.011 + 0.004 * (1 - f),
          leafRoot = [
            root[0] + dirX * petiole,
            y + 0.004,
            root[2] + dirZ * petiole,
          ],
          scale = 1.18 - 0.18 * k;
        rod(vase, veinSage, root, leafRoot, 0.0007);
        const leaf = mesh(vase, vaseLeafGeo, leafSage, ...leafRoot);
        leaf.rotation.set(0.24 + 0.1 * f, -angle, 0);
        leaf.scale.set(scale, 1, scale);
        rod(vase, veinSage, leafRoot, [
          leafRoot[0] + dirX * 0.042 * scale,
          leafRoot[1] + 0.008 * scale,
          leafRoot[2] + dirZ * 0.042 * scale,
        ], 0.0005);
      }
    }
    const petal = surface(0xf5eee1),
      pollen = surface(0xbda56c);
    for (let i = 0; i < 5; i++) {
      const x = (i - 2) * 0.053,
        h = 0.29 + 0.06 * Math.cos(i * 2),
        z = Math.sin(i) * 0.065;
      const head = group(vase, x, h, z);
      head.rotation.z = (i - 2) * 0.23;
      // 花萼托底＋外轮六瓣平展微翘＋内轮三瓣立起抱心，花心补圆顶。
      const calyx = mesh(head, new T.SphereGeometry(1, 10, 7), sage, 0, -0.002, 0);
      calyx.scale.set(0.011, 0.007, 0.011);
      for (let j = 0; j < 6; j++) {
        const a = (j * Math.PI) / 3,
          pet = mesh(
            head,
            new T.SphereGeometry(1, 12, 8),
            petal,
            0.021 * Math.cos(a),
            0.006,
            0.021 * Math.sin(a),
          );
        pet.scale.set(0.024, 0.006, 0.013);
        pet.rotation.y = -a;
        pet.rotateZ(0.28);
      }
      for (let j = 0; j < 3; j++) {
        const a = (j * 2 * Math.PI) / 3 + 0.5,
          pet = mesh(
            head,
            new T.SphereGeometry(1, 10, 7),
            petal,
            0.011 * Math.cos(a),
            0.012,
            0.011 * Math.sin(a),
          );
        pet.scale.set(0.015, 0.005, 0.009);
        pet.rotation.y = -a;
        pet.rotateZ(0.62);
      }
      cylinder(head, pollen, 0, 0.012, 0, 0.008, 0.005, 0.009);
      const pollenTip = mesh(head, new T.SphereGeometry(1, 8, 6), pollen, 0, 0.017, 0);
      pollenTip.scale.set(0.007, 0.004, 0.007);
    }
    // 两枚待放的花苞补在低处，花束更有层次。
    for (const [bx, bh, bz] of [
      [-0.085, 0.2, 0.05],
      [0.075, 0.23, -0.045],
    ]) {
      curve(vase, sage, stemPath(bx, bz, bh), 0.0018);
      const bud = mesh(vase, new T.SphereGeometry(1, 10, 8), petal, bx, bh, bz);
      bud.scale.set(0.009, 0.014, 0.009);
      bud.rotation.z = bx > 0 ? -0.3 : 0.3;
      const husk = mesh(vase, new T.SphereGeometry(1, 8, 6), sage, bx, bh - 0.011, bz);
      husk.scale.set(0.007, 0.006, 0.007);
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
    sun.position.set(-3.6, 3.6, 1.4);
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
    const bedLinen = cloth.clone();
    bedLinen.color.set(0xe1d5ba);
    const quilt = cloth.clone();
    quilt.color.set(0x889183);
    slab(bed, aged, 0, 0.14, -0.072, 1.39, 1.66, 0.18, 0.031);
    for (const x of [-0.59, 0.59])
      for (const z of [-0.76, 0.63])
        cylinder(bed, aged, x, 0.087, z, 0.035, 0.025, 0.16);
    slab(bed, bedLinen, 0, 0.32, -0.072, 1.34, 1.59, 0.16, 0.095);
    box(bed, wood, 0, 0.59, 0.76, 1.43, 0.75, 0.095);
    for (let x = -0.62; x <= 0.63; x += 0.125)
      box(bed, aged, x, 0.65, 0.704, 0.069, 0.49, 0.021);
    for (const x of [-0.31, 0.31]) {
      const pillow = mesh(bed, new T.SphereGeometry(1, 24, 16),
        bedLinen, x, 0.51, 0.47);
      pillow.scale.set(0.30, 0.087, 0.22);
      pillow.rotation.y = x * 0.2;
    }
    slab(bed, quilt, 0, 0.475, -0.26, 1.37, 1.10, 0.047, 0.032);
    slab(bed, bedLinen, 0, 0.524, 0.24, 1.37, 0.15, 0.026, 0.025);
    box(bed, quilt, 0, 0.388, -0.814, 1.35, 0.21, 0.034);
    contact(bed, 0, 0.002, -0.04, 1.73, 1.90, 0.82);

    const nightstand = group(bedroom, 0.45, 0, 2.55);
    box(nightstand, aged, 0, 0.266, 0, 0.34, 0.42, 0.34);
    for (const y of [0.124, 0.255, 0.386]) {
      box(nightstand, wood, 0, y, -0.177, 0.321, 0.111, 0.021);
      rod(nightstand, brass, [-0.055, y, -0.197], [0.055, y, -0.197], 0.006);
    }
    slab(nightstand, aged, 0, 0.474, 0, 0.38, 0.39, 0.028, 0.021);
    contact(nightstand, 0, 0.002, 0, 0.49, 0.51, 0.69);
    const linenShade = surface(0xe3ceb1, 0.89, {emissive: 0xffc177});
    cylinder(nightstand, brass, 0, 0.513, 0, 0.087, 0.091, 0.023);
    rod(nightstand, brass, [0, 0.52, 0], [0, 0.82, 0], 0.014);
    cylinder(nightstand, linenShade, 0, 0.827, 0, 0.087, 0.135, 0.17);
    const bedsideLight = new T.PointLight(0xffc58f, 0, 3, 2);
    bedsideLight.position.set(0, 0.746, 0);
    nightstand.add(bedsideLight);

    // 床头手账（2026-11-29）：用户日记/备忘/状态的快捷入口，纯几何建模（无贴图，
    // 图片需求见 docs/asset-requests.md）。皮壳夹纸芯，天口露边，绑带与丝带收尾。
    // 2026-11-30 重叠核对：缩至 0.12×0.09 并外移，避开台灯底座（r≈0.09）与台面边缘。
    const journalCover = surface(0x6e4f38, 0.58);
    // Closed journal above the drawer side of the nightstand.
    const journal = group(nightstand, -0.112, 0.503, -0.132);
    journal.rotation.y = Math.PI + 0.10;
    box(journal, journalCover, 0, 0.006, 0, 0.12, 0.012, 0.09);
    slab(journal, ivory, 0, 0.016, -0.002, 0.108, 0.082, 0.015, 0.005);
    box(journal, journalCover, 0, 0.026, 0, 0.12, 0.012, 0.09);
    // 封面压一张浅色题签与几道墨线，近景不再是一整块空白。
    const journalCoverDetails = group(journal, 0, 0, 0);
    slab(journalCoverDetails, ivory, 0, 0.0325, -0.004, 0.086, 0.056, 0.0012, 0.003);
    for (const z of [-0.019, -0.009, 0.001])
      box(journalCoverDetails, surface(0xa08a70, 0.95), -0.012, 0.034, z,
        0.046, 0.0007, 0.001);
    cylinder(journalCoverDetails, brass, 0.040, 0.034, 0.017, 0.004, 0.004, 0.0015);
    rod(journal, journalCover, [-0.06, 0.016, -0.045], [-0.06, 0.016, 0.045], 0.005);
    box(journalCoverDetails, surface(0x39281c, 0.8), 0.008, 0.033, 0, 0.024, 0.003, 0.098);
    box(journalCoverDetails, surface(0x9a4a3c, 0.7), 0.045, 0.027, 0.032, 0.024, 0.004, 0.014);
    box(journalCoverDetails, surface(0x9a4a3c, 0.7), 0.06, 0.014, 0.046, 0.02, 0.018, 0.008);
    contact(journal, 0, 0.0005, 0, 0.17, 0.13, 0.42);
    const journalPen = group(nightstand, 0.075, 0.503, -0.13);
    journalPen.rotation.y = 0.36;
    rod(journalPen, surface(0x2f2a26, 0.6), [0, 0.004, -0.038],
      [0, 0.004, 0.038], 0.0035);
    cylinder(journalPen, brass, 0, 0.004, 0.042, 0.005, 0.005, 0.012);
    contact(journalPen, 0, 0, 0, 0.05, 0.1, 0.4);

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
            reflectedLight.indirectDiffuse+=diffuseColor.rgb*vec3(.87,.97,1.)*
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
    let propsDrawn = 0;
    let letterTurnFinished = false;
    for (const [index, { root, size }] of Object.values(letterBackProps).entries()) {
      root.rotation.y = Math.PI;
      root.visible = false;
      const shadow = new T.Mesh(
        new T.PlaneGeometry(size.x * 1.26, size.y * 1.21),
        new T.MeshBasicMaterial({
          map: contactMap, transparent: true, opacity: .49, depthWrite: false,
        }),
      );
      shadow.position.set(.035, -.035, .009);
      root.add(shadow);
      root.traverse((object) => {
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
      },
      vertexShader: `varying vec2 uv1;void main(){uv1=uv;gl_Position=vec4(position.xy,0.,1.);}`,
      fragmentShader: `varying vec2 uv1;uniform sampler2D image;uniform vec2 spacing;uniform float strength;
        void main(){vec2 d=spacing*strength;vec4 col=texture2D(image,uv1)*.28;
        col+=(texture2D(image,uv1+vec2(d.x,0.))+texture2D(image,uv1-vec2(d.x,0.))+
              texture2D(image,uv1+vec2(0.,d.y))+texture2D(image,uv1-vec2(0.,d.y)))*.13;
        col+=(texture2D(image,uv1+d)+texture2D(image,uv1-d))*.10;
        gl_FragColor=col;
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
        }`,
      depthTest: false,
      depthWrite: false,
    });
    blurScene.add(new T.Mesh(new T.PlaneGeometry(2, 2), blurPass));

    const draft = buildRoomDraft(T, foregroundScene, envelopeTemplate, parchment, contactMap, send);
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
          const fit = Math.min((buttonWidth - 9) / size.x, (buttonHeight - 7) / size.y);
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
    // 阁楼（2026-12-01）： loft 平台＋圆窗＋观星望远镜，织网入口移到望远镜。
    const attic = group(room, -0.15, 0, 1.6);
    attic.visible = false;
    box(attic, aged, 1.72, 2.10, -1.72, 1.9, 0.07, 1.5);
    for (const x of [0.85, 2.59]) {
      box(attic, aged, x, 1.72, -1.72, 0.07, 0.72, 1.5);
      cylinder(attic, aged, x, 0.68, -0.99, 0.04, 0.05, 1.36);
    }
    box(attic, plaster, 1.72, 2.62, -2.58, 1.9, 1.1, 0.06);
    const roofL = box(attic, aged, 1.24, 2.86, -1.72, 1.05, 0.05, 1.5);
    roofL.rotation.z = 0.42;
    const roofR = box(attic, aged, 2.20, 2.86, -1.72, 1.05, 0.05, 1.5);
    roofR.rotation.z = -0.42;
    const skyGlass = surface(0x0e1a2e, 0.35, {emissive: 0x1a2740});
    mesh(attic, new T.CircleGeometry(0.34, 40), skyGlass, 1.72, 2.62, -2.54);
    mesh(attic, new T.TorusGeometry(0.34, 0.028, 12, 40), brass, 1.72, 2.62, -2.54);
    const telescope = group(attic, 1.72, 2.14, -1.62);
    for (const a of [0, 2.09, 4.19])
      rod(telescope, aged, [0, 0.34, 0],
        [Math.sin(a) * 0.20, 0, Math.cos(a) * 0.20], 0.016);
    cylinder(telescope, brass, 0, 0.36, 0, 0.035, 0.045, 0.06);
    const tube = group(telescope, 0, 0.40, 0);
    tube.rotation.x = -0.62;
    cylinder(tube, brass, 0, 0.10, 0, 0.045, 0.055, 0.42);
    cylinder(tube, aged, 0, 0.33, 0, 0.058, 0.058, 0.05);
    cylinder(tube, aged, 0, -0.13, 0, 0.02, 0.03, 0.06);
    const starGlass = surface(0x9fc4e8, 0.2, {emissive: 0x27405e});
    const lens = mesh(tube, new T.CircleGeometry(0.048, 24), starGlass, 0, 0.356, 0);
    lens.rotation.x = -Math.PI / 2;
    contact(attic, 1.72, 2.145, -1.62, 0.6, 0.6, 0.5);

    const poses = {
      desk: [[0.96, 1.54, 1.96], [-0.65, 1.09, -0.1], 50],
      cabinet: [[-0.61, 1.52, -0.24], [-0.98, 1.48, -0.83], 45],
      router: [[-.615, 2.54, -.26], [-.615, 2.126, -.86], 48],
      mirror: [[-0.573, 0.924, 0.082], [-0.720, 0.924, -0.728], 43],
      // 拥爱身份证近景：从桌面正上方俯看，卡面留给可编辑资料卡。
      profile: [[-0.75, 1.025, -0.515], [-0.75, 0.811, -0.55], 40],
      pocket: [[0.34, 1.21, 0.58], [-0.16, 0.81, -0.04], 41],
      stand: [[-0.91, 1.64, -0.47], [0.51, 1.01, 2.54], 78],
      // Keep the standing view’s approach direction while leaning over the cover.
      journal: [[0.289, 0.80, 2.305], [0.338, 0.538, 2.418], 40],
      letters: [[-0.495, 1.39, 0.76], [-0.645, 0.82, 0.045], 36],
      draft: [[-0.495, 1.39, 0.76], [-0.645, 0.82, 0.045], 36],
      book: [[-0.35, 1.75, -0.34], [-0.35, 0.819, -0.34], 50],
      album: [[-0.20, 1.595, 0.24], [-0.20, 1.030, 0.24], 42],
      cup: [[-0.91, 1.14, 0.5], [-1.099, 0.942, -0.035], 46],
      letter: [[-0.175, 1.43, 0.75], [-0.655, 0.82, 0.04], 37],
      window: [[-0.32, 1.53, 0.48], [-1.9, 1.63, -0.38], 50],
      attic: [[0.72, 2.50, 0.90], [1.57, 2.48, -0.30], 46],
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
      choices = document.querySelector("#choices"),
      mirrorPortrait = document.querySelector("#mirror-portrait"),
      mirrorImage = mirrorPortrait.querySelector("img"),
      mirrorInitial = mirrorPortrait.querySelector("span"),
      letterChoices = document.querySelector("#letter-choices"),
      bookPages = document.querySelector("#book-pages"),
      bookIndex = document.querySelector("#book-index"),
      bookBookmarks = document.querySelector("#book-bookmarks"),
      cupMenuPanel = document.querySelector("#cup-role-menu"),
      cupMenuTrigger = cupMenuPanel.querySelector("button"),
      cupMenuOptions = cupMenuPanel.querySelector("[role=group]"),
      cupSteam = document.querySelector("#cup-steam"),
      steamPage = cupSteam.querySelector(".steam-page");
    let selectedBookFriend = null,
      memoryFriendBeforeAlbum = null,
      bookSection = null,
      bookFlip = null,
      reportedBookView = "",
      bookBounds = null,
      steamBounds = null,
      activeTea = "timeline",
      steamClock = 0,
      lastNow = 0;
    // The same card changes shape and reveals its own detail in the steam.
    let steamCards = [],
      steamScroll = 0,
      steamScrollTarget = 0,
      steamFocus = -1,
      steamDrag = null,
      steamSuppressClick = false;
    const STEAM_SLOT = 76;
    function showCupMenu(open) {
      cupMenuOptions.hidden = !open;
      cupMenuTrigger.setAttribute("aria-expanded", String(open));
    }
    function toggleCupMenu() {
      if (mode === "cup" && !transition && !inputLocked && cfg.lifeFriendId != null)
        showCupMenu(cupMenuOptions.hidden);
    }
    cupMenuTrigger.onclick = toggleCupMenu;

    function renderCupRoles() {
      const label = cfg.lifeSpecial || "";
      drawMenuCard(label);
      cupMenuTrigger.setAttribute("aria-label", label);
      cupMenuOptions.setAttribute("aria-label", cfg.lifeChooseFriend || "");
      cupMenuOptions.replaceChildren(...(cfg.letters || []).map((friend) => {
        const row = document.createElement("button");
        row.type = "button";
        row.textContent = friend.name;
        row.setAttribute("aria-pressed", String(friend.id === cfg.lifeFriendId));
        row.onclick = () => {
          if (mode !== "cup" || transition || inputLocked) return;
          showCupMenu(false);
          cupMenuTrigger.focus({ preventScroll: true });
          if (friend.id !== cfg.lifeFriendId) send("life:friend:" + friend.id);
        };
        return row;
      }));
      if (cfg.lifeFriendId == null) showCupMenu(false);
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

    const journalPage = document.querySelector("#journal-page");
    for (const item of journalPage.querySelectorAll("button")) {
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
      if (cupMenuPanel.hidden) return;
      projectSurface(cupMenuPanel, menuFront, [-0.0585, 0.0505, 0.003],
        [0.117 / menuCanvas.width, 0, 0], [0, -0.101 / menuCanvas.height, 0], width, height);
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
      else go("desk");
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
      system: [files, [0, 0.051, 0.05]],
      about: [manual, [0, 0.053, 0.05]],
      mirror: [mirror, [0, 0.28, 0.035]],
      profile: [idcard, [0, 0.03, 0.03]],
      state: [vanity, [-0.066, 0.05, 0.018]],
      door: [door, [0, 1.29, -0.08]],
      toolbox: [toolbox, [0, 0.05, 0.05]],
      records: [records, [0, 0.09, 0.05]],
      pocket: [pocket, [0, 0.032, 0]],
      letter: [letterStack, [0, 0.095, 0.055]],
      createFriend: [writing, [0, 0.06, 0.02]],
      weave: [telescope, [0, 0.52, 0]],
      stand: [chair, [0.12, 0.69, 0.22]],
      journal: [journal, [0, 0.038, 0]],
    };
    const buttons = {},
      destinations = {};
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
    function draw(now) {
      frame = 0;
      if (paused) return;
      const dt = Math.min(0.05, lastNow ? (now - lastNow) / 1000 : 0.016);
      lastNow = now;
      // 常态（未进茶杯近景）水汽也飘，只是升得慢。
      steamClock += dt * (mode === "cup" ? 1 : 0.35);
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
          ((mode === "window" && !cfg.still ? 1 : 0) - m.outdoorFocus) * t;
        open = m.open + ((mode === "letter" ? 1 : 0) - m.open) * t;
        presentation =
          m.presentation +
          ((presented === mode && mode !== "desk" ? 1 : 0) - m.presentation) *
            t;
        lidOpen = m.lidOpen + ((mode === "cabinet" ? 1 : 0) - m.lidOpen) * t;
        camera.up.copy(m.upFrom).lerp(m.upTo, t).normalize();
        if (u === 1) {
          transition = null;
          if (mode === "letter" && activeLetter) {
            send("chat:" + activeLetter.id);
          } else if (mode === "pocket") {
            send("pocket");
          } else if (mode === "profile") {
            loadIdentity();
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
      const w = canvas.clientWidth,
        h = canvas.clientHeight;
      for (const [key, [obj, pt]] of Object.entries(anchors)) {
        const v = obj.localToWorld(V(...pt)).project(camera);
        const b = buttons[key],
          x = ((v.x + 1) * w) / 2,
          y = ((1 - v.y) * h) / 2;
        b.style.transform =
          "translate(" +
          Math.round(x) +
          "px," +
          Math.round(y) +
          "px) translate(-50%,-50%)";
        const shelfObject =
          key === "experience" || key === "system" || key === "about";
        const isDoor = key === "door";
        const isJournal = key === "journal";
        const isProfile = key === "profile";
        const isState = key === "state";
        const isCreate = key === "createFriend";
        const isWeave = key === "weave";
        b.classList.toggle("cabinet-tag", shelfObject);
        b.classList.toggle("bedroom-tag", isDoor || isJournal);
        b.classList.toggle("mirror-tag", isProfile || isState);
        b.classList.toggle("letter-tag", isCreate);
        b.classList.toggle("attic-tag", isWeave);
        const inView = isDoor || isJournal ? mode === "stand" && !transition && (!isJournal || !exitsOpen)
          : isState ? mode === "mirror" && !transition
          : isProfile ? mode === "mirror" && !transition
          : isCreate ? mode === "letters" && !transition
          : isWeave ? mode === "attic" && !transition
          : shelfObject ? mode === "cabinet" && lidOpen >= 0.86
          : mode === "desk" && !transition?.albumMotion;
        b.hidden = !inView ||
          (["letter", "memory", "album", "life"].includes(key) && !cfg[key]) ||
          v.z > 1 ||
          x < 10 ||
          x > w - 10 ||
          y < 18 ||
          y > h - 18;
      }
      const journalOpen = mode === "journal" && !transition;
      journalPage.hidden = !journalOpen;
      journalPage.inert = !journalOpen || inputLocked;
      journalCoverDetails.visible = !journalOpen;
      if (journalOpen) {
        projectSurface(journalPage, journal, [-0.048, 0.034, -0.035],
          [0.096 / 280, 0, 0], [0, 0, 0.07 / 200], w, h);
      }
      const identityOpen = mode === "profile" && !transition;
      identityForm.hidden = !identityOpen;
      identityForm.inert = !identityOpen || inputLocked;
      identityMarkings.visible = !identityOpen;
      if (identityOpen) {
        projectSurface(identityForm, idcard, [-0.0405, 0.018, -0.025],
          [0.081 / 360, 0, 0], [0, 0, 0.05 / 220], w, h);
      }
      const bookOpen = isBookView(mode) && !transition && !bookFlip;
      bookPages.hidden = !bookOpen;
      if (bookOpen) bookPages.setAttribute("aria-label", mode === "album" ? cfg.album : cfg.memoryTitle);
      bookPages.inert = !bookOpen || inputLocked;
      bookBounds = null;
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
        bookBounds = {
          left: bookSection ? rightPage.left : leftPage.left,
          right: rightPage.right, top: bookmarkBounds.top, bottom: rightPage.bottom,
        };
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
      if (reflection > 0) {
        const center = mirror.localToWorld(V(0, mirrorY, glassZ)).project(camera);
        const top = mirror.localToWorld(V(0, mirrorY + mirrorRadius, glassZ)).project(camera);
        const right = mirror.localToWorld(V(mirrorRadius, mirrorY, glassZ)).project(camera);
        const diameter = Math.max(0, Math.min(
          Math.abs(right.x - center.x) * w, Math.abs(top.y - center.y) * h,
        ));
        mirrorPortrait.style.left = ((center.x + 1) * w / 2) + "px";
        mirrorPortrait.style.top = ((1 - center.y) * h / 2) + "px";
        mirrorPortrait.style.width = mirrorPortrait.style.height = diameter + "px";
      }
      const portraitOpacity = smooth(0.72, 0.98, reflection);
      mirrorPortrait.style.opacity = portraitOpacity;
      mirrorPortrait.setAttribute("aria-hidden", String(portraitOpacity === 0));
      renderRoom(w, h, now);
      // 茶杯近景：雾片面向相机、噪声随时间上漂；条目覆盖层取相机平行矩形。
      // 卡片开着时覆盖层让位，点空白才能落到场景报 card:dismiss。
      const steaming = mode === "cup" && !transition && !inputLocked;
      steam.visible = true;
      for (const u of steamUniforms) u.uTime.value = cfg.still ? 0 : steamClock;
      for (const m of steam.children) m.quaternion.copy(camera.quaternion);
      cupSteam.hidden = !steaming;
      cupSteam.inert = !steaming;
      layoutCupMenu(steaming, w, h);
      steamBounds = null;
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
        steamBounds = { left, right: right2, top, bottom };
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
    function go(next, instant = false) {
      const pose = poses[next];
      if (!pose) return;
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
        showCupMenu(false);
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
      mode = next;
      panelGlow.visible = next === "router";
      showExits(false);
      document.body.classList.toggle("focus", next !== "desk");
      document.body.classList.toggle("standing", next === "stand");
      document.body.classList.toggle("sorting-letters", next === "letters");
      letterChoices.inert = next !== "letters";
      document.body.classList.toggle("cabinet-open", next === "cabinet");
      document.body.classList.toggle("mirror-open", next === "mirror");
      document.body.classList.toggle("attic-open", next === "attic");
      tags.inert = !["desk", "cabinet", "stand", "mirror", "letters", "attic"].includes(next);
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
            : next === "journal" ? fitSurfaceFov(next, 0.193, 0.156)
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
    function showExits(show) {
      exitsOpen = show;
      document.body.classList.toggle("exits-open", show);
      choices.inert = !show;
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
      if (
        mode === "cabinet" &&
        ["experience", "system", "about"].includes(key)
      ) {
        send(key);
        return;
      }
      if (key === "profile") {
        // 拥爱身份证＝编辑资料入口：先拉近俯视卡面，落位后通知 Flutter 开资料卡。
        if ((mode === "mirror" || mode === "desk") && !transition) go("profile");
        return;
      }
      if (key === "weave") {
        if (mode === "attic" && !transition) send(key);
        return;
      }
      if (key === "state") {
        // 四批：我的状态＝镜子近景里的化妆品热点。
        if (mode === "mirror" && !transition) send("state");
        return;
      }
      if (key === "toolbox" || key === "records") {
        if (mode === "desk" && !transition) send(key);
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
      if (mode !== "letters" || transition) return;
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
    for (const key of Object.keys(anchors)) {
      buttons[key] = button(tags, () => activate(key));
      buttons[key].className = "tag";
    }
    for (const key of ["living", "kitchen", "bathroom", "attic"]) {
      destinations[key] = button(choices, () => {
        if (mode !== "stand" || !exitsOpen) return;
        showExits(false);
        if (key === "attic") go("attic");
        else send("room:" + key);
      });
    }
    window.addEventListener("keydown", (event) => {
      if (event.key !== "Escape" || mode === "desk" || mode === "draft" || inputLocked) return;
      if (!cupMenuOptions.hidden) {
        showCupMenu(false);
        cupMenuTrigger.focus({ preventScroll: true });
      } else if (exitsOpen) showExits(false);
      else returnFromFocus();
    });
    canvas.addEventListener("webglcontextlost", (e) => {
      e.preventDefault();
      send("failed");
    });
    let drag = null;
    canvas.onpointerdown = (e) => {
      if (transition?.albumMotion) return;
      drag = {
        id: e.pointerId,
        x: e.clientX,
        y: e.clientY,
        turn,
        pitch,
        moved: false,
      };
      canvas.setPointerCapture(e.pointerId);
    };
    canvas.onpointermove = (e) => {
      if (!drag || mode !== "desk" || cfg.still) return;
      const dx = e.clientX - drag.x,
        dy = e.clientY - drag.y;
      if (Math.hypot(dx, dy) < 8 && !drag.moved) return;
      drag.moved = true;
      turn = Math.max(-0.4, Math.min(0.4, drag.turn - dx * 0.0025));
      pitch = Math.max(-0.1, Math.min(0.16, drag.pitch + dy * 0.001));
      go("desk", true);
    };
    canvas.onpointercancel = () => {
      drag = null;
    };
    canvas.onpointerup = (e) => {
      if (!drag) return;
      const moved =
        drag.moved || Math.hypot(e.clientX - drag.x, e.clientY - drag.y) > 10;
      drag = null;
      if (moved) return;
      // 卡片盖在场景上：场景不动，只把「点了卡片外」报给 Flutter 去关键。
      if (inputLocked) {
        send("card:dismiss");
        return;
      }
      if (mode === "draft") return;
      if (!["desk", "cabinet", "letters", "stand", "mirror", "book", "album", "cup", "attic", "profile", "journal"].includes(mode)) {
        go("desk");
        return;
      }
      const ray = new T.Raycaster();
      ray.setFromCamera(
        new T.Vector2(
          (e.clientX / canvas.clientWidth) * 2 - 1,
          1 - (e.clientY / canvas.clientHeight) * 2,
        ),
        camera,
      );
      if (mode === "profile") {
        if (!transition && !ray.intersectObject(idcard, true).length) returnFromFocus();
        return;
      }
      if (mode === "mirror") {
        // 四批分层：点镜面＝换头像；化妆品＝我的状态；拥爱身份证＝编辑资料。
        if (!transition) {
          if (ray.intersectObject(mirror, true).length) {
            send("avatar");
            return;
          }
          if (ray.intersectObjects([idcard], true).length) {
            activate("profile");
            return;
          }
          if (ray.intersectObject(vanity, true).length) {
            activate("state");
            return;
          }
        }
        const rect = mirrorPortrait.getBoundingClientRect();
        if (reflection > 0.72 && Math.hypot(e.clientX - (rect.left + rect.width / 2),
          e.clientY - (rect.top + rect.height / 2)) < rect.width / 2) return;
        go("desk");
        return;
      }
      if (isBookView(mode)) {
        if (transition || bookFlip) return;
        if (bookBounds && e.clientX > bookBounds.left - 14 &&
          e.clientX < bookBounds.right + 14 && e.clientY > bookBounds.top - 14 &&
          e.clientY < bookBounds.bottom + 14) return;
        returnFromFocus();
        return;
      }
      if (mode === "cup") {
        // 茶包切 tab（场景本地），水汽条目区不收起，点别处回桌边。
        if (transition) return;
        if (cfg.lifeFriendId != null && ray.intersectObject(cupMenu, true).length) {
          toggleCupMenu();
          return;
        }
        const bag = ray.intersectObjects(Object.values(teaBags), true)[0];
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
        if (steamBounds && e.clientX > steamBounds.left &&
          e.clientX < steamBounds.right && e.clientY > steamBounds.top &&
          e.clientY < steamBounds.bottom) return;
        returnFromFocus();
        return;
      }
      if (mode === "letters") {
        if (transition) return;
        if (ray.intersectObject(writing, true).length) {
          activate("createFriend");
          return;
        }
        const hit = ray.intersectObjects([letterStack], true)[0];
        for (let node = hit?.object; node; node = node.parent) {
          const picked = Array.from(envelopes.values()).find(
            (entry) => entry.model === node,
          );
          if (picked) {
            chooseLetter(picked);
            return;
          }
        }
        go("desk");
        return;
      }
      if (mode === "journal") {
        if (!transition && !ray.intersectObject(journal, true).length) returnFromFocus();
        return;
      }
      if (mode === "stand") {
        const bookHit = !transition && !exitsOpen && ray.intersectObject(nightstand, true)[0];
        if (bookHit?.object.parent === journal || bookHit?.object.parent === journalCoverDetails) {
          activate("journal");
        } else if (!transition && ray.intersectObject(door, true).length) activate("door");
        else if (exitsOpen) showExits(false);
        else go("desk");
        return;
      }
      if (mode === "attic") {
        if (!transition && ray.intersectObject(telescope, true).length) activate("weave");
        else go("stand");
        return;
      }
      const hit = ray.intersectObjects(room.children.filter((child) => child !== bedroom && child !== attic), true)[0];
      if (!hit) {
        if (mode === "cabinet") go("desk");
        return;
      }
      for (const [key, [obj]] of Object.entries(anchors)) {
        if (key === "window") continue;
        for (let n = hit.object; n; n = n.parent) {
          if (n === obj) {
            activate(key);
            return;
          }
        }
      }
      if (mode === "cabinet") {
        go("desk");
        return;
      }
      if (
        hit.object === outside ||
        hit.object.parent === branch ||
        hit.object.material === trim ||
        hit.object.material === voile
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
      invalidate();
    }
    window.addEventListener("resize", resize);
    window.roomPause = (value) => {
      paused = value;
      if (paused) {
        cancelAnimationFrame(frame);
        frame = 0;
      } else invalidate();
    };
    window.roomOpenCabinet = () => go("cabinet");
    window.roomOpenRouter = () => activate("router");
    window.roomReturn = returnFromFocus;
    window.roomDraft = (action) => {
      if (mode !== "draft") return;
      if (action === "leave") go("letters");
      else if (action === "ready") draft.showPaper();
      else draft.start(action, cfg.still);
      invalidate();
    };
    // 卡片盖在场景上时锁住场景输入：点卡片外只关键，不把书本收回去。
    window.roomInput = (enabled) => {
      inputLocked = !enabled;
      bookPages.inert = inputLocked || bookPages.hidden;
      if (inputLocked) drag = null;
    };
    window.roomCloseLetter = () => go("desk");
    window.roomOpenMemory = (id) => {
      if (!(cfg.letters || []).some((friend) => friend.id === id)) return;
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
    mirrorImage.onload = () => { mirrorImage.hidden = false; };
    mirrorImage.onerror = () => { mirrorImage.hidden = true; };
    window.roomSetAvatar = (source) => {
      if (mirrorImage.dataset.source === source) return;
      mirrorImage.dataset.source = source;
      mirrorImage.hidden = true;
      if (source) mirrorImage.src = source;
      else mirrorImage.removeAttribute("src");
    };
    window.roomRouterChecking = (checking, connected) => {
      routerLED.color.set(checking ? 0xf0bd56 : connected ? 0x54ee83 : 0xeb543f);
      routerInput.setAttribute("aria-description", checking ? cfg.routerPending || ""
        : connected ? cfg.routerConnected || "" : cfg.routerDisconnected || "");
      invalidate();
    };
    function returnFromFocus() {
      if (mode === "journal") {
        if (!transition) go("stand");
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
      go("desk");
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
        if (preferred === null && isBookView(mode)) go("desk");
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
      for (const u of steamUniforms) u.uDim.value = data.night ? 0.35 : 1.0;
      reconcileLetters(data.letters || []);
      configureBook(previous, data);
      journalPage.setAttribute("aria-label", data.journal || "");
      for (const item of journalPage.querySelectorAll("button"))
        item.textContent = data.journalActions?.[item.dataset.entry] || "";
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
      choices.setAttribute("aria-label", data.roomPicker);
      for (const key of Object.keys(destinations))
        destinations[key].textContent = data.rooms[key];
      mirrorInitial.textContent = Array.from(data.nickname || "")[0] || "•";
      mirrorPortrait.setAttribute("aria-label", data.nickname || data.mirror);
      bedsideLight.intensity = data.night ? 3.1 : 0;
      linenShade.emissiveIntensity = data.night ? 0.72 : 0;
      room.traverse((obj) => {
        if (obj.material?.isMeshStandardMaterial)
          obj.material.envMapIntensity = data.night ? 0.12 : 0.46;
      });
      skyRadiance.value = data.night ? 0.13 : 2.65;
      sky.intensity = data.night ? 0.28 : 0.58;
      sky.color.set(data.night ? 0xb2c7e7 : 0xf5f5ed);
      sun.color.set(data.night ? 0xb1caff : 0xffedcd);
      sun.intensity = data.night ? 0.035 : 2.1;
      outside.material.color.set(data.night ? 0x4b6288 : 0xfaf4dd);
      lamp.intensity = data.night ? 4.1 : 0;
      lamp.visible = data.night;
      scene.background = new T.Color(data.night ? 0x25282b : 0xc8ba9e);
      renderer.shadowMap.needsUpdate = true;
      invalidate();
    };
    choices.inert = true;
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
