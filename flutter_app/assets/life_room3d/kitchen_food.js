// Model dimensions are in metres. Each dish is built in its serving vessel at table scale.
function createMarketFoods(T, {box, cyl, turned, MAT, paint, oval, group}) {
  function curve(g, color, points, radius, segments=16) {
    const path=new T.CatmullRomCurve3(points.map(([x,y,z])=>new T.Vector3(x,y,z)));
    const mesh=new T.Mesh(new T.TubeGeometry(path,segments,radius,6,false),paint[color]);
    mesh.castShadow=true;mesh.receiveShadow=true;g.add(mesh);return mesh;
  }
  function bread(g,x,y,z,w=.095,len=.116) {
    const slice=group(g,x,y,z);
    const shape=new T.Shape();
    shape.moveTo(-.47,-.49);shape.lineTo(.47,-.49);shape.lineTo(.47,.18);
    shape.bezierCurveTo(.70,.50,.22,.56,0,.51);
    shape.bezierCurveTo(-.25,.56,-.69,.5,-.47,.18);shape.closePath();
    const geo=new T.ExtrudeGeometry(shape,{depth:1,bevelEnabled:false,curveSegments:8});
    const crust=new T.Mesh(geo,paint.crust);
    crust.scale.set(w,len,.014);crust.rotation.x=-Math.PI/2;crust.castShadow=true;slice.add(crust);
    const crumb=new T.Mesh(new T.ShapeGeometry(shape),paint.crumb);
    crumb.scale.set(w*.91,len*.91,1);crumb.rotation.x=-Math.PI/2;crumb.position.y=.0145;slice.add(crumb);
    for(let i=0;i<8;i++)oval(slice,"toast",Math.sin(i*4.1)*w*.29,.0148,Math.cos(i*1.8)*len*.32,.002,.0006,.0016);
    return slice;
  }
  function broccoli(g,x,y,z,size=1) {
    const head=group(g,x,y,z);head.scale.setScalar(size);
    cyl(head,.013,.019,.058,paint.stem,0,.029,0,10);
    for(let i=0;i<7;i++){
      const a=i*2.4,r=i===0?0:.030;
      const dx=Math.sin(a)*r,dz=Math.cos(a)*r;
      curve(head,"stem",[[0,.02,0],[dx*.6,.048,dz*.6],[dx,.060,dz]],.006,5);
      oval(head,i%2?"green":"floret",dx,.063+(i===0?.016:0),dz,.023,.021,.023);
    }
  }
  function shrimp(g,x,y,z,size=1) {
    const body=group(g,x,y,z);body.scale.setScalar(size);
    for(let i=0;i<8;i++){
      const a=-.85+i*.53,r=.026,w=.011-.0008*i;
      oval(body,i%2?"coral":"salmon",Math.cos(a)*r,.011,Math.sin(a)*r,w,.009,w*1.25).rotation.y=-a;
    }
    for(const side of [-1,1])
      oval(body,"coral",-.023+side*.006,.009,-.008,.006,.003,.011).rotation.y=side*.65;
    return body;
  }
  function pumpkin(g) {
    for(let i=0;i<9;i++){
      const a=i*Math.PI*2/9;
      oval(g,i%2?"pumpkin":"squash",.028*Math.sin(a),.042,.028*Math.cos(a),.038,.042,.038);
    }
    curve(g,"stem",[[0,.075,0],[.002,.093,0],[.01,.102,.003]],.006,6);
  }
  function grains(g,color,r,y,count,rx=.005,rz=.003) {
    // A portion of rice or corn draws its individual grains in one call.
    const geo=new T.SphereGeometry(1,7,5);
    const mesh=new T.InstancedMesh(geo,paint[color],count),piece=new T.Object3D();
    for(let i=0;i<count;i++){
      const a=i*2.4,d=Math.sqrt((i+.5)/count);
      piece.position.set(r*d*Math.sin(a),y+.023*(1-d*d),r*d*Math.cos(a));
      piece.rotation.y=a;piece.scale.set(rx,.003,rz);piece.updateMatrix();mesh.setMatrixAt(i,piece.matrix);
    }
    mesh.castShadow=mesh.receiveShadow=true;g.add(mesh);
  }
  function cob(g) {
    const ear=group(g,-.045,.024,0);ear.rotation.z=-1.34;
    cyl(ear,.019,.022,.111,paint.yolk,0,.056,0,18);
    const mesh=new T.InstancedMesh(new T.SphereGeometry(1,6,5),paint.kernel,90),k=new T.Object3D();
    for(let i=0;i<90;i++){
      const a=(i%10)*.628+Math.floor(i/10)*.09;
      k.position.set(.019*Math.sin(a),.009+.0117*Math.floor(i/10),.019*Math.cos(a));
      k.scale.set(.006,.0065,.006);k.updateMatrix();mesh.setMatrixAt(i,k.matrix);
    }
    ear.add(mesh);oval(ear,"stem",.016,.041,0,.009,.053,.017).rotation.z=-.17;
  }
  function noodles(g,y,count,r=.078) {
    for(let i=0;i<count;i++){
      const points=[];
      for(let j=0;j<=18;j++){
        const a=j*.38+i*2.4, d=r*(.46+.40*Math.sin(j*.24+i));
        points.push([Math.sin(a)*d,y+.009*Math.sin(j*.65+i)+i*.0004,Math.cos(a)*d]);
      }
      curve(g,"pasta",points,.0029,25);
    }
  }
  const raw={
    carrot(g){
      const root=group(g,-.052,.014,0);root.rotation.z=-1.24;
      cyl(root,.023,.003,.126,paint.carrot,0,.063,0,15);
      for(const side of [-1,0,1])curve(root,"green",[[0,.124,0],[.005*side,.141,.003],[.014*side,.153,.004]],.0028,6);
    },
    broccoli(g){broccoli(g,0,0,0);}, corn:cob, pumpkin,
    shrimp(g){shrimp(g,-.017,0,-.015);shrimp(g,.024,0,.015).rotation.y=1.7;},
    tofu(g){
      box(g,.108,.009,.079,MAT.cream,0,.005,0);
      box(g,.095,.049,.066,paint.tofu,0,.033,0);
      for(let i=0;i<4;i++)box(g,.0009,.0006,.063,paint.crumb,-.032+i*.019,.058,0);
    },
    rice(g){
      turned(g,[[.001,0],[.036,0],[.053,.044],[.050,.047],[.001,.040]],MAT.cream,0,0,0);
      oval(g,"tofu",0,.043,0,.046,.019,.046);grains(g,"rice",.044,.042,48);
    },
    noodles(g){
      for(let i=0;i<10;i++)curve(g,"pasta",[[-.055,.005+i%3*.004,-.018+i*.004],
        [-.015,.011+i%3*.004,-.016+i*.004],[.053,.007+i%3*.004,-.012+i*.004]],.0028,8);
      box(g,.022,.024,.045,paint.paper,0,.014,0);
    },
    cheese(g){
      const shape=new T.Shape();shape.moveTo(-.050,-.032);shape.lineTo(.054,-.012);shape.lineTo(-.04,.044);shape.closePath();
      const wedge=new T.Mesh(new T.ExtrudeGeometry(shape,{depth:.032,bevelEnabled:false}),paint.cheese);
      wedge.rotation.x=-Math.PI/2;wedge.castShadow=true;g.add(wedge);
      for(const [x,z] of [[-.024,-.013],[-.015,.009],[.018,.011]])
        oval(g,"yolk",x,.032,z,.006,.001,.004);
    },
    milk(g){
      turned(g,[[.001,0],[.030,0],[.032,.008],[.032,.077],[.020,.095],[.015,.098],[.015,.107],[.001,.107]],paint.milk,0,0,0);
      cyl(g,.017,.017,.008,paint.green,0,.109,0,18);
    },
    bread(g){bread(g,0,0,0);bread(g,0,.015,0).rotation.y=.09;},
    apple(g){
      for(const sign of [-1,1])oval(g,"apple",sign*.012,.034,0,.032,.035,.039);
      curve(g,"crust",[[0,.060,0],[.003,.073,0],[.006,.079,0]],.0026,5);
      oval(g,"green",.016,.072,0,.013,.002,.006).rotation.z=.35;
    }
  };
  function bowl(g,color) {
    turned(g,[[.001,0],[.052,0],[.071,.010],[.095,.043],[.106,.066],[.104,.071],[.099,.070],[.090,.049],[.001,.019]],MAT.cream,0,0,0);
    if(color)cyl(g,.097,.092,.008,paint[color],0,.058,0,36);
  }
  function scatter(g,color,n,y,width,r=.076) {
    for(let i=0;i<n;i++){
      const a=i*2.4,d=r*Math.sqrt((i+.5)/n);
      const p=box(g,width,.013,width*.82,paint[color],Math.sin(a)*d,y,Math.cos(a)*d);
      p.rotation.set(.1*Math.sin(i),a,.08*Math.cos(i));
    }
  }
  function florets(g,n){for(let i=0;i<n;i++){const a=i*2.4;broccoli(g,.053*Math.sin(a),0,.051*Math.cos(a),.60);}}
  function prawns(g,n,y){for(let i=0;i<n;i++){const a=i*2.4;shrimp(g,.061*Math.sin(a),y,.057*Math.cos(a),.70).rotation.y=a;}}
  function riceBed(g,color){bowl(g);oval(g,color,0,.055,0,.095,.030,.095);grains(g,color,.091,.062,90);}
  function mushroomSlices(g,y){
    for(let i=0;i<5;i++){const a=i*2.4;const s=group(g,.058*Math.sin(a),y,.063*Math.cos(a));s.rotation.y=a;
      oval(s,"mushroom",0,0,0,.021,.006,.011);box(s,.010,.009,.015,paint.crumb,0,0,.009);}
  }
  function steamingCup(g,color){
    turned(g,[[.001,0],[.048,0],[.060,.087],[.058,.091],[.054,.089],[.052,.077],[.001,.01]], MAT.cream,0,0,0);
    cyl(g,.054,.054,.006,paint[color],0,.079,0,32);
    curve(g,"milk",[[.056,.073,0],[.087,.071,0],[.089,.043,0],[.054,.030,0]],.007);
  }
  const dishes={
    friedRice(g){riceBed(g,"rice");scatter(g,"yolk",8,.084,.011);prawns(g,4,.079);},
    risotto(g){riceBed(g,"crumb");mushroomSlices(g,.080);},
    pumpkinRice(g){riceBed(g,"kernel");scatter(g,"pumpkin",7,.080,.024);},
    tomatoNoodles(g){bowl(g,"broth");noodles(g,.069,8);scatter(g,"tomato",5,.081,.019);
      oval(g,"egg",.042,.082,0,.033,.006,.028);oval(g,"yolk",.042,.089,0,.015,.005,.015);},
    shrimpNoodles(g){noodles(g,.021,12,.093);scatter(g,"carrot",8,.026,.010);prawns(g,4,.025);},
    mushroomNoodles(g){bowl(g,"clearSoup");noodles(g,.067,8);mushroomSlices(g,.077);},
    broccoliShrimp(g){florets(g,5);prawns(g,4,.027);},
    braisedTofu(g){oval(g,"broth",0,.009,0,.095,.008,.087);
      scatter(g,"tofu",8,.024,.032);scatter(g,"tomato",5,.029,.020);},
    cornEgg(g){
      for(let i=0;i<4;i++){
        const roll=group(g,-.060+i*.039,.028,.014*Math.sin(i));roll.rotation.z=Math.PI/2;
        cyl(roll,.031,.031,.032,paint.yolk,0,0,0,20);
        cyl(roll,.022,.022,.001,paint.crumb,0,-.0165,0,20);
        cyl(roll,.016,.016,.002,paint.kernel,0,-.0175,0,20);
      }
    },
    pumpkinSoup(g){bowl(g,"squash");const pts=[];for(let i=0;i<34;i++){
      const a=i*.33;pts.push([.0017*i*Math.sin(a),.063,.0017*i*Math.cos(a)]);}
      curve(g,"milk",pts,.0026,36);},
    chowder(g){bowl(g,"creamSoup");scatter(g,"potato",7,.063,.016);scatter(g,"kernel",12,.070,.008);},
    tofuSoup(g){bowl(g,"clearSoup");scatter(g,"tofu",7,.065,.024);prawns(g,3,.063);},
    frenchToast(g){
      const slice=bread(g,-.013,0,-.008,.115,.130);slice.rotation.y=-.24;
      const top=bread(g,.015,.015,.011,.115,.130);top.rotation.y=.19;
      for(const x of [-.026,0,.026])box(top,.004,.001,.081,paint.toast,x,.015,0);
    },
    rosti(g){for(let i=0;i<3;i++){
      const a=i*2.1,p=group(g,.046*Math.sin(a),0,.045*Math.cos(a));
      oval(p,"toast",0,.012,0,.047,.012,.044);oval(p,"potato",0,.018,0,.042,.007,.040);
      for(let j=0;j<5;j++)box(p,.004,.002,.028,paint.carrot,Math.sin(j)*.020,.025,.017*Math.cos(j)).rotation.y=j;
    }},
    cheesePotato(g){bowl(g);for(let i=0;i<9;i++){const a=i*2.4,r=.020*Math.sqrt(i);
      oval(g,"potato",r*Math.sin(a),.068-i*.001,r*Math.cos(a),.039,.024,.034);}
      scatter(g,"cheese",7,.083,.009);},
    cheeseToast(g){bread(g,0,0,0,.142,.151);
      box(g,.101,.005,.111,paint.cheese,0,.019,0).rotation.y=.12;
      for(const [x,z] of [[-.022,-.020],[.025,.020]]){
        cyl(g,.028,.028,.007,paint.tomato,x,.025,z,22);oval(g,"flesh",x,.029,z,.017,.001,.016);}
    },
    cheeseBroccoli(g){florets(g,6);for(let i=0;i<5;i++){
      const x=-.048+i*.023;curve(g,"cheese",[[x,.043,-.059],[x+.009,.047,-.018],[x-.007,.041,.027],[x,.035,.054]],.004);
    }},
    custard(g){bowl(g,"custard");for(let i=0;i<5;i++)oval(g,"creamSoup",.032*Math.sin(i),.063,.027*Math.cos(i),.003,.001,.002);},
    bakedApple(g){turned(g,[[.001,0],[.030,.003],[.052,.025],[.050,.065],[.040,.079],[.027,.070],[.001,.037]],paint.apple,0,0,0);
      for(let i=0;i<8;i++)box(g,.011,.009,.010,paint.toast,.019*Math.sin(i*2.4),.068,.018*Math.cos(i*2.4)).rotation.y=i;},
    butteredCorn(g){steamingCup(g,"cheese");grains(g,"kernel",.050,.073,37,.006,.005);},
    pumpkinMilk(g){steamingCup(g,"creamSoup");oval(g,"squash",0,.083,0,.039,.001,.012).rotation.y=.38;}
  };
  return {raw,dishes};
}
