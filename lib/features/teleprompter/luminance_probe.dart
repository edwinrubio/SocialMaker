import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';

/// Decides whether the prompter text should be light or dark from the
/// brightness of the camera frame behind it, with hysteresis so it doesn't
/// flicker around the threshold.
///
/// The probe samples the band where the script sits: the upper half of the
/// frame, inset from the edges (the button column lives on the right).
class ContrastProbe {
  ContrastProbe({
    this.lightAbove = 0.55,
    this.darkBelow = 0.45,
    this.interval = const Duration(milliseconds: 250),
  });

  /// Minimum time between samples; frames in between are ignored.
  final Duration interval;

  /// Mean luminance above this reads as a light background (dark text)...
  final double lightAbove;

  /// ...and below this as a dark one (light text); in between it keeps the
  /// last call.
  final double darkBelow;

  /// The background's brightness so far.
  Brightness background = Brightness.dark;

  DateTime _lastSample = DateTime.fromMillisecondsSinceEpoch(0);

  /// Pixel step of the sampling grid.
  static const stride = 8;

  /// Feeds one BGRA frame; returns the (possibly unchanged) background
  /// brightness.
  Brightness update(PreviewFrame frame) {
    final now = DateTime.now();
    if (now.difference(_lastSample) < interval) return background;
    final mean = _meanLuminance(frame);
    if (mean == null) return background;
    _lastSample = now;
    if (mean > lightAbove) {
      background = Brightness.light;
    } else if (mean < darkBelow) {
      background = Brightness.dark;
    }
    return background;
  }

  /// Mean luminance (0..1) of the text band, or null on a malformed frame.
  double? _meanLuminance(PreviewFrame frame) {
    final width = frame.width;
    final height = frame.height;
    final bytes = frame.bytes;
    if (width <= 0 || height <= 0 || bytes.length < width * height * 4) {
      return null;
    }
    final left = (width * 0.04).round();
    final right = (width * 0.80).round();
    final top = (height * 0.10).round();
    final bottom = (height * 0.55).round();
    var sum = 0.0;
    var count = 0;
    for (var y = top; y < bottom; y += stride) {
      final row = y * width * 4;
      for (var x = left; x < right; x += stride) {
        final i = row + x * 4;
        final b = bytes[i];
        final g = bytes[i + 1];
        final r = bytes[i + 2];
        sum += 0.299 * r + 0.587 * g + 0.114 * b;
        count++;
      }
    }
    if (count == 0) return null;
    return sum / count / 255;
  }
}
