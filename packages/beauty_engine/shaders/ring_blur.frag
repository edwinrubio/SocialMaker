#version 460 core
#include <flutter/runtime_effect.glsl>

// Range-weighted blur on three rings (small, medium, large) around the pixel.
// Neighbours whose green differs too much are ignored (k controls the tolerance).

uniform vec2 uSize;
uniform float uRadius;   // large ring radius in pixels; inner rings are 0.15x and 0.3x
uniform float uK;        // range tolerance (higher = stricter)
uniform sampler2D uSrc;
uniform sampler2D uMask;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec4 c = texture(uSrc, uv);
  if (texture(uMask, uv).r <= 0.05) { fragColor = c; return; }
  vec3 sum = c.rgb;
  float wsum = 1.0;
  for (int ring = 0; ring < 3; ring++) {
    float r = uRadius * (ring == 0 ? 0.15 : (ring == 1 ? 0.3 : 1.0));
    for (int i = 0; i < 12; i++) {
      float a = 6.2831853 * (float(i) + 0.5 * float(ring)) / 12.0;
      vec3 n = texture(uSrc, uv + r * vec2(cos(a), sin(a)) / uSize).rgb;
      float dg = n.g - c.g;
      float w = 1.0 - min(dg * dg * uK, 1.0);
      sum += n * w;
      wsum += w;
    }
  }
  fragColor = vec4(sum / wsum, 1.0);
}
