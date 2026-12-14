// scene = warmth, daylight, horizontal light direction, polish.
// A negative polish identifies other renderers (badge, probes, pet).
if (scene.w >= 0.) {
    // Rotate the stone-space gradient back to view space, then remove its
    // normal component. Subpixel grains and grazing edges stay smooth.
    vec3 g = mineralSlope;
    float gz = -sy*g.x+cy*g.z;
    vec3 viewSlope = vec3(cy*g.x+sy*g.z,cx*g.y-sx*gz,sx*g.y+cx*gz);
    float detail = (1.-smoothstep(.24,.80,41.*footprint))*(1.-smoothstep(.68,.96,radial));
    float relief = mix(.062,.017,scene.w)*detail*mix(1.,.72,gentle);
    n = normalize(n-relief*(viewSlope-n*dot(n,viewSlope)));
    vec3 light = keyLight;
    float facing = max(0., dot(n, light));
    vec3 tint = vec3(.075, .012, -.088) * scene.x + vec3(.088 * scene.y);
    pigment *= 1. + tint * (.35 + .65 * facing);
    pigment *= 1. + .105 * (facing - .64);

    // Broad diffuse reflection on rough paper, a tighter glint on polished veins.
    float gloss = clamp(scene.w + detail*(.085*grit+.045*cloud),0.,1.);
    float spec = max(0., dot(n, normalize(light + vec3(0.,0.,1.))));
    float satin = smoothstep(.52,.99,spec);
    float sheen = smoothstep(.83,.998,spec);
    float reflection = mix(satin,sheen,smoothstep(.18,.90,gloss));
    float grain = mix(.86 + .24 * grit, 1., gloss);
    float strength = (.036 + .19 * gloss) * (.87 + .15 * scene.y);
    strength *= mix(1., .6, gentle);
    pigment += (1.-pigment) * reflection * grain * strength;
}
