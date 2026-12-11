// Machined wheels shared by the cabinet movement and the close-up scroll.
function buildSettingsCog(T, radius, teeth, depth, metal, boss, pin) {
  const wheel = new T.Group();
  wheel.name = "settings-cog-" + teeth;
  const rim = new T.Shape();
  const pitch = 2 * Math.PI / teeth;
  for (let i = 0; i < teeth; i++) {
    for (const [fraction, height] of [[-.5,.86],[-.34,.86],[-.24,.94],[-.14,1.09],[.13,1.09],[.24,.94],[.34,.86]]) {
      const a = (i + fraction) * pitch;
      const x = Math.cos(a)*radius*height, y = Math.sin(a)*radius*height;
      if (!rim.curves.length && i === 0 && fraction === -.5) rim.moveTo(x,y);
      else rim.lineTo(x,y);
    }
  }
  rim.closePath();
  const spokes = teeth >= 12 ? 5 : 4;
  for (let i = 0; i < spokes; i++) {
    const a = i * 2*Math.PI / spokes;
    const hole = new T.Path();
    hole.absellipse(radius*.53*Math.cos(a),radius*.53*Math.sin(a),
      radius*.195,radius*.248,0,Math.PI*2,true,a);
    rim.holes.push(hole);
  }
  const face = new T.Mesh(new T.ExtrudeGeometry(rim,{depth,bevelEnabled:true,
    bevelSize:radius*.017,bevelThickness:depth*.09,bevelSegments:2,curveSegments:8}),metal);
  face.position.z = -depth/2;
  wheel.add(face);
  function hub(r,h,z,m) {
    const part = new T.Mesh(new T.CylinderGeometry(r,r,h,32),m);
    part.rotation.x = Math.PI/2; part.position.z=z; wheel.add(part);
  }
  hub(radius*.28,depth*.53,depth*.62,boss);
  hub(radius*.135,depth*.30,depth*.98,pin);
  const slot = new T.Mesh(new T.BoxGeometry(radius*.155,radius*.028,depth*.025),boss);
  slot.position.z=depth*1.14;slot.rotation.z=.43;wheel.add(slot);
  return wheel;
}

// Envelope-local axes are width (X), height (Y), and paper layers (Z).
function buildLetterEnvelope(T, roundedFace, paper, sealMaterials) {
  const envelope = new T.Group();
  const interior = paper.clone();
  interior.color.multiplyScalar(0.67);

  function profile(points) {
    return new T.Shape(points.map(([x, y]) => new T.Vector2(x, y)));
  }
  function layer(parent, shape, material, z, depth, radius) {
    const geometry = new T.ExtrudeGeometry(shape, {
      depth, bevelEnabled: true, bevelSize: radius, bevelThickness: radius,
      bevelSegments: 2, curveSegments: 5,
    });
    const mesh = new T.Mesh(geometry, material);
    mesh.position.z = z;
    parent.add(mesh);
    return mesh;
  }

  layer(envelope, roundedFace(1, 0.62, 0.017), paper, 0, 0.011, 0.002);
  layer(envelope, roundedFace(0.968, 0.594, 0.014), interior, 0.012, 0.002, 0.001);
  // A continuous U-shaped seam joins the backing to the front, leaving the top open.
  layer(envelope, profile([
    [-0.492, 0.280], [-0.492, -0.294], [-0.480, -0.306], [0.480, -0.306],
    [0.492, -0.294], [0.492, 0.280], [0.469, 0.270],
    [0.469, -0.281], [-0.469, -0.281], [-0.469, 0.270],
  ]), interior, 0.014, 0.029, 0.002);
  layer(envelope, profile([
    [-0.489, -0.290], [-0.477, -0.303], [0.477, -0.303], [0.489, -0.290],
    [0.489, 0.276], [0.347, 0.216], [0.122, 0.138], [0, 0.126],
    [-0.122, 0.138], [-0.347, 0.216], [-0.489, 0.276],
  ]), paper, 0.043, 0.007, 0.0025);
  // Fold bridge joins the flap hinge to the front pocket so the two sheets no
  // longer read as separate pieces with a stitched gap between them.
  layer(envelope, profile([
    [-0.487, 0.264], [0.487, 0.264], [0.487, 0.282], [-0.487, 0.282],
  ]), paper, 0.048, 0.006, 0.001);

  const flap = new T.Group();
  flap.name = "envelope-flap";
  flap.position.set(0, 0.280, 0.054);
  flap.rotation.x = Math.PI;
  envelope.add(flap);
  layer(flap, profile([
    [-0.490, 0], [0.490, 0], [0.462, 0.030], [0.047, 0.311],
    [0, 0.330], [-0.047, 0.311], [-0.462, 0.030],
  ]), paper, -0.004, 0.008, 0.002);

  const sealGeometry = new T.CylinderGeometry(0.075, 0.081, 0.019, 32);
  const vertices = sealGeometry.attributes.position;
  for (let i = 0; i < vertices.count; i++) {
    const x = vertices.getX(i), z = vertices.getZ(i);
    const a = Math.atan2(z, x);
    const ripple = 1 + 0.036 * Math.sin(3 * a) + 0.025 * Math.cos(5 * a);
    vertices.setXYZ(i, x * ripple, vertices.getY(i), z * ripple);
  }
  sealGeometry.computeVertexNormals();
  const seal = new T.Mesh(sealGeometry, sealMaterials);
  seal.name = "envelope-wax";
  seal.rotation.x = -Math.PI / 2;
  seal.position.set(0, 0.308, -0.014);
  flap.add(seal);
  return envelope;
}

