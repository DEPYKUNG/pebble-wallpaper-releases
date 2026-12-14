// scene = warmth, daylight, horizontal light direction, polish.
// A negative polish identifies other renderers (badge, probes, pet).
if (scene.w >= 0.) {
    vec3 n = vec3(disk, height);
    vec3 light = normalize(vec3(scene.z, .65, .88));
    float facing = max(0., dot(n, light));
    vec3 tint = vec3(.075, .012, -.088) * scene.x + vec3(.088 * scene.y);
    pigment *= 1. + tint * (.35 + .65 * facing);
    pigment *= 1. + .105 * (facing - .64);

    // Broad diffuse reflection on rough paper, a tighter glint on polished veins.
    float gloss = scene.w;
    float spec = max(0., dot(n, normalize(light + vec3(0.,0.,1.))));
    float reflection = smoothstep(mix(.63,.945,gloss), 1., spec);
    float grain = mix(.86 + .24 * grit, 1., gloss);
    float strength = (.045 + .155 * gloss) * (.87 + .15 * scene.y);
    strength *= mix(1., .6, gentle);
    pigment += (1.-pigment) * reflection * grain * strength;
}
