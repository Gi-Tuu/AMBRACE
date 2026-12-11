// Physical pointer picking for the house canvases. Keyboard and accessibility
// actions use the same commands without needing a screen coordinate.
window.housePick = (() => {
  function aim(ray, canvas, camera, x, y) {
    const rect = canvas.getBoundingClientRect();
    ray.setFromCamera({x: 2 * (x - rect.left) / rect.width - 1,
      y: 1 - 2 * (y - rect.top) / rect.height}, camera);
  }
  function belongs(node, root) {
    for (; node; node = node.parent) if (node === root) return true;
    return false;
  }
  // Woven screens and instrument labels use cutouts painted on local canvases.
  // Raycaster intersects their triangles even where the fragment shader discards ink.
  function coversTexel(material, hit) {
    const map = material.map;
    if (!(material.alphaTest > 0) || !map?.isCanvasTexture || !hit.uv) return true;
    if (map.matrixAutoUpdate) map.updateMatrix();
    const uv = map.transformUv(hit.uv.clone());
    const image = map.image;
    const x = Math.min(image.width - 1, Math.max(0, Math.floor(uv.x * image.width)));
    const y = Math.min(image.height - 1, Math.max(0, Math.floor(uv.y * image.height)));
    const alpha = image.getContext("2d").getImageData(x, y, 1, 1).data[3];
    return material.opacity * alpha / 255 >= material.alphaTest;
  }
  function visibleSurfaces(roots) {
    const surfaces = [];
    for (const root of roots) {
      if (!root) continue;
      let parent = root.parent;
      while (parent && parent.visible) parent = parent.parent;
      if (!parent) root.traverseVisible(node => {
        if ((node.isMesh || node.isSprite) && !node.userData.passPointer) surfaces.push(node);
      });
    }
    return surfaces;
  }
  function front(ray, surfaces, accept) {
    return ray.intersectObjects(surfaces, false).find(hit => {
      const m = hit.object.material;
      const material = Array.isArray(m) ? m[hit.face.materialIndex] : m;
      if (!material?.visible || material.opacity === 0 || !coversTexel(material, hit)) return false;
      const z = hit.point.clone().project(ray.camera).z;
      if (z < -1 || z > 1) return false;
      const planes = material.clippingPlanes;
      if (planes?.length) {
        const outside = p => p.distanceToPoint(hit.point) < 0;
        if (material.clipIntersection ? planes.every(outside) : planes.some(outside)) return false;
      }
      return !accept || accept(hit);
    });
  }
  function first(ray,roots,accept){
    return front(ray,visibleSurfaces(roots),accept);
  }
  // A touch can land just beyond a thin control. Inspect visible neighbours in
  // CSS pixels, leaving ambiguous gaps alone and giving direct hits precedence.
  function nearby(ray,roots,canvas,camera,x,y,owner,pointerType,accept,radiusOverride){
    const surfaces=visibleSurfaces(roots),rect=canvas.getBoundingClientRect();
    const at=(dx,dy)=>{
      ray.setFromCamera({x:2*(x+dx-rect.left)/rect.width-1,y:1-2*(y+dy-rect.top)/rect.height},camera);
      return front(ray,surfaces,accept);
    };
    const center=at(0,0);
    if(center && owner(center))return center;
    const touch=pointerType?pointerType==="touch":matchMedia("(pointer:coarse)").matches;
    const radius=radiusOverride ?? (touch?10:5);
    let winner;
    for(const distance of [radius*.48,radius]){
      let target=null,ambiguous=false;
      for(let i=0;i<8;i++){
        const a=i*Math.PI/4,hit=at(Math.cos(a)*distance,Math.sin(a)*distance);
        const key=hit&&owner(hit);
        if(!key)continue;
        if(target!==null && key!==target){ambiguous=true;break;}
        target=key;winner=hit;
      }
      if(ambiguous){winner=null;break;}
      if(winner)break;
    }
    ray.setFromCamera({x:2*(x-rect.left)/rect.width-1,y:1-2*(y-rect.top)/rect.height},camera);
    return winner||center;
  }
  return {aim, belongs, first, nearby};
})();
