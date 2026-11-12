import 'dart:io';
import 'dart:ui' as ui;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/foundation.dart';

import 'beauty_shared.dart';

/// Applies a beauty look (a beauty_engine preset) to a captured photo in
/// place, right after the shutter: detect faces, run the full pipeline with
/// the preset's values, rewrite the JPEG and its thumbnail.
class PhotoLookProcessor {
  PhotoLookProcessor({this.detectFaces, this.updatePhoto, this.loadPipeline});

  /// Injected by tests; [BgCamera.detectFaces] otherwise.
  @visibleForTesting
  final Future<String> Function(Uint8List imageBytes)? detectFaces;

  /// Injected by tests; [BgCamera.updatePhoto] otherwise.
  @visibleForTesting
  final Future<void> Function(String path, Uint8List png)? updatePhoto;

  /// Injected by tests (no shader assets there); the shared pipeline
  /// otherwise.
  @visibleForTesting
  final Future<BeautyPipeline> Function()? loadPipeline;

  /// The preset called [name], or null for an unknown or empty name (a
  /// stored look survives renames by simply turning off).
  static BeautyPreset? presetNamed(String name) {
    for (final preset in kPresets) {
      if (preset.name == name) return preset;
    }
    return null;
  }

  /// Rewrites the photo at [path] with [preset] applied and returns true;
  /// false when the photo has no faces (nothing to retouch). Throws when
  /// reading, rendering or writing fails.
  Future<bool> apply(String path, BeautyPreset preset) async {
    final bytes = await File(path).readAsBytes();
    final raw = await (detectFaces ?? BgCamera().detectFaces)(bytes);
    final faces = mainFaces(parseFaces(raw));
    if (faces.isEmpty) return false;

    var pipeline = await (loadPipeline ?? sharedBeautyPipeline)();
    if (preset.colors.isNotEmpty) {
      pipeline = pipeline.withMakeupColors(preset.colors);
    }
    final (image, scale) = await decodeCapped(bytes, kBeautySaveMax);
    final Uint8List png;
    try {
      final out = await pipeline.applyAsync(
        image,
        scaleFaces(faces, scale),
        preset.apply(BeautyParams()),
      );
      try {
        final data = await out.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw StateError('could not encode the retouched photo');
        }
        png = data.buffer.asUint8List();
      } finally {
        if (!identical(out, image)) out.dispose();
      }
    } finally {
      image.dispose();
    }
    await (updatePhoto ?? BgCamera().updatePhoto)(path, png);
    return true;
  }
}
