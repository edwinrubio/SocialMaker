import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart';

/// One detected face: 478 MediaPipe landmarks (468 mesh + 10 iris) in image pixels.
class Face {
  Face({required this.id, required this.points, this.blendshapes = const {}, this.matrix});

  /// Stable id across frames (track id). Single images use the index.
  final int id;
  final List<Offset> points;
  final Map<String, double> blendshapes;

  /// 4x4 facial transformation matrix (column-major), if available.
  final List<double>? matrix;

  Rect get bounds {
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (final p in points) {
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx);
      maxY = math.max(maxY, p.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  double get area => bounds.width * bounds.height;

  /// Distance between the eye centers, the natural unit for geometric edits.
  double get interocular => (points[468] - points[473]).distance;

  factory Face.fromJson(Map<String, dynamic> json, int id) => Face(
        id: id,
        points: [for (final p in json['points'] as List) Offset((p[0] as num).toDouble(), (p[1] as num).toDouble())],
        blendshapes: {
          for (final e in ((json['blendshapes'] ?? const {}) as Map).entries) e.key as String: (e.value as num).toDouble()
        },
        matrix: (json['matrix'] as List?)?.map((v) => (v as num).toDouble()).toList(),
      );
}

/// Faces sorted by area (largest first) and capped, like CapCut (detect many, edit the 5 largest).
List<Face> mainFaces(List<Face> faces, {int max = 5}) {
  final sorted = [...faces]..sort((a, b) => b.area.compareTo(a.area));
  return sorted.take(max).toList();
}

/// Detects faces in an encoded image (JPEG/PNG bytes).
abstract class FaceLandmarker {
  Future<List<Face>> detect(Uint8List encodedImage);
}

/// MediaPipe FaceLandmarker running natively (Android: tasks-vision, iOS: MediaPipeTasksVision).
class NativeFaceLandmarker implements FaceLandmarker {
  static const _channel = MethodChannel('beauty_studio/face_landmarker');

  @override
  Future<List<Face>> detect(Uint8List encodedImage) async {
    final raw = await _channel.invokeMethod<String>('detect', {'image': encodedImage});
    return parseFaces(raw ?? '{"faces": []}');
  }

  /// Upright RGBA video frame; the native side tracks across frames (MediaPipe VIDEO mode),
  /// so [timestampMs] must increase.
  Future<List<Face>> detectRgba(Uint8List rgba, int width, int height, int timestampMs) async {
    final raw = await _channel.invokeMethod<String>(
        'detectRgba', {'image': rgba, 'width': width, 'height': height, 'timestampMs': timestampMs});
    return parseFaces(raw ?? '{"faces": []}');
  }
}

/// Pre-computed landmarks (tests, desktop development). See `tool/landmarks.py`.
class JsonFaceLandmarker implements FaceLandmarker {
  JsonFaceLandmarker(this.json);
  final String json;

  @override
  Future<List<Face>> detect(Uint8List encodedImage) async => parseFaces(json);
}

List<Face> parseFaces(String raw) {
  final data = jsonDecode(raw) as Map<String, dynamic>;
  final faces = data['faces'] as List;
  return [for (var i = 0; i < faces.length; i++) Face.fromJson(faces[i] as Map<String, dynamic>, i)];
}
