// Approximate signed distance in screen units with the existing field
// derivatives. Cast the penumbra onto the paper, away from the key light.
vec3 keyLight = normalize(vec3(scene.z, .65, .88));
float castAlpha = 0.;
if (scene.w >= 0. && alpha < 1. && f < 1.65) {
    float grad = max(length(screenGradient), .000001);
    vec2 normal2D = screenGradient / grad;
    float d = (f-1.) / (grad * min(res.x,res.y));
    // Limit long derivative streaks at the point of a wedge.
    vec2 radialDir = normalize(uv);
    float radialGap = length(uv)*(1.-1./f);
    d = max(d, radialGap*.74);
    vec2 outward = mix(normal2D, radialDir, .62);
    float shift = -.038 * dot(outward, keyLight.xy);
    // Concentrate contact at downward-facing edges below the centre.
    float support = smoothstep(.05,.86,-outward.y)*smoothstep(.08,.72,-radialDir.y);
    float contact = 1.-smoothstep(0.,.018,d);
    float softShadow = 1.-smoothstep(-.014,.054,d-shift);
    float density = (.012+.24*support)*contact + .135*softShadow;
    castAlpha = mix(1.,.75,gentle)*density*(1.-smoothstep(1.4,1.65,f));
}
vec3 shade = vec3(.066,.071,.084);
if (alpha<=0.) {gl_FragColor=vec4(shade*castAlpha,castAlpha);return;}
