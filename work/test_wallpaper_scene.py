"""Exercise the actual clock, finish and damped spin without waiting for real time."""
from pathlib import Path
import shutil
import subprocess
import unittest


class SceneTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node.js required for standalone JS checks")
    def test_scene(self):
        root = Path(__file__).resolve().parent / "renderer"
        bridge = (root / "bridge.js").read_text()
        random = bridge[bridge.index("function pebbleRandom"):bridge.index("function hslHex")]
        subprocess.run(["node", "-"], text=True, check=True, input=random +
                       (root / "wallpaper.js").read_text() + """
const assert=require('node:assert/strict');
const window={pebbleConfig:{}};
const dawn=paperLighting(7.5), day=paperLighting(13), dusk=paperLighting(17.5), night=paperLighting(23);
assert(dawn[0]>day[0] && day[1]>dawn[1] && night[1]<0 && dusk[2]>0);
for(let m=0;m<1440;m++) {
    const a=paperLighting(m/60), b=paperLighting(((m+1)%1440)/60);
    assert(a.every((v,i)=>Math.abs(v-b[i])<.02));
}
const sample=Object.freeze({seed:373,texture:"veins",yaw:.4});
assert(polishFor(sample)>polishFor({...sample,texture:"collage"}));
assert.notEqual(polishFor(sample),polishFor({...sample,seed:374}));
let draw;
const renderer={draw:s=>draw=s};
drawWallpaper(renderer,sample);
assert.equal(draw.scene[3],polishFor(sample));
window.pebbleConfig.staticPass=true;
drawWallpaper(renderer,sample);
assert.equal(draw,sample);
assert(!("scene" in sample));
let clock=0, tick, period;
const performance={now:()=>clock};
function setInterval(fn,ms){tick=fn;period=ms;return 1;}
const still={yaw:.7};
window.pebbleConfig.motion=0;
let frames=0;
wallpaperSpin(still,()=>frames++,1,Math.PI/15,240);
assert.equal(period,60000);
clock+=period;tick();
assert.equal(frames,1);assert.equal(still.yaw,.7);
window.pebbleConfig.motion=1;
let serial=0,active=new Set(),handle;
function clearInterval(id){assert(active.delete(id));}
setInterval=(fn,ms)=>{tick=fn;period=ms;active.add(++serial);return serial;};
function startRock(rate){
    handle=wallpaperSpin(still,()=>{},rate,Math.PI/15,240,id=>handle=id);
}
startRock(2);
const startTime=clock;
let count=0,peak=0,maxStep=0;
while(clock-startTime<60000){
    assert(period>=160 && period<=600);
    const previous=still.yaw;
    clock+=Math.min(period,60000-(clock-startTime));tick();
    assert(active.size===1 && active.has(handle));
    const angle=still.yaw-.7;
    peak=Math.max(peak,Math.abs(angle));
    maxStep=Math.max(maxStep,Math.abs(still.yaw-previous));
    assert(Math.abs(angle-Math.PI/30*Math.sin(2*Math.PI*(clock-startTime)/60000))<1e-9);
    if(++count===100){clearInterval(handle);startRock(.5);}
}
assert(peak>.1046 && peak<=Math.PI/30+1e-9);
assert(count<260 && maxStep<.00193);
assert.equal(still.yaw,.7);
clock+=3600000;tick();assert(Math.abs(still.yaw-.7)<.003);
clearInterval(handle);assert.equal(active.size,0);
console.log({count,maxStepDegrees:maxStep*180/Math.PI});
window.pebbleConfig.motion=2;
const moving={yaw:0};
wallpaperSpin(moving,()=>{},1,Math.PI/15,240);
for(let i=0;i<25;i++){clock+=period;tick();}
const last=moving.yaw;
wallpaperSpin(moving,()=>{},2,Math.PI/15,240);
clock+=period;tick();
assert(moving.yaw-last>.035 && moving.yaw-last<.064);
for (const rate of [.5,1,1.5,2]) {
    let stone={yaw:0};
    wallpaperSpin(stone,()=>{},rate,Math.PI/15,240);
    clock+=period;tick();
    let first=stone.yaw;
    clock+=period;tick();
    assert(first>0 && stone.yaw-first>first);
    for(let i=0;i<100;i++){clock+=period;tick();}
    const start=stone.yaw;
    const n=Math.round(7200/rate/period);
    for(let i=0;i<n;i++){clock+=period;tick();}
    assert(Math.abs(stone.yaw-start)<1e-4);
    const before=stone.yaw;
    clock+=3600000;tick();
    const delta=(stone.yaw-before+Math.PI*2)%(Math.PI*2);
    assert(delta>0 && delta<.5);
}
""")


if __name__ == '__main__':
    unittest.main()
