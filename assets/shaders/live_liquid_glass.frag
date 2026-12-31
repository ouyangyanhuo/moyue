#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

// Engine-injected backdrop texture size in physical pixels (indices 0..1).
uniform vec2 uSize;
// This widget's global screen rect in physical pixels: left, top, width, height (2..5).
uniform vec4 uRectPx;
// Width, height, bevel width, frost sigma — all in logical dp (6..9).
uniform vec4 uShape;
// Corner radii: topLeft, topRight, bottomRight, bottomLeft in dp (10..13).
uniform vec4 uCorners;
// Refraction depth at rim (negative = raised lens), saturation, brightness (14..16).
uniform vec3 uOptics;
// Straight alpha glass tint RGBA (17..20).
uniform vec4 uTint;
// Specular rim strength, rim width in dp, lens endShade (21..23).
uniform vec3 uLight;
// Rim tail share, rim focus, rim additive share, side hairline (24..27).
uniform vec4 uRim;
// Top/bottom hairline darken, RGB dispersion in dp, rim extra blur in dp (28..30).
uniform vec3 uEdge;
// Press glow center (dp), strength, reach (dp) (31..34).
uniform vec4 uGlow;
// Overall fade, menu corner shine strength, glow wash, reserved (35..38).
uniform vec4 uFadeShine;

// Engine-injected backdrop texture containing live TextureLayer video frames.
uniform sampler2D uTexture;

out vec4 fragColor;

const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);
const float kGoldenAngle = 2.39996322973;
const float kFrostReach = 2.07846096908;
const float kLine = 0.67;
const float kLineCap = 0.298;
const float kEndShade = 3.0;
const float kPartReach = 10.0;
const float kPartHold = 7.0;
const float kRimTail = 4.5;

