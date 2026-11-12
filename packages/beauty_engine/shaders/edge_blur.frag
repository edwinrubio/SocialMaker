#version 460 core
#include <flutter/runtime_effect.glsl>

// Separable, color-weighted blur (edge preserving) used to find spots and local variance.
// Pass 1 (uDir = x) writes the blurred color; pass 2 (uDir = y) also writes the
// local variance of G into alpha. Skips pixels outside the mask.

uniform vec2 uSize;
uniform vec2 uDir;      // step in pixels, e.g. (s, 0) or (0, s)
uniform float uWriteVar;
uniform sampler2D uSrc;
uniform sampler2D uMask; // R = smoothable skin

out vec4 fragColor;

float W(int i) {
  return i == 0 ? 0.18 : (i == 1 ? 0.15 : (i == 2 ? 0.12 : (i == 3 ? 0.09 : 0.05)));
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec4 c = texture(uSrc, uv);
  if (texture(uMask, uv).r <= 0.1) { fragColor = vec4(c.rgb, 0.0); return; }
  vec3 sum = c.rgb * W(0);
  float wsum = W(0);
  float g2 = c.g * c.g * W(0);
  for (int i = 1; i < 5; i++) {
    for (int s = -1; s <= 1; s += 2) {
      vec3 n = texture(uSrc, uv + float(s * i) * uDir / uSize).rgb;
      float w = W(i) * (1.0 - min(5.25 * distance(n, c.rgb), 1.0));
      sum += n * w;
      g2 += n.g * n.g * w;
      wsum += w;
    }
  }
  vec3 blur = sum / wsum;
  // Too few similar neighbours (edge, feature): keep the source.
  blur = mix(c.rgb, blur, smoothstep(0.4, 0.5, wsum));
  float variance = 0.0;
  if (uWriteVar > 0.5) {
    float mean = blur.g;
    variance = min(max(g2 / wsum - mean * mean, 0.0) * 50.0, 1.0);
  }
  fragColor = vec4(blur, variance);
}
