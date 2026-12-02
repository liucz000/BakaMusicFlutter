// Adapted from Halcyon's GlowGlowProgressBar HIGH_END shader (Apache-2.0).
// Modified for Flutter runtime_effect, physical coordinates and SDR output.
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uPixelRatio;
uniform float uTrackProgress;
uniform float uTrackHeight;
uniform float uIsRtl;
uniform vec4 uContentColor;
uniform sampler2D uTex;
out vec4 fragColor;

vec4 alphaBlend(vec4 src, vec4 dst) {
    return src + (1.0 - src.a) * dst;
}

float rbx(vec2 p, vec2 b, float radius) {
    vec2 q = abs(p) - b + radius;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - radius;
}

float capsule(vec2 uv, vec2 pos, vec2 size) {
    vec2 p = uv - vec2(0.5);
    p.x *= uResolution.x / uResolution.y;
    vec2 b = size / uResolution.y / 2.0;
    p.y += (uResolution.y / 2.0 - pos.y - size.y / 2.0) / uResolution.y;
    p.x -= pos.x / uResolution.y + b.x - uResolution.x / uResolution.y / 2.0;
    return rbx(p, b, min(size.x, size.y) / uResolution.y / 2.0);
}

// Reversed smoothstep edges are undefined in GLSL. This is the equivalent
// defined form of the source's smoothstep(1 / height, -1 / height, d).
float coverage(float distance) {
    return 1.0 - smoothstep(-1.0 / uResolution.y, 1.0 / uResolution.y, distance);
}

void main() {
    vec2 uv = FlutterFragCoord().xy * uPixelRatio / uResolution;
    if (uIsRtl > 0.5) uv.x = 1.0 - uv.x;
    vec2 trackSize = vec2(uResolution.x, uTrackHeight);
    vec2 trackPosition = vec2(0.0, uResolution.y / 2.0);
    vec2 position = vec2(trackPosition.x,
        uResolution.y - trackPosition.y - trackSize.y / 2.0);
    vec4 track = vec4(0.2 * coverage(capsule(uv, position, trackSize)));

    vec2 progressSize = trackSize;
    progressSize.x = mix(min(trackSize.x, trackSize.y), trackSize.x, uTrackProgress);
    float a = coverage(capsule(uv, position, progressSize)) * 0.6;

    // Keep the original physical-pixel geometry and bounded head scale.
    vec2 hsize = vec2(75.0, 38.0) * 2.7551020408;
    float thight = 6.0 * 2.7551020408;
    float xoffset = 52.0 * 2.7551020408;
    vec2 st = uv;
    st.x = (st.x - trackPosition.x / uResolution.x) / (trackSize.x / uResolution.x);
    st.y -= position.y / uResolution.y;
    st.y *= uResolution.y / trackSize.y;
    float startFade = smoothstep(0.0,
        trackSize.y / trackSize.x * (hsize.x / hsize.y) * 1.5, st.x);
    st.x -= mix(trackSize.y / 2.0, trackSize.x - trackSize.y / 2.0,
        uTrackProgress) / trackSize.x;
    st.y -= 0.5;
    float headScale = clamp(trackSize.y / thight, 0.75, 1.15);
    st.x /= headScale * (hsize.x / trackSize.x);
    st.y /= headScale * (hsize.y / trackSize.y);
    st.y += 0.5;
    st.x += xoffset / hsize.x;
    float inBounds = step(0.0, st.x) * step(st.x, 1.0)
        * step(0.0, st.y) * step(st.y, 1.0);
    // Flutter image samplers return premultiplied colors, as Android's does.
    vec4 head = texture(uTex, clamp(st, 0.0, 1.0)) * startFade * inBounds;
    vec4 color = alphaBlend(alphaBlend(head, vec4(a)), track);
    fragColor = vec4(color.rgb * uContentColor.rgb, color.a) * uContentColor.a;
}
