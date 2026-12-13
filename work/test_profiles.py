"""Run the pinned renderer's actual contour generator and texture upload path."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest

from renderer_build import apply_patches


class ProfileTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node.js required for standalone JS checks")
    def test_shared_profiles(self):
        root = Path(__file__).resolve().parent
        adapter = root / "renderer"
        source = (root / "original.js").read_text()
        patched = apply_patches(source, json.loads((adapter / "patches.json").read_text()))
        bridge = (adapter / "bridge.js").read_text()
        generator = source[source.index("function ya(S)"):source.index("function Bg(S,z)")]
        upload = patched[patched.index('let h="";function p(x)', patched.index("function Mg(")):
                         patched.index("function rl(x){return[1,3,5]")]
        helper = bridge[bridge.index("function pebbleProfileBytes"):bridge.index("function pebblePitch")]
        subprocess.run(["node", "-"], input=generator + helper + """
const assert = require('node:assert/strict');
let builds = 0;
const original = Ug;
Ug = stone => { builds++; return original(stone); };
function renderer() {
    const uploads = [];
    const y = {texImage2D(...args) {uploads.push(args.at(-1));}};
    """ + upload + """
    return stone => {p(stone); return uploads;};
}
const views = Array.from({length:4}, renderer);
for (const [seed, shape] of vr.entries()) {
    const stone = {seed, shape, organic:.72, rounding:.32};
    const expected = original(stone);
    const before = builds;
    for (const draw of views) {
        const bytes = draw(stone).at(-1);
        assert.deepEqual(bytes, expected);
        const count = draw(stone).length;
        assert.equal(draw({...stone,yaw:1,pitch:-.4,texture:'rings'}).length, count);
    }
    assert.equal(builds - before, 1);
}
const base = {seed:42,shape:'river',organic:.6,rounding:.2};
const first = renderer()(base)[0];
for (const change of [{frontOnly:true},{seed:0},{shape:'block'},{organic:.9},{rounding:.4}]) {
    const stone = {...base,...change};
    const bytes = renderer()(stone)[0];
    assert.notEqual(bytes, first);
    assert.deepEqual(bytes, original(stone));
}
assert.equal(renderer()(base)[0], first);
for(let seed=100;seed<108;seed++) renderer()({...base,seed});
assert.equal(pebbleProfileBytes.cache.size, 8);
const rebuilt = renderer()(base)[0];
assert.notEqual(rebuilt, first);
assert.deepEqual(rebuilt, first);
""", text=True, check=True)


if __name__ == "__main__":
    unittest.main()
