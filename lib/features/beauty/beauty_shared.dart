import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:flutter/foundation.dart';

/// Longest side of a saved photo run through the engine. A 4K frame keeps
/// ~250 MB of textures alive through the chain (vs ~85 MB here). The JPEG
/// written back loses its EXIF metadata.
const kBeautySaveMax = 2160;

const _blemishModel = 'packages/beauty_engine/assets/models/blemish.onnx';

Future<BeautyPipeline>? _shared;

/// Shaders and the ONNX session, loaded once per app run and shared by the
/// photo editor and the capture-time looks.
Future<BeautyPipeline> sharedBeautyPipeline() async {
  try {
    return await (_shared ??= _createPipeline());
  } catch (_) {
    _shared = null;
    rethrow;
  }
}

Future<BeautyPipeline> _createPipeline() async {
  final shaders = await Shaders.load(package: 'beauty_engine');
  final neural = <FaceGanStage>[];
  try {
    neural.add(
      FaceGanStage(Fx.blemishes, await OnnxFaceModel.fromAsset(_blemishModel)),
    );
  } catch (e) {
    // The rest of the chain works without it; its slider stays inert.
    debugPrint('beauty: blemish model unavailable: $e');
  }
  return BeautyPipeline(shaders, neural: neural);
}

/// Decodes [bytes] with its longest side capped at [maxSide]; returns the
/// image and its scale from the encoded image's pixels.
///
/// Our photos are written by our own native pipeline with upright pixels
/// and no EXIF orientation tag, so the native landmarker (in
/// `BgCamera.detectFaces`) and this decoder see the same orientation and
/// the landmarks only need scaling. [Face.matrix] is left unscaled: the
/// engine only reads its (normalized) rotation, for the head-yaw fade of
/// the reshape.
Future<(ui.Image, double)> decodeCapped(Uint8List bytes, int maxSide) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  var longest = 0;
  // Takes ownership of [buffer]: it disposes it whether or not the codec
  // is created.
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      longest = math.max(width, height);
      final s = math.min(1.0, maxSide / longest);
      return ui.TargetImageSize(
        width: (width * s).round(),
        height: (height * s).round(),
      );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    return (image, math.max(image.width, image.height) / longest);
  } finally {
    codec.dispose();
  }
}

/// [faces] with every landmark scaled by [s] (for an image decoded smaller
/// than the one the landmarks were detected on).
List<Face> scaleFaces(List<Face> faces, double s) => [
  for (final f in faces)
    Face(
      id: f.id,
      points: [for (final p in f.points) p * s],
      blendshapes: f.blendshapes,
      matrix: f.matrix,
    ),
];
