import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/beauty/beauty_live_overlay.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/settings/settings_store.dart';

class MemorySettings implements SettingsStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakeCamera implements BgCamera {
  final previewFramesCalls = <bool>[];

  @override
  Future<void> setPreviewFrames(bool enabled) async =>
      previewFramesCalls.add(enabled);

  @override
  Stream<PreviewFrame> previewFrames() => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Sync-renders a copy of the source; records every call.
class FakeSyncPipeline implements BeautyPipeline {
  final rendered = <BeautyParams>[];
  final faceCounts = <int>[];

  @override
  ui.Image apply(ui.Image src, List<Face> faces, BeautyParams params) {
    rendered.add(params);
    faceCounts.add(faces.length);
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImage(src, Offset.zero, Paint());
    return rec.endRecording().toImageSync(src.width, src.height);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakeCamera camera;
  late RecorderController controller;
  late FakeSyncPipeline pipeline;
  late List<(int, int, int)> detections;

  setUp(() {
    camera = FakeCamera();
    controller = RecorderController(
      camera: camera,
      settings: MemorySettings(),
    );
    pipeline = FakeSyncPipeline();
    detections = [];
  });

  Future<BeautyLiveOverlayState> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BeautyLiveOverlay(
          controller: controller,
          loadPipeline: () async => pipeline,
          detectRgba: (rgba, width, height, ts) async {
            detections.add((width, height, ts));
            return const [];
          },
        ),
      ),
    );
    // Let the pipeline load and the subscription attach.
    await tester.pump();
    await tester.pump();
    return tester.state<BeautyLiveOverlayState>(
      find.byType(BeautyLiveOverlay),
    );
  }

  PreviewFrame frame(int ts) => PreviewFrame(
    bytes: Uint8List(4 * 4 * 4),
    width: 4,
    height: 4,
    timestampMs: ts,
  );

  testWidgets('renders processed frames and keeps timestamps increasing', (
    tester,
  ) async {
    controller.beautyPhotoParams['skin.blemishes'] = 0.5;
    final state = await pump(tester);
    // The frame tap itself is the controller's job now (shared with the
    // prompter's contrast probe); the overlay only listens.
    expect(find.byType(RawImage), findsNothing);

    await tester.runAsync(() => state.processFrame(frame(100)));
    await tester.pump();
    expect(find.byType(RawImage), findsOneWidget);
    expect(pipeline.rendered, hasLength(1));
    expect(
      pipeline.rendered.single.value('skin.blemishes', BeautyParams.allFaces),
      0.5,
    );
    expect(detections.single.$1, 4);

    // A stale timestamp still goes out increasing (VIDEO mode requirement).
    await tester.runAsync(() => state.processFrame(frame(100)));
    expect(detections.last.$3, greaterThan(detections.first.$3));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a short frame is dropped without rendering', (tester) async {
    final state = await pump(tester);
    await tester.runAsync(
      () => state.processFrame(
        PreviewFrame(bytes: Uint8List(3), width: 4, height: 4, timestampMs: 1),
      ),
    );
    await tester.pump();
    expect(pipeline.rendered, isEmpty);
    expect(find.byType(RawImage), findsNothing);
  });
}
