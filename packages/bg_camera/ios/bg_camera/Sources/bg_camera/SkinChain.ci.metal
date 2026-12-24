// Core Image kernels for the live skin-retouch chain, a 1:1 port of the
// beauty_engine fragment shaders (edge_blur, spot_lift, ring_blur,
// smooth_blend) so the live camera's skin matches the photo editor.
//
// Compiled ahead of time into SkinChain.ci.metallib (shipped in the
// bg_camera_models resource bundle). To rebuild after editing:
//
//   xcrun -sdk iphoneos metal -fcikernel SkinChain.ci.metal \
//     -o SkinChain.ci.metallib
//
// Coordinates are pixels in the working image (the GLSL originals used
// normalized uv; every `uv + d / uSize` becomes `coord + d`).
//
// The face stages render on the face box only and are laid back over the
// frame, and Core Image may run a kernel past the crop it was given: every
// kernel must return clear pixels where its source is clear (carry the
// source alpha, never a hard 1.0), or the box grows an opaque black frame.
#include <CoreImage/CoreImage.h>
#include <metal_stdlib>
using namespace metal;

static float edgeWeight(int i) {
  return i == 0 ? 0.18 : (i == 1 ? 0.15 : (i == 2 ? 0.12 : (i == 3 ? 0.09 : 0.05)));
}

// Separable, color-weighted blur (edge preserving) used to find spots and
// local variance. Pass 1 (dir = x) writes the blurred color; pass 2
// (dir = y, writeVar = 1) also writes the local variance of G into alpha.
// Skips pixels outside the mask.
extern "C" float4 edgeBlur(
    coreimage::sampler src, coreimage::sampler mask, float2 dir, float writeVar,
    coreimage::destination dest) {
  float2 pos = dest.coord();
  float4 c = src.sample(src.transform(pos));
  if (mask.sample(mask.transform(pos)).r <= 0.1) { return float4(c.rgb, 0.0); }
  float3 sum = c.rgb * edgeWeight(0);
  float wsum = edgeWeight(0);
  float g2 = c.g * c.g * edgeWeight(0);
  for (int i = 1; i < 5; i++) {
    for (int s = -1; s <= 1; s += 2) {
      float3 n = src.sample(src.transform(pos + float(s * i) * dir)).rgb;
      float w = edgeWeight(i) * (1.0 - min(5.25 * distance(n, c.rgb), 1.0));
      sum += n * w;
      g2 += n.g * n.g * w;
      wsum += w;
    }
  }
  float3 blur = sum / wsum;
  // Too few similar neighbours (edge, feature): keep the source.
  blur = mix(c.rgb, blur, smoothstep(0.4, 0.5, wsum));
  float variance = 0.0;
  if (writeVar > 0.5) {
    float mean = blur.g;
    variance = min(max(g2 / wsum - mean * mean, 0.0) * 50.0, 1.0);
  }
  return float4(blur, variance);
}

// Lifts pixels that are darker than their (edge-preserving) surroundings:
// spots, pores.
extern "C" float4 spotLift(
    coreimage::sample_t s, coreimage::sample_t b, coreimage::sample_t m) {
  float3 c = s.rgb;
  float3 blur = b.rgb;
  float d = length(max(blur - c, 0.0)) * 28.9;
  float lift = (d > 0.5 && d < 5.0) ? (0.089 * d + 0.355) : 0.0;
  return float4(mix(c, blur, clamp(lift * m.r, 0.0, 1.0)), s.a);
}

// Range-weighted blur on three rings (small, medium, large) around the
// pixel. Neighbours whose green differs too much are ignored (k controls
// the tolerance).
extern "C" float4 ringBlur(
    coreimage::sampler src, coreimage::sampler mask, float radius, float k,
    coreimage::destination dest) {
  float2 pos = dest.coord();
  float4 c = src.sample(src.transform(pos));
  if (mask.sample(mask.transform(pos)).r <= 0.05) { return c; }
  float3 sum = c.rgb;
  float wsum = 1.0;
  for (int ring = 0; ring < 3; ring++) {
    float r = radius * (ring == 0 ? 0.15 : (ring == 1 ? 0.3 : 1.0));
    for (int i = 0; i < 12; i++) {
      float a = 6.2831853 * (float(i) + 0.5 * float(ring)) / 12.0;
      float3 n = src.sample(src.transform(pos + r * float2(cos(a), sin(a)))).rgb;
      float dg = n.g - c.g;
      float w = 1.0 - min(dg * dg * k, 1.0);
      sum += n * w;
      wsum += w;
    }
  }
  return float4(sum / wsum, c.a);
}

