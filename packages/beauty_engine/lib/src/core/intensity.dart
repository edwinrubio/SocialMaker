/// Slider values per effect key and per face, mirroring CapCut's protocol:
/// `{key: {faceId | allFaces: intensity}}`, a face-specific value overrides the "all faces" one.
class BeautyParams {
  BeautyParams([Map<String, Map<int, double>>? values]) : _values = values ?? {};

  static const int allFaces = -1;
  final Map<String, Map<int, double>> _values;

  double value(String key, int faceId) {
    final byFace = _values[key];
    if (byFace == null) return 0;
    return byFace[faceId] ?? byFace[allFaces] ?? 0;
  }

  BeautyParams set(String key, double v, {int faceId = allFaces}) {
    final copy = {for (final e in _values.entries) e.key: Map<int, double>.of(e.value)};
    (copy[key] ??= {})[faceId] = v;
    return BeautyParams(copy);
  }

  /// True if any face has a non-zero value for one of [keys].
  bool any(Iterable<String> keys) =>
      keys.any((k) => _values[k]?.values.any((v) => v.abs() > 1e-3) ?? false);

  Map<String, Map<int, double>> toJson() => _values;
}

/// Effect keys (our own names; the CapCut equivalent is noted for traceability).
abstract final class Fx {
  static const smooth = 'skin.smooth'; // Smooth
  static const clarity = 'skin.clarity'; // Clear
  static const brightEye = 'eye.bright'; // Bright Eye (face_adjust_BrightEye)
  static const darkCircles = 'eye.dark_circles'; // Dark circles (face_adjust_Pouch)
  static const smileLines = 'skin.smile_lines'; // Smile lines (face_adjust_NasolabialFolds)
  static const teeth = 'mouth.white_teeth'; // White teeth
  static const blemishes = 'skin.blemishes'; // Clear blemishes (neural, family B)

  static const skinFamily = [smooth, clarity, brightEye, darkCircles, smileLines, teeth];
}
