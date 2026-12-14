// The pigment fields already follow the rotating surface and are filtered at
// the pixel footprint. Reuse them so mineral flecks stay fixed to the stone.
// For z = thickness * sqrt(1-f²), the normal is proportional to
// (thickness * f * grad(f), sqrt(1-f²)). Blend towards an ellipsoid
// near the centre, where polar profile derivatives are ill-conditioned.
vec3 n = vec3(disk,height);
if (scene.w >= 0.) {
    float thickness = clamp(form.z / max(axes.x/form.y,.1),.3,1.);
    vec2 slope = screenGradient * (min(res.x,res.y)*form.w) * radial;
    vec2 smoothSlope = disk / max(axes,vec2(.25));
    slope = mix(smoothSlope,clamp(slope,vec2(-2.),vec2(2.)),.55*smoothstep(.16,.92,radial));
    n = normalize(vec3(thickness*slope, max(.001,sqrt(max(0.,1.-radial*radial)))));
}
float flank = smoothstep(.38, .99, radial);
float unlit = smoothstep(-.32, .90, scene.w >= 0. ? -dot(n.xy,normalize(keyLight.xy)) : dot(disk, vec2(.64, -.77)));
float occlusion = flank * (.035 + .105 * unlit) + .045 * smoothstep(.36, .98, -disk.y);
pigment *= 1. - occlusion;

// Diffuse bounce from the selected paper. Keep the centre and painted eyes clean.
float paperValue = dot(paperLight, vec3(.2126,.7152,.0722));
vec3 bounce = clamp(paperLight + 1.3 * (paperLight - paperValue), 0., 1.);
float edgeLight = smoothstep(.62, .995, radial) * (.44 + .56 * unlit);
pigment = mix(pigment, bounce, .16 * edgeLight);

// Pet and badge keep their studio highlight. Wallpaper has one reflection.
if (scene.w < 0.) {
float highlight = smoothstep(.64, .995, dot(vec3(disk, height), vec3(-.42,.48,.77)));
float mineral = smoothstep(.19, .64, grit*.65 + dust*.75);
pigment += (1. - pigment) * highlight * (.028 + .115 * mineral) * (1. - flank);
}
