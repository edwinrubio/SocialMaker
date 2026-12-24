#version 460 core
#include <flutter/runtime_effect.glsl>

// Bright eye (brighten-only local contrast on the eye opening) and lightening of
// under-eye shadows / nasolabial folds (replace the mid-frequency shadow with the
// local average, keep fine texture, never darken).
// uMask: R = eyes * bright, G = folds * smile_lines, B = under-eye * dark_circles.

uniform vec2 uSize;
uniform float uEyeStep;    // pixels, ~2% of the interocular distance
uniform sampler2D uSrc;
uniform sampler2D uLow;    // gaussian blur of uSrc (radius ~ 15% interocular)
uniform sampler2D uMask;

out vec4 fragColor;

vec3 lift(vec3 x) { return x + 0.45 * x * (1.0 - x); }  // gentle brightening curve

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec3 c = texture(uSrc, uv).rgb;
  vec4 m = texture(uMask, uv);
  vec3 outc = c;

  if (m.r > 0.001) {
    vec3 box = vec3(0.0);
    for (int y = -2; y <= 2; y++) {
      for (int x = -2; x <= 2; x++) {
        box += texture(uSrc, uv + vec2(float(x), float(y)) * uEyeStep / uSize).rgb;
      }
    }
    box /= 25.0;
    vec3 sharp = max(c, box + 3.0 * (c - box)) * 1.12;
    outc = mix(outc, clamp(sharp, 0.0, 1.0), m.r * 0.8);
  }

  float shadow = max(m.g, m.b);
  if (shadow > 0.001) {
    vec3 low = texture(uLow, uv).rgb;
    // Fine detail relative to a tiny neighbourhood, so pores survive.
    vec2 px = 1.0 / uSize;
    vec3 near = 0.25 * (texture(uSrc, uv + vec2(px.x, 0.0)).rgb + texture(uSrc, uv - vec2(px.x, 0.0)).rgb
                      + texture(uSrc, uv + vec2(0.0, px.y)).rgb + texture(uSrc, uv - vec2(0.0, px.y)).rgb);
    vec3 filled = lift(max(low, c)) + (c - near);
    filled = max(filled, c);  // never darken
    outc = mix(outc, clamp(filled, 0.0, 1.0), clamp(1.25 * shadow, 0.0, 1.0));
  }
  fragColor = vec4(outc, 1.0);
}
