// Joint centres in the local Y-up coordinates of the ten shipped body meshes.
// Feet, the tortoise shell and the lower coils stay anchored at their rest pose.
function rigPetBody(T, mesh, species) {
  const anatomy={
    cat:[[0,.03,.13],[0,.27,.42],[-.03,.48,.67],.73],
    dog:[[0,.12,.05],[0,.32,.39],[0,.49,.64],.55],
    rabbit:[[0,-.19,.12],[0,-.04,.43],[0,.14,.63],1.05],
    hamster:[[0,-.14,.03],[0,.03,.26],[0,.27,.50],1.28],
    chinchilla:[[0,-.15,.09],[0,.01,.35],[0,.20,.58],.94],
    hedgehog:[[0,-.03,.14],[0,-.02,.44],[0,-.08,.69],.82],
    parrot:[[0,-.19,.03],[0,.29,.33],[0,.53,.55],.86],
    turtle:[[0,-.09,.23],[0,-.08,.53],[0,.03,.76],.46],
    gecko:[[.02,-.21,-.04],[.28,-.01,.26],[.51,.29,.53],.68],
    snake:[[0,-.04,.23],[-.03,.14,.39],[-.08,.38,.52],.39]
  };
  const [chest,neck,head,rate]=anatomy[species], bones=[],joints={};
  function joint(name,point,parent){
    const bone=new T.Bone();bone.name=name;
    bone.position.fromArray(point);
    if(parent){bone.position.sub(parent.point);parent.bone.add(bone);}
    const j={point:new T.Vector3(...point),bone,index:bones.length};
    joints[name]=j;bones.push(bone);return j;
  }
  const base=joint("body",[0,0,0]), ribs=joint("chest",chest,base),
    nape=joint("neck",neck,ribs), skull=joint("head",head,nape);
  const ears=["cat","rabbit","chinchilla","hamster","dog"].includes(species);
  const bird=species==="parrot", snake=species==="snake", lizard=species==="gecko";
  const tail=["cat","dog","chinchilla","gecko","parrot"].includes(species);
  const earBase={cat:.65,dog:.61,rabbit:.28,chinchilla:.47,hamster:.63}[species];
  if(ears||bird)for(const s of [-1,1]){
    joint(s<0?"left":"right",bird?[s*.20,.18,.14]:[s*.19,earBase,head[2]-.12],bird?ribs:skull);
  }
  if(tail)joint("tail",lizard?[-.28,-.28,-.35]:[0,bird?-.26:species==="cat"?-.71:.10,-.40],base);
  const geo=mesh.geometry;
  if(!geo.getAttribute("skinWeight")){
    const pos=geo.attributes.position;
    const indices=new Uint16Array(pos.count*4),weights=new Float32Array(pos.count*4);
    const smooth=(a,b,v)=>T.MathUtils.smoothstep(v,a,b);
    for(let i=0;i<pos.count;i++){
      const x=pos.getX(i),y=pos.getY(i),z=pos.getZ(i);
      const forward=lizard?.48*x+.72*z:z;
      const above=smooth(-.65,-.22,y);
      const stretch=snake?smooth(-.03,.31,y)*smooth(.06,.36,z):
        smooth(neck[2]-.27,head[2]+.08,forward)*above;
      const headWeight=snake?smooth(.17,.41,y):smooth(neck[2]-.08,head[2]+.11,forward);
      const chestWeight=species==="turtle"?0:above*.67*smooth(-.49,.20,forward);
      const parts=[[base, (1-stretch)*(1-chestWeight)], [ribs,(1-stretch)*chestWeight],
        [nape,stretch*(1-headWeight)],[skull,stretch*headWeight]];
      function blend(j,w){for(const part of parts)part[1]*=1-w;parts.push([j,w]);}
      if(ears)blend(x<0?joints.left:joints.right,smooth(earBase,earBase+.19,y)*smooth(.06,.22,z)*smooth(.035,.13,Math.abs(x)));
      if(bird)blend(x<0?joints.left:joints.right,smooth(.17,.33,Math.abs(x))*(1-smooth(.26,.48,y)));
      if(tail)blend(joints.tail,1-smooth(-.78,-.32,forward));
      parts.sort((a,b)=>b[1]-a[1]);
      const sum=parts.slice(0,4).reduce((s,p)=>s+p[1],0);
      for(let k=0;k<4;k++){indices[4*i+k]=parts[k][0].index;weights[4*i+k]=parts[k][1]/sum;}
    }
    geo.setAttribute("skinIndex",new T.Uint16BufferAttribute(indices,4));
    geo.setAttribute("skinWeight",new T.Float32BufferAttribute(weights,4));
  }
  const skin=new T.SkinnedMesh(geo,mesh.material);
  skin.name=species+"-skinned";skin.position.copy(mesh.position);skin.quaternion.copy(mesh.quaternion);
  skin.scale.copy(mesh.scale);mesh.parent.add(skin);mesh.removeFromParent();
  geo.computeBoundingBox();geo.computeBoundingSphere();
  skin.boundingBox=geo.boundingBox.clone().expandByScalar(.04);
  skin.boundingSphere=geo.boundingSphere.clone();skin.boundingSphere.radius*=1.07;
  skin.add(base.bone);skin.updateMatrixWorld(true);
  const skeleton=new T.Skeleton(bones);skin.bind(skeleton);
  // The body is attached to a separate, scaled habitat after binding.
  const phase=Math.random()*6.28;
  return {skin,pose(time,action,elapsed,still){
    const clock=still?0:time*rate+phase;
    const breath=still?0:Math.sin(clock*2.8);
    const env=action&&!still?Math.pow(Math.sin(Math.PI*Math.min(1,elapsed)),2):0;
    const chew=(.6+.4*Math.cos(elapsed*Math.PI*8))*env;
    const sway=Math.sin(elapsed*Math.PI*4)*env;
    ribs.bone.rotation.x=breath*(snake?.012:.008);
    ribs.bone.rotation.z=action==="play"?sway*.032:0;
    nape.bone.rotation.x=action==="feed"?chew*(bird?.40:snake?.12:.25):0;
    skull.bone.rotation.x=breath*.012+(action==="feed"?chew*.12:action==="clean"?-.10*env:0);
    skull.bone.rotation.y=(still?0:Math.sin(clock*.77)*.046)+(action==="play"?sway*.32:action==="clean"?env*.20:0);
    if(tail)joints.tail.bone.rotation.y=(still?0:Math.sin(clock*1.7)*.035)+(action==="play"?sway*.23:0);
    if(ears||bird)for(const [j,side] of [[joints.left,-1],[joints.right,1]]){
      const twitch=still?0:Math.pow(Math.max(0,Math.sin(clock*.9+side)),18)*.06;
      j.bone.rotation.z=side*(twitch+(action==="play"?(bird?.36:.12)*env:0));
    }
  }};
}