// A letter is composed in the foreground scene with the same camera as other lifted objects.
function buildRoomDraft(T, foreground, envelopeTemplate, parchment, contactMap, report) {
  const rig = new T.Group();
  rig.visible = false;
  foreground.add(rig);

  const material = (color, options = {}) => new T.MeshStandardMaterial({
    color, roughness: 0.88, side: T.DoubleSide, ...options,
  });
  const pageMaterial = material(0xfff5dd, {map: parchment, roughness: 1, metalness: 0, side: T.DoubleSide});
  const paperEdge = material(0xb9a27d, sceneFinishes(T, "paper", .0005, true));
  const pageFaces = [paperEdge, paperEdge, paperEdge, paperEdge, pageMaterial, pageMaterial];
  const ink = material(0x957659);
  const wood = material(0x633524, sceneFinishes(T, "wood", .0012, true));
  const brass = material(0xa67434, {metalness: 0.34, roughness: 0.43});
  function add(parent, geometry, mat, x = 0, y = 0, z = 0) {
    const mesh = new T.Mesh(geometry, mat);
    mesh.position.set(x, y, z);
    parent.add(mesh);
    return mesh;
  }
  function disk(parent, mat, radius, depth, y, z, top = radius) {
    const mesh = add(parent, new T.CylinderGeometry(top, radius, depth, 32), mat, 0, y, z);
    mesh.rotation.x = Math.PI / 2;
    return mesh;
  }

  // Project soft contact shadows onto the actual receiving surfaces.
  const sheetToLocal = { value: new T.Matrix4() };
  const tapeToLocal = { value: new T.Matrix4() };
  const shadowLevels = { value: new T.Vector2() };
  function receiveLayerShadows(mat, tapeCastsShadow) {
    mat.customProgramCacheKey = () => tapeCastsShadow ? "draft-envelope" : "draft-cassette";
    mat.onBeforeCompile = (shader) => {
      shader.uniforms.sheetToLocal = sheetToLocal;
      shader.uniforms.tapeToLocal = tapeToLocal;
      shader.uniforms.shadowLevels = shadowLevels;
      shader.vertexShader = "varying vec3 draftPosition;\n" + shader.vertexShader.replace(
        "#include <project_vertex>",
        "#include <project_vertex>\ndraftPosition = (modelMatrix * vec4(transformed, 1.0)).xyz;",
      );
      shader.fragmentShader = `
        varying vec3 draftPosition;
        uniform mat4 sheetToLocal;
        uniform mat4 tapeToLocal;
        uniform vec2 shadowLevels;
        float layerShadow(mat4 toLocal, vec2 halfSize, float softness) {
          vec3 point = (toLocal * vec4(draftPosition, 1.0)).xyz;
          vec3 lightRay = mat3(toLocal) * vec3(-0.45, 0.34, 1.0);
          float rise = max(0.0, -point.z / max(0.01, lightRay.z));
          vec2 edge = abs(point.xy + lightRay.xy * rise) - halfSize;
          float distanceToEdge = length(max(edge, vec2(0.0))) + min(max(edge.x, edge.y), 0.0);
          return 1.0 - smoothstep(-softness * 0.28, softness, distanceToEdge);
        }
      ` + shader.fragmentShader.replace("#include <opaque_fragment>", `
        float paperShade = layerShadow(sheetToLocal, vec2(0.5), 0.018) * shadowLevels.x;
        float tapeShade = ${tapeCastsShadow
          ? "layerShadow(tapeToLocal, vec2(0.49, 0.34), 0.042) * shadowLevels.y"
          : "0.0"};
        outgoingLight *= 1.0 - max(paperShade, tapeShade);
        #include <opaque_fragment>
      `);
    };
  }

  const envelope = envelopeTemplate.clone();
  const foregroundMaterials = new Map();
  const independent = (mat) => {
    if (!foregroundMaterials.has(mat)) {
      const copy = mat.clone();
      receiveLayerShadows(copy, true);
      foregroundMaterials.set(mat, copy);
    }
    return foregroundMaterials.get(mat);
  };
  envelope.traverse((object) => {
    if (!object.isMesh) return;
    const mat = object.material;
    object.material = Array.isArray(mat) ? mat.map(independent) : independent(mat);
    object.castShadow = object.receiveShadow = false;
  });
  const flap = envelope.getObjectByName("envelope-flap");
  const imprint = envelope.getObjectByName("envelope-wax");
  rig.add(envelope);
  add(envelope, new T.PlaneGeometry(1.21, 0.83), new T.MeshBasicMaterial({
    map: contactMap, transparent: true, opacity: 0.74, depthWrite: false,
  }), 0.025, -0.036, -0.013).userData.passPointer = true;

  const paper = new T.Group();
  rig.add(paper);
  const folds = [];
  const inkLines = [];
  for (let i = -1; i <= 1; i++) {
    const hinge = new T.Group();
    hinge.position.y = i / 6;
    paper.add(hinge);
    const center = i / 6;
    add(hinge, new T.BoxGeometry(1, 1 / 3 + 0.0004, 0.0036), pageFaces, 0, center);
    if (i) folds.push(hinge);
    for (let line = 0; line < 5; line++) {
      const width = line === 4 ? 0.45 : 0.65 + 0.08 * ((line + i + 1) % 3);
      const mark = add(hinge, new T.PlaneGeometry(width, 0.004), ink,
        -0.38 + width / 2, center + 0.103 - line * 0.048, 0.0021);
      inkLines.push(mark);
    }
  }

  const cassette = new T.Group();
  rig.add(cassette);
  const casePlastic = material(0x161719, { roughness: 0.58, ...sceneFinishes(T, "plastic", .0012, true) });
  const rimPlastic = material(0x292a2d, { roughness: 0.63, ...sceneFinishes(T, "plastic", .0012) });
  const windowPlastic = material(0x101113);
  const magneticTape = material(0x43291d);
  const spoolPlastic = material(0xd0c6ad, { roughness: 0.72 });
  // The paper UI sits in a separate Flutter layer above this canvas. Keep every
  // cassette front part explicitly opaque and in front of the rim: the cassette
  // is tilted in X/Y, so the old 0.017 z gap let the label's lower edge fall
  // behind the front face and reveal the paper line underneath.
  const labelPaper = material(0xe6cd9f, {
    ...sceneFinishes(T, "paper", .0009, true),
    transparent: false, opacity: 1, depthTest: true, depthWrite: true,
  });
  const shell = new T.Shape();
  shell.moveTo(-0.46, -0.32);
  shell.lineTo(0.46, -0.32);
  shell.quadraticCurveTo(0.49, -0.32, 0.49, -0.29);
  shell.lineTo(0.49, 0.29);
  shell.quadraticCurveTo(0.49, 0.32, 0.46, 0.32);
  shell.lineTo(-0.46, 0.32);
  shell.quadraticCurveTo(-0.49, 0.32, -0.49, 0.29);
  shell.lineTo(-0.49, -0.29);
  shell.quadraticCurveTo(-0.49, -0.32, -0.46, -0.32);
  const heightScale = 1.07;
  const casing = add(cassette, new T.ExtrudeGeometry(shell, {
    depth: 0.057, bevelSize: 0.009, bevelThickness: 0.009,
    bevelSegments: 2, curveSegments: 5,
  }), casePlastic, 0, 0, -0.035);
  casing.renderOrder = 1;
  const face = add(cassette, new T.ShapeGeometry(shell, 5), rimPlastic, 0, 0, 0.042);
  face.renderOrder = 2;
  casing.scale.y = face.scale.y = heightScale;
  const label = add(cassette, new T.BoxGeometry(0.90, 0.457, 0.006),
    labelPaper, 0, 0.059, 0.115);
  label.renderOrder = 4;
  const window = add(cassette, new T.BoxGeometry(0.62, 0.119, 0.008),
    windowPlastic, 0, -0.229, 0.115);
  window.renderOrder = 5;
  const tapeStrip = add(cassette, new T.BoxGeometry(0.39, 0.022, 0.002),
    magneticTape, 0, -0.242, 0.123);
  tapeStrip.renderOrder = 6;
  for (const side of [-1, 1]) {
    const reelX = side * 0.181;
    const reel = disk(cassette, magneticTape, side > 0 ? 0.051 : 0.044,
      0.009, -0.229, 0.123);
    reel.renderOrder = 7;
    reel.position.x = reelX;
    const flange = add(cassette, new T.RingGeometry(0.020, 0.039, 32),
      spoolPlastic, reelX, -0.229, 0.132);
    flange.renderOrder = 8;
    flange.rotation.z = side * 0.27;
    for (let i = 0; i < 6; i++) {
      const angle = side * 0.27 + i * Math.PI / 3;
      const tooth = add(cassette, new T.BoxGeometry(0.012, 0.008, 0.005), spoolPlastic,
        reelX + 0.019 * Math.cos(angle), -0.229 + 0.019 * Math.sin(angle), 0.134);
      tooth.renderOrder = 9;
      tooth.rotation.z = angle;
    }
    for (const y of [-0.276, 0.275]) {
      const screw = disk(cassette, brass, 0.012, 0.006, y * heightScale, 0.122);
      screw.renderOrder = 7;
      screw.position.x = side * 0.446;
    }
  }

  for (const mat of [casePlastic, rimPlastic, windowPlastic, magneticTape, spoolPlastic, labelPaper]) {
    receiveLayerShadows(mat, false);
  }

  const press = new T.Group();
  rig.add(press);
  disk(press, brass, 0.108, 0.034, 0, 0.048, 0.11);
  disk(press, brass, 0.081, 0.038, 0, 0.082, 0.078);
  disk(press, wood, 0.052, 0.104, 0, 0.137, 0.067);
  const knob = add(press, new T.SphereGeometry(0.075, 24, 16), wood, 0, 0, 0.209);
  knob.scale.set(1, 1, 0.66);

  let phase = "writing", animation = null, lastReport = "";
  let ready = false, back = false;
  let tapeOpen = false, tapeTurn = null;
  const mix = T.MathUtils.lerp;
  const smooth = (x) => T.MathUtils.smoothstep(x, 0, 1);

  function enter() {
    phase = "writing";
    ready = back = tapeOpen = false;
    animation = tapeTurn = null;
    lastReport = "";
  }
  function start(action, still) {
    if (action === "tape-open" || action === "tape-close") {
      const open = action === "tape-open";
      if (phase !== "writing" || animation || tapeTurn !== null || tapeOpen === open) return;
      tapeOpen = open;
      tapeTurn = still ? null : performance.now();
      return;
    }
    if (tapeOpen || tapeTurn !== null) return;
    const next = {
      flip: ["writing", "writing", 450],
      pack: ["writing", "review", 770],
      extract: ["review", "writing", 650],
      stamp: ["review", "sealed", 690],
      reopen: ["sealed", "review", 400],
    }[action];
    if (!next || animation || phase !== next[0]) return;
    animation = {action, end: next[1], started: performance.now(), ms: still ? 1 : next[2]};
  }

  function poseCassette(w, h, cx, cy, width, lift, restZ) {
    const unit = 2 / h;
    cassette.scale.setScalar(width * unit);
    cassette.position.set((cx - w / 2) * unit, (h / 2 - cy) * unit,
      mix(restZ, 0.39, lift));
    cassette.rotation.set(-0.15 * (1 - lift), -0.045 * (1 - lift),
      0.065 * (1 - lift), "ZYX");
    cassette.updateMatrix();
  }

  function drawEditCassette(w, h, pose, layer) {
    if (cassette.parent !== foreground) {
      foreground.add(cassette);
      cassette.traverse((node) => node.layers.set(layer));
    }
    cassette.visible = true;
    shadowLevels.value.set(0, 0);
    poseCassette(w, h, pose[0], pose[1], pose[2], pose[3], 0.10);
  }

  function releaseEditCassette() {
    rig.add(cassette);
    cassette.traverse((node) => node.layers.set(0));
    cassette.visible = false;
  }

  function draw(w, h, now, settled) {
    rig.visible = true;
    const m = animation;
    const t = m ? Math.min(1, (now - m.started) / m.ms) : 1;
    if (m && t === 1) {
      phase = m.end;
      if (m.action === "flip") back = !back;
      animation = null;
    }
    const action = m?.action;
    const turning = action === "flip" && t < 1;
    const turn = Math.PI * (turning ? (back ? 1 - smooth(t) : smooth(t)) : Number(back));
    const pack = action === "pack" ? smooth(t)
      : action === "extract" ? 1 - smooth(t) : phase === "writing" ? 0 : 1;
    const close = action === "stamp" ? smooth(t / 0.47)
      : action === "reopen" ? 1 - smooth(t) : phase === "sealed" ? 1 : 0;
    const waxSet = action === "stamp" ? t >= 0.77
      : action === "reopen" ? false : phase === "sealed";
    const depth = action === "stamp" ? smooth((t - 0.46) / 0.31) : 0;
    const pw = Math.min(w * 0.71, h * 0.9, 475);
    const ph = Math.min(h * 0.81, pw * 1.75);
    const px = w * 0.44, py = h * 0.51;
    const ew = mix(pw * 1.03, Math.min(w * 0.84, h * 1.03, 540), pack);
    const ex = mix(px + pw * 0.245, w * 0.5, pack);
    const ey = mix(h * 0.61, h * 0.60, pack);
    const angle = 0.076;
    const unit = 2 / h;
    const x = (pixel) => (pixel - w / 2) * unit;
    const y = (pixel) => (h / 2 - pixel) * unit;
    const envelopeAngle = mix(-0.10, 0, pack);
    envelope.scale.setScalar(ew * unit);
    envelope.position.set(x(ex), y(ey), 0);
    // Keep the review face square in plan, with a small tilt to show the paper rim.
    envelope.rotation.set(0.13, mix(-0.14, 0, pack), -envelopeAngle);
    flap.rotation.x = Math.PI * close;
    imprint.visible = waxSet;

    // Fold both ends before sliding the sheet behind the envelope's front pocket.
    const fold = smooth(pack / 0.60);
    const insertion = smooth((pack - 0.28) / 0.72);
    const foldedX = mix(px, ex, insertion);
    const foldedY = mix(py, ey - ew * 0.49, smooth(pack / 0.55));
    paper.position.set(x(foldedX), y(mix(foldedY, ey - ew * 0.115, insertion)),
      mix(0.18, ew * unit * 0.024 + Math.sin(0.13) * ew * unit * 0.115, smooth((pack - 0.55) / 0.45)));
    paper.rotation.set(0.13 * insertion, pack > 0 ? 0 : turn, -mix(angle, 0, pack), "ZYX");
    paper.scale.set(mix(pw, ew * 0.83, pack) * unit,
      mix(ph, ew * 0.68, pack) * unit, 1);
    folds[0].rotation.x = -Math.PI * 0.98 * fold;
    folds[1].rotation.x = Math.PI * 0.98 * fold;
    paper.visible = ready && close < 0.99;
    let tapeLift = Number(tapeOpen);
    if (tapeTurn !== null) {
      const progress = Math.min(1, (now - tapeTurn) / 280);
      tapeLift = tapeOpen ? smooth(progress) : 1 - smooth(progress);
      if (progress === 1) tapeTurn = null;
    }
    const restTapeWidth = Math.min(pw * 0.48, w * 0.34);
    const restTapeY = ey + ew * 0.32;
    const paperRightAt = (screenY) =>
      px + (pw / 2 - (screenY - py) * Math.sin(angle)) / Math.cos(angle);
    const restTapeX = Math.min(w * 0.977 - restTapeWidth / 2,
      paperRightAt(restTapeY) + restTapeWidth * 0.085);
    const tapeWidth = mix(restTapeWidth, Math.min(w * 0.88, h * 1.13, 520), tapeLift);
    const tapeX = mix(restTapeX, w * 0.50, tapeLift);
    const tapeY = mix(restTapeY, h * 0.50, tapeLift);
    const tapeAngle = mix(-0.065, 0, tapeLift);
    cassette.visible = phase === "writing" && pack === 0;
    // At rest the entire cassette stays behind the unfolded sheet and above the envelope.
    const restTapeZ = Math.min(0.171 - restTapeWidth * unit * 0.148, 0.069 + ew * unit * 0.12);
    poseCassette(w, h, tapeX, tapeY, tapeWidth, tapeLift, restTapeZ);
    paper.updateMatrix();
    sheetToLocal.value.copy(paper.matrix).invert();
    tapeToLocal.value.copy(cassette.matrix).invert();
    const contact = ready && phase === "writing" && !animation ? 1 - tapeLift : 0;
    shadowLevels.value.set(0.43 * contact, 0.52 * contact);
    for (const mark of inkLines) mark.visible = pack > 0;
    const stampY = ey - ew * 0.58;
    press.position.set(x(ex), y(mix(stampY, ey + ew * 0.012, depth)),
      ew * unit * mix(0.27, 0.055, depth));
    press.scale.setScalar(ew * unit * mix(1, 0.78, depth));
    press.rotation.x = mix(-0.69, 0, depth);
    press.visible = (phase === "review" || action === "stamp") &&
      !(action === "stamp" && t > 0.88);

    if ((phase === "writing" && (!animation || turning)) || (settled && !animation)) {
      const rect = (cx, cy, width, height) =>
        [(cx - width / 2) / w, (cy - height / 2) / h, width / w, height / h];
      // Only the exposed half of the cassette should respond to a tap.
      const tapeHitHeight = Math.max(44, restTapeWidth * 0.46);
      const tapeLabelY = restTapeY - restTapeWidth * 0.059;
      const tapeHitLeft = paperRightAt(tapeLabelY - tapeHitHeight / 2) + 3;
      const tapeHitRight = restTapeX + restTapeWidth * 0.48;
      const view = JSON.stringify({
        phase, angle, envelopeAngle, turning,
        back: turning ? turn > Math.PI / 2 : back,
        faceWidth: turning ? Number(Math.abs(Math.cos(turn)).toFixed(3)) : 1,
        tape: cassette.visible && !tapeOpen && tapeTurn === null
          ? rect((tapeHitLeft + tapeHitRight) / 2, tapeLabelY,
            Math.max(0, tapeHitRight - tapeHitLeft), tapeHitHeight) : null,
        tapeAngle,
        tapeMoving: tapeTurn !== null,
        tapePanel: tapeOpen && tapeTurn === null
          ? rect(tapeX, tapeY - tapeWidth * 0.059, tapeWidth * 0.88, tapeWidth * 0.44) : null,
        sheet: rect(px, py, pw, ph),
        envelope: rect(ex, ey, ew, ew * 0.62),
        extract: rect(ex, ey - ew * 0.245, ew * 0.81, Math.max(44, ew * 0.13)),
        seal: rect(ex, stampY, Math.max(66, ew * 0.29), Math.max(55, ew * 0.29)),
      });
      if (lastReport !== view) {
        lastReport = view;
        report("draft:view:" + view);
      }
    }
  }
  // ===== 系统卷轴：独立 3D 建模，与交友信纸完全隔离 =====
  // 齿轮/横杆/卷在杆上的布都用 mesh 建；滑动让布绕杆转、齿轮按咬合比反转。
  const scroll = new T.Group();
  scroll.visible = false;
  const clothMat = material(0xe6d5af, {map: parchment, roughness: 1});
  const clothShade = material(0xc7ab7f, {roughness: 1});
  const scrollWood = material(0x53381f, {roughness: 0.72, ...sceneFinishes(T, "wood", .0012, true)});
  const scrollBrass = material(0xbb965b, {metalness: .64, roughness: .37, ...sceneFinishes(T,"brushed",.0006)});
  const scrollDark = material(0x6e4a24, {metalness: 0.3, roughness: 0.5});
  function scrollGear(parent, x, y, radius, teeth, z) {
    const wheel = buildSettingsCog(T,radius,teeth,radius*.30,scrollBrass,scrollDark,scrollBrass);
    wheel.position.set(x,y,z); parent.add(wheel);
    return wheel;
  }
  const scrollRig = new T.Group();
  scroll.add(scrollRig);
  // 杆加长贯穿全部齿轮；三枚齿轮都在杆上，布卷在中间、与齿轮互不重叠。
  const scrollAxis = add(scrollRig,
    new T.CylinderGeometry(0.013, 0.013, 2.0, 20), scrollWood, 0, 0, 0);
  scrollAxis.rotation.z = Math.PI / 2;
  // 大齿轮在杆左段；咬合小齿轮挪到它的左上角（中心距=半径和，真咬合）；
  // 末端小齿轮在杆右端，三枚都落在杆上，不再悬空或卡进布卷。
  const scrollGearBig = scrollGear(scrollRig, -0.72, 0, 0.115, 12, 0.014);
  const scrollGearSmall = scrollGear(scrollRig, -0.871, 0.118, 0.0767, 8, 0.014);
  const scrollGearEnd = scrollGear(scrollRig, 0.85, 0, 0.070, 8, 0.014);
  // Turned wooden collars and thrust washers support the cloth on the spindle.
  for (const side of [-1,1]) {
    for (const [x,r,h,m] of [[.606,.086,.030,scrollWood],[.633,.068,.026,scrollBrass],[.657,.047,.021,scrollWood],[.962,.035,.037,scrollBrass]]) {
      const collar = add(scrollRig,new T.CylinderGeometry(r,r,h,32),m,side*x,0,0);
      collar.rotation.z = Math.PI/2;
    }
  }
  // 布卷在杆中段（避开两端齿轮），圆柱轴向长度=垂布宽度，宽度一致。
  const scrollRoll = add(scrollRig,
    new T.CylinderGeometry(0.15, 0.15, 1.18, 32), clothMat, 0, 0, 0);
  scrollRoll.rotation.z = Math.PI / 2;
  // 垂布固定为屏幕内的可视窗，列表在窗内滚动；不再无限加长导致溢出屏幕。
  const hang = 1.95;
  // A spiral on each cut end shows the sheet wound around its wooden core.
  for (const side of [-1,1]) {
    const pts=[];
    for (let i=0;i<=96;i++) {
      const t=i/96,a=t*Math.PI*6,r=.043+.102*t;
      pts.push(new T.Vector3(r*Math.cos(a),side*.591,r*Math.sin(a)));
    }
    const edge = new T.Mesh(new T.TubeGeometry(new T.CatmullRomCurve3(pts),96,.0018,5,false),clothShade);
    scrollRoll.add(edge);
  }
  const scrollCloth = add(scrollRig,
    new T.PlaneGeometry(1.18, 1.0, 1, 10), clothMat, 0, -(0.15 + hang / 2), 0.006);
  scrollCloth.scale.y = hang;
  const scrollHem = add(scrollRig,
    new T.BoxGeometry(1.18, 0.014, 0.008), clothShade, 0, -(0.15 + hang), 0.007);

  // The two working wheels lift clear first. The axle then telescopes out of the large wheel.
  const spindle = new T.Group();
  for (const piece of [...scrollRig.children]) {
    if (piece !== scrollGearBig && piece !== scrollGearSmall) spindle.add(piece);
  }
  scrollRig.add(spindle);
  let lastScrollView = "";
  function drawScroll(w, h, pose, layer, open, flight, originAngle, startPhase) {
    if (scroll.parent !== foreground) {
      foreground.add(scroll);
      scroll.traverse((node) => node.layers.set(layer));
    }
    scroll.visible = true;
    const [cx, cy, width, roll] = pose;
    const unit = 2 / h;
    const scale = (width * unit) / 1.8;
    scroll.scale.setScalar(scale);
    scroll.position.set((cx - w / 2) * unit, (h / 2 - cy) * unit, 0.12);
    const extension = T.MathUtils.smoothstep(flight,.10,.94);
    spindle.visible = extension > .001;
    spindle.scale.x = Math.max(.001,extension);
    spindle.position.x = -.72*(1-extension);
    const bearing = T.MathUtils.lerp(originAngle,Math.atan2(.118,-.151),flight);
    const separation = Math.hypot(.151,.118);
    scrollGearSmall.position.set(-.72+separation*Math.cos(bearing),separation*Math.sin(bearing),.014);
    const r = Math.max(0, Math.min(1, roll));
    const rollR = 0.86 + 0.20 * r;
    scrollRoll.scale.set(rollR, 1, rollR);
    open *= pose[4] ?? 1;
    const length = hang * open;
    scrollCloth.scale.y = Math.max(.001,length);
    // 垂布顶缘始终贴着卷布底缘，随卷动量同步移动：看起来是同一块布卷下来。
    const rollBottom = 0.15 * rollR;
    scrollCloth.position.y = -(rollBottom + length / 2);
    scrollHem.position.y = -(rollBottom + length);
    const spin = (r - 1) * Math.PI * 8 - (1-open)*Math.PI*3;
    scrollRoll.rotation.order = "ZXY";
    scrollRoll.rotation.y = -spin;
    scrollGearBig.rotation.z = spin + (1-flight)*(startPhase+3*Math.PI-(r-1)*Math.PI*8);
    scrollGearSmall.rotation.z = -scrollGearBig.rotation.z * 1.5 + .431;
    scrollGearEnd.rotation.z = spin;
    const px = width / 1.8;
    const view = JSON.stringify({
      left: cx - 0.59 * px,
      top: cy + 0.15 * rollR * px,
      width: 1.18 * px,
      height: open > .02 ? length * px : 0,
    });
    if (view !== lastScrollView) {
      lastScrollView = view;
      report("scroll:view:" + view);
    }
  }
  function releaseScroll() {
    scroll.visible = false;
    lastScrollView = "";
    report("scroll:view:" + JSON.stringify({left:0,top:0,width:0,height:0}));
  }
  // ===== 编辑好友的 3D 纸：与交友同一套 pageFaces 材质，独立 group =====
  // 单片整纸：三段拼接会在段间露出 paperEdge 侧面，形成横穿文字的白线。
  // 外层 editPaper 只管定位与入场透视，内层 editPaperFace 只管翻面；
  // 两者独立叠加，不能把 flip 与入场 rotateY 相加（背面朝向会错乱）。
  const editPaper = new T.Group();
  editPaper.visible = false;
  const editPaperFace = new T.Group();
  editPaper.add(editPaperFace);
  add(editPaperFace, new T.BoxGeometry(1, 1, 0.0036), pageFaces, 0, 0, 0);
  let lastEditPaperView = "";
  function drawEditPaper(w, h, pose, layer) {
    if (editPaper.parent !== foreground) {
      foreground.add(editPaper);
      editPaper.traverse((node) => node.layers.set(layer));
    }
    editPaper.visible = true;
    const [cx, cy, width, height, back, turn, formT] = pose;
    const unit = 2 / h;
    const pxW = width * unit;
    const pxH = (Number.isFinite(height) ? height : width * 1.28) * unit;
    // (cx, cy) 已是 Flutter 纸面中心经过同一个 rotateZ＋缩放后的位置：
    // friend_letter_actions 按纸面左右留白（左 6%、右 14%）算好再传来，这里直接放。
    editPaper.position.set((cx - w / 2) * unit, (h / 2 - cy) * unit, 0.10);
    // 3D 与 Flutter 文字共用同一组数字：倾角 EDIT_ANGLE、入场缩放 k/ky、
    // 翻面压缩 |cos(flip)|，两边算出来才对得齐。正交相机没有透视，
    // 入场只做等比缩放，不用多轴旋转。
    const EDIT_ANGLE = 0.076;
    const ft = Number.isFinite(formT) ? formT : 1;
    const flip = Number.isFinite(turn) ? turn : (back ? Math.PI : 0);
    // 倾斜方向：Flutter 的 y 轴朝下，rotateZ(+a) 在屏幕上是顺时针；Three.js 的
    // y 轴朝上，Rz(+a) 是逆时针。再绕 Y 轴转 π 把纸左右镜像一次，倾斜方向随之
    // 反过来，与 Flutter 一致（纸两面同材质，镜像看不出来）。
    editPaper.rotation.set(0, Math.PI, EDIT_ANGLE);
    const k = 0.28 + 0.72 * ft, ky = 0.20 + 0.80 * ft;
    editPaper.scale.set(pxW * k, pxH * ky, 1);
    editPaperFace.rotation.y = flip;
    const view = JSON.stringify({
      left: cx - width / 2,
      top: cy - pxH / unit / 2,
      width: width,
      height: pxH / unit,
      angle: EDIT_ANGLE,
      faceWidth: Number(Math.abs(Math.cos(flip)).toFixed(3)),
      back: !!back,
    });
    if (view !== lastEditPaperView) {
      lastEditPaperView = view;
      report("editpaper:view:" + view);
    }
  }
  function releaseEditPaper() {
    editPaper.visible = false;
    lastEditPaperView = "";
  }
  function pick(camera, x, y, canvas) {
    if (animation || tapeTurn !== null || !ready || !rig.visible) return;
    const ray = new T.Raycaster();
    ray.setFromCamera({x: 2*x-1, y: 1-2*y}, camera);
    const roots=[press,paper,cassette,envelope],rect=canvas.getBoundingClientRect();
    const hit=housePick.nearby(ray,roots,canvas,camera,rect.left+x*rect.width,rect.top+y*rect.height,
      h=>roots.find(o=>housePick.belongs(h.object,o)));
    const on = root => housePick.belongs(hit?.object, root);
    let action;
    if (phase === "writing" && !tapeOpen) {
      if (on(cassette)) action = "tape";
      else if (on(envelope)) action = "pack";
      else if (!hit) action = "blank";
    } else if (phase === "review") {
      if (on(press)) action = "stamp";
      else if (on(paper)) action = "extract";
    } else if (tapeOpen && !on(cassette)) action = "close-tape";
    if (action) report("draft:pick:" + action);
  }
  return {rig, enter, start, draw, pick, drawEditCassette, releaseEditCassette,
    get cassette() { return cassette; },
    drawScroll, releaseScroll, drawEditPaper, releaseEditPaper,
    showPaper() { ready = true; },
    get moving() { return animation !== null || tapeTurn !== null; }};
}
