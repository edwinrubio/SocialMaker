import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:beauty_engine/src/core/intensity.dart';
import 'package:beauty_engine/src/neural/face_gan.dart';
import 'package:flutter_test/flutter_test.dart';

import 'render_helpers.dart';

/// Paints the whole crop a flat color with a full mask (to see where the crop lands).
class FlatModel implements FaceImageModel {
  @override
  int get size => 256;

  @override
  Future<Float32List> run(Float32List input) async {
    final out = Float32List(size * size * 4);
    for (var j = 0; j < out.length; j += 4) {
      out[j] = 1; // red
      out[j + 1] = -1;
      out[j + 2] = -1;
      out[j + 3] = 1;
    }
    return out;
  }
}

/// Gray RGB with an empty mask: like the blemish model on clean skin. Must change nothing.
class NoEditModel implements FaceImageModel {
  @override
  int get size => 256;

  @override
  Future<Float32List> run(Float32List input) async {
    final out = Float32List(size * size * 4);
    for (var j = 0; j < out.length; j += 4) {
      out[j] = out[j + 1] = out[j + 2] = 0.2;
      out[j + 3] = -1;
    }
    return out;
  }
}

void main() {
  for (final name in ['portrait', 'talking']) {
    test('$name: identity model round-trips the face (alignment + paste-back)', () async {
      final f = await Fixture.load(name);
      final stage = FaceGanStage('neural.test', IdentityModel());
      final out = await stage.apply(f.image, f.faces, BeautyParams().set('neural.test', 1));
      final diff = await meanAbsDiff(f.image, out, f.faces.first.bounds.deflate(10));
      // ignore: avoid_print
      print('$name identity diff inside the face: $diff');
      // Measured ~3.8: bilinear resampling up to the 512 crop and back. No systematic shift
      // (the best integer/half-pixel alignment against the original is (0, 0)).
      expect(diff, lessThan(5.0));
    });

    test('$name: composite stays on the face and feathers out', () async {
      final f = await Fixture.load(name);
      final stage = FaceGanStage('neural.test', FlatModel());
      final out = await stage.apply(f.image, f.faces, BeautyParams().set('neural.test', 0.5));
      await savePng(out, 'test/output/neural_${name}_flat.png');
      final nose = f.faces.first.points[4];
      final px = await rgba(out);
      final i = ((nose.dy.round()) * out.width + nose.dx.round()) * 4;
      final orig = await rgba(f.image);
      expect(px[i + 1], lessThan(orig[i + 1] - 20)); // flat red mixed in: green drops at the nose
      expect(await meanAbsDiff(f.image, out, const ui.Rect.fromLTWH(0, 0, 20, 20)), 0);
    });
  
    // Regression: rgba8888 is premultiplied; straight RGB with alpha 0 used to brighten the crop.
    test('$name: empty mask leaves the image untouched', () async {
      final f = await Fixture.load(name);
      final stage = FaceGanStage('neural.test', NoEditModel());
      final out = await stage.apply(f.image, f.faces, BeautyParams().set('neural.test', 1));
      final diff = await meanAbsDiff(f.image, out, ui.Rect.fromLTWH(0, 0, f.image.width.toDouble(), f.image.height.toDouble()));
      expect(diff, lessThan(0.05));
    });
  }
}
