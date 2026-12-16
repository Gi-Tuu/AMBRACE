// One local soundscape per visible room. Audio is unlocked by a real gesture.
function createRoomAudio() {
  let ctx, master, air, water, spray, noise, birdTimer;
  let enabled=false, paused=false, place="desk", flow=0, shower=false, music=false;
  let unlocked=false, rain, rustle, drops, fall=0, autumn=0, mist=false;
  const audible=()=>enabled && !paused && !document.hidden;
  const byWindow=()=>place==="window" || place==="desk";

  function initialise(){
    const Audio=window.AudioContext || window.webkitAudioContext;
    if(!Audio)return;
    ctx=new Audio();
    master=ctx.createGain();
    master.gain.value=1;
    master.connect(ctx.destination);
    noise=ctx.createBuffer(1,Math.round(ctx.sampleRate*3.7),ctx.sampleRate);
    const samples=noise.getChannelData(0);
    for(let i=0;i<samples.length;i++)samples[i]=Math.random()*2-1;
    function noiseBand(type,hz,q,buffer=noise){
      const source=ctx.createBufferSource(), filter=ctx.createBiquadFilter(), gain=ctx.createGain();
      source.buffer=buffer;
      source.loop=true;
      filter.type=type;filter.frequency.value=hz;filter.Q.value=q;
      gain.gain.value=0;
      source.connect(filter);filter.connect(gain);gain.connect(master);
      source.start(0,Math.random()*2);
      return {gain:gain.gain,filter};
    }
    rain=noiseBand("bandpass",1650,.72);
    rustle=noiseBand("bandpass",2950,.87);
    // Scatter short filtered impacts over the steady wash, independent of the render loop.
    const patter=ctx.createBuffer(1,Math.round(ctx.sampleRate*8.7),ctx.sampleRate);
    const data=patter.getChannelData(0);
    for(let n=0;n<196;n++){
      const start=Math.floor(Math.random()*data.length),decay=ctx.sampleRate*(.002+Math.random()*.009);
      const level=.2+.8*Math.random();
      for(let i=0;i<decay*5&&i+start<data.length;i++)
        data[start+i]+=(Math.random()*2-1)*level*Math.exp(-i/decay);
    }
    drops=noiseBand("bandpass",2450,1.4,patter);
    const breeze=ctx.createOscillator(), envelope=ctx.createGain();
    breeze.frequency.value=.167;envelope.gain.value=730;
    breeze.connect(envelope);envelope.connect(rustle.filter.frequency);breeze.start();
    air=noiseBand("lowpass",800,.5);
    water=noiseBand("bandpass",1050,.75);
    spray=noiseBand("highpass",3300,.6);
    const gust=ctx.createOscillator(), sweep=ctx.createGain();
    gust.frequency.value=.103;sweep.gain.value=270;
    gust.connect(sweep);sweep.connect(air.filter.frequency);gust.start();
  }
  function voice(hz,end,duration,level){
    const osc=ctx.createOscillator(), gain=ctx.createGain(), t=ctx.currentTime;
    osc.type="sine";osc.frequency.setValueAtTime(hz,t);
    osc.frequency.exponentialRampToValueAtTime(end,t+duration);
    gain.gain.setValueAtTime(.00001,t);
    gain.gain.exponentialRampToValueAtTime(level,t+.024);
    gain.gain.exponentialRampToValueAtTime(.00001,t+duration);
    osc.connect(gain);gain.connect(master);
    osc.onended=()=>{osc.disconnect();gain.disconnect();};
    osc.start(t);osc.stop(t+duration);
  }
  function scheduleBird(){
    clearTimeout(birdTimer);
    if(!ctx || !audible() || music || fall!==0 || !byWindow())return;
    birdTimer=setTimeout(()=>{
      const hour=new Date().getHours();
      if(audible() && ctx.state==="running" && hour>=6 && hour<19){
        const hz=1850+Math.random()*570;
        voice(hz,hz*(1.15+Math.random()*.27),.19,place==="window"?.024:.009);
      }
      scheduleBird();
    },(7+Math.random()*15)*1000);
  }
  function sync(){
    if(!ctx)return;
    const on=audible(), t=ctx.currentTime;
    const wind=place==="window"?.13:place==="desk"?.055:.024;
    const outside=on&&!music ? (place==="window"?1:place==="desk"?.64:.38) : 0;
    const wet=outside*Math.max(0,fall);
    rain.gain.setTargetAtTime(.046*wet,t,.65);
    drops.gain.setTargetAtTime(.17*wet,t,.38);
    rustle.gain.setTargetAtTime(fall===0?.029*outside*autumn:0,t,.55);
    air.filter.frequency.setTargetAtTime(fall<0?520:mist?600:800,t,.55);
    air.gain.setTargetAtTime(on && !music ? wind*(fall<0?.68:1) : 0,t,.35);
    water.gain.setTargetAtTime(on ? flow*(shower?.062:.11) : 0,t,.09);
    spray.gain.setTargetAtTime(on ? flow*(shower?.045:.009) : 0,t,.08);
    // Suspend the graph on route/app exit; nothing should sound behind another room.
    if(!on){master.gain.value=0;ctx.suspend().catch(()=>{});}
    else {
      master.gain.setTargetAtTime(1,t,.08);
      if(unlocked && ctx.state!=="running")ctx.resume().catch(()=>{});
    }
    scheduleBird();
  }
  function gesture(e){
    if(!e.isTrusted || !audible() || (ctx && ctx.state==="running"))return;
    try {if(!ctx)initialise();unlocked=true;sync();} catch (_) {}
  }
  for(const name of ["pointerdown","pointerup","keydown"])document.addEventListener(name,gesture,true);
  document.addEventListener("visibilitychange",sync);
  window.addEventListener("pagehide",()=>{paused=true;sync();});
  window.addEventListener("pageshow",e=>{if(e.persisted){paused=false;sync();}});
  return {
    enable(value){if(enabled!==value){enabled=value;sync();}},
    pause(value){if(paused!==value){paused=value;sync();}},
    room(value){if(place!==value){place=value;sync();}},
    faucet(value,isShower){flow=value;shower=isShower;sync();},
    weather(c){
      if(fall===c.fall && mist===c.fog && autumn===c.autumn)return;
      fall=c.fall;mist=c.fog;autumn=c.autumn;sync();
    },
    record(value){music=value;sync();},
    paper(){
      if(!audible() || ctx?.state!=="running")return;
      const src=ctx.createBufferSource(), filter=ctx.createBiquadFilter(), gain=ctx.createGain();
      const t=ctx.currentTime;
      src.buffer=noise;filter.type="bandpass";filter.Q.value=.85;
      filter.frequency.setValueAtTime(2400,t);filter.frequency.exponentialRampToValueAtTime(680,t+.21);
      gain.gain.setValueAtTime(.0001,t);gain.gain.exponentialRampToValueAtTime(.1,t+.04);
      gain.gain.exponentialRampToValueAtTime(.0001,t+.23);
      src.connect(filter);filter.connect(gain);gain.connect(master);
      src.onended=()=>{src.disconnect();filter.disconnect();gain.disconnect();};
      src.start(t,Math.random());src.stop(t+.24);
    }
  };
}
