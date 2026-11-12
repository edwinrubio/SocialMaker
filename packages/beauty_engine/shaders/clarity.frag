#version 460 core
#include <flutter/runtime_effect.glsl>

// Clarity: luma unsharp mask with logarithmic compression and a noise gate,
// weaker on facial skin so it does not undo the smoothing.

uniform vec2 uSize;
uniform float uIntensity;  // 0..1
uniform float uStep;       // pixels
uniform sampler2D uSrc;
uniform sampler2D uFace;   // G = face oval

out vec4 fragColor;

float detail(vec2 uv) {
  float c = texture(uSrc, uv).g;
  vec2 s = uStep / uSize;
  float b = 0.16 * (texture(uSrc, uv + vec2(-s.x, -s.y)).g + texture(uSrc, uv + vec2(s.x, -s.y)).g
                  + texture(uSrc, uv + vec2(-s.x, s.y)).g + texture(uSrc, uv + vec2(s.x, s.y)).g)
          + 0.08 * (texture(uSrc, uv + vec2(-s.x, 0.0)).g + texture(uSrc, uv + vec2(s.x, 0.0)).g
                  + texture(uSrc, uv + vec2(0.0, -s.y)).g + texture(uSrc, uv + vec2(0.0, s.y)).g)
          + 0.04 * c;
  float d = c - b;
  float g = 2.5 * log(1.0 + 85.0 * abs(d)) / 85.0 * sign(d);
  return abs(d) < 2.5 / 255.0 ? 0.3 * g : g;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 c = texture(uSrc, uv).rgb;
  vec3 sharp = clamp(c + 1.35 * detail(uv), 0.0, 1.0);
  float face = texture(uFace, uv).g;
  fragColor = vec4(mix(c, sharp, uIntensity * (1.0 - 0.4 * face)), 1.0);
}
