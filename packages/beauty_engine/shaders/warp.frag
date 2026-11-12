#version 460 core
#include <flutter/runtime_effect.glsl>

// GPU liquify: evaluates the resolved warp ops per pixel (inverse mapping) and samples the
// source. Ops are grouped in chains (one chain per slider): inside a chain the ops apply in
// sequence; chains add their displacement scaled by the slider value.
//   uA[i] = (type, weight, radius, chainValue)  chainValue != 0 marks the first op of a chain
//   uB[i] = (s.x, s.y, e.x, e.y)               start / end (or center) in pixels

#define MAX_OPS 96

// Layout keeps every vec4 16-byte aligned (Impeller uses std140-like packing).
uniform vec2 uSize;
uniform vec2 uMeta;          // (op count, unused)
uniform vec4 uArea;          // patch rect (l, t, r, b): displacement fades to 0 at its border
uniform vec4 uA[MAX_OPS];
uniform vec4 uB[MAX_OPS];
uniform sampler2D uSrc;

out vec4 fragColor;

vec2 applyOp(vec2 x, vec4 a, vec4 b) {
  vec2 s = b.xy, e = b.zw;
  float w = a.y, r = a.z;
  if (a.x < 0.5) {            // stretch
    float f = clamp(1.0 - distance(x, s) / r, 0.0, 1.0);
    return x - (e - s) * (f * w);
  } else if (a.x < 1.5) {     // enlarge
    float f = clamp(1.0 - distance(x, e) / (1.2 * r), 0.0, 1.0);
    return e + (x - e) * (1.0 - w * f);
  }
  float d = distance(x, e);   // narrow
  float k = clamp(1.0 - w * (1.0 - (d / r) * (d / r)), 1e-4, 1.0);
  return e + (x - e) / k;
}

void main() {
  vec2 x = FlutterFragCoord().xy;
  // Outside the face patch nothing moves: skip the op loop (most of the frame).
  vec2 size = uArea.zw - uArea.xy;
  vec2 u = (x - uArea.xy) / size;
  float edge = min(min(u.x, 1.0 - u.x), min(u.y, 1.0 - u.y));
  if (edge <= 0.0) { fragColor = texture(uSrc, x / uSize); return; }
  vec2 total = vec2(0.0);
  vec2 y = x;
  float value = 0.0;
  int n = int(uMeta.x);
  for (int i = 0; i < MAX_OPS; i++) {
    if (i >= n) break;
    vec4 a = uA[i];
    if (a.w != 0.0) {          // new chain: flush the previous one
      total += (y - x) * value;
      y = x;
      value = a.w;
    }
    y = applyOp(y, a, uB[i]);
  }
  total += (y - x) * value;

  // Pin the patch border (smoothstep over 12% of the patch size).
  float pin = smoothstep(0.0, 0.12, edge);
  vec2 src = clamp(x + total * pin, vec2(0.5), uSize - 0.5);  // x is already a pixel center
  fragColor = texture(uSrc, src / uSize);
}
