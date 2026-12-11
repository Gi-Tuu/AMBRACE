// Kitchen stock lives in Flutter. This module only describes and presents it.
function createKitchen(T, {box, cyl, ball, turned, MAT, animateView, send, invalidate, result}) {
  const colors = {tomato:0xc95037, flesh:0xf18c44, yolk:0xffc24d, egg:0xf2debd,
    mushroom:0xc7a684, gills:0x86634e, peel:0xa57645, potato:0xffdc88,
    stem:0x82a450,floret:0x325f35,carrot:0xe88b36,kernel:0xf4c649,pumpkin:0xc96b29,squash:0xe49a40,
    coral:0xdf825f,salmon:0xf0ae8a,tofu:0xffedd4,rice:0xf5ecd7,pasta:0xe6bf74,
    cheese:0xeebb53,milk:0xf4ecdd,crust:0x975931,crumb:0xe6c693,toast:0xc0864e,
    apple:0xac413c,creamSoup:0xeacc8e,clearSoup:0xc9ac75,custard:0xedd58f,
    green:0x547348, broth:0xca693e, stock:0xe0e8df, paper:0xf2dfb7};
  const paint = Object.fromEntries(Object.entries(colors).map(([key,color]) =>
    [key, new T.MeshStandardMaterial({color,roughness:key==="broth"?.24:.75})]));
  let keys = [];
  let cfg, objects, labels, stock, station, index=0, pending=false, countertop, rack, plate;
  const surfaces=new Map();
  let fridge, doorProgress=0, doorGoal=0, lastTick=0, travel=0, settleStart=null, impulse=0;
  let motion=null, motionStart=0, receiptVisible=false, completionMessage="";
  const group=(parent,x,y,z)=>{
    const g=new T.Group();g.position.set(x,y,z);parent.add(g);return g;
  };
  function oval(g,mat,x,y,z,rx,ry,rz) {
    const mesh=ball(g,1,paint[mat],x,y,z);mesh.scale.set(rx,ry,rz);return mesh;
  }
  const market=createMarketFoods(T,{box,cyl,turned,MAT,paint,oval,group});
  function ingredient(parent,id,x,y,z) {
    const g=group(parent,x,y,z);g.name="ingredient-"+id;g.userData.ingredient=id;
    if(market.raw[id]){market.raw[id](g);}
    else if(id==="tomato"){
      for(let i=0;i<5;i++){
        const a=i*2*Math.PI/5;
        oval(g,"tomato",.013*Math.cos(a),.040,.013*Math.sin(a),.039,.038,.039);
        const leaf=oval(g,"green",.012*Math.sin(a),.075,.012*Math.cos(a),.006,.003,.023);
        leaf.rotation.y=a;
      }
      cyl(g,.003,.005,.017,paint.green,0,.080,0,8);
    }else if(id==="egg"){
      turned(g,[[.001,0],[.020,.004],[.030,.018],[.032,.036],[.028,.052],[.018,.068],[.001,.075]],paint.egg,0,0,0);
    }else if(id==="mushroom"){
      turned(g,[[.016,0],[.019,.004],[.011,.040],[.037,.037],[.042,.041],
        [.040,.051],[.031,.063],[.017,.070],[.001,.072]],paint.mushroom,0,0,0);
      for(let i=0;i<12;i++){
        const a=i*Math.PI/6;oval(g,"gills",.027*Math.sin(a),.038,.027*Math.cos(a),.001,.002,.011).rotation.y=a;
      }
    }else if(id==="potato"){
      oval(g,"peel",0,.035,0,.066,.036,.043).rotation.y=.26;
      for(let i=0;i<4;i++)oval(g,"gills",-.033+i*.018,.060+Math.sin(i)*.006,.013*Math.cos(i),.003,.002,.002);
    }
    return g;
  }
  function dish(parent,id,x,y,z) {
    const g=group(parent,x,y,z);g.name="dish-"+id;
    if(market.dishes[id]){market.dishes[id](g);}
    else if(id==="jacket"){
      for(const sign of [-1,1]){
        const half=oval(g,"peel",sign*.025,.024,0,.032,.024,.076);half.rotation.y=sign*.12;
        oval(g,"potato",sign*.023,.042,0,.027,.012,.065).rotation.y=sign*.12;
      }
      for(let i=0;i<7;i++)oval(g,"green",Math.sin(i)*.022,.055,.042*Math.cos(i*2),.003,.0015,.005);
    }else if(id==="soup"){
      turned(g,[[.001,0],[.061,0],[.084,.021],[.111,.075],[.107,.080],[.097,.064],[.001,.024]],
        MAT.cream,0,0,0);
      cyl(g,.102,.100,.006,paint.broth,0,.064,0,40);
      for(let i=0;i<7;i++){
        const a=i*2.4,r=.020+i*.008;
        oval(g,i%2?"mushroom":"tomato",Math.sin(a)*r,.068,Math.cos(a)*r,.014,.005,.010).rotation.y=a;
      }
    }else if(id==="scramble"){
      for(let i=0;i<24;i++){
        const a=i*2.4,r=.015*Math.sqrt(i);
        const curd=oval(g,i%4===0?"tomato":"yolk",Math.sin(a)*r,.015+(1-r/.09)*.021,
          Math.cos(a)*r,.024,.014,.017);curd.rotation.set(Math.sin(i)*.4,a,Math.cos(i)*.3);
      }
    }
  }
  function empty(g) {
    if(!g)return;
    g.traverse(n=>{if(n.isInstancedMesh)n.dispose();if(n.geometry)n.geometry.dispose();});g.clear();
  }
  function choices(key=station){
    const ids=Object.keys(cfg.recipes);
    if(key==="table" || key==="chair"){
      const served=ids.filter(id=>stock[id]>0);
      return served.length?served:[ids[0]];
    }
    return ids.filter(id=>cfg.recipes[id].station===key);
  }
  const accessible=document.createElement("div");accessible.className="kitchen-actions";document.body.append(accessible);
  function clearCard(){
    accessible.replaceChildren();
    if(countertop){empty(countertop);countertop.removeFromParent();countertop=null;}
  }
  function setup(config, furniture) {
    cfg=config;objects=Object.fromEntries(furniture.map(o=>[o.userData.key,o]));
    keys=cfg.ingredients;labels=cfg.kitchenLabels;stock={...cfg.stock};station=null;pending=false;index=0;
    fridge=objects.fridge?.userData.fridgeParts;
    doorProgress=doorGoal=travel=lastTick=0;settleStart=null;
    rack=objects.fridge && group(objects.fridge,0,0,0);
    plate=objects.table && group(objects.table,.319,.788,.027);
    if(plate)plate.userData.diningPlate=true;
    for(const key of ["micro","stove","table"])if(objects[key])makeSurface(key);
    showCard();refreshFood(true);
  }
  function refreshFood(restock=false){
    if(restock && rack){
      empty(rack);
      empty(fridge.milkSlot);
      const bottles=Math.min(2,stock.milk || 0);
      for(let i=0;i<bottles;i++)ingredient(fridge.milkSlot,"milk",-i*.107,0,0);
      keys.filter(id=>id!=="milk" && stock[id]>0).forEach((id,i)=>{
        const x=-.25+(i%4)*.167,y=[.7195,.992,1.252,1.512][Math.floor(i/4)];
        ingredient(rack,id,x,y,.068);
        if(stock[id]>1)ingredient(rack,id,x+.014,y,-.067);
      });
    }
    if(plate){
      empty(plate);
      const preferred=(station==="table" || station==="chair") && choices()[index];
      const served=preferred || Object.keys(cfg.recipes).find(id=>stock[id]>0);
      if(served && stock[served]>0)dish(plate,served,0,0,0);
    }
  }
  const dining=()=>station==="table" || station==="chair";
  function enough(id,key=station){
    return (key==="table" || key==="chair") ? stock[id]>0 : Object.entries(cfg.recipes[id].needs).every(([k,n])=>(stock[k]||0)>=n);
  }
  function makeSurface(key){
    const host=objects[key],microwave=key==="micro",table=key==="table";
    const board=group(host,0,0,0);
    board.name={micro:"microwave-recipe-stand",stove:"prep-notebook",table:"place-setting-menu"}[key];
    if(microwave){
      board.position.set(0,.329,.085);board.rotation.x=-.48;
      box(board,.385,.254,.009,MAT.walnut,0,.126,0);
      box(host,.24,.009,.105,MAT.walnut,0,.332,.044);
      box(host,.16,.095,.012,MAT.walnut,0,.378,.007).rotation.x=.24;
    }else if(table){
      board.position.set(-.012,.772,.331);board.rotation.set(-Math.PI/2,0,-.035);
      board.scale.set(.84,.76,1);
    }else{
      const wallZ=host.parent.userData.splashFaceZ;
      const mount=host.parent.localToWorld(new T.Vector3(host.position.x-.16,1.19,wallZ+.008));
      board.position.copy(host.worldToLocal(mount));
      // Two hooks sit on the tile and reach through the top binding.
      for(const x of [-.12,.12]){
        box(board,.014,.032,.014,MAT.metal,x,.261,-.002);
        box(board,.014,.009,.025,MAT.metal,x,.248,.009);
      }
      box(board,.379,.254,.010,MAT.walnut,0,.126,0);
      box(board,.372,.250,.006,MAT.cream,0,.126,.007);
      for(let i=0;i<6;i++){
        const loop=new T.Mesh(new T.TorusGeometry(.008,.0015,6,14),MAT.metal);
        loop.rotation.y=Math.PI/2;loop.position.set(-.15+i*.06,.246,.011);board.add(loop);
      }
    }
    const cv=document.createElement("canvas");cv.width=768;cv.height=512;
    const map=new T.CanvasTexture(cv);map.colorSpace=T.SRGBColorSpace;
    const page=new T.MeshBasicMaterial({map});
    const face=new T.Mesh(new T.PlaneGeometry(.365,.245),page);
    face.position.set(0,.126,microwave?.005:table?.002:.0105);
    board.add(face);surfaces.set(key,{board,face,cv,map});
  }
  function showCard(){
    clearCard();
    for(const [key,surface] of surfaces){
      const active=key===(dining()?"table":station);
      const ids=choices(key);
      if(!ids.length){surface.board.visible=false;continue;}
      surface.board.visible=true;
      const selected=active?index:Math.max(0,ids.findIndex(id=>enough(id,key)));
      drawPage(key,surface,ids,selected,active);
    }
  }
  function drawPage(key,{face,cv,map},ids,selected,active){
    const id=ids[selected],table=key==="table",microwave=key==="micro";
    const ctx=cv.getContext("2d");ctx.fillStyle=table?"#e5e9dc":microwave?"#f3e6c9":"#f4eedb";ctx.fillRect(0,0,768,512);
    if(table && !stock[id]){
      // An empty setting has only a hemstitched napkin. The meal choice belongs
      // on the table once there is actually a dish to serve.
      ctx.strokeStyle="#94a08a";ctx.lineWidth=2;ctx.setLineDash([6,5]);
      ctx.strokeRect(15,15,738,482);ctx.setLineDash([]);
      ctx.fillStyle="#667460";ctx.font="italic 32px serif";ctx.textAlign="right";
      ctx.fillText(labels.menu,722,460);
      face.userData.kitchenCard=null;map.needsUpdate=true;
      if(active){
        const note=document.createElement("span");note.textContent=labels.noDish;
        accessible.append(note);
      }
      return;
    }
    ctx.textAlign="left";ctx.fillStyle="#75593f";ctx.font="28px serif";
    ctx.fillText(table?labels.menu:labels.recipe,36,55);
    ctx.textAlign="right";ctx.fillText((selected+1)+" / "+ids.length,732,55);
    ctx.strokeStyle="#bca477";ctx.beginPath();ctx.moveTo(34,76);ctx.lineTo(734,76);ctx.stroke();
    ctx.fillStyle="#3f3829";ctx.textAlign="left";ctx.font="bold 49px serif";if(!table || stock[id]>0)ctx.fillText(labels[id],36,153,696);
    ctx.font="37px serif";
    const lines=table?(stock[id]>0?[labels.served+"  × "+stock[id]]:[]):
      Object.entries(cfg.recipes[id].needs).map(([k,n])=>labels[k]+"   "+(stock[k]||0)+" / "+n);
    lines.forEach((s,i)=>ctx.fillText(s,38,234+i*60,690));
    const footer = {top:368, prevEnd:128, nextStart:510, width:cv.width, height:cv.height};
    ctx.fillStyle=enough(id,key)?"#436047":"#846a53";
    if(microwave)ctx.fillRect(0,footer.top,cv.width,cv.height-footer.top);
    else{
      ctx.strokeStyle=table?"#81907c":"#b69a72";ctx.lineWidth=2;
      ctx.beginPath();ctx.moveTo(26,footer.top);ctx.lineTo(742,footer.top);ctx.stroke();
      if(table){ctx.strokeRect(14,14,740,484);}
      else{ctx.strokeStyle="#bd8c7d";ctx.beginPath();ctx.moveTo(22,18);ctx.lineTo(22,492);ctx.stroke();}
    }
    ctx.fillStyle=microwave?"#fff4db":table?"#3f5647":"#684d33";ctx.font="bold 37px serif";
    const multiple=ids.length>1;
    if(multiple){
      ctx.strokeStyle="#c2bda0";ctx.beginPath();
      for(const x of [footer.prevEnd,footer.nextStart]){
        ctx.moveTo(x,footer.top+16);ctx.lineTo(x,cv.height-16);
      }
      ctx.stroke();ctx.fillText("‹",35,453);
    }
    ctx.fillText((active && pending)?labels.busy:enough(id,key)?(table?labels.eat:labels.cook):(table?labels.noDish:labels.missing),multiple?160:32,453,multiple?318:700);
    if(ids.length>1){ctx.textAlign="right";ctx.fillText(labels.next+" ›",737,453,215);}
    face.userData.kitchenCard=footer;map.needsUpdate=true;
    if(!active)return;
    const action=document.createElement("button");action.type="button";
    action.textContent=labels[id]+" · "+(table?labels.eat:labels.cook)+" · "+lines.join(", ");
    action.disabled=pending || !enough(id,key);action.onclick=()=>activate(false);accessible.append(action);
    if(multiple){
      const prev=document.createElement("button");prev.type="button";prev.textContent=labels.previous;
      prev.disabled=pending;prev.onclick=()=>activate(-1);accessible.append(prev);
      const next=document.createElement("button");next.type="button";next.textContent=labels.next;
      next.disabled=pending;next.onclick=()=>activate(true);accessible.append(next);
    }
    if(!table && !microwave){
      countertop=group(objects.stove,-.22,.912,-.14);
      for(const [i,k] of Object.keys(cfg.recipes[id].needs).entries())
        if(stock[k]>0)ingredient(countertop,k,(i-.5)*.094,0,0);
    }
  }
  function showFridgeContents(){
    accessible.replaceChildren();
    const present=keys.filter(k=>stock[k]>0);
    result(present.length>4?labels.inspect:present.length?
      present.map(k=>labels[k]+" × "+stock[k]).join(" · "):labels.empty);
    for(const id of present){
      const count=labels[id]+" × "+stock[id],item=document.createElement("button");
      item.type="button";item.textContent=count;item.onclick=()=>result(count);accessible.append(item);
    }
  }
  function updateConfig(next){
    const changed = key => JSON.stringify(cfg[key]) !== JSON.stringify(next[key]);
    const restock = changed("stock") || changed("ingredients");
    const redraw = restock || changed("recipes") || changed("kitchenLabels");
    cfg = next;
    labels = next.kitchenLabels;
    keys = next.ingredients;
    if (!redraw) return;
    if (restock) stock = {...next.stock};
    if (station && station !== "fridge") index = Math.max(0, Math.min(index, choices().length - 1));
    if (restock) refreshFood(true);
    if (!motion) showCard();
    if (station === "fridge") showFridgeContents();
  }
  function enter(key){
    if(!labels || !["fridge","stove","micro","table","chair"].includes(key))return false;
    station=key;index=0;
    const host=dining()?objects.table:objects[key];if(!host)return false;
    if(key!=="fridge"){const i=choices().findIndex(id=>enough(id));if(i>=0)index=i;}
    const fridge=key==="fridge",micro=key==="micro";
    if(fridge){
      showFridgeContents();
    }else showCard();
    refreshFood();
    const target=host.localToWorld(new T.Vector3(fridge?0:dining()?.09:micro?0:.1,
      fridge?1.29:dining()?.85:micro?.38:.96,fridge?.04:.08));
    if(key==="stove"){
      const recipe=surfaces.get("stove").board.localToWorld(new T.Vector3(0,.126,0));
      target.lerp(recipe,.72);
    }
    animateView({focus:target.toArray(),dist:fridge?1.5:key==="stove"?1.03:.93,
      yaw:host.rotation.y+.04,pitch:fridge?.13:dining()?.81:key==="stove"?.27:.52});
    invalidate();return true;
  }
  function activate(next){
    if(motion || pending || !station || station==="fridge")return;
    const ids=choices(),id=ids[index];
    if(next){index=(index+(next===-1?-1:1)+ids.length)%ids.length;result("");refreshFood();showCard();}
    else if(enough(id)){pending=true;receiptVisible=true;showCard();send("kitchen:"+station+":"+id);}
    invalidate();
  }
  function picked(hit){
    if(dining()){
      for(let o=hit?.object;o;o=o.parent){
        if(o.userData.diningPlate){activate(false);return true;}
      }
    }
    if(station==="fridge"){
      for(let o=hit?.object;o;o=o.parent){
        const id=o.userData.ingredient;
        if(id){result(labels[id]+" × "+stock[id]);return true;}
      }
    }
    if(!station || hit?.object!==surfaces.get(dining()?"table":station)?.face || !hit?.object.userData.kitchenCard)return false;
    const footer=hit.object.userData.kitchenCard;
    if((1-hit.uv.y)*footer.height >= footer.top){
      const x=hit.uv.x*footer.width, multiple=choices().length>1;
      if(multiple && x<footer.prevEnd)activate(-1);
      else activate(multiple && x>=footer.nextStart);
    }
    return true;
  }
  function finishMotion(){
    if(!motion)return;
    motion.dispose();motion=null;
    if(station){showCard();result(completionMessage);}
    completionMessage="";
  }
  function response(data,message,from,id,committed){
    if(!labels)return;
    const present=pending && receiptVisible && station===from;
    pending=false;receiptVisible=false;
    if(data)stock=data;
    if(dining())index=Math.min(index,choices().length-1);
    refreshFood(true);
    if(present && committed && !cfg.still && !document.hidden && !dining()){
      motion=startKitchenMotion(T,{host:objects[station],id,group,turned,cyl,box,oval,paint,MAT,dish,empty});
    }
    if(motion){
      motionStart=performance.now();completionMessage=message;clearCard();result("");
    }else{
      if(station!=="fridge")showCard();if(present)result(message);
    }
    invalidate();
  }
  function leave(){
    station=null;receiptVisible=false;finishMotion();clearCard();if(labels){showCard();refreshFood();}
  }
  function clear(){
    station=null;receiptVisible=false;finishMotion();clearCard();labels=null;
    if(fridge){fridge.lamp.dispose();fridge.diffuser.dispose();fridge.glass.dispose();}
    for(const {board,map,face} of surfaces.values()){
      empty(board);board.removeFromParent();map.dispose();face.material.dispose();
    }
    surfaces.clear();fridge=rack=plate=null;
  }
  function tickFridge(now){
    if(!fridge)return false;
    const goal=station==="fridge"?1:0;
    if(goal!==doorGoal){
      doorGoal=goal;lastTick=now;travel=0;settleStart=null;
    }
    if(doorProgress===goal && settleStart===null)return false;
    const dt=Math.min(.1,Math.max(0,(now-lastTick)/1000));lastTick=now;
    if(doorProgress!==goal){
      const step=cfg.still?1:dt/.61;
      const delta=Math.min(step,Math.abs(goal-doorProgress));
      doorProgress+=Math.sign(goal-doorProgress)*delta;travel+=delta;
      const eased=doorProgress*doorProgress*(3-2*doorProgress);
      fridge.hinge.rotation.y=1.50*eased;
      // A door switch keeps the cabinet lit until the seal seats again.
      const level=doorProgress===0?0:goal?Math.min(1,eased/.11):fridge.diffuser.emissiveIntensity/1.55;
      fridge.lamp.intensity=.72*level;fridge.diffuser.emissiveIntensity=1.55*level;
      if(doorProgress===goal && !cfg.still){
        impulse=(goal?1:-1)*Math.min(1,travel*2);
        settleStart=now;
      }
    }
    const age=settleStart===null?0:(now-settleStart)/1000;
    if(age>=.64)settleStart=null;
    // Each vessel rocks around its base, in the direction of door travel.
    const swing=(frequency,amplitude)=>settleStart===null?0:
      impulse*amplitude*Math.sin(age*frequency)*Math.exp(-age*6.4)*(1-age/.64);
    fridge.jars[0].rotation.x=swing(20,.078);
    fridge.jars[1].rotation.x=swing(25,.094);
    fridge.milkSlot.children.forEach((bottle,i)=>{bottle.rotation.x=swing(18+i*2,.062);});
    return doorProgress!==goal || settleStart!==null;
  }
  function tick(now){
    const doorMoving=tickFridge(now);
    if(motion){
      const seconds=(now-motionStart)/1000;
      if(seconds<motion.duration){motion.frame(Math.max(0,seconds));return true;}
      finishMotion();
    }
    return doorMoving;
  }
  return {setup,updateConfig,enter,leave,clear,tick,picked,response,activate,suspend(){receiptVisible=false;finishMotion();},active:()=>!!station,
    handles:key=>["fridge","stove","micro","table","chair"].includes(key)};
}