// GPU liquify (port of warp.frag): evaluates the resolved warp ops per
// pixel (inverse mapping) and samples the source. Ops are grouped in
// chains (one per slider): inside a chain ops apply in sequence; chains
// add their displacement scaled by the slider value. The ops arrive in a
// 2-row RGBAf data image: row 0 = (type, weight, radius, chainValue),
// row 1 = (s.x, s.y, e.x, e.y) in y-DOWN pixels; `height` converts the
// destination's y-up coordinates.
static float2 warpApplyOp(float2 x, float4 a, float4 b) {
  float2 s = b.xy, e = b.zw;
  float w = a.y, r = a.z;
  if (a.x < 0.5) {  // stretch
    float f = clamp(1.0 - distance(x, s) / r, 0.0, 1.0);
    return x - (e - s) * (f * w);
  } else if (a.x < 1.5) {  // enlarge
    float f = clamp(1.0 - distance(x, e) / (1.2 * r), 0.0, 1.0);
    return e + (x - e) * (1.0 - w * f);
  }
  float d = distance(x, e);  // narrow
  float k = clamp(1.0 - w * (1.0 - (d / r) * (d / r)), 1e-4f, 1.0);
  return e + (x - e) / k;
}

extern "C" float4 warpFace(
    coreimage::sampler src, coreimage::sampler ops, float count, float height,
    float4 area, coreimage::destination dest) {
  float2 pos = dest.coord();
  float2 x = float2(pos.x, height - pos.y);  // y-down, like the landmarks
  float2 size = area.zw - area.xy;
  float2 u = (x - area.xy) / size;
  float edge = min(min(u.x, 1.0 - u.x), min(u.y, 1.0 - u.y));
  // Clear past the face patch: the caller lays the patch over the frame.
  if (edge <= 0.0) { return float4(0.0); }
  float2 total = float2(0.0);
  float2 y = x;
  float value = 0.0;
  int n = int(count);
  for (int i = 0; i < n; i++) {
    float4 a = ops.sample(ops.transform(float2(float(i) + 0.5, 1.5)));
    float4 b = ops.sample(ops.transform(float2(float(i) + 0.5, 0.5)));
    if (a.w != 0.0) {  // new chain: flush the previous one
      total += (y - x) * value;
      y = x;
      value = a.w;
    }
    y = warpApplyOp(y, a, b);
  }
  total += (y - x) * value;
  float pin = smoothstep(0.0, 0.12, edge);
  float2 s = x + total * pin;
  return src.sample(src.transform(float2(s.x, height - s.y)));
}

// Teeth whitening (port of teeth.frag): inside the teeth mask, remove
// yellow saturation and add a bit of value; reds and the dark mouth
// cavity stay.
static float3 rgb2hsv(float3 c) {
  float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
  float4 p = mix(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
  float4 q = mix(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r));
  float d = q.x - min(q.w, q.y);
  return float3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10f)), d / (q.x + 1e-10f), q.x);
}

