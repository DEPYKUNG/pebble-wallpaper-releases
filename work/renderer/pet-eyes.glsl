// Mark only eyes in the pinned two-tile atlas. The lower tile's smile
// starts to the right of its eyes and continues beneath them.
bool eye = tile < .5 || (uv.y < .457 && uv.x < .68);
if (eyePass > 1.5 && eye) return pigment;
if (eyePass > .5 && eyePass < 1.5) {
    if (!eye) return vec3(0.);
    return uv.x < (tile < .5 ? .5 : .45)
        ? vec3(paint.a,0.,tile) : vec3(0.,paint.a,tile);
}
