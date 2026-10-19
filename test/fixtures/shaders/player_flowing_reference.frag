// Frozen from f5de2ef, before moving frame-constant trigonometry to uniforms.
// Compile only for host differential tests; do not bundle with the app.
#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform float uPixelRatio;
uniform sampler2D uArtwork;

out vec4 fragColor;

float screenNoise(vec2 pixel) {
    return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

vec2 flowUv(vec2 point, float angle, vec2 offset) {
    float cosine = cos(angle);
    float sine = sin(angle);
    vec2 rotated = mat2(cosine, -sine, sine, cosine) * point;
    return 0.5 + 0.46 * sin(rotated + offset);
}

void main() {
    vec2 screenUv = FlutterFragCoord().xy / max(uResolution, vec2(1.0));
    vec2 point = (screenUv - 0.5) * 2.4;
    point.x *= min(uResolution.x / max(uResolution.y, 1.0), 1.8);
    float time = uTime;
    vec2 warp = vec2(
        sin(point.y * 1.2 + time * 0.23) + sin(point.x * 0.7 - time * 0.17),
        cos(point.x * 1.1 - time * 0.19) + cos(point.y * 0.8 + time * 0.21)
    ) * 0.32;
    vec2 slide = vec2(sin(time * 0.13), cos(time * 0.11)) * 0.65;
    vec3 primary = texture(uArtwork, flowUv(point + warp, time * 0.075, slide)).rgb;
    vec3 secondary = texture(
        uArtwork,
        flowUv(point * 0.85 - warp.yx, -time * 0.055 + 2.1, -slide.yx)
    ).rgb;
    float blend = 0.5 + 0.28 * sin(time * 0.16 + point.x * 0.7 + point.y * 0.5);
    vec3 color = mix(primary, secondary, blend);
    float edge = smoothstep(0.15, 0.92, length((screenUv - 0.5) * vec2(1.12, 1.0)));
    color *= mix(1.0, 0.9, edge);
    vec2 pixel = floor(FlutterFragCoord().xy * uPixelRatio);
    float dither = (screenNoise(pixel) + screenNoise(pixel + vec2(19.19, 73.73)) - 1.0) / 255.0;
    fragColor = vec4(clamp(color + dither, 0.0, 1.0), 1.0);
}
