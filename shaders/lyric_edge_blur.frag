#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uBand;
uniform float uMaxSigma;
uniform sampler2D uTexture;
out vec4 fragColor;

vec4 readTexel(vec2 coordinate) {
  vec2 uv = clamp(coordinate, vec2(0.5), uSize - vec2(0.5)) / uSize;
  #ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
  #endif
  return texture(uTexture, uv);
}

vec4 sampleColor(vec2 coordinate) {
  vec2 base = floor(coordinate - vec2(0.5)) + vec2(0.5);
  vec2 fraction = fract(coordinate - vec2(0.5));
  vec4 upper = mix(readTexel(base), readTexel(base + vec2(1.0, 0.0)), fraction.x);
  vec4 lower = mix(readTexel(base + vec2(0.0, 1.0)), readTexel(base + vec2(1.0, 1.0)), fraction.x);
  return mix(upper, lower, fraction.y);
}

void main() {
  vec2 coordinate = FlutterFragCoord().xy;
  float distance = min(coordinate.y, uSize.y - coordinate.y);
  float amount = clamp(1.0 - distance / max(uBand, 0.001), 0.0, 1.0);
  float sigma = uMaxSigma * amount * amount * (3.0 - 2.0 * amount);
  if (sigma <= 0.0) {
    fragColor = readTexel(coordinate);
    return;
  }
  vec4 color = vec4(0.0);
  float totalWeight = 0.0;
  for (int horizontal = -1; horizontal <= 1; horizontal++) {
    for (int vertical = -1; vertical <= 1; vertical++) {
      vec2 delta = vec2(float(horizontal), float(vertical));
      float weight = (horizontal == 0 ? 1.0 : 0.32465247) * (vertical == 0 ? 1.0 : 0.32465247);
      color += sampleColor(coordinate + delta * sigma * 1.5) * weight;
      totalWeight += weight;
    }
  }
  fragColor = color / totalWeight;
}
