import 'dart:typed_data';
import 'dart:ui' show Offset;

import '../core/one_euro.dart';
import 'face.dart';

/// Gives video faces stable ids (per-face sliders and caches keep working while faces move)
/// and smooths their landmarks with a One-Euro filter (no jitter when still, little lag).
class FaceTracker {
  FaceTracker({this.minCutoff = 1.5, this.beta = 0.01});

  final double minCutoff, beta;
  final _tracks = <_Track>[];
  int _nextId = 0;

  List<Face> update(List<Face> faces, double seconds) {
    final unmatched = [..._tracks];
    final out = <Face>[];
    for (final face in faces) {
      final c = face.bounds.center;
      _Track? best;
      var bestDist = face.interocular * 1.5; // farther than this = a different face
      for (final t in unmatched) {
        final d = (t.center - c).distance;
        if (d < bestDist) {
          bestDist = d;
          best = t;
        }
      }
      final track = best ?? _Track(_nextId++, OneEuroFilter(minCutoff: minCutoff, beta: beta));
      if (best == null) {
        _tracks.add(track);
      } else {
        unmatched.remove(best);
      }
      track.center = c;
      out.add(track.smooth(face, seconds));
    }
    _tracks.removeWhere(unmatched.contains); // faces that left the frame
    return out;
  }

  void reset() {
    _tracks.clear();
    _nextId = 0;
  }
}

class _Track {
  _Track(this.id, this.filter);
  final int id;
  final OneEuroFilter filter;
  Offset center = Offset.zero;

  Face smooth(Face face, double seconds) {
    final flat = Float64List(face.points.length * 2);
    for (var i = 0; i < face.points.length; i++) {
      flat[2 * i] = face.points[i].dx;
      flat[2 * i + 1] = face.points[i].dy;
    }
    final s = filter(flat, seconds);
    return Face(
      id: id,
      points: [for (var i = 0; i < face.points.length; i++) Offset(s[2 * i], s[2 * i + 1])],
      blendshapes: face.blendshapes,
      matrix: face.matrix,
    );
  }
}
