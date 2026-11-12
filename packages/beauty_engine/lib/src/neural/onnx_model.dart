import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'face_gan.dart';

/// [FaceImageModel] backed by ONNX Runtime (Android / iOS / macOS through flutter_onnxruntime).
/// Models exported by `poc/training/face_retouch.py` take `data` [1, N, N, 3] and return
/// `out` [1, N, N, 4].
class OnnxFaceModel implements FaceImageModel {
  OnnxFaceModel._(this._session, this.size);

  final OrtSession _session;
  @override
  final int size;

  static Future<OnnxFaceModel> fromAsset(String asset, {int size = 512}) async {
    final session = await OnnxRuntime().createSessionFromAsset(asset);
    return OnnxFaceModel._(session, size);
  }

  @override
  Future<Float32List> run(Float32List input) async {
    final tensor = await OrtValue.fromList(input, [1, size, size, 3]);
    try {
      final outputs = await _session.run({'data': tensor});
      final out = outputs['out'] ?? outputs.values.first;
      final flat = await out.asFlattenedList();
      for (final v in outputs.values) {
        await v.dispose();
      }
      return Float32List.fromList([for (final v in flat) (v as num).toDouble()]);
    } finally {
      await tensor.dispose();
    }
  }

  Future<void> close() => _session.close();
}
