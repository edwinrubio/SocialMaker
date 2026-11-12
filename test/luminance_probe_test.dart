import 'dart:typed_data';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/teleprompter/luminance_probe.dart';

PreviewFrame frame(int gray) {
  const width = 64;
  const height = 96;
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = gray; // B
    bytes[i + 1] = gray; // G
    bytes[i + 2] = gray; // R
    bytes[i + 3] = 255;
  }
  return PreviewFrame(bytes: bytes, width: width, height: height, timestampMs: 0);
}

void main() {
  test('bright frames flip to a light background, dark ones back', () {
    final probe = ContrastProbe(interval: Duration.zero);
    expect(probe.update(frame(240)), Brightness.light);
    expect(probe.update(frame(10)), Brightness.dark);
  });

  test('mid grays keep the last reading (hysteresis)', () {
    final probe = ContrastProbe(interval: Duration.zero);
    expect(probe.update(frame(128)), Brightness.dark, reason: 'starts dark');
    probe.update(frame(240));
    expect(probe.update(frame(128)), Brightness.light, reason: 'holds light');
    probe.update(frame(10));
    expect(probe.update(frame(128)), Brightness.dark, reason: 'holds dark');
  });

  test('throttled frames are ignored', () {
    final probe = ContrastProbe(interval: const Duration(hours: 1));
    expect(probe.update(frame(240)), Brightness.light);
    expect(probe.update(frame(10)), Brightness.light, reason: 'too soon');
  });

  test('a malformed frame changes nothing', () {
    final probe = ContrastProbe(interval: Duration.zero);
    probe.update(frame(240));
    final bad = PreviewFrame(
      bytes: Uint8List(8),
      width: 64,
      height: 96,
      timestampMs: 0,
    );
    expect(probe.update(bad), Brightness.light);
  });
}
