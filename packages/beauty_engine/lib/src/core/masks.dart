import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Path, Rect, Size;

import '../face/canonical_mesh.dart';
import '../face/face.dart';
import '../face/regions.dart';

/// Region masks painted once in canonical-UV space and projected onto each face through the
/// face mesh, so they follow pose and expression. All painting is procedural (our own assets).
class MaskAtlas {
  MaskAtlas._(this.skin, this.details);

  static const int size = 512;

  /// R = smoothable skin (face minus eyes, brows, lips), G = whole face oval.
  final ui.Image skin;

  /// R = eyes (iris + sclera), G = nasolabial folds, B = under-eye area.
  final ui.Image details;

  static MaskAtlas? _cached;
  static MaskAtlas get instance => _cached ??= MaskAtlas._(_paintSkin(), _paintDetails());

  static Offset _uv(int i) => Offset(kCanonicalUvs[2 * i] * size, kCanonicalUvs[2 * i + 1] * size);

  static Path _poly(List<int> idx) => Path()..addPolygon([for (final i in idx) _uv(i)], true);

  static Paint _fill(Color c, double blur) => Paint()
    ..color = c
    ..maskFilter = blur > 0 ? ui.MaskFilter.blur(ui.BlurStyle.normal, blur) : null;

  /// Paints one channel: [draw] paints white/black on a black layer that is then routed to
  /// the channel selected by [matrix] and added to the atlas.
  static void _channel(Canvas c, List<double> matrix, void Function(Canvas c) draw) {
    final bounds = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
    c.saveLayer(bounds, Paint()
      ..blendMode = ui.BlendMode.plus
      ..colorFilter = ui.ColorFilter.matrix(matrix));
    c.drawRect(bounds, Paint()..color = const Color(0xFF000000));
    draw(c);
    c.restore();
  }

  static const _toR = <double>[1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255];
  static const _toG = <double>[0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255];
  static const _toB = <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 255];

  static const _white = Color(0xFFFFFFFF);
  static const _black = Color(0xFF000000);

  static ui.Image _record(void Function(Canvas c) paint) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()), Paint()..color = _black);
    paint(c);
    return rec.endRecording().toImageSync(size, size);
  }

  static ui.Image _paintSkin() => _record((c) {
        _channel(c, _toR, (c) {
          c.drawPath(_poly(Regions.faceOval), _fill(_white, 10));
          for (final r in [Regions.rightEye, Regions.leftEye]) {
            c.drawPath(_poly(r), _fill(_black, 6)..strokeWidth = 14);
            c.drawPath(_poly(r), Paint()
              ..color = _black
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 10
              ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 4));
          }
          for (final r in [Regions.rightBrow, Regions.leftBrow, Regions.lipsOuter]) {
            c.drawPath(_poly(r), _fill(_black, 4));
          }
        });
        _channel(c, _toG, (c) => c.drawPath(_poly(Regions.faceOval), _fill(_white, 6)));
      });

  static ui.Image _paintDetails() => _record((c) {
        // Eyes: the lid opening, slightly grown.
        _channel(c, _toR, (c) {
          for (final r in [Regions.rightEye, Regions.leftEye]) {
            c.drawPath(_poly(r), _fill(_white, 2));
          }
        });
        // Nasolabial folds: a soft band from the nose wing towards the mouth corner,
        // pushed slightly outwards (towards the cheek).
        _channel(c, _toG, (c) {
          for (final (wing, corner, side) in [
            (Regions.rightNoseWing, Regions.rightMouthCorner, -1.0),
            (Regions.leftNoseWing, Regions.leftMouthCorner, 1.0),
          ]) {
            final a = _uv(wing) + Offset(side * 6, 4);
            final b = _uv(corner) + Offset(side * 8, 6);
            c.drawLine(a, b, Paint()
              ..color = _white
              ..strokeWidth = 14
              ..strokeCap = ui.StrokeCap.round
              ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 6));
          }
        });
        // Under-eye: band below the lower lid (half an eye height down).
        _channel(c, _toB, (c) {
          for (final lid in [Regions.rightLowerLid, Regions.leftLowerLid]) {
            final top = [for (final i in lid) _uv(i) + const Offset(0, 3)];
            final bottom = [for (final p in top.reversed) p + const Offset(0, 22)];
            c.drawPath(Path()..addPolygon([...top, ...bottom], true), _fill(_white, 7));
          }
        });
      });
}

/// Projects an atlas onto the faces of an image of [size]. [channels] returns, per face, a
/// 4x5 color matrix applied to the atlas (e.g. to multiply regions by that face's slider
/// value), so one image carries all faces.
ui.Image projectAtlas(ui.Image atlas, List<Face> faces, Size size, List<double> Function(Face face) channels) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));
  final indices = Uint16List.fromList(kFaceTriangles);
  final tex = Float32List(468 * 2);
  for (var i = 0; i < 468 * 2; i++) {
    tex[i] = kCanonicalUvs[i] * MaskAtlas.size;
  }
  for (final face in faces) {
    final pos = Float32List(468 * 2);
    for (var i = 0; i < 468; i++) {
      pos[2 * i] = face.points[i].dx;
      pos[2 * i + 1] = face.points[i].dy;
    }
    final vertices = ui.Vertices.raw(ui.VertexMode.triangles, pos, textureCoordinates: tex, indices: indices);
    // The channel scale goes on a layer: Impeller ignores Paint.colorFilter on drawVertices.
    c.saveLayer(null, Paint()
      ..colorFilter = ui.ColorFilter.matrix(channels(face))
      ..blendMode = ui.BlendMode.plus);
    c.drawVertices(vertices, ui.BlendMode.srcOver, Paint()
      ..shader = ui.ImageShader(atlas, ui.TileMode.clamp, ui.TileMode.clamp, Float64List.fromList(_identity)));
    c.restore();
  }
  return rec.endRecording().toImageSync(size.width.round(), size.height.round());
}

const _identity = <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];

/// Color matrix that scales R, G, B by [r], [g], [b].
List<double> scaleChannels(double r, double g, double b) => <double>[
      r, 0, 0, 0, 0, //
      0, g, 0, 0, 0,
      0, 0, b, 0, 0,
      0, 0, 0, 1, 0,
    ];

// Only diagonal color matrices: Impeller ignores cross-channel terms (e.g. B from G).

/// Teeth area per face: inner-lip polygon in image space, only when the mouth is open.
/// R = teeth weight (already multiplied by the per-face value).
ui.Image teethMask(List<Face> faces, Size size, double Function(Face face) weight) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));
  for (final face in faces) {
    final w = weight(face);
    final faceH = (face.points[Regions.forehead] - face.points[Regions.chin]).distance;
    final open = (face.points[Regions.upperLipInner] - face.points[Regions.lowerLipInner]).distance / faceH;
    if (w <= 0 || open < 0.02) continue;
    final path = Path()..addPolygon([for (final i in Regions.lipsInner) face.points[i]], true);
    final v = (w.clamp(0.0, 1.0) * 255).round();
    c.drawPath(path, Paint()
      ..color = Color.fromARGB(255, v, 0, 0)
      ..blendMode = ui.BlendMode.plus
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, face.interocular * 0.01 + 0.5));
  }
  return rec.endRecording().toImageSync(size.width.round(), size.height.round());
}
