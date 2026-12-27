#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uCenter;
uniform float uRadius;
uniform float uEdge;
uniform float uDark;
uniform vec3 uInk;
uniform sampler2D uFrom;
uniform sampler2D uTo;

out vec4 fragColor;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise2D(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float a = hash21(i);
  float b = hash21(i + vec2(1.0, 0.0));
  float c = hash21(i + vec2(0.0, 1.0));
  float d = hash21(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
  float value = 0.0;
  float amp = 0.54;
  for (int i = 0; i < 3; i++) {
    value += amp * noise2D(p);
    p = p * 2.03 + vec2(17.1, 31.7);
    amp *= 0.48;
  }
  return value;
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 uv = clamp(p / uSize, vec2(0.0), vec2(1.0));
  vec3 fromColor = texture(uFrom, uv).rgb;
  vec3 toColor = texture(uTo, uv).rgb;

  float edge = max(uEdge, 1.0);
  float dist = length(p - uCenter);

  // Organic xuan-paper ink-bleed contour combining broad wash + fine fibers.
  float macroNoise = fbm(p * 0.017) - 0.5;
  float fiberNoise = noise2D(p * 0.082) - 0.5;
  float organicOffset = macroNoise * edge * 1.45 + fiberNoise * edge * 0.34;

  float feather = max(edge * 0.44, 4.0);
  float signedDist = dist - uRadius + organicOffset;
  float reveal = 1.0 - smoothstep(-feather * 0.65, feather * 0.65, signedDist);

  // Delicate ink-wash rim along the active spreading frontier.
  float spreadFade = clamp(uRadius / edge, 0.0, 1.0);
  float rim = 4.0 * reveal * (1.0 - reveal);
  float inkStrength = pow(max(rim, 0.0), 0.85) * spreadFade * mix(0.30, 0.22, uDark);

  vec3 blended = mix(fromColor, toColor, reveal);
  vec3 color = mix(blended, uInk, inkStrength);
  fragColor = vec4(color, 1.0);
}
