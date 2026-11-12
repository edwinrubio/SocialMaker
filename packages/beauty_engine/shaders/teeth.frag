#version 460 core
#include <flutter/runtime_effect.glsl>

// Teeth whitening: inside the teeth mask, remove yellow saturation and add a bit of value,
// leaving reds (gums, lips) and dark pixels (mouth cavity) alone.

uniform vec2 uSize;
uniform sampler2D uSrc;
uniform sampler2D uMask;  // R = teeth * intensity

out vec4 fragColor;

vec3 rgb2hsv(vec3 c) {
  vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
  vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
  vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
  float d = q.x - min(q.w, q.y);
  return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

vec3 hsv2rgb(vec3 c) {
  vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
  return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 c = texture(uSrc, uv).rgb;
  float m = texture(uMask, uv).r;
  if (m < 0.001) { fragColor = vec4(c, 1.0); return; }
  vec3 hsv = rgb2hsv(c);
  float hueDeg = hsv.x * 360.0;
  float yellow = smoothstep(15.0, 30.0, hueDeg) * (1.0 - smoothstep(70.0, 90.0, hueDeg));
  float bright = smoothstep(0.25, 0.45, hsv.z);  // skip the dark mouth cavity
  float w = clamp(m * 1.4, 0.0, 1.0) * bright;
  hsv.y *= 1.0 - 0.85 * yellow * w;
  hsv.z = min(1.0, hsv.z * (1.0 + 0.10 * w));
  fragColor = vec4(hsv2rgb(hsv), 1.0);
}
