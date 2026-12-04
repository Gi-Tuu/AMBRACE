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
  const ink = material(0x957659);
  const wood = material(0x633524);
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

  const envelope = envelopeTemplate.clone();
  const foregroundMaterials = new Map();
  const independent = (mat) => {
    if (!foregroundMaterials.has(mat)) foregroundMaterials.set(mat, mat.clone());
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
  }), 0.025, -0.036, -0.013);

  const paper = new T.Group();
  rig.add(paper);
  const folds = [];
  const inkLines = [];
  for (let i = -1; i <= 1; i++) {
    const hinge = new T.Group();
    hinge.position.y = i / 6;
    paper.add(hinge);
    const center = i / 6;
    add(hinge, new T.PlaneGeometry(1, 1 / 3 + 0.0004), pageMaterial, 0, center);
    if (i) folds.push(hinge);
    for (let line = 0; line < 5; line++) {
      const width = line === 4 ? 0.45 : 0.65 + 0.08 * ((line + i + 1) % 3);
      const mark = add(hinge, new T.PlaneGeometry(width, 0.004), ink,
        -0.38 + width / 2, center + 0.103 - line * 0.048, 0.001);
      inkLines.push(mark);
    }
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
  const mix = T.MathUtils.lerp;
  const smooth = (x) => T.MathUtils.smoothstep(x, 0, 1);

  function enter() {
    phase = "writing";
    ready = back = false;
    animation = null;
    lastReport = "";
  }
  function start(action, still) {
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
      const view = JSON.stringify({
        phase, angle, envelopeAngle, turning,
        back: turning ? turn > Math.PI / 2 : back,
        faceWidth: turning ? Number(Math.abs(Math.cos(turn)).toFixed(3)) : 1,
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
  return {rig, enter, start, draw, showPaper() { ready = true; },
    get moving() { return animation !== null; }};
}
