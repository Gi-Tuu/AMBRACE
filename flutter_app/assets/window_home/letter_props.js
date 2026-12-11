/* Solid props for the back of the lifted letter. The camera sees their +Z side. */
function buildLetterBackProps(T, surface, environment) {
  const steel = surface(0xc5c9cb, .27, { metalness: .58, ...sceneFinishes(T, "brushed", .0004), envMap: environment, envMapIntensity: .56 });
  const edge = surface(0xf2efea, .21, { metalness: .37, envMap: environment, envMapIntensity: .5 });
  const handle = surface(0x8f412e, .54);
  const screw = surface(0xbba99b, .26, { metalness: .44, envMap: environment, envMapIntensity: .44 });
  const slot = surface(0x47362a, .64);
  const papers = [0xe3bd82, 0xffe8bd, 0xebc993, 0xc79558, 0xf5dbac]
    .map(color => surface(color, .92, { side: T.DoubleSide, ...sceneFinishes(T, "paper", .0004, true) }));

  function part(group, geometry, material, x = 0, y = 0, z = 0) {
    const mesh = new T.Mesh(geometry, material);
    mesh.position.set(x, y, z);
    group.add(mesh);
    return mesh;
  }

  function shape(points) {
    const path = new T.Shape();
    path.moveTo(...points[0]);
    for (const point of points.slice(1)) path.lineTo(...point);
    path.closePath();
    return path;
  }

  function extrude(group, outline, material, depth, bevel, z) {
    return part(group, new T.ExtrudeGeometry(outline, {
      depth, bevelEnabled: true, bevelSegments: 2, bevelSize: bevel,
      bevelThickness: bevel, curveSegments: 20,
    }), material, 0, 0, z);
  }

  function fingerLoop() {
    const outline = new T.Shape();
    outline.absellipse(-.29, 0, .186, .145, 0, Math.PI * 2, false);
    const opening = new T.Path();
    opening.absellipse(-.30, 0, .124, .087, 0, Math.PI * 2, true);
    outline.holes.push(opening);
    return outline;
  }

  const scissors = new T.Group();
  for (const sign of [-1, 1]) {
    const arm = new T.Group();
    arm.rotation.z = sign * .35;
    arm.position.z = sign * .035;
    scissors.add(arm);
    extrude(arm, shape([[-.28, -.031], [-.11, -.054], [.50, -.039],
      [.61, .012], [.47, .059], [.07, .075], [-.17, .047]]), steel, .041, .009, -.018);
    extrude(arm, shape([[.06, -.038], [.50, -.034], [.61, .009], [.47, .014]]),
      edge, .008, .002, .028);
    extrude(arm, fingerLoop(), handle, .067, .018, -.03);
  }
  const pivot = part(scissors, new T.CylinderGeometry(.049, .056, .058, 20),
    screw, .005, 0, .093);
  pivot.rotation.x = Math.PI / 2;
  part(scissors, new T.BoxGeometry(.049, .008, .005), slot, .005, 0, .124)
    .rotation.z = -.28;
  scissors.rotation.z = .39;
  scissors.rotation.x = .12;

  // Thin, folded triangular panels. Adjacent pieces share their crease vertices.
  function fold(group, points, material) {
    const values = [];
    for (const dz of [-.008, .008]) {
      for (const [x, y, z] of points) values.push(x, y, z + dz);
    }
    const geometry = new T.BufferGeometry();
    geometry.setAttribute("position", new T.Float32BufferAttribute(values, 3));
    geometry.setIndex([
      0, 2, 1, 3, 4, 5,
      0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4, 2, 0, 3, 2, 3, 5,
    ]);
    const flat = geometry.toNonIndexed();
    flat.computeVertexNormals();
    part(group, flat, material);
  }

  const crane = new T.Group();
  const breast = [-.21, -.025, .025], rump = [.20, -.062, .032];
  const ridge = [-.014, .046, .214], keel = [.008, -.147, .017];
  const highWing = [-.32, .42, .16], highCrease = [.13, .23, .135];
  const lowWing = [.28, -.40, .215], lowCrease = [-.13, -.204, .081];
  const neck = [-.36, .145, .182], crown = [-.49, .17, .23];
  const beak = [-.63, .108, .184], throat = [-.41, .102, .159];
  const tail = [.58, .146, .032], tailFold = [.30, .076, .117];
  const panels = [
    [[breast, keel, ridge], 2], [[ridge, keel, rump], 3],
    [[breast, ridge, highWing], 1], [[ridge, rump, highCrease], 0],
    [[ridge, highCrease, highWing], 2], [[ridge, lowWing, rump], 1],
    [[ridge, lowCrease, lowWing], 4], [[breast, lowCrease, ridge], 0],
    [[breast, neck, ridge], 4], [[ridge, neck, throat], 3],
    [[neck, crown, throat], 1], [[crown, beak, throat], 0],
    [[ridge, tailFold, rump], 3], [[rump, tailFold, tail], 2],
  ];
  for (const [points, material] of panels) fold(crane, points, papers[material]);
  crane.rotation.z = -.17;

  function centered(object) {
    const root = new T.Group();
    const bounds = new T.Box3().setFromObject(object, true);
    const center = bounds.getCenter(new T.Vector3());
    const size = bounds.getSize(new T.Vector3());
    object.position.set(-center.x, -center.y, .016 - bounds.min.z);
    root.add(object);
    return { root, size };
  }
  return { scissors: centered(scissors), crane: centered(crane) };
}
