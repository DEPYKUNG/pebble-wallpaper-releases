// Approximate signed distance in screen units with the existing field
// derivatives. Cast the penumbra onto the paper, away from the key light.
float castAlpha = 0.;
if (scene.w >= 0. && alpha < 1. && f < 1.65) {
    float grad = max(length(screenGradient), .000001);
    vec2 normal2D = screenGradient / grad;
    float d = (f-1.) / (grad * min(res.x,res.y));
    // Limit long derivative streaks at the point of a wedge.
    vec2 radialDir = normalize(uv);
    float radialGap = length(uv)*(1.-1./f);
    d = max(d, radialGap*.74);
    float shift = dot(mix(normal2D,radialDir,.62), vec2(-scene.z*.021, -.022));
    float nearShadow = 1.-smoothstep(-.008,.029,d-shift*.48);
    float softShadow = 1.-smoothstep(-.023,.065,d-shift);
    castAlpha = mix(1.,.75,gentle) * (.10*nearShadow+.12*softShadow) * (1.-smoothstep(1.4,1.65,f));
}
vec3 shade = vec3(.066,.071,.084);
if (alpha<=0.) {gl_FragColor=vec4(shade*castAlpha,castAlpha);return;}
