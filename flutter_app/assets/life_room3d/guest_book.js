// The shelf carries an open field guide. All dimensions here are in metres.
function createGuestBook(T,shelf,{box,cloth,wood,metal}){
  const root=new T.Group();
  root.name="guest-reading-book";
  root.position.set(.213,1.044,.056);
  root.rotation.x=.50;
  shelf.add(root);
  const width=.181,depth=.252,spineHeight=.019;
  const papers=[0xe6dbc2,0xf5edd8,0xece1c9,0xf8efdc].map(color=>
    new T.MeshStandardMaterial({color,roughness:.94}));
  const ribbonMat=new T.MeshStandardMaterial({color:0xb65d3d,roughness:.85,side:T.DoubleSide});
  const prints=[];
  function printedPage(illustrated){
    const cv=document.createElement("canvas");cv.width=384;cv.height=512;
    const c=cv.getContext("2d");c.fillStyle="#f2e7d1";c.fillRect(0,0,384,512);
    c.strokeStyle="#666d50";c.lineWidth=2;
    if(illustrated){
      c.save();c.translate(130,342);c.rotate(.22);
      c.beginPath();c.moveTo(0,0);c.quadraticCurveTo(15,-105,-5,-202);c.stroke();
      for(let i=0;i<9;i++)for(const side of [-1,1]){
        const y=-20-i*19,len=53-i*4,x=6*Math.sin(i*.43);
        c.beginPath();c.moveTo(x,y);c.quadraticCurveTo(x+side*len*.60,y-2,x+side*len,y-32);
        c.quadraticCurveTo(x+side*len*.32,y-29,x,y);c.stroke();
      }
      c.restore();
    }
    c.fillStyle="#827967";
    const rows=illustrated?4:13,top=illustrated?373:90;
    for(let i=0;i<rows;i++){
      // Broken ink runs give the facing page the rhythm of printed paragraphs.
      let x=49+(i%5===0?14:0);
      for(let j=0;x<305;j++){
        const w=14+((i*17+j*13)%36);c.fillRect(x,top+i*17,Math.min(w,317-x),2.4);x+=w+8;
        if(i%5===4 && x>206)break;
      }
    }
    c.fillRect(165,37,54,2);c.fillRect(184,476,16,2);
    const map=new T.CanvasTexture(cv);map.colorSpace=T.SRGBColorSpace;
    const ink=new T.MeshStandardMaterial({map,roughness:.94});
    prints.push(ink);return ink;
  }
  const easel=new T.Group();easel.position.copy(root.position);easel.rotation.copy(root.rotation);shelf.add(easel);
  box(easel,.385,.008,.232,wood,0,-.004,0);
  for(const x of [-.113,.113]){
    const foot=box(shelf,.019,.111,.018,wood,root.position.x+x,1.025,-.032);
    foot.rotation.x=.12;
  }
  const pivot=()=>{
    const g=new T.Group();g.position.y=spineHeight;root.add(g);return g;
  };
  const upper=pivot();upper.name="guest-front-cover";
  box(upper,width+.008,.006,depth+.011,cloth,-width/2,-.016,0);
  box(root,width+.008,.006,depth+.011,cloth,width/2,.003,0);
  box(root,.010,.025,depth+.010,cloth,0,.014,0);
  // Foil rules are on the outside of the moving cover.
  for(const z of [-.106,.106])box(upper,.141,.0006,.0015,metal,-width/2,-.0194,z);
  const moving=[];
  for(const side of [-1,1])for(let i=0;i<4;i++){
    const hinge=pivot(),geo=new T.BoxGeometry(width,.0029,depth-i*.00035,14,1,1);
    hinge.name=side<0?"guest-moving-leaves":"guest-resting-leaves";
    geo.translate(side*width/2,-.0113+i*.0031,0);
    const pageMat=papers[i];
    const mesh=new T.Mesh(geo,i===3?[pageMat,pageMat,printedPage(side>0),pageMat,pageMat,pageMat]:pageMat);
    mesh.castShadow=mesh.receiveShadow=true;hinge.add(mesh);
    if(side<0)moving.push({hinge,geo,rest:geo.attributes.position.array.slice()});
  }
  const points=[],indices=[],segments=12;
  for(let i=0;i<=segments;i++)for(let j=0;j<3;j++){
    points.push(0,0,0);
    if(i<segments && j<2){
      const a=3*i+j;indices.push(a,a+3,a+1,a+1,a+3,a+4);
    }
  }
  const strip=new T.BufferGeometry();
  strip.setAttribute("position",new T.Float32BufferAttribute(points,3));strip.setIndex(indices);
  const mark=new T.Mesh(strip,ribbonMat);mark.name="guest-paper-bookmark";
  mark.frustumCulled=false;root.add(mark);
  function flexBookmark(swing){
    const pos=strip.attributes.position;
    for(let i=0;i<=segments;i++){
      const t=i/segments,free=Math.max(0,(t-.48)/.52),bend=free*free;
      for(let j=0;j<3;j++){
        const tip=i===segments && j===1?.005:0;
        pos.setXYZ(3*i+j,.089+(j-1)*.011+bend*.006*swing,
          .0188-.018*bend+.012*bend*swing,.078+t*.108-tip);
      }
    }
    pos.needsUpdate=true;strip.computeVertexNormals();
  }
  const smooth=x=>{x=Math.max(0,Math.min(1,x));return x*x*(3-2*x);};
  let start=null,opening=false,closed=false;
  function pose(time){
    for(let i=0;i<moving.length;i++){
      const {hinge,geo,rest}=moving[i];
      const u=smooth((time-(3-i)*.055)/.70);
      hinge.rotation.z=-Math.PI*u;
      const flex=.014*Math.sin(Math.PI*u);
      const pos=geo.attributes.position;
      for(let v=0;v<pos.count;v++){
        const along=Math.abs(rest[3*v])/width;
        pos.setY(v,rest[v*3+1]+flex*Math.sin(Math.PI*along));
      }
      pos.needsUpdate=true;geo.computeVertexNormals();
    }
    upper.rotation.z=-Math.PI*smooth((time-.26)/.79);
    const t=time-1.05;
    flexBookmark(t>0&&t<.64?Math.sin(t*15)*Math.exp(-4*t)*(1-t/.64):0);
  }
  function turn(open,still,resumeReading=false){
    if(open!==closed)return false;
    const now=performance.now();
    if(start!==null && !resumeReading)return false;
    const previous=start===null?1.05:Math.min(1.05,(now-start)/1000);
    opening=open;closed=!open;
    if(still){start=null;pose(open?0:1.70);}
    else start=open?now-(1-previous/1.05)*780:now;
    return true;
  }
  pose(0);
  return {root,turn,get closed(){return closed;},get moving(){return start!==null;},
    tick(now){
      if(start===null)return false;
      const duration=opening ? .78 : 1.70,elapsed=Math.max(0,(now-start)/1000);
      pose(opening?1.05*(1-Math.min(1,elapsed/duration)):Math.min(elapsed,duration));
      if(elapsed>=duration)start=null;
      return start!==null;
    },
    dispose(){
      for(const m of prints){m.map.dispose();m.dispose();}
      for(const m of papers)m.dispose();
      ribbonMat.dispose();
    }};
}
