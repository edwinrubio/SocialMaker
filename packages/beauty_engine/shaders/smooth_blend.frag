#version 460 core
#include <flutter/runtime_effect.glsl>

// Frequency separation: keep fine texture, flatten mid frequencies, protect edges.
// Per-face intensity comes in uAmount.g so several faces can have different values.

uniform vec2 uSize;
uniform sampler2D uSrc;    // original
uniform sampler2D uPre;    // spot-lifted image
uniform sampler2D uRing1;  // ring blur of uPre
uniform sampler2D uRing2;  // ring blur of uRing1
uniform sampler2D uVar;    // edge_blur (vertical) output, alpha = variance
uniform sampler2D uMask;   // R = smoothable skin
uniform sampler2D uAmount; // G = per-face intensity

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 src = texture(uSrc, uv).rgb;
  vec3 pre = texture(uPre, uv).rgb;
  vec3 r1 = texture(uRing1, uv).rgb;
  vec3 r2 = texture(uRing2, uv).rgb;
  float variance = texture(uVar, uv).a;
  vec4 m = texture(uMask, uv);
  float intensity = texture(uAmount, uv).g;
  float area = m.r * (1.0 - variance / (variance + 0.5));

  vec3 even = clamp(r2 + (pre - r1), 0.0, 1.0);   // texture re-inserted on the flattened base
  float extra = intensity < 0.6 ? 0.3 : 0.3 + (intensity - 0.6) * 1.5;
  even = mix(even, r2, extra * area);
  float amount = intensity < 0.6 ? intensity / 0.6 : 1.0;
  vec3 smoothed = mix(src, even, area);
  fragColor = vec4(mix(src, smoothed, amount), 1.0);
}
