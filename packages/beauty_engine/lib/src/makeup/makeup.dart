import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show BlendMode, Canvas, Color, Offset, Paint, Path, Rect, Size;

import '../core/intensity.dart';
import '../face/canonical_mesh.dart';
import '../face/face.dart';
import '../face/regions.dart';

/// Family D: makeup layers painted procedurally in canonical-UV space (RGB = color,
/// A = coverage) and composited onto each face with a blend mode and the slider as opacity.
class MakeupLayer {
  const MakeupLayer(this.key, this.mode, this.paint,
      {this.defaultColor = const Color(0xFF000000), this.maxOpacity = 1.0, this.tint = 0, this.excludeMouthOpening = false});

  final String key;
  final BlendMode mode;
  final Color defaultColor;

  /// Opacity at slider = 1.
  final double maxOpacity;

  /// Share of the flat color mixed into the blend, so the pigment shows
  /// instead of only darkening the skin (`mix(skin * color, color, tint)`).
  final double tint;

  /// Clip the open-mouth area in image space (the canonical UV mouth is closed, so with an
  /// open mouth the inner-lip triangles stretch over the teeth).
  final bool excludeMouthOpening;

  /// Paints the coverage (white = full) for this part in a [MakeupAtlas.size] UV canvas.
  final void Function(Canvas c) paint;
}

abstract final class Mk {
  static const lips = 'makeup.lips';
  static const blush = 'makeup.blush';
  static const eyeshadow = 'makeup.eyeshadow';
  static const eyeliner = 'makeup.eyeliner';
  static const brows = 'makeup.brows';
  static const contour = 'makeup.contour';
  static const highlight = 'makeup.highlight';

  static const all = [lips, blush, eyeshadow, eyeliner, brows, contour, highlight];
}

const double _s = 512;
Offset _uv(int i) => Offset(kCanonicalUvs[2 * i] * _s, kCanonicalUvs[2 * i + 1] * _s);
Path _poly(List<int> idx, [Offset shift = Offset.zero]) =>
    Path()..addPolygon([for (final i in idx) _uv(i) + shift], true);
Paint _white(double blur) => Paint()
  ..color = const Color(0xFFFFFFFF)
  ..maskFilter = blur > 0 ? ui.MaskFilter.blur(ui.BlurStyle.normal, blur) : null;

const _upperLidRight = [33, 246, 161, 160, 159, 158, 157, 173, 133];
const _upperLidLeft = [263, 466, 388, 387, 386, 385, 384, 398, 362];

final List<MakeupLayer> kMakeupLayers = [
  MakeupLayer(Mk.lips, BlendMode.multiply, defaultColor: const Color(0xFFB81E46), maxOpacity: 0.9, tint: 0.35, excludeMouthOpening: true, (c) {
    final path = Path()
      ..fillType = ui.PathFillType.evenOdd
      ..addPath(_poly(Regions.lipsOuter), Offset.zero)
      ..addPath(_poly(Regions.lipsInner), Offset.zero);
    c.drawPath(path, _white(1.5));
  }),
  MakeupLayer(Mk.blush, BlendMode.multiply, defaultColor: const Color(0xFFE85C78), maxOpacity: 0.7, tint: 0.3, (c) {
    for (final (i, dx) in [(50, -4.0), (280, 4.0)]) {
      c.drawOval(Rect.fromCenter(center: _uv(i) + Offset(dx, -2), width: 60, height: 40), _white(16));
    }
  }),
  MakeupLayer(Mk.eyeshadow, BlendMode.multiply, defaultColor: const Color(0xFF8A5548), maxOpacity: 0.85, tint: 0.15, (c) {
    for (final lid in [_upperLidRight, _upperLidLeft]) {
      final top = [for (final i in lid) _uv(i)];
      final upper = [for (final p in top.reversed) p + const Offset(0, -16)];
      c.drawPath(Path()..addPolygon([...top, ...upper], true), _white(5));
    }
  }),
  MakeupLayer(Mk.eyeliner, BlendMode.multiply, defaultColor: const Color(0xFF140C10), maxOpacity: 1.0, tint: 0.3, (c) {
    for (final (lid, wing) in [(_upperLidRight, const Offset(-7, -4)), (_upperLidLeft, const Offset(7, -4))]) {
      final path = Path()..moveTo(_uv(lid.last).dx, _uv(lid.last).dy);
      for (final i in lid.reversed.skip(1)) {
        path.lineTo(_uv(i).dx, _uv(i).dy - 0.8);
      }
      path.relativeLineTo(wing.dx, wing.dy);  // small wing at the outer corner
      c.drawPath(path, _white(0.8)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round);
    }
  }),
  MakeupLayer(Mk.brows, BlendMode.multiply, defaultColor: const Color(0xFF4A3428), maxOpacity: 0.8, tint: 0.1, (c) {
    for (final b in [Regions.rightBrow, Regions.leftBrow]) {
      c.drawPath(_poly(b), _white(2));
    }
  }),
  MakeupLayer(Mk.contour, BlendMode.multiply, defaultColor: const Color(0xFF9A6E58), maxOpacity: 0.7, (c) {
    // Under the cheekbones and along the jaw sides.
    for (final (a, b) in [(234, 192), (454, 416)]) {
      c.drawLine(_uv(a), _uv(b), _white(12)
        ..strokeWidth = 22
        ..strokeCap = ui.StrokeCap.round);
    }
  }),
  MakeupLayer(Mk.highlight, BlendMode.screen, defaultColor: const Color(0xFF8C8070), maxOpacity: 0.55, (c) {
    c.drawLine(_uv(6), _uv(4), _white(4)..strokeWidth = 6); // nose bridge
    for (final i in [117, 346]) {
      c.drawOval(Rect.fromCenter(center: _uv(i) + const Offset(0, -4), width: 34, height: 16), _white(7));
    }
    c.drawOval(Rect.fromCenter(center: _uv(151), width: 40, height: 22), _white(10)); // forehead
  }),
];

