import 'dart:ui' as ui;
import 'dart:ui' show Color;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/foundation.dart';

import 'beauty_shared.dart';

/// Applies the beauty engine to a recorded segment, frame by frame, after
/// the recording ends: the native side decodes and re-encodes the file
/// (keeping the original audio and timestamps), this service runs the same
/// live chain (landmarker in VIDEO mode, One-Euro tracker, synchronous
/// pipeline — no neural stage) over every frame.
class VideoRetouchService {
  VideoRetouchService({this.camera, this.loadPipeline});

  /// Injected by tests; the controller's camera otherwise.
  @visibleForTesting
  final BgCamera? camera;

  /// Injected by tests (no shader assets there); the shared pipeline
  /// otherwise.
  @visibleForTesting
  final Future<BeautyPipeline> Function()? loadPipeline;

  /// Rewrites the segment at [segment.path] with [params] applied and
  /// returns its new thumbnail path (if one was written). [onProgress] gets
  /// 0..1. Throws when reading, rendering or writing fails; the original
  /// file is kept on failure.
  Future<String?> retouch(
    RecordedSegment segment,
    BeautyParams params, {
    Map<String, Color> colors = const {},
    void Function(double progress)? onProgress,
  }) async {
    final camera = this.camera ?? BgCamera();
    var pipeline = await (loadPipeline ?? sharedBeautyPipeline)();
    if (colors.isNotEmpty) pipeline = pipeline.withMakeupColors(colors);
    final tracker = FaceTracker();
    final session = await camera.retouchBegin(segment.path);
    final stream = 'retouch-${session.id}';
    var lastTimestamp = -1;
    var done = 0;
    try {
      while (true) {
        final frame = await camera.retouchNext(session);
        if (frame == null) break;

        var ts = frame.ptsMs;
        if (ts <= lastTimestamp) ts = lastTimestamp + 1;
        lastTimestamp = ts;
        final raw = await camera.detectFacesRgba(
          frame.bytes,
          width: frame.width,
          height: frame.height,
          timestampMs: ts,
          stream: stream,
        );
        final faces = tracker.update(mainFaces(parseFaces(raw)), ts / 1000);

        final src = await _decode(frame);
        final out = pipeline.apply(src, faces, params);
        try {
          if (!identical(out, src)) src.dispose();
          final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (data == null) throw StateError('could not read the frame back');
          await camera.retouchWrite(
            session,
            data.buffer.asUint8List(),
            frame.ptsMs,
          );
        } finally {
          out.dispose();
        }
        done++;
        onProgress?.call(
          (done / session.frameCount).clamp(0.0, 0.99).toDouble(),
        );
      }
      final thumbnail = await camera.retouchFinish(session);
      onProgress?.call(1);
      return thumbnail;
    } catch (e) {
      await camera.retouchCancel(session);
      rethrow;
    }
  }

  static Future<ui.Image> _decode(RetouchFrame frame) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(frame.bytes);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: frame.width,
      height: frame.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await descriptor.instantiateCodec();
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
      buffer.dispose();
    }
  }
}
