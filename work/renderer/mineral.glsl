// Derivative of trilinear interpolation with cubic easing in each axis.
// corners are the four XY samples already blended along Z.
vec3 u = fract(p);
vec4 dz = farLayer-nearLayer;
slope = 12.*u*(1.-u)*vec3(
    mix(corners.y-corners.x,corners.w-corners.z,t.y),
    mix(corners.z-corners.x,corners.w-corners.y,t.x),
    mix(mix(dz.x,dz.y,t.x),mix(dz.z,dz.w,t.x),t.y));
