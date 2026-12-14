// The pigment fields already follow the rotating surface and are filtered at
// the pixel footprint. Reuse them so mineral flecks stay fixed to the stone.
float flank = smoothstep(.38, .99, radial);
float unlit = smoothstep(-.32, .90, dot(disk, vec2(.64, -.77)));
float occlusion = flank * (.035 + .105 * unlit) + .045 * smoothstep(.36, .98, -disk.y);
pigment *= 1. - occlusion;

// Diffuse bounce from the selected paper. Keep the centre and painted eyes clean.
float paperValue = dot(paperLight, vec3(.2126,.7152,.0722));
vec3 bounce = clamp(paperLight + 1.3 * (paperLight - paperValue), 0., 1.);
float edgeLight = smoothstep(.62, .995, radial) * (.44 + .56 * unlit);
pigment = mix(pigment, bounce, .16 * edgeLight);

// A broad upper-left highlight, broken up by fine, surface-locked inclusions.
float highlight = smoothstep(.64, .995, dot(vec3(disk, height), vec3(-.42,.48,.77)));
float mineral = smoothstep(.19, .64, grit*.65 + dust*.75);
pigment += (1. - pigment) * highlight * (.028 + .115 * mineral) * (1. - flank);
