// The mattress centre is the local origin; +Z points towards the footboard.
function createBedTextiles(T, width, length, top, sheet, cover) {
  const bed = new T.Group();
  bed.name = "bed-textiles";
  function mesh(geometry, material, x, y, z) {
    const piece = new T.Mesh(geometry, material);
    piece.castShadow = piece.receiveShadow = true;
    piece.position.set(x, y, z);
    bed.add(piece);
    return piece;
  }
  const signedPower = (value, power) => Math.sign(value) * Math.abs(value) ** power;
  const thickness = length * .091;
  const mattress = new T.BoxGeometry(width, thickness, length, 16, 6, 18);
  const corners = mattress.attributes.position;
  // Project the box surface onto a rounded rectangular core (straight sleeping surface).
  const radius = thickness * .30;
  for (let i = 0; i < corners.count; i++) {
    const pos = new T.Vector3().fromBufferAttribute(corners, i);
    const centre = new T.Vector3(...[width, thickness, length].map((size, axis) =>
      T.MathUtils.clamp(pos.getComponent(axis), -size / 2 + radius, size / 2 - radius)));
    pos.sub(centre).normalize().multiplyScalar(radius).add(centre);
    corners.setXYZ(i, pos.x, pos.y, pos.z);
  }
  mattress.computeVertexNormals();
  mesh(mattress, sheet, 0, top - thickness / 2, 0);

  // Continue the same fabric surface over the sides and foot. The folded cuff
  // uses the same points as the quilt, so its edges stay in contact with it.
  function quiltPoint(u, v) {
    const a = Math.abs(u);
    const side = Math.max(0, (a - .83) / .17), foot = Math.max(0, (v - .88) / .12);
    const fold = Math.sin(14*u + 4*v) + .43*Math.sin(23*v - 7*u);
    const x = Math.sign(u) * width * (.5*Math.min(1, a/.83) + .033*Math.sin(side*Math.PI/2))
      + side*.009*fold;
    const z = length * (-.238 + .736*Math.min(1,v/.88) + .032*Math.sin(foot*Math.PI/2))
      + .010*Math.sin(4*u+.7)*(1-v) - .025*side*foot;
    const channel = Math.sin(Math.PI * (u*3.2 + .07*Math.sin(3*v)));
    const y = top + length*(.025 + .009*(1-a*a) + .005*channel**2)
      + .009*fold*(.25+.75*a) - length*(.098*side**1.4 + .092*foot**1.5 - .070*side*foot);
    return [x,y,z];
  }
  function blanket(v0, v1, material, cuff) {
    const geometry = new T.PlaneGeometry(1,1,54,cuff ? 8 : 48);
    const pos = geometry.attributes.position, uv = geometry.attributes.uv;
    for(let i=0; i<pos.count; i++){
      const u=uv.getX(i)*2-1, row=1-uv.getY(i), v=T.MathUtils.lerp(v0,v1,row);
      const [x,y,z]=quiltPoint(u,v);
      const lift=cuff ? .005+.018*(1-row)**2+.003*Math.sin(row*Math.PI) : 0;
      pos.setXYZ(i,x,y+lift,z-(cuff ? .018*(1-row) : 0));
      uv.setXY(i,x*1.4,z*1.4);
    }
    geometry.computeVertexNormals();
    return mesh(geometry,material,0,0,0);
  }
  blanket(0,1,cover,false).name="draped-quilt";
  blanket(0,.116,sheet,true);
  const lip=new T.PlaneGeometry(1,1,54,8);
  const lipUV=lip.attributes.uv, lipPos=lip.attributes.position;
  for(let i=0;i<lipPos.count;i++){
    const u=2*lipUV.getX(i)-1, turn=1-lipUV.getY(i), [x,y,z]=quiltPoint(u,0);
    const angle=turn*Math.PI/2;
    lipPos.setXYZ(i,x,Math.min(y,top)+.002+(y+.023-Math.min(y,top)-.002)*Math.sin(angle),
      z-.018-.022*Math.cos(angle));
  }
  lip.computeVertexNormals();
  mesh(lip,sheet,0,0,0);
  for(const sign of [-1,1]){
    const pillow=new T.SphereGeometry(1,40,22);
    const pos=pillow.attributes.position;
    const w=width*.427,d=length*.215,h=length*.095;
    for(let i=0; i<pos.count; i++){
      const a=pos.getX(i), b=pos.getY(i), c=pos.getZ(i);
      const x=signedPower(a,.55),z=signedPower(c,.55);
      const pinch=.13*Math.cos(14*x+3*sign)*Math.abs(z)**5+.10*Math.sin(11*z)*Math.abs(x)**6;
      pos.setXYZ(i,x*w/2,signedPower(b,.76)*h*(.5-pinch),z*d/2);
    }
    pillow.computeVertexNormals();
    const slip=mesh(pillow,sheet,sign*width*.242,top+h*.46,-length*.352);
    slip.rotation.set(-.08,sign*.043,sign*.018);
    const path=[];
    for(let i=0;i<64;i++){
      const a=i*Math.PI/32;
      path.push(new T.Vector3(signedPower(Math.cos(a),.55)*w/2,0,signedPower(Math.sin(a),.55)*d/2));
    }
    slip.add(new T.Mesh(new T.TubeGeometry(new T.CatmullRomCurve3(path,true),64,.0028,5,true),sheet));
  }
  return bed;
}
