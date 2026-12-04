/* Procedural pet and habitat geometry for the living room. +Z faces the room. */
globalThis.createLifePetModels = function (T) {
  const materials = new Map();
  function mat(color) {
    if (!materials.has(color)) {
      materials.set(color, new T.MeshStandardMaterial({ color, roughness: .86 }));
    }
    return materials.get(color);
  }
  const glass = new T.MeshPhysicalMaterial({
    color: 0xc5e3df, transparent: true, opacity: .16, roughness: .12,
    metalness: .08, depthWrite: false,
  });
  const water = new T.MeshPhysicalMaterial({
    color: 0x4c8e8c, transparent: true, opacity: .54, roughness: .22,
    depthWrite: false,
  });
  const eye = new T.MeshStandardMaterial({ color: 0x211b17, roughness: .28 });
  const fur = { cream: 0xe6d5bd, nose: 0x4a3530, pink: 0xb67f78 };

  function mesh(parent, geometry, material, x, y, z) {
    const object = new T.Mesh(geometry, typeof material === "number" ? mat(material) : material);
    object.position.set(x, y, z);
    const isSolid = !object.material.transparent;
    object.castShadow = isSolid;
    object.receiveShadow = isSolid;
    parent.add(object);
    return object;
  }
  function oval(g, m, x, y, z, a, b, c) {
    const o = mesh(g, new T.SphereGeometry(1, 16, 12), m, x, y, z);
    o.scale.set(a, b, c);
    return o;
  }
  function box(g, m, x, y, z, w, h, d) {
    return mesh(g, new T.BoxGeometry(w, h, d), m, x, y, z);
  }
  function cylinder(g, m, x, y, z, rt, rb, h) {
    return mesh(g, new T.CylinderGeometry(rt, rb, h, 16), m, x, y, z);
  }
  function link(g, m, a, b, r1, r2 = r1) {
    const start = new T.Vector3(...a), end = new T.Vector3(...b);
    const delta = end.clone().sub(start);
    const p = start.clone().lerp(end, .5);
    const part = cylinder(g, m, p.x, p.y, p.z, r2, r1, delta.length());
    part.quaternion.setFromUnitVectors(new T.Vector3(0, 1, 0), delta.normalize());
    if (Math.max(r1, r2) < .014) part.castShadow = false;
    return part;
  }
  function curve(g, m, points, radius, tip = radius) {
    const path = new T.CatmullRomCurve3(points.map(p => new T.Vector3(...p)));
    const steps = 28, sides = 8;
    const frames = path.computeFrenetFrames(steps, false);
    const vertices = [], faces = [];
    for (let i = 0; i <= steps; i++) {
      const p = path.getPointAt(i / steps);
      const r = T.MathUtils.lerp(radius, tip, i / steps);
      for (let j = 0; j < sides; j++) {
        const angle = 2 * Math.PI * j / sides;
        const v = p.clone().addScaledVector(frames.normals[i], r * Math.cos(angle))
          .addScaledVector(frames.binormals[i], r * Math.sin(angle));
        vertices.push(v.x, v.y, v.z);
        if (i < steps) {
          const a = i * sides + j;
          const b = i * sides + (j + 1) % sides;
          faces.push(a, b, a + sides, b, b + sides, a + sides);
        }
      }
    }
    const geo = new T.BufferGeometry();
    geo.setAttribute("position", new T.Float32BufferAttribute(vertices, 3));
    geo.setIndex(faces);
    geo.computeVertexNormals();
    mesh(g, geo, m, 0, 0, 0);
    return path;
  }
  function group(parent, x = 0, y = 0, z = 0, yaw = 0) {
    const g = new T.Group();
    g.position.set(x, y, z);
    g.rotation.y = yaw;
    parent.add(g);
    return g;
  }
  function mammalFace(g, x, y, z, spread, size, color = eye) {
    for (const s of [-1, 1]) {
      oval(g, color, x + spread * s, y, z, size, size * .86, size * .53);
      oval(g, 0x26221d, x + (spread + size * .09) * s, y, z + size * .33,
        size * .49, size * .63, size * .28);
      oval(g, 0xf2e9d8, x + (spread - size * .25) * s, y + size * .2, z + size * .51,
        size * .22, size * .2, size * .10).castShadow = false;
    }
  }
  function dish(g, x, y, z, r, color, filling) {
    cylinder(g, color, x, y + .016, z, r, r * .78, .032);
    const rim = mesh(g, new T.TorusGeometry(r * .87, .009, 8, 24), color, x, y + .035, z);
    rim.rotation.x = Math.PI / 2;
    if (filling) cylinder(g, filling, x, y + .032, z, r * .79, r * .79, .01);
  }
  function arch(g, x, y, z, w, h, depth, material) {
    // Two side feet and a curved roof form an opening that reaches the floor.
    const roof = new T.Shape();
    roof.moveTo(-w / 2, 0);
    roof.lineTo(-w / 2, h * .54);
    roof.quadraticCurveTo(-w / 2, h, 0, h);
    roof.quadraticCurveTo(w / 2, h, w / 2, h * .54);
    roof.lineTo(w / 2, 0);
    roof.lineTo(w * .32, 0);
    roof.lineTo(w * .32, h * .50);
    roof.quadraticCurveTo(w * .32, h * .77, 0, h * .77);
    roof.quadraticCurveTo(-w * .32, h * .77, -w * .32, h * .50);
    roof.lineTo(-w * .32, 0);
    roof.closePath();
    const geo = new T.ExtrudeGeometry(roof, { depth, bevelEnabled: false, curveSegments: 10 });
    mesh(g, geo, material, x, y, z - depth / 2);
  }
  function tank(g, w, d, h, base, substrate) {
    box(g, base, 0, .033, 0, w, .066, d);
    box(g, substrate, 0, .079, 0, w - .04, .025, d - .04);
    for (const z of [-d / 2, d / 2]) {
      box(g, glass, 0, .066 + h / 2, z, w, h, .009);
      box(g, base, 0, .066 + h, z, w, .022, .018);
    }
    for (const x of [-w / 2, w / 2]) {
      box(g, glass, x, .066 + h / 2, 0, .009, h, d);
      box(g, base, x, .066 + h, 0, .018, .022, d);
      for (const z of [-d / 2, d / 2]) box(g, base, x, .066 + h / 2, z, .02, h, .02);
    }
  }
  function wireCage(g, w, d, h, wire, base) {
    box(g, base, 0, .034, 0, w + .04, .068, d + .04);
    const y = h / 2 + .07;
    for (const z of [-d / 2, d / 2]) {
      for (let i = 0; i <= 12; i++) box(g, wire, w * (i / 12 - .5), y, z, .007, h, .007).castShadow = false;
      for (const level of [.07, h / 2 + .07, h + .07]) box(g, wire, 0, level, z, w, .012, .012);
    }
    for (const x of [-w / 2, w / 2]) {
      for (let i = 1; i < 9; i++) box(g, wire, x, y, d * (i / 9 - .5), .007, h, .007).castShadow = false;
      for (const level of [.07, h / 2 + .07, h + .07]) box(g, wire, x, level, 0, .012, .012, d);
    }
    for (let i = 1; i < 12; i++) box(g, wire, w * (i / 12 - .5), h + .07, 0, .007, .007, d).castShadow = false;
  }
  function wheel(g, x, y, z, radius, color, footing = .08) {
    const drum = cylinder(g, color, x, y, z, radius, radius, .03);
    drum.rotation.x = Math.PI / 2;
    const rim = mesh(g, new T.TorusGeometry(radius * .96, .014, 8, 24), color, x, y, z + .082);
    const track = mesh(g, new T.CylinderGeometry(radius, radius, .15, 24, 1, true),
      color, x, y, z + .062);
    track.rotation.x = Math.PI / 2;
    rim.castShadow = false;
    box(g, color, x, footing + (y - footing) / 2, z - .05, .03, y - footing, .045);
  }

  const animals = {
    cat(g) {
      const coat = 0xbc783d, dark = 0x804c29;
      oval(g, coat, 0, .16, -.067, .18, .134, .248);
      oval(g, coat, -.022, .273, .119, .136, .112, .112);
      for (const s of [-1, 1]) {
        link(g, coat, [s * .087, .33, .096], [s * .12, .443, .09], .056, .005);
        oval(g, fur.pink, s * .105, .383, .121, .024, .041, .016).rotation.z = -s * .24;
        oval(g, fur.cream, s * .038, .229, .203, .053, .034, .038);
        oval(g, fur.cream, s * .088, .067, .188, .055, .038, .081);
        for (let i = 0; i < 3; i++) {
          link(g, 0xeee2cb, [s * .08, .222 + .012 * i, .223], [s * .19, .207 + .025 * i, .242], .002);
          oval(g, dark, s * .158, .186, -.173 + .057 * i, .023, .06, .014).rotation.z = s * .31;
        }
      }
      oval(g, fur.nose, 0, .246, .227, .025, .015, .018);
      mammalFace(g, 0, .288, .216, .056, .023, 0x9eae66);
      curve(g, dark, [[.09,.12,-.27],[.20,.094,-.19],[.226,.087,.04],[.128,.069,.237]], .035, .018);
      for (const x of [-.034, 0, .034]) oval(g, dark, x, .365, .143, .010, .033, .011).rotation.x = .46;
    },
    dog(g) {
      const coat = 0xb77c48, dark = 0x654532;
      oval(g, coat, 0,.19,-.09,.185,.16,.29);
      oval(g, coat, 0,.298,.138,.142,.142,.133);
      oval(g, fur.cream, 0,.237,.251,.108,.075,.109);
      oval(g, 0x302626, 0,.266,.344,.062,.037,.033);
      for (const s of [-1,1]) {
        oval(g,dark,s*.129,.251,.122,.053,.119,.06).rotation.z = s*.31;
        oval(g,coat,s*.112,.084,.16,.067,.053,.152);
        oval(g,0xd09b69,s*.113,.063,.273,.073,.043,.072);
      }
      curve(g,coat,[[.0,.162,-.348],[.11,.11,-.39],[.236,.109,-.318],[.251,.129,-.23]],.05,.015);
      mammalFace(g,0,.331,.239,.067,.022);
    },
    rabbit(g) {
      const coat = 0x9c8a79;
      oval(g,coat,0,.192,-.09,.152,.169,.187);
      oval(g,coat,0,.24,.092,.099,.096,.106);
      oval(g,fur.cream,0,.168,.139,.067,.047,.055);
      oval(g,fur.cream,0,.15,-.264,.064,.06,.059);
      for (const s of [-1,1]) {
        oval(g,coat,s*.059,.409,.035,.038,.147,.044).rotation.z = -s*.16;
        oval(g,fur.pink,s*.061,.423,.064,.020,.109,.021).rotation.z = -s*.16;
        oval(g,coat,s*.088,.083,.064,.07,.057,.12);
      }
      oval(g,fur.pink,0,.215,.19,.021,.013,.016);
      mammalFace(g,0,.261,.168,.064,.020);
    },
    hamster(g) {
      const coat = 0xc59053;
      oval(g,coat,0,.107,-.03,.099,.103,.131);
      oval(g,coat,0,.144,.066,.089,.073,.073);
      oval(g,fur.cream,0,.080,.072,.077,.059,.069);
      for (const s of [-1,1]) {
        oval(g,fur.cream,s*.048,.117,.111,.056,.044,.040);
        oval(g,coat,s*.059,.204,.042,.033,.034,.026);
        oval(g,fur.pink,s*.061,.206,.062,.022,.020,.009);
        oval(g,fur.pink,s*.036,.052,.119,.017,.021,.03);
      }
      oval(g,fur.pink,0,.132,.15,.017,.01,.012);
      mammalFace(g,0,.165,.119,.051,.015);
    },
    chinchilla(g) {
      const coat = 0x817d80, pale = 0xcbc4bb;
      oval(g,coat,0,.149,-.051,.126,.145,.145);
      oval(g,pale,0,.106,.035,.09,.099,.089);
      oval(g,coat,0,.216,.078,.106,.091,.094);
      for (const s of [-1,1]) {
        oval(g,coat,s*.084,.31,.042,.053,.071,.023).rotation.z = -s*.24;
        oval(g,0xbaa29e,s*.084,.313,.060,.039,.054,.012).rotation.z = -s*.24;
        oval(g,pale,s*.043,.171,.153,.044,.036,.031);
        oval(g,coat,s*.070,.053,.107,.039,.027,.06);
        for (let i=0;i<3;i++) link(g,0xd4cac0,[s*.052,.169+i*.009,.174],[s*.161,.143+i*.025,.182],.0016);
      }
      oval(g,fur.nose,0,.185,.181,.016,.014,.014);
      mammalFace(g,0,.233,.15,.061,.018);
      curve(g,0x696367,[[.025,.119,-.166],[.132,.121,-.249],[.218,.18,-.242],[.244,.216,-.142]],.037,.016);
    },
    parrot(g) {
      oval(g,0x56874a,0,.162,-.015,.094,.146,.097).rotation.x=-.26;
      oval(g,0x9eb85d,0,.312,.054,.082,.084,.074);
      oval(g,0xd1c86e,0,.322,.09,.071,.07,.049);
      for (const s of [-1,1]) {
        oval(g,0x436b47,s*.076,.144,-.041,.033,.116,.076).rotation.x=-.37;
        for (let i=0;i<4;i++) {
          oval(g, i%2 ? 0x507353 : 0x33594a,s*(.083+i*.003),.131-i*.017,-.068-i*.011,
            .022,.067,.032).rotation.x=-.36;
        }
        for (const toe of [-1,0,1]) link(g,0x9b8670,[s*.038,.037,.02],[s*.038+toe*.011,.013,.061],.005,.003);
        link(g,0x507956,[s*.021,.107,-.056],[s*.024,.022,-.217],.023,.007);
      }
      oval(g,0xc28a55,0,.287,.133,.030,.037,.033).rotation.x=.22;
      mammalFace(g,0,.332,.125,.044,.013);
    },
    snake(g) {
      const coat = 0xa36338;
      const path=curve(g,coat,[[-.22,.055,-.17],[-.25,.055,.03],[-.14,.055,.197],
        [.11,.063,.203],[.218,.071,.043],[.14,.077,-.11],[-.034,.081,-.077],
        [-.074,.115,.065],[.057,.145,.133]],.034,.045);
      for (let i=2;i<=18;i++) {
        const p=path.getPointAt(i/20);
        oval(g,i%2 ? 0x70472f : 0xc99659,p.x,p.y+.029,p.z,.036,.013,.028);
      }
      oval(g,coat,.083,.147,.158,.058,.035,.063);
      oval(g,0xdfbc88,.083,.132,.178,.048,.018,.043);
      mammalFace(g,.083,.16,.196,.029,.009,0xc8964d);
    },
    gecko(g) {
      const coat = 0xd7aa56;
      oval(g,coat,0,.065,-.019,.063,.052,.134);
      oval(g,coat,0,.078,.114,.07,.043,.079);
      oval(g,0xf0d79d,0,.048,.143,.066,.021,.054);
      curve(g,0xbb9255,[[0,.065,-.107],[.047,.045,-.198],[.156,.049,-.219],[.197,.064,-.134]],.043,.008);
      for (const s of [-1,1]) {
        for (const z of [-.084,.057]) {
          link(g, coat,[s*.035,.057,z],[s*.083,.035,z-.035],.019,.011);
          link(g, coat,[s*.083,.035,z-.035],[s*.128,.018,z+.018],.011,.007);
          for(const toe of [-1,0,1]) link(g,coat,[s*.126,.018,z+.018],[s*(.146+toe*.009),.011,z+.046-Math.abs(toe)*.016],.004,.002);
        }
      }
      for (let i=0;i<15;i++) {
        const z=-.11+(i%7)*.034, x=Math.sin(i*2.4)*.045;
        oval(g,0x69543b,x,.081+Math.cos(x*23)*.024,z,.010,.007,.012).castShadow=false;
      }
      mammalFace(g,0,.10,.165,.050,.013,0xb68a46);
    },
    turtle(g) {
      const olive=0x666d42;
      oval(g,0x9b8352,0,.053,-.035,.122,.044,.168);
      oval(g,0x585339,0,.088,-.039,.125,.092,.169);
      for(let i=0;i<7;i++) {
        const angle=i*2*Math.PI/7;
        const x=Math.sin(angle)*.078,z=Math.cos(angle)*.106-.04;
        const plate=mesh(g,new T.CylinderGeometry(.038,.045,.016,6),0x786541,x,.128,z);
        plate.rotation.z=-x*6;
        plate.rotation.x=(z+.04)*4;
      }
      cylinder(g,0x907b51,0,.172,-.04,.044,.053,.019);
      oval(g,olive,0,.071,.125,.040,.041,.092);
      oval(g,olive,0,.091,.196,.053,.041,.053);
      for(const s of [-1,1]) {
        for(const z of [-.126,.060]) oval(g,olive,s*.108,.030,z,.069,.026,.031).rotation.y=s*.44;
        oval(g,0xb6a264,s*.041,.081,.206,.013,.010,.034);
      }
      mammalFace(g,0,.106,.237,.032,.011);
    },
    hedgehog(g) {
      const coat=0x6b5141, face=0xc8ac90;
      oval(g,coat,0,.107,-.04,.119,.104,.151);
      oval(g,face,0,.092,.091,.080,.069,.091).rotation.x=.22;
      oval(g,0xa5886c,0,.062,.152,.055,.040,.065);
      oval(g,fur.nose,0,.066,.209,.026,.018,.022);
      const spikeColors=[0x765b45,0xa18363,0xc1a482];
      for(let row=0;row<4;row++) {
        const elevation=.17+row*.34;
        for(let i=0;i<11;i++) {
          const a=-2.64+i*.53+row*.15;
          const x=Math.sin(a)*.113*Math.cos(elevation);
          const y=.106+Math.sin(elevation)*.101;
          const z=-.04-Math.cos(a)*.142*Math.cos(elevation);
          link(g,spikeColors[(i+row)%3],[x,y,z],[x*1.23,y+.032,z-.025],.008,.001);
        }
      }
      for(const s of [-1,1]) {
        oval(g,face,s*.068,.135,.075,.025,.029,.016);
        oval(g,face,s*.062,.023,.1,.030,.020,.043);
      }
      mammalFace(g,0,.106,.155,.047,.015);
    },
  };

  const habitats = {
    cat(g) {
      const rim=mesh(g,new T.TorusGeometry(.345,.055,10,32),0x937352,0,.085,0);
      rim.rotation.x=Math.PI/2; rim.scale.set(1.14,.97,1);
      oval(g,0xab9679,0,.06,0,.41,.049,.35);
      oval(g,0xd1b898,0,.093,0,.36,.04,.30);
      for(let i=0;i<22;i++) {
        const a=2*Math.PI*i/22;
        const x=.39*Math.cos(a), z=.337*Math.sin(a);
        link(g,0xc2a88a,[x,.066,z],[x,.109,z],.006);
      }
      animals.cat(group(g,0,.106,0,-.34));
    },
    dog(g) {
      oval(g,0x55756e,0,.064,0,.51,.069,.36);
      oval(g,0x78938d,0,.103,.028,.467,.055,.31);
      oval(g,0x55756e,0,.136,-.233,.47,.103,.123);
      for(const s of [-1,1]) oval(g,0x55756e,s*.424,.133,-.014,.1,.092,.269);
      dish(g,.54,.006,.197,.106,0xb7afa0,0x7d9e9b);
      animals.dog(group(g,0,.13,.039,.39));
    },
    parrot(g) {
      wireCage(g,.79,.61,1.03,0x4a5b52,0x73816a);
      link(g,0x845e3b,[-.36,.52,-.052],[.35,.58,.051],.036,.025);
      link(g,0x926b46,[-.32,.296,.18],[.28,.274,.08],.023);
      for(let i=0;i<5;i++) link(g,0x8c6549,[.24,.99-i*.075,-.18],[.37,.99-i*.075,-.18],.009);
      dish(g,-.267,.11,.17,.080,0xbc9975,0x9a6d43);
      animals.parrot(group(g,-.045,.559,0,-.32));
    },
    rabbit(g) {
      const w=1.27,d=.86, wood=0xa0835c;
      box(g,0xab9a71,0,.03,0,w,.06,d);
      for(const x of [-.61,.61]) {
        for(const z of [-.38,.38]) box(g,wood,x,.185,z,.042,.30,.041);
        for(const y of [.09,.27]) box(g,wood,x,y,0,.027,.033,.77);
      }
      for(const y of [.09,.27]) box(g,wood,0,y,-.38,1.22,.033,.029);
      arch(g,-.285,.06,-.16,.51,.34,.39,0x846347);
      box(g,0x877553,.39,.083,-.179,.28,.045,.26);
      for(let i=0;i<10;i++) {
        const x=.275+i*.021;
        link(g,i%2 ? 0xae9c60 : 0xc3a97a,[x,.094,-.27],[x+.07*Math.sin(i),.135,-.1],.006);
      }
      animals.rabbit(group(g,.174,.062,.101,-.32));
    },
    hamster(g) {
      tank(g,.91,.66,.30,0x83765e,0xd0b897);
      oval(g,0xdcc6a4,-.11,.097,-.08,.31,.073,.21);
      arch(g,-.237,.101,-.091,.32,.203,.25,0xb38a62);
      wheel(g,.246,.253,-.149,.133,0x688c77);
      animals.hamster(group(g,-.004,.126,.141,.35));
    },
    snake(g) {
      tank(g,1.14,.69,.48,0x6a6252,0x96764f);
      arch(g,.314,.092,-.058,.31,.193,.28,0x725342);
      arch(g,-.321,.092,-.183,.27,.163,.22,0x5c5348);
      link(g,0x7b5940,[-.47,.135,-.15],[.2,.365,-.229],.031,.019);
      dish(g,-.394,.09,.192,.081,0x918875,0x7d9e9b);
      for (let i=0;i<11;i++) box(g,0x635c4d,-.51+i*.102,.548,-.194,.006,.01,.266).castShadow=false;
      animals.snake(group(g,.045,.091,.064,.15));
    },
    gecko(g) {
      tank(g,.93,.64,.31,0x61594c,0x9a8d77);
      box(g,0xb4a68c,-.14,.105,.07,.41,.026,.287).rotation.y=.11;
      arch(g,-.226,.092,-.16,.29,.157,.232,0x887456);
      arch(g,.238,.092,-.119,.25,.121,.228,0x6b6658);
      dish(g,.265,.09,.173,.071,0x92836e,0x7d9e9b);
      animals.gecko(group(g,-.113,.117,.085,-.41));
    },
    turtle(g) {
      tank(g,1.04,.73,.46,0x5d7069,0x65796a);
      box(g,water,0,.194,0,1.015,.22,.703).renderOrder=0;
      const rock=oval(g,0x8d8266,.243,.293,-.131,.228,.068,.191);
      rock.rotation.z=.11;
      oval(g,0x7a785f,.04,.236,.067,.17,.065,.129).rotation.z=.29;
      for(let i=0;i<4;i++) {
        curve(g,0x4d7756,[[-.36+i*.025,.097,-.21],[-.37+i*.023,.23,-.22],[-.30+i*.028,.305,-.17]],.012,.004);
      }
      animals.turtle(group(g,.24,.349,-.112,.36));
    },
    chinchilla(g) {
      wireCage(g,.87,.66,1.24,0x59626a,0x696765);
      const shelf=0xa68362;
      box(g,shelf,-.169,.42,.07,.43,.048,.39);
      box(g,shelf,.138,.738,-.109,.43,.048,.34);
      box(g,shelf,-.232,1.01,-.083,.34,.045,.38);
      arch(g,.16,.068,-.103,.37,.249,.32,0x8d755b);
      dish(g,-.226,.067,.148,.106,0x85817c,0xc6b6a4);
      animals.chinchilla(group(g,-.128,.444,.082,.27));
    },
    hedgehog(g) {
      const side=0x685c53,w=1.00,d=.68;
      box(g,side,0,.041,0,w,.082,d);
      box(g,0xaa9785,0,.094,0,w-.035,.023,d-.034);
      for(const s of [-1,1]) box(g,side,s*w/2,.174,0,.018,.195,d);
      box(g,side,0,.174,-d/2,w,.195,.018);
      box(g,0x827469,0,.102,d/2,w,.047,.018);
      arch(g,-.232,.106,-.092,.41,.23,.286,0x8d7163);
      wheel(g,.255,.264,-.162,.142,0x785e51,.105);
      animals.hedgehog(group(g,-.012,.107,.128,-.27));
    },
  };

  function habitat(species) {
    const g=new T.Group();
    if (!Object.hasOwn(habitats,species)) return g;
    habitats[species](g);
    return g;
  }
  return { habitat, species: Object.keys(habitats) };
};