static float3 hsv2rgb(float3 c) {
  float3 p = abs(fract(c.xxx + float3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
  return c.z * mix(float3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

extern "C" float4 teethWhiten(
    coreimage::sample_t s, coreimage::sample_t m, float intensity) {
  float3 c = s.rgb;
  float mask = m.r * intensity;
  if (mask < 0.001) { return s; }
  float3 hsv = rgb2hsv(c);
  float hueDeg = hsv.x * 360.0;
  float yellow = smoothstep(15.0, 30.0, hueDeg) * (1.0 - smoothstep(70.0, 90.0, hueDeg));
  float bright = smoothstep(0.25, 0.45, hsv.z);
  float w = clamp(mask * 1.4, 0.0, 1.0) * bright;
  hsv.y *= 1.0 - yellow * w;
  hsv.z = min(1.0, hsv.z * (1.0 + 0.22 * w));
  return float4(hsv2rgb(hsv), s.a);
}

// Bright eye + shadow lightening (port of details.frag). Mask channels:
// R = eyes x bright, G = folds x smile_lines, B = under-eye x dark_circles.
static float3 detailsLiftCurve(float3 x) { return x + 0.45 * x * (1.0 - x); }

extern "C" float4 detailsLift(
    coreimage::sampler src, coreimage::sampler low, coreimage::sampler mask,
    float eyeStep, coreimage::destination dest) {
  float2 pos = dest.coord();
  float4 source = src.sample(src.transform(pos));
  float3 c = source.rgb;
  float4 m = mask.sample(mask.transform(pos));
  float3 outc = c;

  if (m.r > 0.001) {
    float3 box = float3(0.0);
    for (int y = -2; y <= 2; y++) {
      for (int x2 = -2; x2 <= 2; x2++) {
        box += src.sample(src.transform(pos + float2(float(x2), float(y)) * eyeStep)).rgb;
      }
    }
    box /= 25.0;
    float3 sharp = max(c, box + 3.0 * (c - box)) * 1.12;
    outc = mix(outc, clamp(sharp, 0.0, 1.0), m.r * 0.8);
  }

  float shadow = max(m.g, m.b);
  if (shadow > 0.001) {
    float3 lowc = low.sample(low.transform(pos)).rgb;
    float3 near = 0.25
      * (src.sample(src.transform(pos + float2(1.0, 0.0))).rgb
        + src.sample(src.transform(pos - float2(1.0, 0.0))).rgb
        + src.sample(src.transform(pos + float2(0.0, 1.0))).rgb
        + src.sample(src.transform(pos - float2(0.0, 1.0))).rgb);
    float3 filled = detailsLiftCurve(max(lowc, c)) + (c - near);
    filled = max(filled, c);
    outc = mix(outc, clamp(filled, 0.0, 1.0), clamp(1.25 * shadow, 0.0, 1.0));
  }
  return float4(outc, source.a);
}

// Clarity (port of clarity.frag): luma unsharp mask with log compression
// and a noise gate, weaker on facial skin (mask G) so it doesn't undo the
// smoothing.
extern "C" float4 claritySharpen(
    coreimage::sampler src, coreimage::sampler face, float intensity, float step,
    coreimage::destination dest) {
  float2 pos = dest.coord();
  float4 source = src.sample(src.transform(pos));
  float3 c = source.rgb;
  float g = c.g;
  float b = 0.16
      * (src.sample(src.transform(pos + float2(-step, -step))).g
        + src.sample(src.transform(pos + float2(step, -step))).g
        + src.sample(src.transform(pos + float2(-step, step))).g
        + src.sample(src.transform(pos + float2(step, step))).g)
    + 0.08
      * (src.sample(src.transform(pos + float2(-step, 0.0))).g
        + src.sample(src.transform(pos + float2(step, 0.0))).g
        + src.sample(src.transform(pos + float2(0.0, -step))).g
        + src.sample(src.transform(pos + float2(0.0, step))).g)
    + 0.04 * g;
  float d = g - b;
  float gain = 2.5 * log(1.0 + 85.0 * abs(d)) / 85.0 * sign(d);
  float detail = abs(d) < 2.5 / 255.0 ? 0.3 * gain : gain;
  float3 sharp = clamp(c + 1.7 * detail, 0.0, 1.0);
  float faceWeight = face.sample(face.transform(pos)).g;
  return float4(mix(c, sharp, intensity * (1.0 - 0.4 * faceWeight)), source.a);
}

// Frequency separation: keep fine texture, flatten mid frequencies, protect
// edges. The live camera has a single slider, so the per-face uAmount
// texture of the original becomes a scalar intensity.
extern "C" float4 smoothBlend(
    coreimage::sample_t s, coreimage::sample_t p, coreimage::sample_t ring1,
    coreimage::sample_t ring2, coreimage::sample_t v, coreimage::sample_t m,
    float intensity) {
  float3 src = s.rgb;
  float3 pre = p.rgb;
  float3 r1 = ring1.rgb;
  float3 r2 = ring2.rgb;
  float variance = v.a;
  float area = m.r * (1.0 - variance / (variance + 0.5));

  // Texture re-inserted on the flattened base.
  float3 even = clamp(r2 + (pre - r1), 0.0, 1.0);
  float extra = intensity < 0.6 ? 0.3 : 0.3 + (intensity - 0.6) * 1.5;
  even = mix(even, r2, extra * area);
  float amount = intensity < 0.6 ? intensity / 0.6 : 1.0;
  float3 smoothed = mix(src, even, area);
  return float4(mix(src, smoothed, amount), s.a);
}

// Makeup layer: `color` over the skin through the layer's coverage mask.
// Dark layers multiply (keeps the skin texture) with `tint` of the flat
// color mixed in so the pigment really shows; the highlight screens.
// Runs on nonlinear sRGB values, like every other kernel here.
extern "C" float4 makeupTint(
    coreimage::sample_t s, coreimage::sample_t m, float3 color, float opacity,
    float tint, float screen) {
  float a = clamp(m.r * opacity, 0.0, 1.0);
  if (a < 0.001) { return s; }
  float3 c = clamp(s.rgb, 0.0, 1.0);
  float3 dark = mix(c * color, color, tint);
  float3 light = 1.0 - (1.0 - c) * (1.0 - color);
  float3 blended = screen > 0.5 ? light : dark;
  return float4(mix(c, blended, a), s.a);
}
