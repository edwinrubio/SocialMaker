import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:beauty_engine/src/face/face.dart';

/// Test helpers: decode fixtures, read pixels, write PNGs for visual review.
class Fixture {
  Fixture(this.image, this.faces);
  final ui.Image image;
  final List<Face> faces;

  static Future<Fixture> load(String name) async {
    final bytes = File('test/fixtures/$name.jpg').readAsBytesSync();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final faces = parseFaces(File('test/fixtures/$name.landmarks.json').readAsStringSync());
    return Fixture(frame.image, faces);
  }
}

Future<Uint8List> rgba(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();

Future<void> savePng(ui.Image image, String path) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(data!.buffer.asUint8List());
}

/// Mean absolute difference per channel (0..255) inside [rect] (image pixels).
Future<double> meanAbsDiff(ui.Image a, ui.Image b, ui.Rect rect) async {
  final pa = await rgba(a), pb = await rgba(b);
  var sum = 0.0, n = 0;
  for (var y = rect.top.floor(); y < rect.bottom.ceil(); y++) {
    for (var x = rect.left.floor(); x < rect.right.ceil(); x++) {
      final i = (y * a.width + x) * 4;
      for (var c = 0; c < 3; c++) {
        sum += (pa[i + c] - pb[i + c]).abs();
      }
      n += 3;
    }
  }
  return sum / n;
}

/// Local roughness: mean |pixel - 3x3 mean| of the green channel inside [rect].
Future<double> roughness(ui.Image img, ui.Rect rect) async {
  final p = await rgba(img);
  final w = img.width;
  var sum = 0.0, n = 0;
  for (var y = rect.top.floor() + 1; y < rect.bottom.ceil() - 1; y++) {
    for (var x = rect.left.floor() + 1; x < rect.right.ceil() - 1; x++) {
      var mean = 0.0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          mean += p[((y + dy) * w + x + dx) * 4 + 1];
        }
      }
      sum += (p[(y * w + x) * 4 + 1] - mean / 9).abs();
      n++;
    }
  }
  return sum / n;
}
