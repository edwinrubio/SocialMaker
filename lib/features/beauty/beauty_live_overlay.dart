import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';

import '../recorder/recorder_controller.dart';
import 'beauty_shared.dart';

/// Plain data sent to the conversion isolate (nothing else gets captured).
class _ConvertJob {
  _ConvertJob(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width, height;

  RgbaFrame run() => bgraToRgba(bytes, width, height, width * 4);
}

/// Live preview of the engine's beauty effects, the beauty_studio way:
/// composited frames stream in from the native camera (background and PiP
/// already baked in), faces come from the native landmarker in VIDEO mode,
/// the One-Euro tracker steadies them, and the synchronous pipeline (skin,
/// makeup, reshape — no neural stage) renders each frame, shown over the
/// native preview. Purely visual: photos and videos keep their own
/// (full-resolution, with audio) paths.
///
/// Frames that arrive while one is being processed are dropped, like the
/// original camera page.
class BeautyLiveOverlay extends StatefulWidget {
  const BeautyLiveOverlay({
    super.key,
    required this.controller,
    this.detectRgba,
    this.loadPipeline,
    this.frames,
  });

  final RecorderController controller;

  /// Injected by tests; the engine's [NativeFaceLandmarker] otherwise.
  @visibleForTesting
  final Future<List<Face>> Function(
    Uint8List rgba,
    int width,
    int height,
    int timestampMs,
  )?
  detectRgba;

  /// Injected by tests; the shared pipeline otherwise.
  @visibleForTesting
  final Future<BeautyPipeline> Function()? loadPipeline;

  /// Injected by tests; the camera's frame stream otherwise.
  @visibleForTesting
  final Stream<PreviewFrame>? frames;

  @override
  State<BeautyLiveOverlay> createState() => BeautyLiveOverlayState();
}

class BeautyLiveOverlayState extends State<BeautyLiveOverlay> {
  final _landmarker = NativeFaceLandmarker();
  final _tracker = FaceTracker();
  StreamSubscription<PreviewFrame>? _subscription;
  BeautyPipeline? _base;
  BeautyPipeline? _pipeline;
  Map<String, Color> _colors = const {};
  ui.Image? _frame;
  bool _busy = false;
  bool _disposed = false;
  int _lastTimestamp = -1;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final base = await (widget.loadPipeline ?? sharedBeautyPipeline)();
      if (_disposed) return;
      _base = _pipeline = base;
    } catch (e) {
      // Without the engine there is nothing to show; the native preview
      // stays untouched underneath.
      debugPrint('beauty live: pipeline unavailable: $e');
      return;
    }
    final camera = widget.controller.camera;
    _subscription = (widget.frames ?? camera.previewFrames()).listen(_onFrame);
    try {
      await camera.setPreviewFrames(true);
    } catch (e) {
      debugPrint('beauty live: frames unavailable: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    // Fire-and-forget: the pipeline is shared and must not be disposed.
    widget.controller.camera.setPreviewFrames(false).catchError((_) {});
    _frame?.dispose();
    super.dispose();
  }

  /// Drives [_onFrame] from tests, which must run the chain inside
  /// `tester.runAsync` (image decoding needs the real event loop).
  @visibleForTesting
  Future<void> processFrame(PreviewFrame frame) => _onFrame(frame);

  Future<void> _onFrame(PreviewFrame frame) async {
    if (_busy || _disposed) return;
    final pipeline = _pipelineWithColors();
    if (pipeline == null) return;
    if (frame.bytes.length < frame.width * frame.height * 4) return;
    _busy = true;
    try {
      // A plain job object, so the isolate closure captures nothing else.
      final job = _ConvertJob(frame.bytes, frame.width, frame.height);
      final rgba = await Isolate.run(job.run);

      var ts = frame.timestampMs;
      if (ts <= _lastTimestamp) ts = _lastTimestamp + 1;
      _lastTimestamp = ts;
      final detected = await (widget.detectRgba ?? _landmarker.detectRgba)(
        rgba.bytes,
        rgba.width,
        rgba.height,
        ts,
      );
      final faces = _tracker.update(detected, ts / 1000);

      final buffer = await ui.ImmutableBuffer.fromUint8List(rgba.bytes);
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: rgba.width,
        height: rgba.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final ui.Image src;
      try {
        final codec = await descriptor.instantiateCodec();
        try {
          src = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
        buffer.dispose();
      }
      final params = widget.controller.engineBeautyParams();
      final out = pipeline.apply(src, faces, params);
      if (!identical(out, src)) src.dispose();
      if (_disposed || !mounted) {
        out.dispose();
        return;
      }
      setState(() {
        _frame?.dispose();
        _frame = out;
      });
    } catch (e) {
      debugPrint('beauty live: frame failed: $e');
    } finally {
      _busy = false;
    }
  }

  /// The shared pipeline, re-wrapped when the look's makeup colors change.
  BeautyPipeline? _pipelineWithColors() {
    final base = _base;
    if (base == null) return null;
    final colors = widget.controller.lookColors;
    if (!identical(colors, _colors) &&
        !(colors.isEmpty && _colors.isEmpty)) {
      _pipeline = colors.isEmpty ? base : base.withMakeupColors(colors);
      _colors = colors;
    }
    return _pipeline;
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    if (frame == null) return const SizedBox.shrink();
    // Exactly like the native preview: cover-fit of the full frame.
    return IgnorePointer(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: frame.width.toDouble(),
          height: frame.height.toDouble(),
          child: RawImage(image: frame, fit: BoxFit.fill),
        ),
      ),
    );
  }
}