/// Renders the makeup layers onto the main faces.
class MakeupRenderer {
  MakeupRenderer({List<MakeupLayer>? layers, Map<String, Color>? colors})
      : layers = layers ?? kMakeupLayers,
        colors = colors ?? const {};

  final List<MakeupLayer> layers;
  final Map<String, Color> colors;

  static final Map<String, ui.Image> _coverage = {};

  /// Coverage painted already tinted (srcIn keeps a valid premultiplied result on both
  /// Skia and Impeller; color-matrix tricks behave differently between the two).
  ui.Image _atlas(MakeupLayer layer, Color color) => _coverage['${layer.key}/${color.toARGB32()}'] ??= () {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        final bounds = Rect.fromLTWH(0, 0, _s, _s);
        c.saveLayer(bounds, Paint()..colorFilter = ui.ColorFilter.mode(color, BlendMode.srcIn));
        layer.paint(c);
        c.restore();
        return rec.endRecording().toImageSync(_s.toInt(), _s.toInt());
      }();

  ui.Image apply(ui.Image src, List<Face> allFaces, BeautyParams params) {
    final active = layers.where((l) => params.any([l.key])).toList();
    if (active.isEmpty) return src;
    final size = Size(src.width.toDouble(), src.height.toDouble());
    final faces = mainFaces(allFaces);
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawImage(src, Offset.zero, Paint());
    final indices = Uint16List.fromList(kFaceTriangles);
    final tex = Float32List(468 * 2);
    for (var i = 0; i < 468 * 2; i++) {
      tex[i] = kCanonicalUvs[i] * _s;
    }
    for (final layer in active) {
      final color = colors[layer.key] ?? layer.defaultColor;
      final shader = ui.ImageShader(_atlas(layer, color), ui.TileMode.clamp, ui.TileMode.clamp,
          Float64List.fromList(const [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]));
      for (final face in faces) {
        final opacity = params.value(layer.key, face.id).clamp(0.0, 1.0) * layer.maxOpacity;
        if (opacity <= 0) continue;
        final pos = Float32List(468 * 2);
        for (var i = 0; i < 468; i++) {
          pos[2 * i] = face.points[i].dx;
          pos[2 * i + 1] = face.points[i].dy;
        }
        canvas.save();
        if (layer.excludeMouthOpening) {
          canvas.clipPath(Path()
            ..fillType = ui.PathFillType.evenOdd
            ..addRect(Offset.zero & size)
            ..addPolygon([for (final i in Regions.lipsInner) face.points[i]], true));
        }
        // mix(c, mix(blend(c, k), k, tint), a) as two stacked layers: the
        // blend at a(1-t)/(1-at), then the flat color over it at a*t.
        final flat = opacity * layer.tint;
        final blended = flat >= 1 ? 0.0 : (opacity - flat) / (1 - flat);
        for (final (mode, alpha) in [(layer.mode, blended), (BlendMode.srcOver, flat)]) {
          if (alpha <= 0) continue;
          // The layer's paint carries the blend mode and the opacity.
          canvas.saveLayer(Offset.zero & size, Paint()
            ..blendMode = mode
            ..color = Color.fromRGBO(0, 0, 0, alpha));
          canvas.drawVertices(
            ui.Vertices.raw(ui.VertexMode.triangles, pos, textureCoordinates: tex, indices: indices),
            BlendMode.srcOver,
            Paint()..shader = shader,
          );
          canvas.restore();
        }
        canvas.restore();
      }
    }
    return rec.endRecording().toImageSync(src.width, src.height);
  }
}
