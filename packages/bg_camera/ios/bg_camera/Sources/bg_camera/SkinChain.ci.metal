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
  return float4(mix(c, blur, clamp(lift * m.r, 0.0, 1.0)), 1.0);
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
  return float4(sum / wsum, 1.0);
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
  float extra = intensity < 0.6 ? 0.3 : intensity - 0.3;
  even = mix(even, r2, extra * area);
  float amount = intensity < 0.6 ? intensity / 0.6 : 1.0;
  float3 smoothed = mix(src, even, area);
  return float4(mix(src, smoothed, amount), 1.0);
}
