#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uMid;
uniform vec2 uNormal;
uniform float uRadius;
uniform float uPixel;
uniform vec3 uPaper;
uniform float uDark;
uniform sampler2D uTurning;
uniform sampler2D uUnder;

out vec4 fragColor;

const float kPi = 3.14159265;

float leafEdge(vec2 pos) {
  vec2 outDist = max(-pos, pos - uSize);
  return max(outDist.x, outDist.y);
}

float edgeCoverage(float dist) {
  return clamp(0.5 - dist / max(uPixel, 0.0001), 0.0, 1.0);
}

vec3 sampleTurning(vec2 pos) {
  vec2 uv = clamp(pos / uSize, vec2(0.0), vec2(1.0));
  return texture(uTurning, uv).rgb;
}

vec3 sampleUnder(vec2 pos) {
  vec2 uv = clamp(pos / uSize, vec2(0.0), vec2(1.0));
  return texture(uUnder, uv).rgb;
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  float r = max(uRadius, 0.0001);
  float d = dot(p - uMid, uNormal);
  vec2 reflected = p - 2.0 * d * uNormal;

  // Fast path: untouched flat front region beyond the roll and cast shadow.
  float backEdge = max(d + r, leafEdge(reflected));
  vec3 color;
  if (d < -r - uPixel && backEdge > 2.5 * r + uPixel) {
    color = sampleTurning(p);
  } else {
    // Underlying page with soft crease occlusion along the fold line.
    color = sampleUnder(p);
    float creaseDarken = mix(0.19, 0.34, uDark);
    color *= 1.0 - creaseDarken * clamp((0.65 * r - d) / (1.65 * r), 0.0, 1.0);

    if (d < -r + uPixel) {
      color = mix(color, sampleTurning(p), edgeCoverage(d + r));
    }

    // Cast shadow beneath the lifted sheet back (offset slightly downward).
    vec2 lightPos = p - vec2(0.0, 0.45 * r);
    float lightD = dot(lightPos - uMid, uNormal);
    float shadowEdge = max(lightD + r, leafEdge(lightPos - 2.0 * lightD * uNormal));
    float castDarken = mix(0.13, 0.24, uDark);
    color *= 1.0 - castDarken * (1.0 - smoothstep(-r, r, shadowEdge));

    // Translucent folded paper back with faint text bleed-through.
    float paperMix = mix(0.88, 0.93, uDark);
    float backMask = edgeCoverage(backEdge);
    if (backMask > 0.0) {
      vec3 backSheet = mix(sampleTurning(reflected), uPaper, paperMix);
      color = mix(color, backSheet, backMask);
    }

    // Semi-cylindrical curl band: front shadow + soft specular roll highlight.
    float arc = (d + r) * kPi / (2.0 * r);
    if (arc >= 0.0 && arc <= 1.0 && uRadius > 0.001) {
      float angle = asin(clamp(arc, 0.0, 1.0));
      float frontD = r * (2.0 * angle / kPi - 1.0);
      vec2 frontSrc = p + (frontD - d) * uNormal;
      vec2 backSrc = p + (-frontD - d) * uNormal;

      float frontShade = 1.0 - mix(0.22, 0.30, uDark) * arc;
      color = mix(
        color,
        sampleTurning(frontSrc) * frontShade,
        edgeCoverage(leafEdge(frontSrc))
      );

      vec3 backBase = mix(sampleTurning(backSrc), uPaper, paperMix);
      vec3 highlightTint = mix(vec3(1.0), min(uPaper + vec3(0.14), vec3(1.0)), uDark);
      float highlightAmt = mix(0.16, 0.20, uDark) * arc;
      color = mix(
        color,
        mix(backBase, highlightTint, highlightAmt),
        edgeCoverage(leafEdge(backSrc))
      );
    }
  }

  fragColor = vec4(color, 1.0);
}
