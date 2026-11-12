import 'dart:ui' as ui;
import 'dart:ui' show Size;

import '../core/intensity.dart';
import '../core/masks.dart';
import '../face/face.dart';
import '../render/shader_pass.dart';

/// Family A: shader-only retouch (smooth, clarity, bright eye, dark circles, smile lines, teeth).
class SkinFilters {
  SkinFilters(this.shaders);
  final Shaders shaders;

  ui.Image apply(ui.Image src, List<Face> allFaces, BeautyParams params) {
    final size = Size(src.width.toDouble(), src.height.toDouble());
    final faces = mainFaces(allFaces);
    // Filter radii follow the face size (CapCut uses fixed pixels on a 360x640 blit).
    final io = faces.isEmpty ? size.width * 0.18 : faces.map((f) => f.interocular).reduce((a, b) => a > b ? a : b);
    var out = src;
    final temps = <ui.Image>[];
    ui.Image keep(ui.Image i) {
      temps.add(i);
      return i;
    }

    final atlas = MaskAtlas.instance;
    ui.Image? skinMask;
    ui.Image skin() => skinMask ??= keep(projectAtlas(atlas.skin, faces, size, (_) => scaleChannels(1, 1, 0)));

    if (faces.isNotEmpty && params.any([Fx.smooth])) {
      final step = (io * 0.028).clamp(1.0, 12.0);
      final h = keep(shaders.run('edge_blur', size, floats: [step, 0, 0], images: [out, skin()]));
      final hv = keep(shaders.run('edge_blur', size, floats: [0, step, 1], images: [h, skin()]));
      final pre = keep(shaders.run('spot_lift', size, images: [out, hv, skin()]));
      final radius = (io * 0.10).clamp(3.0, 60.0);
      final r1 = keep(shaders.run('ring_blur', size, floats: [radius, 50], images: [pre, skin()]));
      final r2 = keep(shaders.run('ring_blur', size, floats: [radius, 25], images: [r1, skin()]));
      // Per-face slider value in G, inside each face oval.
      final amount = keep(projectAtlas(atlas.skin, faces, size,
          (f) => scaleChannels(0, params.value(Fx.smooth, f.id).clamp(0.0, 1.0), 0)));
      out = keep(shaders.run('smooth_blend', size, images: [out, pre, r1, r2, hv, skin(), amount]));
    }

    if (faces.isNotEmpty && params.any([Fx.brightEye, Fx.smileLines, Fx.darkCircles])) {
      final mask = keep(projectAtlas(atlas.details, faces, size, (f) => scaleChannels(
            params.value(Fx.brightEye, f.id).clamp(0.0, 1.0) * 0.8,
            params.value(Fx.smileLines, f.id).clamp(0.0, 1.0) * 0.8,
            params.value(Fx.darkCircles, f.id).clamp(0.0, 1.0) * 0.8,
          )));
      final s = (io * 0.15 / 4).clamp(1.0, 30.0);
      final low = keep(shaders.run('gauss_blur', size,
          floats: [0, s], images: [keep(shaders.run('gauss_blur', size, floats: [s, 0], images: [out]))]));
      out = keep(shaders.run('details', size, floats: [(io * 0.02).clamp(0.75, 6.0)], images: [out, low, mask]));
    }

    if (faces.isNotEmpty && params.any([Fx.teeth])) {
      final mask = keep(teethMask(faces, size, (f) => params.value(Fx.teeth, f.id)));
      out = keep(shaders.run('teeth', size, images: [out, mask]));
    }

    final clarity = params.value(Fx.clarity, BeautyParams.allFaces);
    if (clarity > 0) {
      out = keep(shaders.run('clarity', size, floats: [clarity.clamp(0.0, 1.0), 1.5], images: [out, skin()]));
    }

    for (final t in temps) {
      if (!identical(t, out)) t.dispose();
    }
    return out;
  }
}
