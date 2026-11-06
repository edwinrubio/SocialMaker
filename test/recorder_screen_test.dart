import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/gestures/hand_gesture.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/recorder/recorder_screen.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  late FakeBgCamera camera;
  late RecorderController controller;

  setUp(() {
    camera = FakeBgCamera()..hasTorch = true;
    final settings = MemorySettingsStore()..values['gestures-help-seen'] = '1';
    controller = RecorderController(camera: camera, settings: settings);
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    // iPhone 16 Pro Max.
    tester.view.physicalSize = const Size(1320, 2868);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RecorderScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Shows [joints] to the camera long enough for the debouncer.
  Future<void> show(WidgetTester tester, List<Offset> joints) async {
    for (var i = 0; i < 6; i++) {
      camera.hands.add(joints);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      camera.hands.add(null);
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the record button stops a recording a gesture started', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('gestures')));
    await tester.pump();
    await show(tester, openPalmJoints);
    expect(controller.isRecording, isTrue);

    await tester.tap(find.byKey(const Key('record-button-core')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.isRecording, isFalse);
    expect(controller.segments, hasLength(1));

    // And the next tap records again.
    await tester.tap(find.byKey(const Key('record-button-core')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.isRecording, isTrue);
  });

  testWidgets('every control still works after a gesture', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('gestures')));
    await tester.pump();
    expect(controller.gesturesEnabled, isTrue);

    await show(tester, openPalmJoints);
    expect(controller.isRecording, isTrue);
    // The cooldown runs on a real clock, which a widget test doesn't move.
    await tester.runAsync(() => controller.handleGesture(HandGesture.ok));
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.isRecording, isFalse);
    expect(controller.segments, hasLength(1));
    await rest(tester);

    // Record button.
    final record = find.byKey(const Key('record-button-core'));
    await tester.tap(record);
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.isRecording, isTrue);
    await tester.tap(record);
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.isRecording, isFalse);
    expect(controller.segments, hasLength(2));

    // Flash.
    await tester.tap(find.byKey(const Key('torch')));
    await tester.pump();
    expect(controller.torchOn, isTrue);

    // Settings sheet.
    await tester.tap(find.byTooltip('Configuración'));
    await tester.pumpAndSettle();
    expect(find.text('Resolución del video'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Turning gestures off.
    await tester.tap(find.byKey(const Key('gestures')));
    await tester.pump();
    expect(controller.gesturesEnabled, isFalse);
    await tester.pumpAndSettle();
  });
}
