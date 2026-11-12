import 'dart:ui' as ui;
import 'dart:ui' show Color;

import 'core/intensity.dart';
import 'face/face.dart';
import 'filters/skin_filters.dart';
import 'makeup/makeup.dart';
import 'neural/face_gan.dart';
import 'render/shader_pass.dart';
import 'reshape/features.dart';
import 'reshape/reshape_renderer.dart';

/// Full beauty chain. Order matters: neural retouch works on the untouched face, shader retouch
/// and makeup are computed on the original landmarks, then the reshape warps everything together
/// so makeup follows the new shape.
class BeautyPipeline {
  BeautyPipeline(this.shaders, {Map<String, Color>? makeupColors, this.neural = const []})
      : skin = SkinFilters(shaders),
        makeup = MakeupRenderer(colors: makeupColors),
        reshape = ReshapeRenderer(shaders: shaders);

  final Shaders shaders;
  final SkinFilters skin;
  final MakeupRenderer makeup;
  final ReshapeRenderer reshape;

  /// Family B stages (one per trained model), run first.
  final List<FaceGanStage> neural;

  BeautyPipeline withMakeupColors(Map<String, Color> colors) =>
      BeautyPipeline(shaders, makeupColors: colors, neural: neural);

  /// Full chain including the neural stages (inference is asynchronous).
  Future<ui.Image> applyAsync(ui.Image src, List<Face> faces, BeautyParams params) async {
    var out = src;
    for (final stage in neural) {
      final next = await stage.apply(out, faces, params);
      if (!identical(out, src) && !identical(next, out)) out.dispose();
      out = next;
    }
    final rest = apply(out, faces, params);
    if (!identical(out, src) && !identical(rest, out)) out.dispose();
    return rest;
  }

  static Future<BeautyPipeline> create() async => BeautyPipeline(await Shaders.load());

  /// Shader / geometry chain (families A, D, C); synchronous.
  ui.Image apply(ui.Image src, List<Face> faces, BeautyParams params) {
    var out = src;
    for (final stage in [skin.apply, makeup.apply, reshape.apply]) {
      final next = stage(out, faces, params);
      if (!identical(out, src) && !identical(next, out)) out.dispose();
      out = next;
    }
    return out;
  }
}

/// One-click looks: a bundle of slider values over the three families (like CapCut's presets).
class BeautyPreset {
  const BeautyPreset(this.name, this.values, {this.colors = const {}});
  final String name;
  final Map<String, double> values;
  final Map<String, Color> colors;

  BeautyParams apply(BeautyParams base, {double amount = 1}) {
    var p = base;
    values.forEach((k, v) => p = p.set(k, v * amount));
    return p;
  }
}

const kPresets = [
  BeautyPreset('Natural', {
    Fx.smooth: 0.45, Fx.clarity: 0.25, Fx.brightEye: 0.3, Fx.darkCircles: 0.4, Fx.teeth: 0.3, //
    Rs.slim: 0.15, Rs.eyeSize: 0.15,
  }),
  BeautyPreset('Soft Glam', {
    Fx.smooth: 0.7, Fx.brightEye: 0.5, Fx.darkCircles: 0.6, Fx.smileLines: 0.4, Fx.teeth: 0.5, //
    Mk.lips: 0.55, Mk.blush: 0.45, Mk.eyeshadow: 0.4, Mk.eyeliner: 0.5, Mk.highlight: 0.4, Mk.contour: 0.3,
    Rs.vShape: 0.3, Rs.eyeSize: 0.25, Rs.noseWidth: 0.2,
  }),
  BeautyPreset('Gentleman', {
    Fx.smooth: 0.3, Fx.clarity: 0.5, Fx.darkCircles: 0.5, Fx.teeth: 0.4, //
    Mk.brows: 0.3, Mk.contour: 0.35, Rs.jaw: -0.2,
  }),
  BeautyPreset('Foxy Eyes', {
    Fx.smooth: 0.5, Fx.brightEye: 0.4, Fx.clarity: 0.25, //
    Mk.eyeliner: 0.8, Mk.eyeshadow: 0.5, Mk.lips: 0.4, Rs.eyeSlant: 0.6, Rs.eyeSize: 0.1,
  }, colors: {Mk.eyeshadow: Color(0xFF8A5A50), Mk.lips: Color(0xFFB04050)}),
];
