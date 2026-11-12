#version 460 core
#include <flutter/runtime_effect.glsl>

// Lifts pixels that are darker than their (edge-preserving) surroundings: spots, pores.

uniform vec2 uSize;
uniform sampler2D uSrc;
uniform sampler2D uBlur;  // edge_blur output
uniform sampler2D uMask;  // R = smoothable skin

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 c = texture(uSrc, uv).rgb;
  vec3 b = texture(uBlur, uv).rgb;
  float m = texture(uMask, uv).r;
  float d = length(max(b - c, 0.0)) * 28.9;
  float lift = (d > 0.5 && d < 5.0) ? (0.089 * d + 0.355) : 0.0;
  fragColor = vec4(mix(c, b, clamp(lift * m, 0.0, 1.0)), 1.0);
}
