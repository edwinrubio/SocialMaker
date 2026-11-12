import 'dart:typed_data';

/// A camera frame converted to upright RGBA (what the user sees, mirrored for selfies).
class RgbaFrame {
  RgbaFrame(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width, height;
}

/// Maps an output pixel (x, y) of the upright frame to the sensor pixel, for a sensor image of
/// size [w] x [h] rotated by [rotation] degrees clockwise, optionally mirrored.
typedef _Src = int Function(int x, int y);

_Src _mapper(int w, int h, int rotation, bool mirror, int outW) {
  return switch (rotation) {
    90 => (x, y) => ((h - 1 - (mirror ? outW - 1 - x : x)) * w + y),
    180 => (x, y) => ((h - 1 - y) * w + (w - 1 - (mirror ? outW - 1 - x : x))),
    270 => (x, y) => ((mirror ? outW - 1 - x : x) * w + (w - 1 - y)),
    _ => (x, y) => (y * w + (mirror ? outW - 1 - x : x)),
  };
}

(int, int) _outSize(int w, int h, int rotation) => (rotation == 90 || rotation == 270) ? (h, w) : (w, h);

/// Android YUV_420_888 planes -> upright RGBA. [step] > 1 subsamples (faster, smaller).
RgbaFrame yuv420ToRgba({
  required Uint8List y,
  required Uint8List u,
  required Uint8List v,
  required int width,
  required int height,
  required int yRowStride,
  required int uvRowStride,
  required int uvPixelStride,
  int rotation = 0,
  bool mirror = false,
  int step = 1,
}) {
  final w = width ~/ step, h = height ~/ step;
  final (outW, outH) = _outSize(w, h, rotation);
  final out = Uint8List(outW * outH * 4);
  final src = _mapper(w, h, rotation, mirror, outW);
  var o = 0;
  for (var oy = 0; oy < outH; oy++) {
    for (var ox = 0; ox < outW; ox++) {
      final s = src(ox, oy);
      final sx = (s % w) * step, sy = (s ~/ w) * step;
      final yy = y[sy * yRowStride + sx];
      final uvIndex = (sy >> 1) * uvRowStride + (sx >> 1) * uvPixelStride;
      final cb = u[uvIndex] - 128, cr = v[uvIndex] - 128;
      final r = yy + 1.402 * cr, g = yy - 0.344136 * cb - 0.714136 * cr, b = yy + 1.772 * cb;
      out[o++] = r < 0 ? 0 : (r > 255 ? 255 : r.toInt());
      out[o++] = g < 0 ? 0 : (g > 255 ? 255 : g.toInt());
      out[o++] = b < 0 ? 0 : (b > 255 ? 255 : b.toInt());
      out[o++] = 255;
    }
  }
  return RgbaFrame(out, outW, outH);
}

/// iOS BGRA8888 -> upright RGBA.
RgbaFrame bgraToRgba(Uint8List bgra, int width, int height, int bytesPerRow,
    {int rotation = 0, bool mirror = false, int step = 1}) {
  final w = width ~/ step, h = height ~/ step;
  final (outW, outH) = _outSize(w, h, rotation);
  final out = Uint8List(outW * outH * 4);
  final src = _mapper(w, h, rotation, mirror, outW);
  var o = 0;
  for (var oy = 0; oy < outH; oy++) {
    for (var ox = 0; ox < outW; ox++) {
      final s = src(ox, oy);
      final i = (s ~/ w) * step * bytesPerRow + (s % w) * step * 4;
      out[o++] = bgra[i + 2];
      out[o++] = bgra[i + 1];
      out[o++] = bgra[i];
      out[o++] = 255;
    }
  }
  return RgbaFrame(out, outW, outH);
}
