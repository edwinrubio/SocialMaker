import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Offset, Paint, Size;

/// Loads the fragment programs once and renders full-frame passes into images.
class Shaders {
  Shaders._(this._programs);

  static const names = [
    'edge_blur', 'spot_lift', 'ring_blur', 'smooth_blend', 'gauss_blur', 'details', 'teeth', 'clarity', 'warp', //
  ];

  final Map<String, ui.FragmentProgram> _programs;

  /// [package] prefixes the asset keys when the shaders ship inside a
  /// package (e.g. 'beauty_engine' → 'packages/beauty_engine/shaders/...').
  static Future<Shaders> load({String? package}) async {
    final prefix = package == null ? '' : 'packages/$package/';
    return Shaders._({
      for (final n in names)
        n: await ui.FragmentProgram.fromAsset('${prefix}shaders/$n.frag'),
    });
  }

  /// Runs [name] over a frame of [size]. [floats] follow the uniform declaration order
  /// *after* `uSize`; [images] follow the sampler declaration order.
  ui.Image run(String name, Size size, {List<double> floats = const [], List<ui.Image> images = const []}) {
    final shader = _programs[name]!.fragmentShader();
    var i = 0;
    shader.setFloat(i++, size.width);
    shader.setFloat(i++, size.height);
    for (final f in floats) {
      shader.setFloat(i++, f);
    }
    for (var s = 0; s < images.length; s++) {
      // Bilinear: the default (FilterQuality.none) is nearest-neighbour, which aliases every
      // fractional offset (warps, blur taps).
      shader.setImageSampler(s, images[s], filterQuality: ui.FilterQuality.low);
    }
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(Offset.zero & size, Paint()..shader = shader);
    final image = rec.endRecording().toImageSync(size.width.round(), size.height.round());
    shader.dispose();
    return image;
  }
}
