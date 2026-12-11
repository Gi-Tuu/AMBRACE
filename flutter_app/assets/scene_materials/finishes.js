// Small, tileable material maps shared by each room's meshes.
const sceneFinishes = (() => {
  const caches = new WeakMap();
  const size = 64;
  const tau = Math.PI * 2;
  const profiles = {
    glaze: (u, v, grain) => Math.sin(tau * (2 * u + v)) * .09 + grain * .10,
    enamel: (u, v, grain) => Math.sin(tau * (11 * u)) * Math.sin(tau * (13 * v)) * .19 + grain * .13,
    brushed: (u, v, grain) => Math.sin(tau * (17 * v + .12 * Math.sin(tau * u))) * .37 + grain * .13,
    brassWear: (u, v, grain) => .31 * Math.cos(tau * u) * Math.sin(tau * v) + grain * .06,
    shell: (u, v, grain) => .25 * Math.sin(tau * (9 * v + .08 * Math.sin(tau * 2 * u))) + grain * .09,
    grip: (u, v, grain) => .37 * Math.sin(tau * 14 * v) + grain * .12,
    paper: (u, v, grain) => Math.sin(tau * (4 * u + 7 * v)) * .13 + grain * .37,
    fabric: (u, v, grain) => Math.sin(tau * 21 * u) * Math.sin(tau * 20 * v) * .39 + grain * .12,
    wood: (u, v, grain) => Math.sin(tau * (8 * v + .5 * Math.sin(tau * u))) * .33 + grain * .12,
    plastic: (u, v, grain) => Math.sin(tau * (15 * u + 3 * v)) * .12 + grain * .30,
    leaf: (u, v, grain) => Math.sin(tau * (5 * u + 9 * Math.abs(v - .5))) * .15 + grain * .15,
    stone: (u, v, grain) => Math.sin(tau * (3 * u + 2 * v)) * Math.cos(tau * (4 * u - 7 * v)) * .28 + grain * .35,
    earth: (u, v, grain) => Math.sin(tau * (5 * u + 4 * v)) * Math.cos(tau * (7 * v - u)) * .29 + grain * .32,
  };

  return function finish(T, name, bumpScale, tint = false) {
    if (!caches.has(T)) caches.set(T, new Map());
    const cache = caches.get(T);
    if (!cache.has(name)) {
      const relief = new Uint8Array(size * size * 4);
      const color = new Uint8Array(relief.length);
      let seed = 823;
      const profile = profiles[name];
      for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
        seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
        const grain = seed / 4294967296 - .5;
        const level = profile(x / size, y / size, grain);
        const index = (y * size + x) * 4;
        relief.fill(Math.round(128 + 145 * level), index, index + 3);
        color.fill(Math.round(248 + 14 * level), index, index + 3);
        relief[index + 3] = color[index + 3] = 255;
      }
      const texture = (pixels, colorSpace) => {
        const map = new T.DataTexture(pixels, size, size);
        map.wrapS = map.wrapT = T.RepeatWrapping;
        map.colorSpace = colorSpace;
        map.generateMipmaps = true;
        map.minFilter = T.LinearMipmapLinearFilter;
        map.magFilter = T.LinearFilter;
        map.needsUpdate = true;
        return map;
      };
      cache.set(name, {
        bumpMap: texture(relief, T.NoColorSpace),
        map: texture(color, T.SRGBColorSpace),
      });
    }
    const { bumpMap, map } = cache.get(name);
    return tint ? { bumpMap, bumpScale, map } : { bumpMap, bumpScale };
  };
})();
