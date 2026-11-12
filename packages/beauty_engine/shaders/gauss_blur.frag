#version 460 core
#include <flutter/runtime_effect.glsl>

// Plain separable Gaussian (9 taps), used as the low-frequency base for eye details.

uniform vec2 uSize;
uniform vec2 uDir;  // step in pixels
uniform sampler2D uSrc;

out vec4 fragColor;

float W(int i) {
  return i == 0 ? 0.2270 : (i == 1 ? 0.1945 : (i == 2 ? 0.1216 : (i == 3 ? 0.0540 : 0.0162)));
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 sum = texture(uSrc, uv).rgb * W(0);
  for (int i = 1; i < 5; i++) {
    vec2 o = float(i) * uDir / uSize;
    sum += (texture(uSrc, uv + o).rgb + texture(uSrc, uv - o).rgb) * W(i);
  }
  fragColor = vec4(sum, 1.0);
}
