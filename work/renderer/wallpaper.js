// Local civil time only. Interpolate across midnight without another timer.
// Columns: local hour, warmth, daylight, horizontal light direction.
const paperDay = [
    [0, -.44, -.75, .18], [5, -.33, -.58, -.32], [7.5, .84, .12, -.67],
    [13, .05, .85, -.20], [17.5, .92, .16, .55], [21, -.18, -.52, .38],
    [24, -.44, -.75, .18]
];
function paperLighting(hour) {
    const i = paperDay.findIndex(row => row[0] > hour);
    const a = paperDay[i-1], b = paperDay[i];
    const t = (hour-a[0])/(b[0]-a[0]);
    return a.slice(1).map((v,k) => v+(b[k+1]-v)*t*t*(3-2*t));
}

function polishFor(stone) {
    const finish = {none:.52, veins:.74, stripes:.48, rings:.62, terrazzo:.32,
        broadStripes:.44, collage:.16, pixel:.24, hatching:.12};
    return (finish[stone.texture] ?? .42) + .23*pebbleRandom(stone.seed+4271)();
}

// Only the main canvas and wallpaper export opt in. Never persist scene
// information in a stone: the badge and the pet have their own lighting.
function drawWallpaper(renderer, stone) {
    if (window.pebbleConfig.staticPass) return renderer.draw(stone);
    const now = new Date();
    const hour = now.getHours()+now.getMinutes()/60;
    const scene = [...paperLighting(hour), polishFor(stone)];
    renderer.draw({...stone, scene, gentle:window.pebbleConfig.motion === 1});
}

// Integrate angular speed with exponential damping. Phase modulation is
// periodic, so it does not change the duration of a full turn.
const spinSpeeds = new WeakMap();
const rocking = new WeakMap();
// Approximate constant angular steps, with a bounded wait near each turn.
// Quantize to avoid replacing the timer for insignificant speed changes.
function rockingDelay(elapsed) {
    const speedAt = ms => Math.max(.25,Math.abs(Math.cos(2*Math.PI*ms/60000)));
    // Estimate the average velocity at the midpoint of the proposed step.
    const halfStep = Math.min(300,80/speedAt(elapsed));
    return Math.min(600,10*Math.round(16/speedAt(elapsed+halfStep)));
}
function wallpaperSpin(stone, redraw, rate, step, period, replaceTimer) {
    const mode = window.pebbleConfig.motion;
    if (mode !== 2) spinSpeeds.delete(stone);
    if (mode !== 1) rocking.delete(stone);
    // Still mode refreshes only local daylight, never the pose.
    if (mode === 0) return setInterval(redraw, 60000);
    if (mode === 1) {
        let last = performance.now();
        const state = rocking.get(stone) ?? {center:stone.yaw, elapsed:0};
        rocking.set(stone,state);
        let delay = rockingDelay(state.elapsed);
        function rock() {
            const now = performance.now();
            state.elapsed = (state.elapsed + Math.min(delay+60,now-last)) % 60000;
            last = now;
            const offset = Math.PI/30 * Math.sin(2*Math.PI*state.elapsed/60000);
            stone.yaw = (state.center + offset) % (2*Math.PI);
            const next = rockingDelay(state.elapsed);
            if (delay !== next) {
                clearInterval(timer);
                delay = next;
                timer = setInterval(rock, delay);
                // Drag, visibility and teardown all cancel the upstream handle.
                replaceTimer(timer);
            }
            redraw();
        }
        let timer = setInterval(rock, delay);
        return timer;
    }
    let last = performance.now(), speed = spinSpeeds.get(stone) ?? 0;
    const interval = Math.max(50,100/rate);
    return setInterval(() => {
        const now = performance.now();
        const dt = Math.max(0, Math.min(250,now-last));
        last = now;
        const target = step*rate/period;
        const tau = 380;
        const response = 1-Math.exp(-dt/tau);
        const arc = target*dt+(speed-target)*tau*response;
        speed += (target-speed)*response;
        spinSpeeds.set(stone,speed);
        const a = stone.yaw;
        // Invert the monotone phase mapping p(a) = a + .075 sin(a).
        const phase = a+.075*Math.sin(a)+arc;
        let next = a+arc;
        for (let i=0;i<2;i++) next -= (next+.075*Math.sin(next)-phase)/(1+.075*Math.cos(next));
        stone.yaw = next % (2*Math.PI);
        redraw();
    }, interval);
}