vec4 sampleBackdrop(vec2 pointDp, vec2 pxPerDp) {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 targetPx = uRectPx.xy + pointDp * pxPerDp;
  vec2 uv = targetPx / safeSize;
  vec2 halfPx = vec2(0.5) / safeSize;
  uv = clamp(uv, halfPx, vec2(1.0) - halfPx);
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

#define FROST_DISC(taps)                                                       \
  float decay = exp(-falloff / float(taps));                                   \
  float weight = sqrt(decay);                                                  \
  vec2 turn = vec2(cos(kGoldenAngle), sin(kGoldenAngle));                      \
  vec2 ray = vec2(1.0, 0.0);                                                   \
  vec4 sum = vec4(0.0);                                                        \
  float total = 0.0;                                                           \
  for (int i = 0; i < taps; i++) {                                             \
    float spread = sqrt((float(i) + 0.5) / float(taps));                       \
    sum += sampleBackdrop(centerDp + ray * reachDp * spread, pxPerDp) * weight;\
    total += weight;                                                           \
    weight *= decay;                                                           \
    ray = vec2(ray.x * turn.x - ray.y * turn.y,                                \
               ray.x * turn.y + ray.y * turn.x);                               \
  }                                                                            \
  return sum / total;

vec4 frostDisc16(vec2 centerDp, float reachDp, float falloff, vec2 pxPerDp) {
  FROST_DISC(16)
}

vec4 frostDisc32(vec2 centerDp, float reachDp, float falloff, vec2 pxPerDp) {
  FROST_DISC(32)
}

vec4 sampleFrosted(vec2 pointDp, float frostDp, float texelDp, vec2 pxPerDp) {
  float reachDp = max(frostDp - 0.5 * texelDp, 0.0) * kFrostReach;
  if (reachDp <= 0.05) {
    return sampleBackdrop(pointDp, pxPerDp);
  }
  float ratio = reachDp / max(frostDp, 1e-4);
  float falloff = 0.5 * ratio * ratio;
  if (frostDp <= 4.5) {
    return frostDisc16(pointDp, reachDp, falloff, pxPerDp);
  }
  return frostDisc32(pointDp, reachDp, falloff, pxPerDp);
}

float roundedBoxDistance(vec2 p, vec2 halfSize, float radius) {
  vec2 q = abs(p) - halfSize + radius;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec2 roundedBoxNormal(vec2 p, vec2 halfSize, float radius) {
  vec2 q = abs(p) - halfSize + radius;
  vec2 n = q.x > 0.0 && q.y > 0.0
      ? normalize(q)
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  return n * vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
}

void main() {
  vec2 pxPerDp = max(uRectPx.zw, vec2(1.0)) / max(uShape.xy, vec2(1e-4));
  vec2 point = (FlutterFragCoord().xy - uRectPx.xy) / pxPerDp;
  float texelDp = 1.0 / max(min(pxPerDp.x, pxPerDp.y), 1e-4);

  vec2 halfSize = uShape.xy * 0.5;
  float halfMinor = min(halfSize.x, halfSize.y);
  vec2 centered = point - halfSize;

  vec2 side = step(0.0, centered);
  float radius = min(
    mix(
      mix(uCorners.x, uCorners.y, side.x),
      mix(uCorners.w, uCorners.z, side.x),
      side.y
    ),
    halfMinor
  );

  float inset = max(-roundedBoxDistance(centered, halfSize, radius), 0.0);
  vec2 normal = roundedBoxNormal(centered, halfSize, radius);

  bool lens = uOptics.x < 0.0;
  float bevel = max(min(uShape.z, halfMinor * 0.5), 1e-3);
  float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);

  vec2 shift = vec2(0.0);
  if (lens) {
    shift = normal * (-uOptics.x)
        * smoothstep(0.0, bevel, inset)
        * (1.0 - smoothstep(bevel, halfMinor, inset));
  } else {
    float depth = min(uOptics.x, halfMinor) * (1.0 - sqrt(1.0 - rise * rise));
    shift = -normal * depth;
  }

  float frost = uShape.w + uEdge.z * rise * rise;
  vec4 base = sampleFrosted(point + shift, frost, texelDp, pxPerDp);

  if (uEdge.y > 0.0 && inset < kPartReach) {
    vec2 part = normal.yx * 0.5 * uEdge.y
        * (0.6 + 0.4 * abs(normal.y) * max(1.0 - inset / kPartHold, 0.0))
        * (1.0 - smoothstep(kPartHold, kPartReach, inset));
    vec4 red = sampleFrosted(point + shift + part, frost, texelDp, pxPerDp);
    vec4 blue = sampleFrosted(point + shift - part, frost, texelDp, pxPerDp);
    float widest = max(base.a, max(red.a, blue.a));
    base = vec4(red.r, base.g, blue.b, widest);
  }

  float alpha = base.a;
  vec3 color = base.rgb / max(alpha, 1e-4);
  color = mix(vec3(dot(color, kLuma)), color, uOptics.y) * uOptics.z;
  if (uLight.z > 0.0) {
    color *= 1.0 - uLight.z * abs(normal.x) * exp(-inset / kEndShade);
  }

  float cover = uTint.a;
  float coverage = alpha * (1.0 - cover) + cover;
  vec3 glass = color * alpha * (1.0 - cover) + uTint.rgb * cover;

  // Directional iOS 27 specular rim highlight.
  float within = max(inset - kLine, 0.0);
  float facing;
  if (lens) {
    facing = smoothstep(0.65, 0.95, abs(normal.y));
  } else {
    float rise2 = normal.y * normal.y;
    float rise4 = rise2 * rise2;
    float rise16 = rise4 * rise4 * rise4 * rise4;
    facing = mix(rise2, 0.5 * rise2 * abs(normal.y) * (1.0 + rise16), uRim.y);
  }
  float band = clamp(1.0 - within / max(uLight.y, 1e-3), 0.0, 1.0);
  float tail = clamp(1.0 - within / kRimTail, 0.0, 1.0);
  float shine = min(uLight.x * facing * mix(band, tail, uRim.x), 1.0);
  glass += (vec3(coverage) - (1.0 - uRim.z) * glass) * shine;

  // Menu rim additive highlight.
  if (uFadeShine.y > 0.0 && inset < 5.0 + texelDp) {
    float depthFalloff = exp(-inset * 0.85);
    float angular = pow(abs(normal.y), 1.5);
    glass += coverage * uFadeShine.y * angular * depthFalloff;
  }

  // Subtle dark outer hairline (0.67dp, slightly stronger on sides).
  float line = clamp((kLine - inset) / max(texelDp, 1e-4) + 0.5, 0.0, 1.0);
  float across = abs(normal.x);
  float darken = mix(uEdge.x, uRim.w, across * across * across);
  if ((uEdge.x > 0.0 || uRim.w > 0.0) && line > 0.0) {
    vec4 under = sampleBackdrop(point, pxPerDp);
    vec3 dark = max(under.rgb - kLineCap * under.a, 0.22 * under.rgb);
    glass = mix(glass, mix(under.rgb, dark, darken), line);
    coverage = mix(coverage, under.a, line);
  }

  // Touch-tracked press glow.
  if (uGlow.z > 0.0) {
    vec2 toGlow = point - uGlow.xy;
    float reach = max(uGlow.w * uGlow.w, 1.0);
    glass += uGlow.z * coverage
        * mix(exp(-dot(toGlow, toGlow) / reach), 1.0, uFadeShine.z);
  }

  fragColor = vec4(min(glass, vec3(coverage)), coverage) * uFadeShine.x;
}
