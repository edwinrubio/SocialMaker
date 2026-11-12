import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Offset, Paint, Rect;

import '../core/intensity.dart';
import '../face/face.dart';

/// Family B: per-face image-to-image networks (blemishes, wrinkles, glass skin, even tone...).
///
/// Contract (same shape as CapCut's retouch GANs): input = aligned face crop, RGB in [-1, 1],
/// NHWC; output = RGBA in [-1, 1] (tanh) where RGB is the retouched crop and A is the
/// per-pixel edit mask predicted by the model.
abstract class FaceImageModel {
  int get size;

  /// [input] has size*size*3 floats; returns size*size*4 floats.
  Future<Float32List> run(Float32List input);
}

/// Returns the input unchanged with a full mask. Used to validate crop/paste-back.
class IdentityModel implements FaceImageModel {
  IdentityModel([this.size = 512]);
  @override
  final int size;

  @override
  Future<Float32List> run(Float32List input) async {
    final out = Float32List(size * size * 4);
    for (var i = 0, j = 0; i < input.length; i += 3, j += 4) {
      out[j] = input[i];
      out[j + 1] = input[i + 1];
      out[j + 2] = input[i + 2];
      out[j + 3] = 1;
    }
    return out;
  }
}

/// Similarity transform that puts the eye centers at fixed positions of the crop.
class FaceAlignment {
  FaceAlignment(Face face, this.size) {
    final l = face.points[468], r = face.points[473];
    final src = r - l;
    final dst = Offset((_eyeR.dx - _eyeL.dx) * size, (_eyeR.dy - _eyeL.dy) * size);
    scale = dst.distance / src.distance;
    angle = math.atan2(dst.dy, dst.dx) - math.atan2(src.dy, src.dx);
    final c = math.cos(angle) * scale, s = math.sin(angle) * scale;
    // crop = M * image + t, with M = [[c, -s], [s, c]].
    final dl = Offset(_eyeL.dx * size, _eyeL.dy * size);
    tx = dl.dx - (c * l.dx - s * l.dy);
    ty = dl.dy - (s * l.dx + c * l.dy);
    _c = c;
    _s = s;
  }

  // Eye centers in the crop (normalized). Leaves room for forehead and chin.
  static const _eyeL = Offset(0.36, 0.40);
  static const _eyeR = Offset(0.64, 0.40);

  final int size;
  late final double scale, angle, tx, ty;
  late final double _c, _s;

  /// Column-major 4x4 for Canvas.transform: image -> crop.
  Float64List get imageToCrop => Float64List.fromList([_c, _s, 0, 0, -_s, _c, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1]);

  /// Inverse: crop -> image.
  Float64List get cropToImage {
    final det = _c * _c + _s * _s;
    final ic = _c / det, isn = -_s / det;
    final itx = -(ic * tx - isn * ty), ity = -(isn * tx + ic * ty);
    return Float64List.fromList([ic, isn, 0, 0, -isn, ic, 0, 0, 0, 0, 1, 0, itx, ity, 0, 1]);
  }
}

/// Runs a [FaceImageModel] on each main face and composites the result:
/// rgb = mix(frame, gan.rgb, gan.a * intensity * feather).
class FaceGanStage {
  FaceGanStage(this.key, this.model);
  final String key;
  final FaceImageModel model;

  Future<ui.Image> apply(ui.Image src, List<Face> faces, BeautyParams params) async {
    var out = src;
    for (final face in mainFaces(faces)) {
      final intensity = params.value(key, face.id).clamp(0.0, 1.0);
      if (intensity <= 0) continue;
      final next = await _applyFace(out, face, intensity);
      if (!identical(out, src)) out.dispose();
      out = next;
    }
    return out;
  }

  Future<ui.Image> _applyFace(ui.Image src, Face face, double intensity) async {
    final n = model.size;
    final align = FaceAlignment(face, n);

    // 1. Aligned crop.
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.transform(align.imageToCrop);
    c.drawImage(src, Offset.zero, Paint()..filterQuality = ui.FilterQuality.medium);
    final crop = rec.endRecording().toImageSync(n, n);
    final rgba = (await crop.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    crop.dispose();
    final input = Float32List(n * n * 3);
    for (var i = 0, j = 0; j < input.length; i += 4, j += 3) {
      input[j] = rgba[i] / 127.5 - 1;
      input[j + 1] = rgba[i + 1] / 127.5 - 1;
      input[j + 2] = rgba[i + 2] / 127.5 - 1;
    }

    // 2. Inference.
    final output = await model.run(input);

    // 3. Back to an RGBA image whose alpha = model mask * intensity * oval feather.
    // PixelFormat.rgba8888 is premultiplied: straight RGB would be added on top of the frame.
    final pixels = Uint8List(n * n * 4);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final k = (y * n + x) * 4;
        final feather = _ovalFeather(x / n, y / n);
        final a = ((output[k + 3] * 0.5 + 0.5) * intensity * feather).clamp(0.0, 1.0);
        pixels[k] = ((output[k] * 0.5 + 0.5).clamp(0.0, 1.0) * a * 255).round();
        pixels[k + 1] = ((output[k + 1] * 0.5 + 0.5).clamp(0.0, 1.0) * a * 255).round();
        pixels[k + 2] = ((output[k + 2] * 0.5 + 0.5).clamp(0.0, 1.0) * a * 255).round();
        pixels[k + 3] = (a * 255).round();
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, n, n, ui.PixelFormat.rgba8888, completer.complete);
    final gan = await completer.future;

    // 4. Paste back with the inverse transform.
    final rec2 = ui.PictureRecorder();
    final c2 = Canvas(rec2);
    c2.drawImage(src, Offset.zero, Paint());
    c2.save();
    c2.transform(align.cropToImage);
    c2.drawImageRect(gan, Rect.fromLTWH(0, 0, n.toDouble(), n.toDouble()),
        Rect.fromLTWH(0, 0, n.toDouble(), n.toDouble()), Paint()..filterQuality = ui.FilterQuality.medium);
    c2.restore();
    gan.dispose();
    return rec2.endRecording().toImageSync(src.width, src.height);
  }

  /// 1 inside an oval around the face, fading to 0 over the outer 15% of the crop.
  static double _ovalFeather(double u, double v) {
    final dx = (u - 0.5) / 0.46, dy = (v - 0.52) / 0.5;
    final d = math.sqrt(dx * dx + dy * dy);
    return (1 - (d - 0.85) / 0.15).clamp(0.0, 1.0);
  }
}
