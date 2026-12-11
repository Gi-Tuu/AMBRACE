/* 织网星空（织库）—— 阁楼望远镜点下去之后的界面。
 * 全屏星空（不是圆形目镜视野）：星点＝记忆卡片，星座线＝卡片关联。
 * 镜筒下沿承载时间游标和退镜扳片；抽出星图选择角色、心情与范围，或翻阅织库卡片。
 * 全部三维建模（自建 WebGL 画布盖在房间场景上），不碰房间自己的相机与渲染循环。
 *
 *   WeaveSky.open({ labels, onRequest(domain), onClose() })
 *   WeaveSky.setGraph({ domain, nodes, edges, characters }) / WeaveSky.setError(text)
 *   WeaveSky.close() / WeaveSky.isOpen()
 */
(function () {
  "use strict";
  if (window.WeaveSky) return;
  const THREE = window.THREE;
  if (!THREE) return;

  const FONT = '"PingFang SC","Microsoft YaHei","Noto Sans CJK SC","Source Han Sans SC",sans-serif';
  // 刻在铜上的字走衬线（宋体）：仪器上的刻字没有用黑体的
  const SERIF = '"Songti SC","STSong","SimSun","Noto Serif CJK SC","Source Han Serif SC",serif';
  const REDUCED = !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
  const STAR_R = 10; // 记忆星所在球面半径
  const FOV0 = 80; // 默认视野（度）
  const PANEL_H = 40; // 弧带中线距屏幕底（像素）
  const LIMB = 20; // 弧带（星盘的「肢」）半高
  // 星的颜色按真实天体的色阶走（蓝白 / 白 / 黄白 / 暖白 / 橙），饱和度压得很低；
  // 早先那套高饱和的糖果色在深色天幕上塑料感很重，一眼就是生成的。
  const STAR_TINT = {
    "开心": 0xfff0c8, "快乐": 0xfff0c8, "愉快": 0xfff0c8, "高兴": 0xfff0c8,
    "平静": 0xf2f5ff, "安宁": 0xf2f5ff, "放松": 0xf2f5ff, "安心": 0xf2f5ff,
    "难过": 0xc9dcff, "悲伤": 0xc9dcff, "孤独": 0xc9dcff, "失落": 0xc9dcff,
    "生气": 0xffc49a, "愤怒": 0xffc49a, "烦躁": 0xffc49a,
    "焦虑": 0xdcd2ff, "紧张": 0xdcd2ff, "担心": 0xdcd2ff,
    "惊喜": 0xfffbe4, "期待": 0xfffbe4, "兴奋": 0xfffbe4,
    "温暖": 0xffb587, "感动": 0xffb587, "幸福": 0xffb587,
  };

  const CSS = [
    ".ws-mask{position:fixed;inset:0;z-index:90;background:#04060f;animation:ws-fade .3s ease-out;}",
    ".ws-mask[hidden]{display:none}",
    ".ws-stage{position:absolute;inset:0;width:100%;height:100%;display:block;touch-action:none;}",
    ".ws-a11y{position:absolute;left:0;top:0;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);}",
    ".ws-a11y button{position:absolute;left:0;top:0;width:1px;height:1px;padding:0;margin:-1px;border:0;background:none;color:transparent;overflow:hidden;}",
    "@keyframes ws-fade{from{opacity:0}to{opacity:1}}",
    "@media (prefers-reduced-motion:reduce){.ws-mask{animation:none}}",
  ].join("");

  const shared = {}; // 跨开关复用的贴图与环境（只建一次）
  let canvas = null;
  let renderer = null;
  let mask = null;
  let a11y = null;
  let open = false;
  let raf = 0;
  let W = 0;
  let H = 0;
  let labels = {};
  let handlers = {};
  let sky = null;
  let skyCam = null;
  let skyGroup = null;
  let starGroup = null;
  let edgeLines = null;
  let hud = null;
  let hudCam = null;
  let hudGroup = null;
  let nodes = [];
  let edges = [];
  let byId = new Map();
  let starHalos = [];
  let hudPickables = [];
  let knobs = [];
  let hudGeo = null; // 弧带的几何参数（半径 / 圆心 / 刻度两端的角度）
  let focusValue = .18;
  let focuser = null;
  let focusInput = null;
  let optics = null;
  const focusTravel = Math.PI * 1.5;
  let cursor = null; // 时间游标
  let plate = null;
  let status = null;
  let selected = null;
  let filters = { time: "all", char: null, mood: null, domain: "shared" };
  let yaw = 0;
  let pitch = 0;
  let tYaw = 0;
  let tPitch = 0;
  let fov = FOV0;
  let tFov = FOV0;
  let layoutKey = "";
  const ray = new THREE.Raycaster();
  const ndc = new THREE.Vector2();

  /* ---------- 基础 ---------- */

  function injectCss() {
    if (document.getElementById("ws-css")) return;
    const s = document.createElement("style");
    s.id = "ws-css";
    s.textContent = CSS;
    document.head.appendChild(s);
  }

  function seeded(seed) {
    let s = seed >>> 0;
    return () => {
      s = (s * 1664525 + 1013904223) >>> 0;
      return s / 4294967296;
    };
  }

  function roundRect(g, x, y, w, h, r) {
    g.beginPath();
    g.moveTo(x + r, y);
    g.lineTo(x + w - r, y);
    g.quadraticCurveTo(x + w, y, x + w, y + r);
    g.lineTo(x + w, y + h - r);
    g.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
    g.lineTo(x + r, y + h);
    g.quadraticCurveTo(x, y + h, x, y + h - r);
    g.lineTo(x, y + r);
    g.quadraticCurveTo(x, y, x + r, y);
    g.closePath();
  }

  /** 按字宽折行（中文按字断），超过 maxLines 时末行截断加省略号。 */
  function wrapText(g, text, maxWidth, maxLines) {
    const chars = Array.from(String(text || "").replace(/\s+/g, " "));
    const lines = [];
    let line = "";
    for (const ch of chars) {
      if (ch === "\n") {
        lines.push(line);
        line = "";
        continue;
      }
      if (g.measureText(line + ch).width > maxWidth && line) {
        lines.push(line);
        line = ch;
      } else {
        line += ch;
      }
    }
    if (line) lines.push(line);
    if (lines.length > maxLines) {
      const kept = lines.slice(0, maxLines);
      let last = kept[maxLines - 1];
      while (last.length > 1 && g.measureText(last + "…").width > maxWidth) last = last.slice(0, -1);
      kept[maxLines - 1] = last + "…";
      return kept;
    }
    return lines;
  }

  function fitText(g, text, maxWidth, size, weight, family) {
    let px = size;
    const fam = family || FONT;
    for (let i = 0; i < 6; i++) {
      g.font = `${weight} ${px}px ${fam}`;
      if (g.measureText(text).width <= maxWidth) return;
      px -= 2;
    }
  }

  function canvasTex(c) {
    const t = new THREE.CanvasTexture(c);
    t.colorSpace = THREE.SRGBColorSpace;
    t.anisotropy = 4;
    return t;
  }

  /* ---------- 共享贴图 ---------- */

  function skyTexture() {
    if (shared.skyTex) return shared.skyTex;
    const w = 2048;
    const h = 1024;
    const c = document.createElement("canvas");
    c.width = w;
    c.height = h;
    const g = c.getContext("2d");
    const rnd = seeded(20261210);
    // 底色：接近全黑，地平线一带略亮；饱和度压到很低，不要「AI 星空」那种艳蓝
    const grad = g.createLinearGradient(0, 0, 0, h);
    grad.addColorStop(0, "#010206");
    grad.addColorStop(0.3, "#03050c");
    grad.addColorStop(0.5, "#060a15");
    grad.addColorStop(0.7, "#03050c");
    grad.addColorStop(1, "#010206");
    g.fillStyle = grad;
    g.fillRect(0, 0, w, h);
    const bandY = (t) => h * 0.5 + Math.sin(t * Math.PI * 2) * h * 0.16;
    // 银河：一条很淡的漫射带
    g.globalCompositeOperation = "lighter";
    for (let i = 0; i < 160; i++) {
      const t = i / 159;
      const x = t * w;
      const y = bandY(t) + (rnd() - 0.5) * h * 0.05;
      const r = 40 + rnd() * 90;
      const blob = g.createRadialGradient(x, y, 0, x, y, r);
      blob.addColorStop(0, "rgba(150,160,190,0.016)");
      blob.addColorStop(1, "rgba(150,160,190,0)");
      g.fillStyle = blob;
      g.fillRect(x - r, y - r, r * 2, r * 2);
    }
    // 沿带密布的暗星：数量多、亮度低——银河看起来像银河，靠的是这些而不是那团柔光
    for (let i = 0; i < 9000; i++) {
      const t = rnd();
      const gauss = rnd() + rnd() + rnd() - 1.5;
      const x = t * w;
      const y = bandY(t) + gauss * h * 0.085;
      const a = 0.1 + rnd() * 0.3;
      const s = rnd() < 0.9 ? 1 : 1.7;
      g.fillStyle = "rgba(" + (200 + Math.round(rnd() * 55)) + "," + (205 + Math.round(rnd() * 45)) + "," +
        (215 + Math.round(rnd() * 40)) + "," + a.toFixed(3) + ")";
      g.fillRect(x, y, s, s);
    }
    g.globalCompositeOperation = "source-over";
    // 尘埃暗带：从中间把银河切开几道
    for (let i = 0; i < 46; i++) {
      const t = rnd();
      const x = t * w;
      const y = bandY(t) + (rnd() - 0.5) * h * 0.035;
      const r = 26 + rnd() * 70;
      const dust = g.createRadialGradient(x, y, 0, x, y, r);
      dust.addColorStop(0, "rgba(1,2,6,0.55)");
      dust.addColorStop(0.6, "rgba(1,2,6,0.22)");
      dust.addColorStop(1, "rgba(1,2,6,0)");
      g.fillStyle = dust;
      g.fillRect(x - r, y - r, r * 2, r * 2);
    }
    // 颗粒：暗部多、亮部少，像照片的噪点而不是一层平滑渐变
    const img = g.getImageData(0, 0, w, h);
    const d = img.data;
    for (let i = 0; i < d.length; i += 4) {
      const lum = d[i] + d[i + 1] + d[i + 2];
      const amp = lum < 40 ? 7 : lum < 120 ? 4 : 2;
      const n = (rnd() - 0.5) * amp * 2;
      d[i] = Math.max(0, Math.min(255, d[i] + n));
      d[i + 1] = Math.max(0, Math.min(255, d[i + 1] + n));
      d[i + 2] = Math.max(0, Math.min(255, d[i + 2] + n));
    }
    g.putImageData(img, 0, 0);
    shared.skyTex = canvasTex(c);
    return shared.skyTex;
  }

  function glowTexture() {
    if (shared.glowTex) return shared.glowTex;
    const c = document.createElement("canvas");
    c.width = 128;
    c.height = 128;
    const g = c.getContext("2d");
    const grad = g.createRadialGradient(64, 64, 0, 64, 64, 64);
    grad.addColorStop(0, "rgba(255,255,255,1)");
    grad.addColorStop(0.1, "rgba(255,255,255,0.5)");
    grad.addColorStop(0.3, "rgba(255,255,255,0.12)");
    grad.addColorStop(0.7, "rgba(255,255,255,0.02)");
    grad.addColorStop(1, "rgba(255,255,255,0)");
    g.fillStyle = grad;
    g.fillRect(0, 0, 128, 128);
    shared.glowTex = canvasTex(c);
    return shared.glowTex;
  }

  /** 星核：中间一小块实心、边缘很快化开——比硬边圆球更像一颗星。 */
  function coreTexture() {
    if (shared.coreTex) return shared.coreTex;
    const s = 96;
    const c = document.createElement("canvas");
    c.width = s;
    c.height = s;
    const g = c.getContext("2d");
    const grad = g.createRadialGradient(s / 2, s / 2, 0, s / 2, s / 2, s / 2);
    grad.addColorStop(0, "rgba(255,255,255,1)");
    grad.addColorStop(0.3, "rgba(255,255,255,0.95)");
    grad.addColorStop(0.52, "rgba(255,255,255,0.4)");
    grad.addColorStop(0.78, "rgba(255,255,255,0.08)");
    grad.addColorStop(1, "rgba(255,255,255,0)");
    g.fillStyle = grad;
    g.fillRect(0, 0, s, s);
    shared.coreTex = canvasTex(c);
    return shared.coreTex;
  }

  /** 亮星才用的十字星芒：四道细芒 + 中心一点光。 */
  function spikeTexture() {
    if (shared.spikeTex) return shared.spikeTex;
    const s = 128;
    const c = document.createElement("canvas");
    c.width = s;
    c.height = s;
    const g = c.getContext("2d");
    g.translate(s / 2, s / 2);
    for (let k = 0; k < 2; k++) {
      g.save();
      g.rotate((k * Math.PI) / 2);
      const grad = g.createLinearGradient(-s / 2, 0, s / 2, 0);
      grad.addColorStop(0, "rgba(255,255,255,0)");
      grad.addColorStop(0.5, "rgba(255,255,255,0.8)");
      grad.addColorStop(1, "rgba(255,255,255,0)");
      g.fillStyle = grad;
      g.beginPath();
      g.moveTo(-s / 2, 0);
      g.lineTo(0, -1.5);
      g.lineTo(s / 2, 0);
      g.lineTo(0, 1.5);
      g.closePath();
      g.fill();
      g.restore();
    }
    const core = g.createRadialGradient(0, 0, 0, 0, 0, s * 0.2);
    core.addColorStop(0, "rgba(255,255,255,0.85)");
    core.addColorStop(1, "rgba(255,255,255,0)");
    g.fillStyle = core;
    g.fillRect(-s / 2, -s / 2, s, s);
    shared.spikeTex = canvasTex(c);
    return shared.spikeTex;
  }

  function environment() {
    if (shared.env !== undefined) return shared.env;
    try {
      const s = new THREE.Scene();
      const c = document.createElement("canvas");
      c.width = 256;
      c.height = 128;
      const g = c.getContext("2d");
      // 底：一间亮着的暖色房间——上亮下暗，金属才有明暗可映（底太暗金属就只剩黑）
      const base = g.createLinearGradient(0, 0, 0, 128);
      base.addColorStop(0, "#f2dcae");
      base.addColorStop(0.32, "#d8b078");
      base.addColorStop(0.55, "#b98b54");
      base.addColorStop(0.74, "#7a5a30");
      base.addColorStop(1, "#140e06");
      g.fillStyle = base;
      g.fillRect(0, 0, 256, 128);
      // 左上方一盏大的柔光箱：给上沿一点亮
      const box = g.createRadialGradient(44, 22, 0, 44, 22, 40);
      box.addColorStop(0, "rgba(255,240,200,.9)");
      box.addColorStop(0.5, "rgba(238,202,142,.55)");
      box.addColorStop(1, "rgba(170,130,76,0)");
      g.fillStyle = box;
      g.fillRect(0, 0, 110, 70);
      // 正前方一盏硬边柔光箱：面板中段正好映到它，形成一条横向的高光带
      g.fillStyle = "rgba(255,246,220,.96)";
      g.fillRect(16, 55, 100, 16);
      g.fillStyle = "rgba(255,246,220,.4)";
      g.fillRect(16, 53, 100, 2);
      g.fillRect(16, 71, 100, 2);
      // 右侧一条冷色窄灯带：给暗面一点反光
      const strip = g.createLinearGradient(150, 0, 200, 0);
      strip.addColorStop(0, "rgba(150,170,210,0)");
      strip.addColorStop(0.5, "rgba(176,196,230,.6)");
      strip.addColorStop(1, "rgba(150,170,210,0)");
      g.fillStyle = strip;
      g.fillRect(150, 30, 50, 60);
      // 地平线以下再压一把
      const hz = g.createLinearGradient(0, 84, 0, 128);
      hz.addColorStop(0, "rgba(60,42,20,0)");
      hz.addColorStop(0.5, "rgba(30,20,8,.5)");
      hz.addColorStop(1, "rgba(10,7,3,.95)");
      g.fillStyle = hz;
      g.fillRect(0, 84, 256, 44);
      const tex = canvasTex(c);
      s.add(new THREE.Mesh(
        new THREE.SphereGeometry(10, 32, 16),
        new THREE.MeshBasicMaterial({ map: tex, side: THREE.BackSide })
      ));
      const pmrem = new THREE.PMREMGenerator(renderer);
      shared.env = pmrem.fromScene(s, 0.02).texture;
      pmrem.dispose();
      tex.dispose();
    } catch (_) {
      shared.env = null;
    }
    return shared.env;
  }

  /** 拉丝黄铜：横向细纹沿 U 方向，颜色 / 凹凸 / 粗糙度三张同源。 */
  function brushedBrass() {
    if (shared.brushed) return shared.brushed;
    const w = 512;
    const h = 256;
    const mk = () => {
      const c = document.createElement("canvas");
      c.width = w;
      c.height = h;
      return c;
    };
    const cm = mk();
    const cb = mk();
    const cr = mk();
    const gm = cm.getContext("2d");
    const gb = cb.getContext("2d");
    const gr = cr.getContext("2d");
    const rnd = seeded(90210);
    gm.fillStyle = "#e2c070";
    gm.fillRect(0, 0, w, h);
    gb.fillStyle = "#7c7c7c";
    gb.fillRect(0, 0, w, h);
    gr.fillStyle = "#6c6c6c";
    gr.fillRect(0, 0, w, h);
    for (let i = 0; i < 2800; i++) {
      const x = rnd() * w;
      const y = rnd() * h;
      const len = 30 + rnd() * 220;
      const dy = (rnd() - 0.5) * 1.2;
      const light = rnd() > 0.5;
      const a = 0.012 + rnd() * 0.03;
      const ah = 0.03 + rnd() * 0.07;
      const lw = 0.6 + rnd() * 0.9;
      gm.strokeStyle = light ? "rgba(255,236,190," + a.toFixed(3) + ")" : "rgba(40,24,6," + a.toFixed(3) + ")";
      gm.lineWidth = lw;
      gb.strokeStyle = light ? "rgba(255,255,255," + (ah * 2.4).toFixed(3) + ")" : "rgba(0,0,0," + (ah * 2.4).toFixed(3) + ")";
      gb.lineWidth = lw;
      gr.strokeStyle = light ? "rgba(70,70,70," + (ah * 3).toFixed(3) + ")" : "rgba(190,190,190," + (ah * 3).toFixed(3) + ")";
      gr.lineWidth = lw;
      // 左右各画一遍，纹理横向才能无缝平铺（否则弧条正中会露出一道接缝）
      for (const ox of [0, -w]) {
        gm.beginPath();
        gm.moveTo(x + ox, y);
        gm.lineTo(x + ox + len, y + dy);
        gm.stroke();
        gb.beginPath();
        gb.moveTo(x + ox, y);
        gb.lineTo(x + ox + len, y + dy);
        gb.stroke();
        gr.beginPath();
        gr.moveTo(x + ox, y);
        gr.lineTo(x + ox + len, y + dy);
        gr.stroke();
      }
    }
    // 氧化斑：几团暗绿，粗糙度也跟着变高
    for (let i = 0; i < 26; i++) {
      const x = rnd() * w;
      const y = rnd() * h;
      const r = 10 + rnd() * 46;
      const blob = gm.createRadialGradient(x, y, 0, x, y, r);
      blob.addColorStop(0, "rgba(46,58,36," + (0.05 + rnd() * 0.08).toFixed(3) + ")");
      blob.addColorStop(1, "rgba(46,58,36,0)");
      gm.fillStyle = blob;
      const rb = gr.createRadialGradient(x, y, 0, x, y, r);
      rb.addColorStop(0, "rgba(215,215,215,0.24)");
      rb.addColorStop(1, "rgba(215,215,215,0)");
      gr.fillStyle = rb;
      for (const ox of [-w, 0, w]) {
        gm.fillRect(x + ox - r, y - r, r * 2, r * 2);
        gr.fillRect(x + ox - r, y - r, r * 2, r * 2);
      }
    }
    // 几道深划痕
    for (let i = 0; i < 4; i++) {
      const x = rnd() * w;
      const y = rnd() * h;
      gm.strokeStyle = "rgba(30,18,6,0.28)";
      gm.lineWidth = 1.1;
      const slen = 80 + rnd() * 160;
      const sdy = (rnd() - 0.5) * 26;
      for (const ox of [0, -w]) {
        gm.beginPath();
        gm.moveTo(x + ox, y);
        gm.lineTo(x + ox + slen, y + sdy);
        gm.stroke();
      }
    }
    const wrap = (c, srgb) => {
      const t = new THREE.CanvasTexture(c);
      if (srgb) t.colorSpace = THREE.SRGBColorSpace;
      t.wrapS = t.wrapT = THREE.RepeatWrapping;
      t.repeat.set(6, 1);
      t.anisotropy = 4;
      return t;
    };
    shared.brushed = { image: cm, bumpImage: cb, map: wrap(cm, true), bump: wrap(cb, false), rough: wrap(cr, false) };
    return shared.brushed;
  }

  /** 旋钮侧壁的滚花：沿 U 方向的一排竖棱。 */
  function knurlBump() {
    if (shared.knurl) return shared.knurl;
    const c = document.createElement("canvas");
    c.width = 256;
    c.height = 8;
    const g = c.getContext("2d");
    for (let x = 0; x < 256; x += 8) {
      const grad = g.createLinearGradient(x, 0, x + 8, 0);
      grad.addColorStop(0, "#1c1c1c");
      grad.addColorStop(0.5, "#e6e6e6");
      grad.addColorStop(1, "#1c1c1c");
      g.fillStyle = grad;
      g.fillRect(x, 0, 8, 8);
    }
    const t = new THREE.CanvasTexture(c);
    t.wrapS = t.wrapT = THREE.RepeatWrapping;
    t.repeat.set(2, 1);
    shared.knurl = t;
    return t;
  }

  /** 旋钮顶盖：同心拉丝 + 中心一颗一字螺丝。 */
  function radialBrass() {
    if (shared.radial) return shared.radial;
    const s = 256;
    const c = document.createElement("canvas");
    c.width = s;
    c.height = s;
    const g = c.getContext("2d");
    g.fillStyle = "#c79a4c";
    g.fillRect(0, 0, s, s);
    const rnd = seeded(4242);
    g.save();
    g.translate(s / 2, s / 2);
    for (let i = 0; i < 1100; i++) {
      const a = rnd() * Math.PI * 2;
      const r = 6 + rnd() * (s * 0.5 - 8);
      const light = rnd() > 0.5;
      const al = 0.03 + rnd() * 0.07;
      g.strokeStyle = light ? "rgba(255,238,196," + al.toFixed(3) + ")" : "rgba(40,24,6," + al.toFixed(3) + ")";
      g.lineWidth = 0.7;
      g.beginPath();
      g.arc(0, 0, r, a, a + 0.04 + rnd() * 0.22);
      g.stroke();
    }
    g.restore();
    screw(g, s / 2, s / 2, 26, 2);
    shared.radial = canvasTex(c);
    return shared.radial;
  }

  /** 一颗一字螺丝：受光渐变 + 暗环 + 一道槽。 */
  function screw(g, x, y, rad, seed) {
    const grd = g.createRadialGradient(x - rad * 0.35, y - rad * 0.35, 0, x, y, rad);
    grd.addColorStop(0, "#f4dba2");
    grd.addColorStop(0.55, "#a87a32");
    grd.addColorStop(1, "#4a3414");
    g.fillStyle = grd;
    g.beginPath();
    g.arc(x, y, rad, 0, Math.PI * 2);
    g.fill();
    g.strokeStyle = "rgba(20,12,4,.6)";
    g.lineWidth = Math.max(1, rad * 0.14);
    g.stroke();
    const a = 0.4 + (seed || 0) * 0.9;
    g.strokeStyle = "rgba(20,12,4,.78)";
    g.lineWidth = Math.max(1, rad * 0.22);
    g.beginPath();
    g.moveTo(x - Math.cos(a) * rad * 0.7, y - Math.sin(a) * rad * 0.7);
    g.lineTo(x + Math.cos(a) * rad * 0.7, y + Math.sin(a) * rad * 0.7);
    g.stroke();
  }

  /** 阴刻字：凹槽的受光沿先压一道亮边，再压暗字。alpha 让正文比标题浅一档。 */
  function engrave(g, text, x, y, alpha) {
    const a = alpha == null ? 1 : alpha;
    g.save();
    g.fillStyle = "rgba(255,240,205," + (0.2 * a).toFixed(3) + ")";
    g.fillText(text, x + 1, y + 1);
    g.fillStyle = "rgba(30,18,6," + (0.9 * a).toFixed(3) + ")";
    g.fillText(text, x, y);
    g.restore();
  }

  /** 接触阴影：一张很软的深色圆斑。 */
  function shadowMaterial() {
    if (shared.shadowMat) return shared.shadowMat;
    const c = document.createElement("canvas");
    c.width = 64;
    c.height = 64;
    const g = c.getContext("2d");
    const grad = g.createRadialGradient(32, 32, 6, 32, 32, 32);
    grad.addColorStop(0, "rgba(0,0,0,.6)");
    grad.addColorStop(0.55, "rgba(0,0,0,.26)");
    grad.addColorStop(1, "rgba(0,0,0,0)");
    g.fillStyle = grad;
    g.fillRect(0, 0, 64, 64);
    shared.shadowMat = new THREE.MeshBasicMaterial({
      map: canvasTex(c), transparent: true, depthWrite: false, toneMapped: false,
    });
    return shared.shadowMat;
  }

  /** 旋钮顶上那块小铜牌：拉丝底 + 斜边 + 顶上一颗钉。 */
  /** 左上角「阁楼」那块小铜牌：旧铜薄板，两头各一颗一字螺丝。 */
  function paintTag(g, w, h) {
    g.clearRect(0, 0, w, h);
    const r = Math.min(8, h * 0.14);
    g.save();
    roundRect(g, 0, 0, w, h, r);
    g.clip();
    g.drawImage(brushedBrass().image, 0, 0, w, h);
    g.fillStyle = "rgba(74,58,34,0.46)";
    g.fillRect(0, 0, w, h);
    g.restore();
    g.lineWidth = 2;
    g.strokeStyle = "rgba(22,14,5,.6)";
    roundRect(g, 1, 1, w - 2, h - 2, r - 1);
    g.stroke();
    g.lineWidth = 1;
    g.strokeStyle = "rgba(255,240,205,.22)";
    g.beginPath();
    g.moveTo(r + 2, 2.5);
    g.lineTo(w - r - 2, 2.5);
    g.stroke();
    screw(g, 11, h / 2, 3.6, 1);
    screw(g, w - 11, h / 2, 3.6, 3);
  }

  /** 四角压暗：让画面有镜头感，不再是一片平涂的深蓝。 */
  function vignetteMesh() {
    const c = document.createElement("canvas");
    c.width = 256;
    c.height = 256;
    const g = c.getContext("2d");
    const grad = g.createRadialGradient(128, 128, 56, 128, 128, 186);
    grad.addColorStop(0, "rgba(0,0,0,0)");
    grad.addColorStop(0.65, "rgba(0,0,0,.2)");
    grad.addColorStop(1, "rgba(0,0,0,.5)");
    g.fillStyle = grad;
    g.fillRect(0, 0, 256, 256);
    const m = new THREE.Mesh(
      new THREE.PlaneGeometry(W, H),
      new THREE.MeshBasicMaterial({ map: canvasTex(c), transparent: true, depthWrite: false, toneMapped: false })
    );
    m.position.set(W / 2, H / 2, -60);
    m.renderOrder = -5;
    return m;
  }

  /** 拉丝黄铜的法线贴图：横向细纹的微起伏 + 一条自上而下的缓弧。
   *  正交相机下平板的法线是常量、只会映出环境里同一个点；给一条缓弧，面板自上而下才映出明暗带。 */
  function brushedNormal() {
    if (shared.brushedN) return shared.brushedN;
    const src = brushedBrass().bumpImage;
    const w = src.width;
    const h = src.height;
    const sd = src.getContext("2d").getImageData(0, 0, w, h).data;
    const c = document.createElement("canvas");
    c.width = w;
    c.height = h;
    const g = c.getContext("2d");
    const img = g.createImageData(w, h);
    const d = img.data;
    const H = (x, y) => {
      const xx = (x + w) % w;
      const yy = y < 0 ? 0 : y >= h ? h - 1 : y;
      return sd[(yy * w + xx) * 4] / 255;
    };
    for (let y = 0; y < h; y++) {
      const macro = (0.5 - y / (h - 1)) * 0.9;
      for (let x = 0; x < w; x++) {
        const dx = (H(x + 1, y) - H(x - 1, y)) * 0.32;
        const dy = (H(x, y + 1) - H(x, y - 1)) * 0.32;
        let nx = -dx;
        let ny = macro - dy;
        let nz = 1;
        const len = Math.hypot(nx, ny, nz);
        nx /= len;
        ny /= len;
        nz /= len;
        const i = (y * w + x) * 4;
        d[i] = Math.round((nx * 0.5 + 0.5) * 255);
        d[i + 1] = Math.round((ny * 0.5 + 0.5) * 255);
        d[i + 2] = Math.round((nz * 0.5 + 0.5) * 255);
        d[i + 3] = 255;
      }
    }
    g.putImageData(img, 0, 0);
    const t = new THREE.CanvasTexture(c);
    t.wrapS = t.wrapT = THREE.RepeatWrapping;
    t.repeat.set(6, 1);
    t.anisotropy = 4;
    shared.brushedN = t;
    return t;
  }

  /** 旋钮顶盖的法线贴图：中间平、往外渐渐鼓起（车出来的黄铜件），再加一圈圈车纹。 */
  function radialNormal() {
    if (shared.radialN) return shared.radialN;
    const s = 128;
    const c = document.createElement("canvas");
    c.width = s;
    c.height = s;
    const g = c.getContext("2d");
    const img = g.createImageData(s, s);
    const d = img.data;
    for (let y = 0; y < s; y++) {
      for (let x = 0; x < s; x++) {
        const dx = ((x + 0.5) / s) * 2 - 1;
        const dy = ((y + 0.5) / s) * 2 - 1;
        const r = Math.min(1, Math.hypot(dx, dy));
        const tilt = r * r * 0.6 + Math.sin(r * 44) * 0.05;
        let nx = (r > 0.001 ? dx / r : 0) * tilt;
        let ny = (r > 0.001 ? -dy / r : 0) * tilt;
        let nz = 1;
        const len = Math.hypot(nx, ny, nz);
        nx /= len;
        ny /= len;
        nz /= len;
        const i = (y * s + x) * 4;
        d[i] = Math.round((nx * 0.5 + 0.5) * 255);
        d[i + 1] = Math.round((ny * 0.5 + 0.5) * 255);
        d[i + 2] = Math.round((nz * 0.5 + 0.5) * 255);
        d[i + 3] = 255;
      }
    }
    g.putImageData(img, 0, 0);
    shared.radialN = canvasTex(c);
    return shared.radialN;
  }

  /** 浮空铭牌的法线贴图：整块牌子微微鼓起，让它也映出环境里的明暗。 */
  function plateNormal() {
    if (shared.plateN) return shared.plateN;
    const w = 128;
    const h = 64;
    const c = document.createElement("canvas");
    c.width = w;
    c.height = h;
    const g = c.getContext("2d");
    const img = g.createImageData(w, h);
    const d = img.data;
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let nx = ((x + 0.5) / w - 0.5) * 0.5;
        let ny = (0.5 - (y + 0.5) / h) * 0.7;
        let nz = 1;
        const len = Math.hypot(nx, ny, nz);
        nx /= len;
        ny /= len;
        nz /= len;
        const i = (y * w + x) * 4;
        d[i] = Math.round((nx * 0.5 + 0.5) * 255);
        d[i + 1] = Math.round((ny * 0.5 + 0.5) * 255);
        d[i + 2] = Math.round((nz * 0.5 + 0.5) * 255);
        d[i + 3] = 255;
      }
    }
    g.putImageData(img, 0, 0);
    shared.plateN = canvasTex(c);
    return shared.plateN;
  }

  function brass(opts) {
    const o = Object.assign({}, opts || {});
    const kind = o.kind || "plain";
    const hasColor = o.color !== undefined;
    const noMap = o.map === false;
    delete o.kind;
    delete o.map;
    const m = new THREE.MeshStandardMaterial(Object.assign({
      color: 0xd6ab52,
      metalness: 0.9,
      roughness: 0.35,
      envMap: environment(),
      envMapIntensity: 1.0,
    }, o));
    if (kind === "brushed") {
      const t = brushedBrass();
      if (!noMap) m.map = t.map;
      m.normalMap = brushedNormal();
      m.roughnessMap = t.rough;
      m.roughness = 0.34;
      m.metalness = 0.92;
      if (!hasColor) m.color.set(0xffffff);
    } else if (kind === "knurl") {
      m.bumpMap = knurlBump();
      m.bumpScale = 1.4;
      m.metalness = 0.9;
    } else if (kind === "radial") {
      m.map = radialBrass();
      m.normalMap = radialNormal();
      if (!hasColor) m.color.set(0xffffff);
      m.roughness = 0.32;
      m.metalness = 0.9;
    }
    return m;
  }

  /* ---------- 渲染器 ---------- */

  function ensureRenderer() {
    if (renderer) return renderer;
    canvas = document.createElement("canvas");
    canvas.className = "ws-stage";
    canvas.tabIndex = -1;
    renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: false, powerPreference: "low-power" });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.setClearColor(0x04060f, 1);
    renderer.autoClear = false;
    renderer.localClippingEnabled = true;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.15;
    canvas.addEventListener("pointerdown", onDown);
    canvas.addEventListener("pointermove", onMove);
    canvas.addEventListener("pointerup", onUp);
    canvas.addEventListener("pointercancel", onUp);
    canvas.addEventListener("lostpointercapture", onUp);
    canvas.addEventListener("wheel", onWheel, { passive: false });
    return renderer;
  }

  /* ---------- 星空 ---------- */

  function fibonacci(i, n) {
    if (n <= 1) return new THREE.Vector3(0, 0, -1);
    const k = i + 0.5;
    const phi = Math.acos(1 - (2 * k) / n);
    const theta = Math.PI * (1 + Math.sqrt(5)) * k;
    return new THREE.Vector3(
      Math.cos(theta) * Math.sin(phi),
      Math.cos(phi),
      Math.sin(theta) * Math.sin(phi)
    );
  }

  /** 天穹贴图上一点 (u, v) 对应的方向，和 SphereGeometry 的 UV 口径一致。 */
  function domeDir(u, v, out) {
    const phi = u * Math.PI * 2;
    const theta = v * Math.PI;
    return out.set(-Math.cos(phi) * Math.sin(theta), Math.cos(theta), Math.sin(phi) * Math.sin(theta));
  }

  function buildSky() {
    sky = new THREE.Scene();
    skyCam = new THREE.PerspectiveCamera(fov, W / H, 0.1, 400);
    skyGroup = new THREE.Group();
    sky.add(skyGroup);

    const dome = new THREE.Mesh(
      new THREE.SphereGeometry(120, 40, 28),
      new THREE.MeshBasicMaterial({ map: skyTexture(), side: THREE.BackSide, depthWrite: false, toneMapped: false })
    );
    dome.renderOrder = -2;
    skyGroup.add(dome);

    // 背景星：按星等分几层（暗星多、亮星少），再沿银河带加一层密星；
    // 尺寸乘像素比，高分屏上才不会缩成一排小点。只做氛围，不参与拾取。
    const rnd = seeded(7);
    const pr = renderer ? renderer.getPixelRatio() : 1;
    const tmp = new THREE.Vector3();
    const addLayer = (count, size, opacity, kMin, kMax, band) => {
      const pos = new Float32Array(count * 3);
      const col = new Float32Array(count * 3);
      for (let i = 0; i < count; i++) {
        if (band) {
          const u = rnd();
          const v = 0.5 + Math.sin(u * Math.PI * 2) * 0.16 + (rnd() + rnd() + rnd() - 1.5) * 0.1;
          domeDir(u, Math.max(0.02, Math.min(0.98, v)), tmp).multiplyScalar(100);
          pos[i * 3] = tmp.x;
          pos[i * 3 + 1] = tmp.y;
          pos[i * 3 + 2] = tmp.z;
        } else {
          const y = rnd() * 2 - 1;
          const a = rnd() * Math.PI * 2;
          const s = Math.sqrt(1 - y * y);
          pos[i * 3] = Math.cos(a) * s * 100;
          pos[i * 3 + 1] = y * 100;
          pos[i * 3 + 2] = Math.sin(a) * s * 100;
        }
        const k = kMin + rnd() * (kMax - kMin);
        const t = rnd();
        col[i * 3] = k * (t < 0.18 ? 1.0 : t < 0.72 ? 0.95 : 0.86);
        col[i * 3 + 1] = k * (t < 0.18 ? 0.82 : t < 0.72 ? 0.95 : 0.93);
        col[i * 3 + 2] = k * (t < 0.18 ? 0.66 : 1.0);
      }
      const geo = new THREE.BufferGeometry();
      geo.setAttribute("position", new THREE.BufferAttribute(pos, 3));
      geo.setAttribute("color", new THREE.BufferAttribute(col, 3));
      const pts = new THREE.Points(geo, new THREE.PointsMaterial({
        size: size * pr, sizeAttenuation: false, vertexColors: true, transparent: true,
        opacity: opacity, depthWrite: false, toneMapped: false,
      }));
      pts.renderOrder = -1;
      skyGroup.add(pts);
      return pts;
    };
    addLayer(2600, 1.0, 0.5, 0.25, 0.7, false);
    addLayer(900, 1.0, 0.55, 0.25, 0.75, true);
    addLayer(420, 1.6, 0.8, 0.45, 1, false);
    const bright = addLayer(64, 2.4, 1, 0.8, 1, false);
    // 最亮的那几十颗各带一圈很小的光晕，打破「所有星都是同一个点」的感觉
    const glow = glowTexture();
    const bp = bright.geometry.getAttribute("position");
    const bc = bright.geometry.getAttribute("color");
    for (let i = 0; i < bp.count; i++) {
      const s = new THREE.Sprite(new THREE.SpriteMaterial({
        map: glow, color: new THREE.Color(bc.getX(i), bc.getY(i), bc.getZ(i)),
        transparent: true, opacity: 0.32, blending: THREE.AdditiveBlending,
        depthWrite: false, toneMapped: false,
      }));
      s.position.set(bp.getX(i), bp.getY(i), bp.getZ(i));
      s.scale.setScalar(1.5);
      skyGroup.add(s);
    }

    starGroup = new THREE.Group();
    skyGroup.add(starGroup);

    edgeLines = new THREE.LineSegments(
      new THREE.BufferGeometry(),
      new THREE.LineBasicMaterial({ vertexColors: true, transparent: true, opacity: 0.55, depthWrite: false })
    );
    skyGroup.add(edgeLines);
  }

  function moodColor(mood) {
    if (STAR_TINT[mood]) return STAR_TINT[mood];
    return 0xfff2d8;
  }

  function parseTime(value) {
    if (!value) return 0;
    const s = String(value).trim();
    const iso = /[zZ]|[+-]\d{2}:?\d{2}$/.test(s) ? s : s.replace(" ", "T") + "Z";
    const t = Date.parse(iso);
    return Number.isFinite(t) ? t : 0;
  }

  function buildStars(raw) {
    const list = Array.isArray(raw) ? raw : [];
    const maxImp = list.reduce((m, j) => Math.max(m, Number(j.importance) || 0), 0);
    const unit = maxImp > 1 ? maxImp : 1;
    const rnd = seeded(list.length * 31 + 5);
    const glow = glowTexture();
    const spike = spikeTexture();
    nodes = [];
    byId = new Map();
    starHalos = [];
    list.forEach((j, i) => {
      const pos = fibonacci(i, list.length).multiplyScalar(STAR_R);
      const imp = (Number(j.importance) || 0) / unit;
      const coreR = 0.045 + 0.05 * Math.min(1, imp);
      const baseColor = new THREE.Color(moodColor(j.mood));
      const core = new THREE.Sprite(new THREE.SpriteMaterial({
        map: coreTexture(), color: baseColor.clone(), transparent: true, opacity: 1,
        blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false,
      }));
      core.position.copy(pos);
      const coreScale = coreR * 2.8;
      core.scale.setScalar(coreScale);
      // 光晕收紧：早先一大团柔光像贴上去的发光球，现在只留贴着星核的一圈
      const halo = new THREE.Sprite(new THREE.SpriteMaterial({
        map: glow, color: baseColor.clone(), transparent: true, opacity: 0.6,
        blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false,
      }));
      halo.position.copy(pos);
      const haloScale = coreR * 6 + 0.25;
      halo.scale.setScalar(haloScale);
      // 重要的那几颗才给十字星芒
      let spikeSprite = null;
      let spikeScale = 0;
      if (imp > 0.55) {
        spikeSprite = new THREE.Sprite(new THREE.SpriteMaterial({
          map: spike, color: baseColor.clone(), transparent: true, opacity: 0.5,
          blending: THREE.AdditiveBlending, depthWrite: false, toneMapped: false,
        }));
        spikeSprite.position.copy(pos);
        spikeScale = coreR * 15 + 0.35;
        spikeSprite.scale.setScalar(spikeScale);
      }
      const ids = Array.isArray(j.character_ids)
        ? j.character_ids.map(Number)
        : (j.character_id == null ? [] : [Number(j.character_id)]);
      const node = {
        id: j.id,
        title: String(j.title || ""),
        summary: String(j.summary || ""),
        characterName: String(j.character_name || ""),
        characterIds: ids.filter((x) => Number.isFinite(x)),
        mood: String(j.mood || ""),
        createdAt: parseTime(j.created_at),
        importance: imp,
        pos,
        core,
        halo,
        spike: spikeSprite,
        coreR,
        coreScale,
        baseColor,
        haloScale,
        spikeScale,
        phase: rnd() * Math.PI * 2,
      };
      halo.userData.node = node;
      starGroup.add(core, halo);
      if (spikeSprite) starGroup.add(spikeSprite);
      starHalos.push(halo);
      nodes.push(node);
      byId.set(node.id, node);
    });
  }

  function visible(node) {
    if (filters.char != null && !node.characterIds.includes(filters.char)) return false;
    if (filters.mood != null && node.mood !== filters.mood) return false;
    if (filters.time !== "all" && node.createdAt) {
      const days = (Date.now() - node.createdAt) / 86400000;
      if (days > (filters.time === "7d" ? 7 : 30)) return false;
    }
    return true;
  }

  function rebuildEdges() {
    const pts = [];
    const cols = [];
    const base = new THREE.Color(0xcdb88c);
    const raw = Array.isArray(edges) ? edges : [];
    for (const e of raw) {
      const a = byId.get(e.source);
      const b = byId.get(e.target);
      if (!a || !b || !visible(a) || !visible(b)) continue;
      const k = 0.22 + 0.78 * Math.min(1, Math.max(0, Number(e.strength) || 0.5));
      pts.push(a.pos.x, a.pos.y, a.pos.z, b.pos.x, b.pos.y, b.pos.z);
      cols.push(base.r * k, base.g * k, base.b * k, base.r * k, base.g * k, base.b * k);
    }
    edgeLines.geometry.dispose();
    const geo = new THREE.BufferGeometry();
    geo.setAttribute("position", new THREE.Float32BufferAttribute(pts, 3));
    geo.setAttribute("color", new THREE.Float32BufferAttribute(cols, 3));
    edgeLines.geometry = geo;
  }

  function applyFilters() {
    let shown = 0;
    for (const n of nodes) {
      const vis = visible(n);
      if (vis) shown += 1;
      n.core.material.color.copy(n.baseColor).multiplyScalar(vis ? 1 : 0.2);
      n.core.scale.setScalar(vis ? n.coreScale : n.coreScale * 0.6);
      n.core.material.opacity = vis ? 1 : 0.25;
      n.halo.material.opacity = vis ? 0.42 : 0.03;
      n.halo.scale.setScalar(vis ? n.haloScale : n.haloScale * 0.6);
      if (n.spike) {
        n.spike.material.opacity = vis ? 0.5 : 0.03;
        n.spike.scale.setScalar(vis ? n.spikeScale : n.spikeScale * 0.6);
      }
    }
    rebuildEdges();
    if (selected && !visible(selected)) select(null);
    drawChart(shown);
    refreshA11y();
  }

  /* ---------- 底部黄铜面板 ---------- */

  /** 刻在面板上的字：一张透明贴图，不带牌底——字是刻在板子上的，不是浮在上面的卡片。 */
  function makeTextPlane(wPx, hPx, geometry) {
    const c = document.createElement("canvas");
    c.width = Math.round(wPx * 2);
    c.height = Math.round(hPx * 2);
    const tex = canvasTex(c);
    const mesh = new THREE.Mesh(
      geometry || new THREE.PlaneGeometry(wPx, hPx),
      new THREE.MeshBasicMaterial({ map: tex, transparent: true, depthWrite: false, toneMapped: false })
    );
    return { mesh, canvas: c, tex, w: wPx, h: hPx };
  }

  /** 一段弧带：以「正上方」为 0、向右为正的角度；UV 沿弧展开（u 沿弧、v 由内到外）。 */
  function arcBandGeo(r0, r1, a0, a1, seg) {
    const pos = [];
    const uv = [];
    const idx = [];
    for (let i = 0; i <= seg; i++) {
      const t = i / seg;
      const a = a0 + (a1 - a0) * t;
      const s = Math.sin(a);
      const c = Math.cos(a);
      pos.push(r0 * s, r0 * c, 0, r1 * s, r1 * c, 0);
      uv.push(t, 0, t, 1);
      if (i < seg) {
        const k = i * 2;
        idx.push(k, k + 2, k + 1, k + 1, k + 2, k + 3);
      }
    }
    const g = new THREE.BufferGeometry();
    g.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3));
    g.setAttribute("uv", new THREE.Float32BufferAttribute(uv, 2));
    g.setIndex(idx);
    g.computeVertexNormals();
    return g;
  }

  /** 弧带上的刻度：细线阴刻，短格 4.5px、每 5 格一条长格。 */
  function tickTexture(arcLen, bandH, tickPx) {
    const s = 2;
    const c = document.createElement("canvas");
    c.width = Math.max(64, Math.round(arcLen * s));
    c.height = Math.round(bandH * s);
    const g = c.getContext("2d");
    g.clearRect(0, 0, c.width, c.height);
    const n = Math.max(8, Math.round(arcLen / tickPx));
    for (let i = 0; i <= n; i++) {
      const x = Math.round((i / n) * (c.width - 2));
      const len = (i % 5 === 0 ? 9 : 4.5) * s;
      g.fillStyle = "rgba(255,240,205,.26)";
      g.fillRect(x + 1, 0, 1, len);
      g.fillStyle = "rgba(28,16,5,.8)";
      g.fillRect(x, 0, 1, len);
    }
    return canvasTex(c);
  }

  /** 选中范围那一段暖光：中间一道亮芯、上下化开。 */
  function glowStripTexture() {
    if (shared.glowStrip) return shared.glowStrip;
    const c = document.createElement("canvas");
    c.width = 4;
    c.height = 64;
    const g = c.getContext("2d");
    const grad = g.createLinearGradient(0, 0, 0, 64);
    grad.addColorStop(0, "rgba(255,200,110,0)");
    grad.addColorStop(0.38, "rgba(255,200,110,.2)");
    grad.addColorStop(0.5, "rgba(255,226,170,.4)");
    grad.addColorStop(0.62, "rgba(255,200,110,.2)");
    grad.addColorStop(1, "rgba(255,200,110,0)");
    g.fillStyle = grad;
    g.fillRect(0, 0, 4, 64);
    shared.glowStrip = canvasTex(c);
    return shared.glowStrip;
  }

  /** 时间游标：一只带滚花边的小黄铜盘，中心嵌一颗暗红宝石；沿弧滑动，落在刻度的档位上。 */
  function makeCursor(knob) {
    const group = new THREE.Group();
    const shadow = new THREE.Mesh(new THREE.CircleGeometry(19, 24), shadowMaterial());
    shadow.position.set(2, -3, -1.6);
    group.add(shadow);
    const side = brass({ kind: "knurl", color: 0xc0954a, roughness: 0.44 });
    const top = brass({ kind: "radial" });
    const disc = new THREE.Mesh(new THREE.CylinderGeometry(12, 13.5, 7, 36), [side, top, top]);
    disc.rotation.x = Math.PI / 2;
    group.add(disc);
    const jewel = new THREE.Mesh(
      new THREE.SphereGeometry(4.8, 20, 14),
      new THREE.MeshStandardMaterial({
        color: 0x7a1420, metalness: 0.1, roughness: 0.16,
        envMap: environment(), envMapIntensity: 1.3, emissive: 0x2a0308,
      })
    );
    jewel.position.z = 4.4;
    jewel.scale.set(1, 1, 0.7);
    group.add(jewel);
    const owner = {
      onTap: () => cycle(knob),
      onDrag: (x) => dragCursor(knob, x),
      onDragEnd: () => { knob.dragging = false; },
    };
    disc.userData.owner = jewel.userData.owner = owner;
    hudPickables.push(disc, jewel);
    knob.group = group;
    knob.disc = disc;
    knob.kind = "cursor";
    return knob;
  }

  /** 把游标放到它在弧上的位置，并点亮「游标 → 右端」这一段。 */
  function placeCursor(knob) {
    const g = hudGeo;
    if (!g || !knob.group) return;
    const a = g.a0 + (g.a1 - g.a0) * knob.pos;
    knob.group.position.set(W / 2 + Math.sin(a) * g.R, g.centerUp + Math.cos(a) * g.R, 5);
    const s = cursor.strip;
    if (s) {
      s.geometry.dispose();
      s.geometry = arcBandGeo(g.R - 4.5, g.R + 4.5, a, g.a1 + 0.012, 24);
    }
  }

  /** 拖游标：跟着手指走，吸到最近的档位，档位变了就立刻筛。 */
  function dragCursor(knob, clientX) {
    const g = hudGeo;
    if (!g) return;
    const rect = canvas.getBoundingClientRect();
    const x = ((clientX - rect.left) / rect.width) * W;
    const t = Math.max(0, Math.min(1, (g.angleAt(x - W / 2) - g.a0) / (g.a1 - g.a0)));
    let best = 0;
    for (let i = 1; i < knob.stops.length; i++) {
      if (Math.abs(knob.stops[i] - t) < Math.abs(knob.stops[best] - t)) best = i;
    }
    knob.dragging = true;
    knob.pos = t;
    knob.targetPos = knob.stops[best];
    placeCursor(knob);
    if (best !== knob.index) {
      knob.index = best;
      if (knob.onCycle) knob.onCycle(knob.values[best].value);
    }
  }

  function reducedMotion() { return REDUCED || document.body.classList.contains("still"); }

  // The card and pull tab sit behind the brass lip. All hit coordinates are
  // measured on the moving paper, so print and touch stay together.
  let chart = null, chartOpen = false, lift = 0, pulling = false, rolePage = 0;
  let keepView = false, liftFrom = 0, liftStarted = 0;

  function setChart(opened) {
    liftFrom = lift;
    liftStarted = performance.now();
    chartOpen = opened;
    pulling = false;
    if (reducedMotion()) lift = Number(opened);
    if (opened) select(null);
    placeChart();
    refreshA11y();
  }

  function placeChart() {
    if (!chart) return;
    if (focuser) focuser.mount.visible = !chartOpen && lift === 0;
    chart.group.position.y = chart.base + chart.travel * lift;
    // The carrier follows the slot while the exposed sheet flexes in its own space.
    chart.group.rotation.x = .15 - .07 * lift;
    chart.group.rotation.z = .012 + .014 * lift;
    const bend = reducedMotion() ? 0 : lift;
    if (chart.bend === bend) return;
    chart.bend = bend;
    for (const part of [chart.face, chart.tab]) {
      const geo = part.mesh.geometry;
      const pos = geo.attributes.position, tint = geo.attributes.color;
      const rest = part.rest;
      for (let i = 0; i < pos.count; i++) {
        const x = rest[i * 3], y = rest[i * 3 + 1], z = rest[i * 3 + 2];
        // Below the lip the sheet stays flat. The free edge curls a little
        // farther than the edge held by the tab. Preserve arc length along each strip.
        const exposed = Math.max(0, y + chart.travel * lift - 12);
        const across = x / chart.w + .5;
        const curvature = bend * (.20 + .32 * across * across) / chart.travel;
        const angle = curvature * exposed;
        const sin = Math.sin(angle), cos = Math.cos(angle);
        const rise = curvature ? sin / curvature : exposed;
        const curl = curvature ? 2 * Math.sin(angle / 2) ** 2 / curvature : 0;
        pos.setXYZ(i, x, y - exposed + rise - z * sin, curl + z * cos);
        const light = 1 - .32 * sin;
        tint.setXYZ(i, light, light, light);
      }
      pos.needsUpdate = tint.needsUpdate = true;
      geo.computeBoundingBox();
      geo.computeBoundingSphere();
    }
  }

  // Front, reverse and cut edges share the same transverse folds. Paper and ink
  // use the original UVs so a printed row remains its own hit target as it bends.
  function chartPaper(w, h, tw, th, isTab, stock) {
    const left = -w / 2, width = isTab ? tw : w;
    const height = isTab ? th : h, bottom = isTab ? 0 : -h;
    const tongueCols = 6;
    const rows = isTab ? 12 : 30, cols = isTab ? tongueCols : 16, pitch = cols + 1;
    const pos = [], uv = [], indices = [];
    const vertex = (x, y, z) => {
      pos.push(x, y, z);
      uv.push((x - left) / width, (y - bottom) / height);
      return pos.length / 3 - 1;
    };
    for (const z of [2, 0]) {
      for (let row = 0; row <= rows; row++) {
        const y = bottom + height * row / rows;
        // The tongue narrows into a sloped shoulder, with rounded top corners.
        const corner = isTab ? Math.max(0, y - (th - 7)) : 0;
        const inset = 7 - Math.sqrt(Math.max(0, 49 - corner * corner));
        const x0 = left + inset, x1 = left + width - (isTab ? y / th * 10 + inset : 0);
        for (let col = 0; col <= cols; col++) {
          const x = col <= tongueCols
            ? x0 + (isTab ? x1 - x0 : tw) * col / tongueCols
            : left + tw + (w - tw) * (col - tongueCols) / (cols - tongueCols);
          vertex(x, y, z);
        }
      }
    }
    const layer = (rows + 1) * pitch;
    for (const offset of [0, layer]) {
      for (let row = 0; row < rows; row++) {
        for (let col = 0; col < cols; col++) {
          const a = offset + row * pitch + col, b = a + pitch;
          if (offset) indices.push(a, b, a + 1, b, b + 1, a + 1);
          else indices.push(a, a + 1, b, b, a + 1, b + 1);
        }
      }
    }
    const edge = (a, b) => indices.push(a, a + layer, b, b, a + layer, b + layer);
    for (let row = 0; row < rows; row++) {
      const a = row * pitch;
      edge(a + pitch, a);
      edge(a + cols, a + cols + pitch);
    }
    for (let col = 0; col < cols; col++) {
      if (!isTab) edge(col, col + 1);
      if (isTab || col >= tongueCols) edge(rows * pitch + col + 1, rows * pitch + col);
    }
    const geo = new THREE.BufferGeometry();
    geo.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3).setUsage(THREE.DynamicDrawUsage));
    geo.setAttribute("color", new THREE.Float32BufferAttribute(new Float32Array(pos.length).fill(1), 3)
      .setUsage(THREE.DynamicDrawUsage));
    geo.setAttribute("uv", new THREE.Float32BufferAttribute(uv, 2));
    geo.setIndex(indices);
    const frontCount = rows * cols * 6;
    geo.addGroup(0, frontCount, 0);
    geo.addGroup(frontCount, indices.length - frontCount, 1);
    geo.computeVertexNormals();
    const part = makeTextPlane(width, height, geo);
    const ink = part.mesh.material;
    ink.vertexColors = true;
    ink.transparent = false;
    ink.depthWrite = true;
    part.mesh.material = [ink, stock];
    part.rest = geo.attributes.position.array.slice();
    return part;
  }

  function makeChart(arcUp) {
    const w = Math.min(418, W - 34);
    const h = Math.max(150, Math.min(285, H * .43));
    const group = new THREE.Group();
    group.rotation.order = "ZXY";
    group.position.set(Math.min(W / 2, w / 2 + 24), 0, -10);

    // Cut the index tab and sheet from one outline with a continuous left edge.
    const tw = Math.min(138, w * .44), th = 39;
    const left = -w / 2;
    const stock = new THREE.MeshStandardMaterial({color: 0xc6b18e, roughness: .94, flatShading: true});
    const face = chartPaper(w, h, tw, th, false, stock);
    const tab = chartPaper(w, h, tw, th, true, stock);
    // Clip the paper inside the curved slot, including its thin side faces.
    // Four chords sit just inside the polished lip; the lip covers their joins.
    const lipRadius = hudGeo.R + LIMB;
    const lipY = x => hudGeo.centerUp + Math.sqrt(lipRadius ** 2 - (x - W / 2) ** 2);
    const slot = [];
    for (let i = 0; i < 4; i++) {
      const x = W * i / 4, next = W * (i + 1) / 4;
      const slope = (lipY(next) - lipY(x)) / (next - x);
      const normal = new THREE.Vector3(-slope, 1, 0).normalize();
      slot.push(new THREE.Plane().setFromNormalAndCoplanarPoint(normal, new THREE.Vector3(x, lipY(x), 0)));
    }
    for (const part of [face.mesh, tab.mesh]) {
      for (const material of part.material) {
        material.clippingPlanes = slot;
        material.clipIntersection = true;
      }
      group.add(part);
    }
    hudGroup.add(group);
    const base = arcUp(group.position.x + left + tw / 2 - W / 2) + LIMB - 12;
    chart = {group,face,tab,w,h,base,travel:h+22,actions:[]};
    const tabOwner = {
      onTap: () => setChart(!chartOpen),
      onDrag: (_, y) => {
        pulling = true;
        lift = THREE.MathUtils.clamp(drag.startLift + (drag.y-y)/chart.travel,0,1);
        placeChart();
      },
      onDragEnd: () => { if (pulling) setChart(dragEndLift()); },
    };
    function dragEndLift() {
      return Math.abs(lift - Number(chartOpen)) > .08 ? !chartOpen : chartOpen;
    }
    tab.mesh.userData.owner = tabOwner;
    face.mesh.userData.owner = {...tabOwner, onTap: (_, __, hit) => {
      const x=hit.uv.x*w, y=(1-hit.uv.y)*h;
      const action=chart.actions.find(a=>x>=a.x && x<a.x+a.w && y>=a.y && y<a.y+a.h);
      action?.run();
    }};
    hudPickables.push(tab.mesh,face.mesh);
    placeChart();
    drawChart();
  }

  function drawChart(shown=nodes.filter(visible).length) {
    if (!chart) return;
    const {face,tab,w,h}=chart;
    const tg=tab.canvas.getContext("2d");
    tg.fillStyle="#c6af83";
    tg.fillRect(0,0,tab.canvas.width,tab.canvas.height);
    tg.textAlign="left";tg.textBaseline="middle";tg.fillStyle="#463c30";
    const tabText=labels.title+" · "+shown+" "+labels.countUnit;
    fitText(tg,tabText,tab.canvas.width-30,30,600,SERIF);
    tg.fillText(tabText,28,tab.canvas.height*.46,tab.canvas.width-56);
    tab.tex.needsUpdate=true;
    const g=face.canvas.getContext("2d");
    g.save();g.scale(face.canvas.width/w,face.canvas.height/h);
    const wash=g.createLinearGradient(0,0,w,h);
    wash.addColorStop(0,"#efe3c7");wash.addColorStop(.55,"#e5d7b6");wash.addColorStop(1,"#cdbd9a");
    g.fillStyle=wash;g.fillRect(0,0,w,h);
    const rnd=seeded(918);
    for(let i=0;i<w*h/27;i++){
      const x=rnd()*w,y=rnd()*h;
      g.fillStyle=i%3?"rgba(80,58,32,.07)":"rgba(255,255,239,.26)";
      g.fillRect(x,y,.5+rnd()*2,.65);
    }
    g.save();g.strokeStyle="rgba(66,86,87,.14)";g.lineWidth=.65;
    for(const r of [24,48,72]){g.beginPath();g.arc(w*.83,12,r,0,Math.PI*2);g.stroke();}
    for(let i=0;i<12;i++){const a=i*Math.PI/6;g.beginPath();g.moveTo(w*.83,12);g.lineTo(w*.83+75*Math.cos(a),12+75*Math.sin(a));g.stroke();}
    g.restore();
    const actions=chart.actions=[];
    function line(y){
      g.strokeStyle="#a79a7c";g.lineWidth=.7;g.beginPath();g.moveTo(12,y);g.lineTo(w-12,y);g.stroke();
    }
    function print(text,x,y,width,size,color="#383b32",weight=500){
      g.fillStyle=color;g.textBaseline="middle";g.textAlign="left";
      g.font=weight+" "+size+"px "+SERIF;g.fillText(text,x,y,width);
    }
    function area(x,y,aw,ah,label,run){actions.push({x,y,w:aw,h:ah,label,run});}
    print(labels.chart+"  /  "+labels.character,14,19,w-118,18,"#313e3a",650);
    const roles=[{id:null,name:labels.all},...currentCharacters];
    const top=44,bottom=h-65,rows=Math.max(1,Math.floor((bottom-top)/35));
    const per=2*rows,pages=Math.ceil(roles.length/per),rowH=(bottom-top)/rows;
    rolePage=Math.max(0,Math.min(rolePage,pages-1));
    if(pages>1){
      for(const [delta,mark,x] of [[-1,"‹",w-94],[1,"›",w-34]]){
        const target=rolePage+delta;
        if(target<0 || target>=pages)continue;
        print(mark,x+8,20,20,22);
        area(x,0,32,40,delta<0?labels.previous:labels.next,()=>{rolePage=target;drawChart();refreshA11y();});
      }
      print((rolePage+1)+"/"+pages,w-58,20,30,11);
    }
    line(34);
    g.strokeStyle="rgba(110,98,75,.23)"; g.lineWidth=.7;
    for(let row=1;row<rows;row++){
      const y=top+row*rowH;g.beginPath();g.moveTo(12,y);g.lineTo(w-12,y);g.stroke();
    }
    roles.slice(rolePage*per,(rolePage+1)*per).forEach((role,i)=>{
      const col=i%2,row=Math.floor(i/2),cw=(w-24)/2;
      const x=12+col*cw,y=top+row*rowH,selected=role.id===filters.char;
      if(selected)print("✓",x+1,y+rowH/2,18,18,"#894738");
      print(role.name,x+22,y+rowH/2,cw-27,16,selected?"#354b58":"#4c493c");
      area(x,y,cw,rowH,role.name,()=>{filters.char=role.id;applyFilters();});
    });
    line(bottom+1);
    const half=(w-24)/2;
    for(const [i,key] of ["mood","domain"].entries()){
      const k=knobs.find(k=>k.key===key);
      const label=(k.dim?k.dim+" · ":"")+k.values[k.index].label;
      print(label,14+i*half,bottom+16,half-8,13,"#4b544d");
      area(12+i*half,bottom,half,32,label,()=>cycle(k));
    }
    line(h-33);
    if(handlers.onLibrary){
      print(labels.browse+"  ›",15,h-15,w*.55,14,"#374e5a",600);
      area(0,h-33,w*.62,33,labels.browse,openLibrary);
    }
    print(labels.collapse+"  ↓",w*.72,h-15,w*.25,13);
    area(w*.62,h-33,w*.38,33,labels.collapse,()=>setChart(false));
    g.restore();face.tex.needsUpdate=true;
  }

  function cycle(knob) {
    knob.index = (knob.index + 1) % knob.values.length;
    knob.target = knob.angle + (Math.PI * 2) / Math.max(2, knob.values.length);
    if (knob.kind === "cursor") knob.targetPos = knob.stops[knob.index];
    drawChart();
    const v = knob.values[knob.index].value;
    if (knob.onCycle) knob.onCycle(v);
    // 筛完若视野里一颗都不剩，就把最亮的可见星转过来，别让屏幕空着
    if (knob.dim && !nodes.some((n) => visible(n) && onScreen(n))) {
      const list = nodes.filter(visible);
      if (list.length) aimAt(list.reduce((a, b) => (b.importance > a.importance ? b : a)));
    }
    refreshA11y();
  }

  function makePlateMesh(wPx, hPx) {
    const c = document.createElement("canvas");
    c.width = Math.round(wPx * 2);
    c.height = Math.round(hPx * 2);
    const tex = canvasTex(c);
    const mesh = new THREE.Mesh(
      new THREE.BoxGeometry(wPx, hPx, 5),
      new THREE.MeshStandardMaterial({
        map: tex, normalMap: plateNormal(), normalScale: new THREE.Vector2(0.6, 0.6),
        metalness: 0.5, roughness: 0.42,
        envMap: environment(), envMapIntensity: 0.9,
      })
    );
    // 牌底下一层软阴影：压在星空上才像一块真的牌子
    const shadow = new THREE.Mesh(new THREE.PlaneGeometry(wPx + 44, hPx + 44), shadowMaterial());
    shadow.userData.passPointer = true;
    shadow.position.set(3, -6, -3);
    mesh.add(shadow);
    return { mesh, canvas: c, tex, w: wPx, h: hPx, shadow };
  }

  function paintBrassPlate(g, w, h) {
    g.clearRect(0, 0, w, h);
    const r = Math.min(10, h * 0.14);
    g.save();
    roundRect(g, 0, 0, w, h, r);
    g.clip();
    g.drawImage(brushedBrass().image, 0, 0, w, h);
    // 压一层旧铜色：牌面是哑光的旧黄铜，不是亮金
    g.fillStyle = "rgba(74,58,34,0.46)";
    g.fillRect(0, 0, w, h);
    const rnd = seeded(w * 7 + h * 13);
    for (let i = 0; i < 9; i++) {
      const x = rnd() * w;
      const y = rnd() * h;
      const rr = 18 + rnd() * 60;
      const blob = g.createRadialGradient(x, y, 0, x, y, rr);
      blob.addColorStop(0, "rgba(40,34,22," + (0.1 + rnd() * 0.12).toFixed(3) + ")");
      blob.addColorStop(1, "rgba(40,34,22,0)");
      g.fillStyle = blob;
      g.fillRect(x - rr, y - rr, rr * 2, rr * 2);
    }
    const shade = g.createLinearGradient(0, 0, 0, h);
    shade.addColorStop(0, "rgba(255,238,200,.08)");
    shade.addColorStop(1, "rgba(20,12,4,.12)");
    g.fillStyle = shade;
    g.fillRect(0, 0, w, h);
    g.restore();
    // 薄板边：外圈一道暗线，上沿一道很淡的受光
    g.lineWidth = 2;
    g.strokeStyle = "rgba(22,14,5,.6)";
    roundRect(g, 1, 1, w - 2, h - 2, r - 1);
    g.stroke();
    g.lineWidth = 1;
    g.strokeStyle = "rgba(255,240,205,.22)";
    g.beginPath();
    g.moveTo(r + 2, 2.5);
    g.lineTo(w - r - 2, 2.5);
    g.stroke();
    // 两头各一颗一字螺丝
    screw(g, 12, h / 2, 4.6, 0);
    screw(g, w - 12, h / 2, 4.6, 2);
  }

  function setFocus(value) {
    focusValue = THREE.MathUtils.clamp(value, 0, 1);
    focuser.dial.rotation.z = (.5 - focusValue) * focusTravel;
    if (focusInput) focusInput.value = String(Math.round(focusValue * 100));
    handlers.onFocus?.(focusValue);
  }

  function makeFocuser(arcUp) {
    const mount = new THREE.Group();
    const x = W - 37;
    mount.position.set(x, arcUp(x - W / 2) + LIMB + 32, 9);
    const bronze = brass({kind: "brushed", color: 0x795736, roughness: .64});
    const gold = brass({kind: "radial", color: 0xb69565, roughness: .48});
    const stem = new THREE.Mesh(new THREE.BoxGeometry(31, 40, 6), bronze);
    stem.position.set(0, -25, -4);
    mount.add(stem);
    const washer = new THREE.Mesh(new THREE.CylinderGeometry(25, 24, 5, 64), bronze);
    washer.rotation.x = Math.PI / 2;
    mount.add(washer);
    const dial = new THREE.Group();
    dial.position.z = 4;
    mount.add(dial);
    const rim = new THREE.CylinderGeometry(19, 20, 8, 72);
    const pos = rim.attributes.position;
    for (let i = 0; i < pos.count; i++) {
      const px = pos.getX(i), pz = pos.getZ(i);
      const tooth = Math.round(Math.atan2(px, pz) * 36 / Math.PI);
      if (tooth % 2) pos.setXYZ(i, px * .934, pos.getY(i), pz * .934);
    }
    rim.computeVertexNormals();
    const drum = new THREE.Mesh(rim, brass({kind: "knurl", color: 0x886b49}));
    drum.rotation.x = Math.PI / 2;
    dial.add(drum);
    const cap = new THREE.Mesh(new THREE.CylinderGeometry(15.3, 17, 2.5, 48), gold);
    cap.rotation.x = Math.PI / 2;
    cap.position.z = 4;
    dial.add(cap);
    const index = new THREE.Mesh(new THREE.BoxGeometry(2, 8, .7),
      new THREE.MeshBasicMaterial({color: 0x463321}));
    index.position.set(0, 10.8, 5.4);
    dial.add(index);
    const marks = [];
    for (let i = 0; i <= 12; i++) {
      const angle = (i / 12 - .5) * focusTravel;
      const sx = Math.sin(angle), sy = Math.cos(angle);
      const inner = i % 3 === 0 ? 20.6 : 22.2;
      marks.push(inner * sx, inner * sy, 2.7, 24 * sx, 24 * sy, 2.7);
    }
    const ticks = new THREE.BufferGeometry();
    ticks.setAttribute("position", new THREE.Float32BufferAttribute(marks, 3));
    mount.add(new THREE.LineSegments(ticks, new THREE.LineBasicMaterial({color: 0xe0c298})));
    const caption = makeTextPlane(36, 13);
    const g = caption.canvas.getContext("2d");
    g.textAlign = "center";
    g.textBaseline = "middle";
    const label = labels.focus || "Focus";
    fitText(g, label, caption.canvas.width - 4, 21, 600, SERIF);
    g.fillStyle = "#ead7b2";
    g.fillText(label, caption.canvas.width / 2, caption.canvas.height / 2);
    caption.tex.needsUpdate = true;
    caption.mesh.position.set(0, -31, .2);
    mount.add(caption.mesh);

    let lastAngle = 0, cx = 0, cy = 0, linear = false;
    const owner = {
      onGrip(px, py) {
        const rect = canvas.getBoundingClientRect();
        cx = rect.left + mount.position.x;
        cy = rect.top + H - mount.position.y;
        linear = Math.hypot(px - cx, py - cy) < 10;
        lastAngle = Math.atan2(py - cy, px - cx);
      },
      onDrag(px, py) {
        if (linear) {
          const dx = px - drag.lx, dy = drag.ly - py;
          setFocus(focusValue + (Math.abs(dx) > Math.abs(dy) ? dx : dy) / 120);
        } else {
          if (Math.hypot(px - cx, py - cy) < 5) return;
          const angle = Math.atan2(py - cy, px - cx);
          const delta = angle - lastAngle;
          setFocus(focusValue + Math.atan2(Math.sin(delta), Math.cos(delta)) / focusTravel);
          lastAngle = angle;
        }
        drag.lx = px;
        drag.ly = py;
      },
      onTap() {}, // A stationary finger holds its setting.
    };
    hudGroup.add(mount);
    hudPickables.push(stem, washer);
    for (const part of dial.children) {
      part.userData.owner = owner;
      hudPickables.push(part);
    }
    mount.visible = !chartOpen && lift === 0;
    focuser = {mount, dial, owner};
    dial.rotation.z = (.5 - focusValue) * focusTravel;
  }

  function buildHud() {
    if (hud) disposeTree(hud);
    chart = null;
    hud = new THREE.Scene();
    // 正交相机往后退 300：面板物件都在 z≈-20~30，退后之后拾取射线才从它们前面出发。
    hudCam = new THREE.OrthographicCamera(0, W, H, 0, -400, 400);
    hudCam.position.z = 300;
    hud.add(new THREE.HemisphereLight(0xfff1d6, 0x2a1c0a, 0.95));
    const key = new THREE.DirectionalLight(0xffe2b0, 1.9);
    key.position.set(-0.6, 1, 1.4);
    hud.add(key);
    hudGroup = new THREE.Group();
    hud.add(hudGroup);
    hudGroup.add(vignetteMesh());
    hudPickables = [];
    knobs = [];
    cursor = null;

    const sag = Math.max(12, Math.min(22, W * 0.04));
    const R = (W * W) / 4 / (2 * sag) + sag / 2;
    // 圆心在屏幕下方：弧带是一道向上拱起的弧（中间高、两侧低）
    const centerUp = PANEL_H - R;
    const arcUp = (dx) => centerUp + Math.sqrt(Math.max(0, R * R - dx * dx));
    const half = Math.asin(Math.min(0.98, (W / 2 + 36) / R));
    const angleAt = (dx) => Math.asin(Math.max(-1, Math.min(1, dx / R)));
    const x0 = -W / 2 + Math.min(72,W*.14);
    const x1 = W / 2 - Math.min(100,W*.29);
    const a0 = angleAt(x0);
    const a1 = angleAt(x1);
    hudGeo = { R, centerUp, arcUp, half, angleAt, a0, a1 };

    // 弧带本体：一段平直的黄铜弧板（星盘的「肢」）。贴图横向按屏幕像素铺，
    // 纵向把整条弧带映射到法线贴图的 0.3~0.7——缓弧正好让中段映到柔光箱（一条横向高光带）。
    const limbGeo = arcBandGeo(R - LIMB, R + LIMB, -half, half, 96);
    const lpos = limbGeo.getAttribute("position");
    const luv = limbGeo.getAttribute("uv");
    for (let i = 0; i < lpos.count; i++) {
      const r = Math.hypot(lpos.getX(i), lpos.getY(i));
      luv.setXY(i, lpos.getX(i) / 3072, 0.3 + (0.4 * (r - (R - LIMB))) / (2 * LIMB));
    }
    const patina=brass({kind:"brushed",color:0x916f49,envMapIntensity:.46});
    patina.roughness=.68;
    const limb = new THREE.Mesh(limbGeo, patina);
    limb.position.set(W / 2, centerUp, 0);
    hudGroup.add(limb);
    // 弧带下沿到屏幕底之间垫一块同材质的底板（贴图坐标对齐，看起来是同一块铜）
    const fpos = [];
    const fuv = [];
    const fidx = [];
    for (let i = 0; i <= 48; i++) {
      const x = (W * i) / 48;
      const top = arcUp(x - W / 2) - LIMB + 1;
      const bottom = -2;
      const u = (x - W / 2) / 3072;
      fpos.push(x, bottom, 0, x, top, 0);
      fuv.push(u, 0.3 - (0.4 * (top - bottom)) / (2 * LIMB), u, 0.3);
      if (i < 48) {
        const k = i * 2;
        fidx.push(k, k + 2, k + 1, k + 1, k + 2, k + 3);
      }
    }
    const fillGeo = new THREE.BufferGeometry();
    fillGeo.setAttribute("position", new THREE.Float32BufferAttribute(fpos, 3));
    fillGeo.setAttribute("uv", new THREE.Float32BufferAttribute(fuv, 2));
    fillGeo.setIndex(fidx);
    fillGeo.computeVertexNormals();
    const fill = new THREE.Mesh(fillGeo, patina);
    fill.position.set(0, 0, -2);
    hudGroup.add(fill);
    // 上沿一道抛光亮边：板子有厚度才不像一张贴图
    const lip = new THREE.Mesh(
      new THREE.TorusGeometry(R + LIMB, 1.5, 8, 96, half * 2),
      brass({ color: 0xb58d55, roughness: .43 })
    );
    lip.rotation.z = Math.PI / 2 - half;
    lip.position.set(W / 2, centerUp, 1.2);
    hudGroup.add(lip);

    // 刻度：细线阴刻；游标的三个档位正好落在长刻度上
    const arcLen = R * (a1 - a0);
    const ticks = new THREE.Mesh(
      arcBandGeo(R - LIMB, R + LIMB, a0 - 0.004, a1 + 0.004, 64),
      new THREE.MeshBasicMaterial({
        map: tickTexture(arcLen, LIMB * 2, arcLen / 40), transparent: true, depthWrite: false, toneMapped: false,
      })
    );
    ticks.position.set(W / 2, centerUp, 0.5);
    hudGroup.add(ticks);

    // 选中范围：游标到右端这一段被暖光点亮
    const strip = new THREE.Mesh(
      new THREE.BufferGeometry(),
      new THREE.MeshBasicMaterial({
        map: glowStripTexture(), transparent: true, depthWrite: false,
        blending: THREE.AdditiveBlending, toneMapped: false,
      })
    );
    strip.position.set(W / 2, centerUp, 0.8);
    hudGroup.add(strip);

    const groove = new THREE.Mesh(arcBandGeo(R-5,R+5,a0-.002,a1+.002,64),
      new THREE.MeshStandardMaterial({color:0x463c30,roughness:.87}));
    groove.position.set(W/2,centerUp,.7);hudGroup.add(groove);
    const moods = [{ value: null, label: labels.all || "" }].concat(
      currentMoods.map((m) => ({ value: m, label: m }))
    );
    const defs = [
      { key: "time", kind: "cursor", dim: labels.time || "", stops: [0, 0.5, 1], values: [
        { value: "all", label: labels.all || "" },
        { value: "30d", label: labels.near30 || "" },
        { value: "7d", label: labels.near7 || "" },
      ], onCycle: (v) => { filters.time = v; applyFilters(); } },

      { key: "mood", kind: "glyph", symbol: "moon", dim: labels.mood || "", values: moods,
        onCycle: (v) => { filters.mood = v; applyFilters(); } },
      { key: "domain", kind: "glyph", symbol: "diamond", dim: "", values: [
        { value: "shared", label: labels.domainShared || "" },
        { value: "private", label: labels.domainPrivate || "" },
      ], onCycle: (v) => { filters.domain = v; request(); } },
    ];
    if (!currentCharacters.some(c=>c.id===filters.char)) filters.char=null;
    defs.forEach((def) => {
      const knob = {
        key: def.key, dim: def.dim, values: def.values, index: 0, onCycle: def.onCycle, kind: def.kind,
        symbol: def.symbol, stops: def.stops || [0, 1], pos: 0, targetPos: 0, angle: 0, target: 0,
        dragging: false,
      };
      let idx = knob.values.findIndex((v) => v.value === filters[def.key]);
      if (idx < 0) {
        idx = 0;
        filters[def.key] = knob.values[0].value;
      }
      knob.index = idx;
      if (def.kind === "cursor") {
        makeCursor(knob);
        knob.pos = knob.targetPos = knob.stops[idx];
        cursor = knob;
        cursor.strip = strip;
        hudGroup.add(knob.group);
        placeCursor(knob);
        knob.group.scale.setScalar(.76);
        knob.values.forEach((v,i)=>{
          const a=a0+(a1-a0)*knob.stops[i], dx=Math.sin(a)*R;
          const maxWidth=Math.min(88,(x1-x0)*.44);
          const measure=document.createElement("canvas").getContext("2d");
          fitText(measure,v.label,2*maxWidth-4,24,600,SERIF);
          const width=Math.min(maxWidth,Math.ceil(measure.measureText(v.label).width/2)+6);
          const caption=makeTextPlane(width,17);
          const g=caption.canvas.getContext("2d");
          g.textAlign="center";g.textBaseline="middle";g.font=measure.font;
          g.fillStyle="#eee1c3";g.fillText(v.label,caption.canvas.width/2,caption.canvas.height/2);
          caption.tex.needsUpdate=true;
          caption.mesh.userData.owner={onTap:()=>{knob.index=i;knob.targetPos=knob.stops[i];knob.onCycle(v.value);}};
          hudPickables.push(caption.mesh);
          caption.mesh.position.set(W/2+dx,arcUp(dx)-18,2);hudGroup.add(caption.mesh);
        });
      }
      knobs.push(knob);
    });
    makeChart(arcUp);
    makeFocuser(arcUp);

    // Hinged return lever at the right end of the rim.
    const cgroup = new THREE.Group();
    const cshadow = new THREE.Mesh(new THREE.CircleGeometry(22, 24), shadowMaterial());
    cshadow.position.set(2, -3, 0.6);
    cgroup.add(cshadow);
    const cside = brass({ kind: "knurl", color: 0xc0954a, roughness: 0.44 });
    const ctop = brass({ kind: "radial" });
    const cdisc = new THREE.Mesh(new THREE.CylinderGeometry(15, 17, 10, 36), [cside, ctop, ctop]);
    cdisc.rotation.x = Math.PI / 2;
    cgroup.add(cdisc);
    const ccap = new THREE.Mesh(new THREE.CylinderGeometry(9, 9.5, 3, 28), brass({ kind: "radial" }));
    ccap.rotation.x = Math.PI / 2;
    ccap.position.z = 6;
    cgroup.add(ccap);
    const cCanvas = document.createElement("canvas");
    cCanvas.width = 128;
    cCanvas.height = 64;
    const cTex = canvasTex(cCanvas);
    const cg = cCanvas.getContext("2d");
    paintTag(cg, cCanvas.width, cCanvas.height);
    cg.textAlign = "center";
    cg.textBaseline = "middle";
    cg.font = `700 30px ${FONT}`;
    engrave(cg, labels.back || "", cCanvas.width / 2, cCanvas.height / 2 + 5);
    cTex.needsUpdate = true;
    const cLabel = new THREE.Mesh(
      new THREE.BoxGeometry(64, 32, 3),
      new THREE.MeshStandardMaterial({
        map: cTex, normalMap: plateNormal(), normalScale: new THREE.Vector2(0.6, 0.6),
        metalness: 0.5, roughness: 0.42,
        envMap: environment(), envMapIntensity: 0.9,
        transparent: true, alphaTest: 0.35,
      })
    );
    cLabel.position.set(52, 0, 6);
    cgroup.add(cLabel);
    cgroup.scale.setScalar(.68);
    cgroup.position.set(W-61, arcUp(W/2-50), 9);
    hudGroup.add(cgroup);
    const backOwner = { onTap: () => close() };
    cdisc.userData.owner = ccap.userData.owner = cLabel.userData.owner = backOwner;
    hudPickables.push(cdisc, ccap, cLabel);
    // 选中星点的铭牌 / 状态牌（先建空板，内容按需重绘）
    plate = makePlateMesh(Math.min(300, W - 36), 96);
    plate.mesh.visible = false;
    hudGroup.add(plate.mesh);
    status = makePlateMesh(Math.min(280, W - 48), 56);
    status.mesh.visible = false;
    hudGroup.add(status.mesh);
    hudPickables.push(limb, fill, lip, plate.mesh, status.mesh);
    layoutKey = W + "x" + H;
  }

  let statusText = "";

  function showStatus(text) {
    statusText = text || "";
    if (!status) return;
    if (!text) {
      status.mesh.visible = false;
      return;
    }
    const c = status.canvas;
    const g = c.getContext("2d");
    paintBrassPlate(g, c.width, c.height);
    g.textAlign = "center";
    g.textBaseline = "middle";
    fitText(g, text, c.width - 56, 26, 700);
    engrave(g, text, c.width / 2, c.height / 2);
    status.tex.needsUpdate = true;
    status.mesh.position.set(W / 2, H * 0.56, 20);
    status.mesh.visible = true;
  }

  function select(node) {
    selected = node || null;
    if (!plate) return;
    if (!node) {
      plate.mesh.visible = false;
      return;
    }
    const pw = plate.w;
    const pad = 20;
    const g0 = plate.canvas.getContext("2d");
    const maxW = pw * 2 - pad * 2;
    g0.font = `700 30px ${FONT}`;
    const titleLines = wrapText(g0, node.title || "#" + node.id, maxW, 2);
    g0.font = `500 23px ${FONT}`;
    const bodyLines = node.summary ? wrapText(g0, node.summary, maxW, 5) : [];
    const footer = [node.characterName, node.mood, node.createdAt ? new Date(node.createdAt).toISOString().slice(0, 10) : ""]
      .filter(Boolean).join(" · ");
    const ph = Math.round((pad + titleLines.length * 38 + (bodyLines.length ? 6 : 0) + bodyLines.length * 32 + 8 + 26 + pad) / 2);
    const c = document.createElement("canvas");
    c.width = pw * 2;
    c.height = ph * 2;
    const g = c.getContext("2d");
    paintBrassPlate(g, c.width, c.height);
    g.textAlign = "left";
    g.textBaseline = "top";
    g.font = `700 30px ${FONT}`;
    let y = pad;
    for (const line of titleLines) {
      engrave(g, line, pad, y);
      y += 38;
    }
    if (bodyLines.length) {
      y += 6;
      g.font = `600 23px ${FONT}`;
      for (const line of bodyLines) {
        engrave(g, line, pad, y, 1);
        y += 32;
      }
    }
    y += 8;
    g.font = `600 21px ${FONT}`;
    fitText(g, footer, maxW, 21, 600);
    engrave(g, footer, pad, y, 0.85);
    plate.tex.dispose();
    plate.tex = canvasTex(c);
    plate.mesh.material.map = plate.tex;
    plate.mesh.material.needsUpdate = true;
    plate.mesh.geometry.dispose();
    plate.mesh.geometry = new THREE.BoxGeometry(pw, ph, 5);
    plate.shadow.scale.set(1, (ph + 44) / (plate.h + 44), 1);
    plate.h = ph;
    plate.mesh.visible = true;
    placePlate();
  }

  const tmpV = new THREE.Vector3();

  /** 让某颗星落在视野正中：反解星空组的 yaw/pitch（旋转顺序 YXZ＝先俯仰后偏航）。 */
  function aimAt(node) {
    const p = node.pos;
    // 先用俯仰把 y 分量压到 0，再用偏航把它转到正前方；背面的星靠偏航转过来。
    const pitchNow = p.z === 0 ? (p.y > 0 ? -Math.PI / 2 : Math.PI / 2) : Math.atan(p.y / p.z);
    const qz = (Math.cos(pitchNow) * (p.y * p.y + p.z * p.z)) / (p.z || 1e-6);
    pitch = tPitch = Math.max(-1.25, Math.min(1.25, pitchNow));
    yaw = tYaw = Math.atan2(p.x, -qz);
  }

  /** 这颗星现在是否落在屏幕里（留一圈边）。 */
  function onScreen(node) {
    tmpV.copy(node.pos).applyMatrix4(skyGroup.matrixWorld);
    if (tmpV.z > -0.001) return false;
    const t = Math.tan((skyCam.fov * Math.PI) / 360);
    return Math.abs(tmpV.x / -tmpV.z) < t * skyCam.aspect * 0.92 && Math.abs(tmpV.y / -tmpV.z) < t * 0.92;
  }

  function placePlate() {
    if (!plate || !selected) return;
    tmpV.copy(selected.pos);
    skyGroup.updateMatrixWorld();
    tmpV.applyMatrix4(skyGroup.matrixWorld);
    // 星在背后时投影是镜像的，铭牌会飘到莫名其妙的位置：直接收掉
    const behind = tmpV.z > -0.001;
    plate.mesh.visible = !behind;
    if (behind) return;
    tmpV.project(skyCam);
    const x = (tmpV.x * 0.5 + 0.5) * W;
    const y = (-tmpV.y * 0.5 + 0.5) * H;
    const pw = plate.w;
    const ph = plate.h;
    const px = Math.max(pw / 2 + 10, Math.min(W - pw / 2 - 10, x));
    const top = H - (PANEL_H + LIMB) - 52; // 符号钉与浮字也占高度，铭牌别压到它们
    const py = Math.max(ph / 2 + 64, Math.min(top - ph / 2, y - 26 - ph / 2));
    plate.mesh.position.set(px, H - py, 20);
  }

  /* ---------- 无障碍按钮（读屏/自动化用） ---------- */

  function openLibrary() {
    if (open && !mask.hidden) handlers.onLibrary?.(filters.domain, filters.char);
  }

  function pauseForLibrary(pause) {
    if (!open || mask.hidden === pause) return;
    mask.hidden = pause;
    if (pause) {
      cancelAnimationFrame(raf);
      raf = 0;
      drag = null;
      pointers.clear();
      pinch = 0;
      if (cursor) cursor.dragging = false;
      document.removeEventListener("keydown", onKey, true);
    } else {
      canvas.focus({preventScroll:true});
      document.addEventListener("keydown", onKey, true);
      raf = requestAnimationFrame(frame);
      request();
    }
  }

  function refreshA11y() {
    if (!a11y) return;
    a11y.textContent = "";
    const add = (label, fn) => {
      const b = document.createElement("button");
      b.type = "button";
      b.setAttribute("aria-label", label);
      b.addEventListener("click", (e) => {
        e.stopPropagation();
        fn();
      });
      a11y.appendChild(b);
    };
    add(labels.back || "back", () => close());
    add(labels.title, () => setChart(!chartOpen));
    focusInput = null;
    if (!chartOpen) {
      focusInput = document.createElement("input");
      focusInput.type = "range";
      focusInput.max = "100";
      focusInput.step = "1";
      focusInput.value = String(Math.round(focusValue * 100));
      focusInput.setAttribute("aria-label", labels.focus || "Focus");
      focusInput.addEventListener("input", () => setFocus(focusInput.valueAsNumber / 100));
      a11y.appendChild(focusInput);
    }
    if (chartOpen && chart) for (const a of chart.actions) add(a.label,a.run);
    for (const knob of knobs) {
      if (knob.kind !== "cursor") continue;
      const v = knob.values[knob.index];
      add((knob.dim ? knob.dim + "：" : "") + v.label, () => cycle(knob));
    }
    for (const n of nodes) {
      if (!visible(n)) continue;
      // 读屏用户没法拖拽，选中时顺手把星空转过去
      add(n.title || "#" + n.id, () => {
        select(n);
        aimAt(n);
      });
    }
  }

  /* ---------- 交互 ---------- */

  let drag = null;
  const pointers = new Map();
  let pinch = 0;

  function onDown(e) {
    if (!open) return;
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (pointers.size === 2) {
      const p = Array.from(pointers.values());
      pinch = Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y);
      if (pulling) setChart(chartOpen);
      if (cursor) cursor.dragging=false;
      drag = null;
      return;
    }
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY, lx: e.clientX, ly: e.clientY, moved: false, startLift: lift, owner: null };
    try { canvas.setPointerCapture(e.pointerId); } catch (_) {}
    // 按在游标上：这一下是拖游标，不是转星空
    const owner = pickOwner(e.clientX, e.clientY);
    if (owner && owner.onDrag) {
      drag.owner = owner;
      owner.onGrip?.(e.clientX, e.clientY);
    }
  }

  /** 屏幕上这一点压在哪个面板控件上。 */
  function pickOwner(clientX, clientY) {
    const rect = canvas.getBoundingClientRect();
    ndc.set(((clientX - rect.left) / rect.width) * 2 - 1, -((clientY - rect.top) / rect.height) * 2 + 1);
    ray.setFromCamera(ndc, hudCam);
    return hudHit(clientX,clientY)?.object.userData.owner;
  }

  function hudHit(x,y) {
    return housePick.nearby(ray,hudPickables,canvas,hudCam,x,y,h=>h.object.userData.owner,undefined,hit=>{
      if (chart && (hit.object === chart.tab.mesh || hit.object === chart.face.mesh)) {
        return hit.face.materialIndex === 0 && hit.point.y > hudGeo.arcUp(hit.point.x-W/2)+LIMB &&
          (hit.object === chart.tab.mesh || (chartOpen && lift>.99));
      }
      return true;
    });
  }

  function onMove(e) {
    if (!open) return;
    if (pointers.has(e.pointerId)) pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (pointers.size === 2 && pinch) {
      const p = Array.from(pointers.values());
      const d = Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y);
      tFov = Math.max(34, Math.min(96, tFov - (d - pinch) * 0.25));
      pinch = d;
      return;
    }
    if (!drag || drag.id !== e.pointerId) return;
    if (drag.owner) {
      if (!drag.moved && Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 4) return;
      drag.moved = true;
      drag.owner.onDrag(e.clientX,e.clientY);
      return;
    }
    if (!drag.moved && Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < 6) return;
    drag.moved = true;
    tYaw -= (e.clientX - drag.lx) * 0.0046;
    tPitch = Math.max(-1.25, Math.min(1.25, tPitch - (e.clientY - drag.ly) * 0.0046));
    drag.lx = e.clientX;
    drag.ly = e.clientY;
  }

  function onUp(e) {
    pointers.delete(e.pointerId);
    if (pointers.size < 2) pinch = 0;
    if (!drag || drag.id !== e.pointerId) return;
    const d = drag;
    drag = null;
    try { canvas.releasePointerCapture(e.pointerId); } catch (_) {}
    if (e.type === "pointercancel" || e.type === "lostpointercapture") {
      if (pulling) setChart(chartOpen);
      if (cursor) cursor.dragging=false;
      return;
    }
    if (d.owner && d.owner.onDragEnd) d.owner.onDragEnd();
    if (!d.moved && open) tap(e.clientX, e.clientY);
  }

  function onWheel(e) {
    if (!open) return;
    e.preventDefault();
    if (focuser && pickOwner(e.clientX, e.clientY) === focuser.owner) {
      setFocus(focusValue - Math.sign(e.deltaY) * .035);
      return;
    }
    tFov = Math.max(34, Math.min(96, tFov + (e.deltaY > 0 ? 4 : -4)));
  }

  function tap(clientX, clientY) {
    const rect = canvas.getBoundingClientRect();
    ndc.set(((clientX - rect.left) / rect.width) * 2 - 1, -((clientY - rect.top) / rect.height) * 2 + 1);
    ray.setFromCamera(ndc, hudCam);
    const hit = hudHit(clientX,clientY);
    if (hit) {
      const owner = hit.object.userData.owner;
      owner?.onTap?.(clientX,clientY,hit);
      return;
    }
    if (chartOpen) { setChart(false); return; }
    ray.setFromCamera(ndc, skyCam);
    const star = housePick.nearby(ray,starHalos,canvas,skyCam,clientX,clientY,h=>h.object,undefined,h=>visible(h.object.userData.node) &&
      Math.hypot(h.uv.x - .5, h.uv.y - .5) <= .5);
    if (star) {
      select(star.object.userData.node);
      return;
    }
    select(null);
  }

  function onKey(e) {
    if (!open) return;
    e.stopPropagation();
    if (e.key === "Escape") { if(chartOpen) setChart(false); else close(); }
  }

  /* ---------- 帧循环 ---------- */

  function syncSize() {
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    if (!w || !h) return false;
    if (w === W && h === H) return true;
    W = w;
    H = h;
    renderer.setSize(W, H, false);
    skyCam.aspect = W / H;
    skyCam.updateProjectionMatrix();
    const keepStatus = statusText;
    const keepSelected = selected;
    buildHud(); // 按新尺寸重建面板与正交相机
    if (keepStatus) showStatus(keepStatus);
    if (keepSelected) select(keepSelected);
    return true;
  }

  // Two separable optical passes affect only the light from the sky.
  // The brass rim, its engraved scale and the paper chart are drawn afterwards.
  function buildOptics() {
    const source = new THREE.WebGLRenderTarget(1, 1, {colorSpace: THREE.SRGBColorSpace});
    const horizontal = new THREE.WebGLRenderTarget(1, 1, {colorSpace: THREE.SRGBColorSpace, depthBuffer: false});
    const material = new THREE.ShaderMaterial({
      uniforms: {skyLight: {value: null}, stride: {value: new THREE.Vector2()}},
      depthTest: false, depthWrite: false, toneMapped: false,
      vertexShader: `varying vec2 coord;
        void main(){ coord = uv; gl_Position = vec4(position.xy, 0., 1.); }`,
      fragmentShader: `uniform sampler2D skyLight;
        uniform vec2 stride;
        varying vec2 coord;
        void main() {
          vec3 light = texture2D(skyLight, coord).rgb * .227027;
          light += (texture2D(skyLight, coord + stride * 1.384615).rgb
                  + texture2D(skyLight, coord - stride * 1.384615).rgb) * .316216;
          light += (texture2D(skyLight, coord + stride * 3.230769).rgb
                  + texture2D(skyLight, coord - stride * 3.230769).rgb) * .0702705;
          gl_FragColor = vec4(light, 1.);
          #include <colorspace_fragment>
        }`,
    });
    const scene = new THREE.Scene();
    const quad = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), material);
    quad.frustumCulled = false;
    scene.add(quad);
    return {source, horizontal, scene, quad, camera: new THREE.Camera(), size: new THREE.Vector2()};
  }

  function renderEyepiece() {
    if (focusValue >= 1) {
      renderer.clear();
      renderer.render(sky, skyCam);
      return;
    }
    if (!optics) optics = buildOptics();
    const {source, horizontal, scene, quad, camera, size} = optics;
    renderer.getDrawingBufferSize(size);
    source.setSize(size.x, size.y);
    horizontal.setSize(size.x, size.y);
    const spread = (1 - focusValue) * 1.18;
    const uniforms = quad.material.uniforms;
    renderer.setRenderTarget(source);
    renderer.clear();
    renderer.render(sky, skyCam);
    uniforms.skyLight.value = source.texture;
    uniforms.stride.value.set(spread / W, 0);
    renderer.setRenderTarget(horizontal);
    renderer.render(scene, camera);
    uniforms.skyLight.value = horizontal.texture;
    uniforms.stride.value.set(0, spread / H);
    renderer.setRenderTarget(null);
    renderer.render(scene, camera);
  }

  function frame(now) {
    if (!open) return;
    raf = requestAnimationFrame(frame);
    if (document.hidden) return;
    if (!syncSize()) return;
    yaw += (tYaw - yaw) * 0.16;
    pitch += (tPitch - pitch) * 0.16;
    fov += (tFov - fov) * 0.2;
    skyGroup.rotation.set(pitch, yaw, 0, "YXZ");
    skyCam.fov = fov;
    skyCam.updateProjectionMatrix();
    if (!REDUCED) {
      const t = now * 0.0016;
      for (const n of nodes) {
        if (!visible(n)) continue;
        n.halo.material.opacity = 0.36 + 0.1 * Math.sin(t + n.phase);
      }
    }
    for (const knob of knobs) {
      if (knob.kind === "cursor") {
        // 游标：松手后滑到最近的档位
        if (!knob.dragging && Math.abs(knob.targetPos - knob.pos) > 0.0005) {
          knob.pos += (knob.targetPos - knob.pos) * 0.24;
          placeCursor(knob);
        }
        continue;
      }
      knob.angle += (knob.target - knob.angle) * 0.22;
      if (knob.disc) knob.disc.rotation.y = knob.angle;
    }
    if(!pulling && lift!==Number(chartOpen)){
      const target=Number(chartOpen);
      const duration = chartOpen ? 340 : 480;
      const t = reducedMotion() ? 1 : THREE.MathUtils.clamp((now - liftStarted) / duration, 0, 1);
      const progress = chartOpen ? 1 - (1 - t) ** 3 : t * t * (3 - 2 * t);
      lift = t === 1 ? target : liftFrom + (target - liftFrom) * progress;
      placeChart();
    }
    placePlate();
    renderEyepiece();
    renderer.clearDepth();
    renderer.render(hud, hudCam);
  }

  /* ---------- 对外接口 ---------- */

  let currentCharacters = [];
  let currentMoods = [];

  function request() {
    showStatus(labels.loading || "");
    if (handlers.onRequest) {
      try { handlers.onRequest(filters.domain); } catch (_) {}
    }
  }

  function sharedTex(t) {
    if (!t) return false;
    const b = shared.brushed;
    return t === shared.skyTex || t === shared.glowTex || t === shared.spikeTex || t === shared.coreTex ||
      t === shared.knurl || t === shared.brushedN || t === shared.radialN || t === shared.plateN ||
      t === shared.glowStrip ||
      t === shared.radial || (shared.shadowMat && t === shared.shadowMat.map) ||
      (b && (t === b.map || t === b.bump || t === b.rough));
  }

  function disposeTree(root) {
    root.traverse((o) => {
      if (o.geometry) o.geometry.dispose();
      const m = o.material;
      if (!m) return;
      const list = Array.isArray(m) ? m : [m];
      for (const one of list) {
        if (one.map && !sharedTex(one.map)) one.map.dispose();
        if (one.bumpMap && !sharedTex(one.bumpMap)) one.bumpMap.dispose();
        if (one.roughnessMap && !sharedTex(one.roughnessMap)) one.roughnessMap.dispose();
        if (one.normalMap && !sharedTex(one.normalMap)) one.normalMap.dispose();
        one.dispose();
      }
    });
  }

  function clearGraph() {
    for (const n of nodes) {
      starGroup.remove(n.core, n.halo);
      n.core.material.dispose();
      n.halo.material.dispose();
      if (n.spike) {
        starGroup.remove(n.spike);
        n.spike.material.dispose();
      }
    }
    nodes = [];
    byId = new Map();
    starHalos = [];
    edges = [];
    selected = null;
    if (plate) plate.mesh.visible = false;
  }

  function setGraph(data) {
    if (!open || !data) return;
    clearGraph();
    const list = Array.isArray(data.nodes) ? data.nodes : [];
    edges = Array.isArray(data.edges) ? data.edges : [];
    currentCharacters = (Array.isArray(data.characters) ? data.characters : [])
      .map((c) => ({ id: Number(c.id), name: String(c.name || "") }))
      .filter((c) => Number.isFinite(c.id) && c.name);
    const moods = new Set();
    for (const j of list) {
      const m = String(j.mood || "");
      if (m && m !== "不详") moods.add(m);
    }
    currentMoods = Array.from(moods).sort();
    buildStars(list);
    if (W && H) buildHud(); // 角色/心情取值随数据变，重建旋钮
    showStatus(list.length ? "" : (labels.empty || ""));
    applyFilters();
    if (nodes.length && !keepView) {
      // 开场把最亮的那颗星转到视野正中，免得一片空
      aimAt(nodes.reduce((a, b) => (b.importance > a.importance ? b : a)));
      keepView=true;
    }
  }

  function setError(text) {
    if (!open) return;
    showStatus(text || labels.error || "");
  }

  function openSky(opts) {
    opts = opts || {};
    labels = opts.labels || {};
    if (Number.isFinite(opts.focus)) focusValue = THREE.MathUtils.clamp(opts.focus, 0, 1);
    handlers = { onFocus: opts.onFocus, onRequest: opts.onRequest, onClose: opts.onClose, onLibrary: opts.onLibrary };
    injectCss();
    ensureRenderer();
    if (!mask) {
      mask = document.createElement("div");
      mask.className = "ws-mask";
      a11y = document.createElement("div");
      a11y.className = "ws-a11y";
      mask.appendChild(canvas);
      mask.appendChild(a11y);
    }
    if (!mask.parentNode) document.body.appendChild(mask);
    if (!open) {
      open = true;
      mask.hidden = false;
      W = 0;
      H = 0;
      layoutKey = "";
      filters = { time: "all", char: null, mood: null, domain: "shared" };
      chartOpen=pulling=keepView=false; lift=rolePage=0;
      currentCharacters=[]; currentMoods=[];
      yaw = tYaw = 0;
      pitch = tPitch = 0;
      fov = tFov = FOV0;
      document.addEventListener("keydown", onKey, true);
      buildSky();
      syncSize();
      refreshA11y();
      raf = requestAnimationFrame(frame);
    }
    request();
  }

  let retreat=null;
  function close(silent) {
    if (!open) return;
    if(!silent && !reducedMotion() && mask?.animate){
      if(retreat)return;
      retreat=mask.animate([{opacity:1,transform:"scale(1)"},{opacity:0,transform:"scale(.94)"}],
        {duration:320,easing:"ease-in",fill:"forwards"});
      retreat.onfinish=()=>finishClose(false);return;
    }
    finishClose(silent);
  }
  function finishClose(silent){
    retreat?.cancel();retreat=null;
    open = false;
    cancelAnimationFrame(raf);
    raf = 0;
    document.removeEventListener("keydown", onKey, true);
    if (mask && mask.parentNode) mask.parentNode.removeChild(mask);
    try {
      disposeTree(sky);
      disposeTree(hud);
    } catch (_) {}
    sky = hud = skyGroup = starGroup = hudGroup = edgeLines = null;
    focuser = focusInput = null;
    if (optics) {
      optics.source.dispose();
      optics.horizontal.dispose();
      optics.quad.geometry.dispose();
      optics.quad.material.dispose();
      optics = null;
    }
    plate = status = chart = null;
    drag=null;pointers.clear();pinch=0;
    hudGeo = null;
    cursor = null;
    knobs = [];
    nodes = [];
    edges = [];
    byId = new Map();
    starHalos = [];
    hudPickables = [];
    selected = null;
    statusText = "";
    const cb = handlers.onClose;
    handlers = {};
    if (!silent && cb) {
      try { cb(); } catch (_) {}
    }
  }

  window.WeaveSky = {
    open: openSky,
    setGraph,
    setError,
    pauseForLibrary,
    close,
    isOpen: () => open,
    getState: () => ({
      nodes: nodes.length,
      edges: Array.isArray(edges) ? edges.length : 0,
      shown: nodes.filter(visible).length,
      chartOpen,
      filters: Object.assign({}, filters),
      selected: selected ? selected.id : null,
      size: [W, H],
      view: { yaw, pitch, fov },
    }),
  };
})();
