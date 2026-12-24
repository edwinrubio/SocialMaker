import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/diagnostics/crash_log.dart';
import 'package:social_maker/features/gestures/gesture_action.dart';
import 'package:social_maker/features/gestures/hand_gesture.dart';
import 'package:social_maker/features/photo/photo_preview_screen.dart';
import 'package:social_maker/features/photo/photo_strip.dart';
import 'package:social_maker/features/recorder/record_button.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/recorder/recorder_screen.dart';
import 'package:social_maker/features/recorder/segment_bar.dart';
import 'package:social_maker/features/recorder/shutter_button.dart';
import 'package:social_maker/features/segments/segment_strip.dart';
import 'package:social_maker/features/teleprompter/teleprompter_overlay.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  late FakeBgCamera camera;
  late RecorderController controller;
  late Directory photosDir;
  late Directory scriptsDir;

  setUp(() {
    camera = FakeBgCamera()..hasTorch = true;
    final settings = MemorySettingsStore()
      ..values['gestures-help-seen'] = '1'
      ..values['welcome-seen'] = '1';
    photosDir = Directory.systemTemp.createTempSync('recorder_screen_photos');
    scriptsDir = Directory.systemTemp.createTempSync('recorder_screen_scripts');
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
      scriptsDirProvider: () async => scriptsDir,
    );
  });

  tearDown(() {
    if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
    if (scriptsDir.existsSync()) scriptsDir.deleteSync(recursive: true);
  });

  Finder photoTile(int number) => find.descendant(
    of: find.byType(PhotoStrip),
    matching: find.text('$number'),
  );

  Future<void> pumpScreen(
    WidgetTester tester, {
    Future<void> Function(String path)? saveImage,
  }) async {
    // iPhone 16 Pro Max.
    tester.view.physicalSize = const Size(1320, 2868);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RecorderScreen(controller: controller, saveImage: saveImage),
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

  /// Flips the gestures switch in the settings sheet and closes the sheet.
  Future<void> toggleGestures(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('settings')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('gestures'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  }

  testWidgets('the pill row is filters, settings and both cameras', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(find.byKey(const Key('open-filters-pill')), findsOneWidget);
    expect(find.byKey(const Key('settings')), findsOneWidget);
    expect(find.byKey(const Key('gestures')), findsNothing);
  });

  InkWell dualPillInk(WidgetTester tester) => tester.widget<InkWell>(
    find.descendant(
      of: find.byKey(const Key('dual-cameras-pill')),
      matching: find.byType(InkWell),
    ),
  );

  Tooltip dualPillTooltip(WidgetTester tester) => tester.widget<Tooltip>(
    find.descendant(
      of: find.byKey(const Key('dual-cameras-pill')),
      matching: find.byType(Tooltip),
    ),
  );

  testWidgets('the dual cameras pill is disabled without support', (
    tester,
  ) async {
    camera.dualSupported = false;
    await pumpScreen(tester);
    final l = AppLocalizations.of(
      tester.element(find.byType(RecorderScreen)),
    );

    expect(find.byKey(const Key('dual-cameras-pill')), findsOneWidget);
    expect(dualPillInk(tester).onTap, isNull);
    expect(dualPillTooltip(tester).message, l.errorDualUnsupported);

    await tester.tap(find.byKey(const Key('dual-cameras-pill')));
    await tester.pumpAndSettle();
    expect(find.text(l.errorDualUnsupported), findsNothing);
    expect(camera.dualCalls, isEmpty);
  });

  testWidgets('the dual cameras pill is enabled with support', (tester) async {
    camera.dualSupported = true;
    await pumpScreen(tester);
    final l = AppLocalizations.of(
      tester.element(find.byType(RecorderScreen)),
    );

    expect(controller.preview, isNotNull);
    expect(dualPillInk(tester).onTap, isNotNull);
    expect(dualPillTooltip(tester).message, l.dualCamerasTooltip);
  });

  testWidgets('the filters pill opens the filters sheet', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('open-filters-pill')));
    await tester.pumpAndSettle();
    expect(find.text('Filtros'), findsWidgets, reason: 'filters sheet');
  });

  testWidgets('the filters pill stays usable while recording', (tester) async {
    await pumpScreen(tester);
    await controller.startSegment();
    // No pumpAndSettle: the recording ticker never settles and settling
    // would run the clock into the recording limit.
    await tester.pump();
    expect(controller.isRecording, isTrue);

    await tester.tap(find.byKey(const Key('open-filters-pill')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Filtros'), findsNWidgets(2), reason: 'filters sheet');
    await controller.stopSegment();
  });

  testWidgets('settings opens the filters sheet in its place', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-filters')));
    await tester.pumpAndSettle();
    expect(find.text('Resolución del video'), findsNothing);
    // One on the pill behind the sheet, one as the sheet title.
    expect(find.text('Filtros'), findsNWidgets(2), reason: 'filters sheet');
  });

  testWidgets('the gestures switch shows the help the first time', (
    tester,
  ) async {
    // The welcome guide stays out of the way: only the gestures help is new.
    final settings = MemorySettingsStore()..values['welcome-seen'] = '1';
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
      scriptsDirProvider: () async => scriptsDir,
    );
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('settings')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('gestures'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();

    // Backing out of the help leaves gestures off, and the switch too.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('Graba con gestos'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(controller.gesturesEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(controller.gesturesEnabled, isTrue);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(settings.values['gestures-help-seen'], '1');

    // Off again, no help this time.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.gesturesEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
  });

  testWidgets('the record button stops a recording a gesture started', (
    tester,
  ) async {
    await pumpScreen(tester);
    await toggleGestures(tester);
    await show(tester, okJoints);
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
    await toggleGestures(tester);
    expect(controller.gesturesEnabled, isTrue);

    await show(tester, okJoints);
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
    await toggleGestures(tester);
    expect(controller.gesturesEnabled, isFalse);
  });

  testWidgets('photo mode swaps in the shutter and hides the fragments', (
    tester,
  ) async {
    await pumpScreen(tester);
    await controller.startSegment();
    await controller.stopSegment();
    await tester.pump();
    expect(find.byType(SegmentStrip), findsOneWidget);
    final recordAt = tester.getCenter(find.byType(RecordButton));

    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    expect(controller.captureMode, CaptureMode.photo);
    expect(find.byType(RecordButton), findsNothing);
    expect(find.byType(ShutterButton), findsOneWidget);
    expect(
      (tester.getCenter(find.byType(ShutterButton)) - recordAt).distance,
      lessThan(0.5),
      reason: 'same spot as the record button',
    );
    expect(find.byType(SegmentStrip), findsNothing);
    final bar = tester.widget<Visibility>(
      find.ancestor(
        of: find.byType(SegmentBar),
        matching: find.byType(Visibility),
      ),
    );
    expect(bar.visible, isFalse);
    expect(controller.segments, hasLength(1), reason: 'kept for later');

    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    expect(camera.photosTaken, 1);
    expect(find.byType(PhotoStrip), findsOneWidget);

    await tester.tap(find.byKey(const Key('mode-video')));
    await tester.pumpAndSettle();
    expect(find.byType(RecordButton), findsOneWidget);
    expect(find.byType(SegmentStrip), findsOneWidget);
    expect(find.byType(PhotoStrip), findsNothing, reason: 'photo mode only');
    expect(controller.photos, hasLength(1), reason: 'kept for later');
  });

  testWidgets('a photo goes to the strip without opening the preview', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoStrip), findsNothing);

    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewScreen), findsNothing);
    expect(photoTile(1), findsOneWidget);
    expect(photoTile(2), findsOneWidget);
  });

  testWidgets('the ✕ on a strip tile deletes that photo in place', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    expect(controller.photos, hasLength(2));

    await tester.tap(find.byKey(const ValueKey('delete-photo-1')));
    await tester.pumpAndSettle();
    expect(controller.photos, hasLength(1));
    expect(find.byType(PhotoPreviewScreen), findsNothing);
  });

  testWidgets('save all photos puts every one in the gallery', (tester) async {
    final saved = <String>[];
    await pumpScreen(tester, saveImage: (path) async => saved.add(path));
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('save-all-photos')));
    await tester.pumpAndSettle();
    expect(saved, [for (final p in controller.photos) p.path]);
    expect(find.text('2 fotos guardadas'), findsOneWidget);
    expect(controller.photos, hasLength(2), reason: 'saving keeps them');
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('tapping a photo opens it; closing keeps it, delete removes it', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();

    await tester.tap(photoTile(2));
    await tester.pumpAndSettle();
    final preview = tester.widget<PhotoPreviewScreen>(
      find.byType(PhotoPreviewScreen),
    );
    expect(preview.photos, controller.photos);
    expect(preview.initialIndex, 1);
    expect(controller.selectedPhotoIndex, 1);
    expect(controller.gesturesSuspended, isTrue);

    await tester.tap(find.byKey(const Key('photo-close')));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewScreen), findsNothing);
    expect(controller.photos, hasLength(2));
    expect(controller.selectedPhotoIndex, isNull);
    expect(controller.gesturesSuspended, isFalse);

    await tester.tap(photoTile(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo-delete')));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewScreen), findsNothing);
    expect([for (final p in controller.photos) p.path], ['/fake/photo_1.jpg']);
    expect(photoTile(2), findsNothing);
    expect(photoTile(1), findsOneWidget);
  });

  testWidgets('deleting after swiping removes the photo swiped to', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(ShutterButton));
      await tester.pumpAndSettle();
    }

    await tester.tap(photoTile(1));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byKey(const Key('photo-pages')),
      const Offset(-300, 0),
      1000,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photo-delete')));
    await tester.pumpAndSettle();
    expect(
      [for (final p in controller.photos) p.path],
      ['/fake/photo_0.jpg', '/fake/photo_2.jpg'],
    );
  });

  testWidgets('delete all photos asks first', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('delete-all-photos')));
    await tester.pumpAndSettle();
    expect(find.text('¿Borrar todas las fotos?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(controller.photos, hasLength(2));

    await tester.tap(find.byKey(const Key('delete-all-photos')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Borrar todo'));
    await tester.pumpAndSettle();
    expect(controller.photos, isEmpty);
    expect(find.byType(PhotoStrip), findsNothing);
  });

  testWidgets('photos from an earlier run show in the strip', (tester) async {
    for (final name in ['photo_1_a.jpg', 'photo_2_b.jpg']) {
      File('${photosDir.path}/$name').writeAsBytesSync([0xFF, 0xD8]);
    }
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    expect(photoTile(1), findsOneWidget);
    expect(photoTile(2), findsOneWidget);
  });

  testWidgets('the countdown shows big digits and a tap cancels it', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();

    controller.startPhotoCountdown();
    await tester.pump();
    expect(find.byKey(const Key('countdown')), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Toca para cancelar'), findsOneWidget);

    // The mode can't change meanwhile.
    await tester.tap(find.byKey(const Key('mode-video')));
    await tester.pump();
    expect(controller.captureMode, CaptureMode.photo);
    expect(controller.countdownSeconds, isNotNull);

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pumpAndSettle();
    expect(controller.countdownSeconds, isNull);
    expect(find.byKey(const Key('countdown')), findsNothing);

    // The shutter shoots right away instead of cancelling.
    controller.startPhotoCountdown();
    await tester.pump();
    await tester.tap(find.byType(ShutterButton));
    await tester.pumpAndSettle();
    expect(controller.countdownSeconds, isNull);
    expect(camera.photosTaken, 1);
  });

  testWidgets('leaving the app turns gestures off but keeps the choice', (
    tester,
  ) async {
    await pumpScreen(tester);
    await toggleGestures(tester);
    expect(controller.gesturesEnabled, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(controller.gesturesEnabled, isFalse);
    expect(controller.gesturesPreferred, isTrue);
    expect(
      await controller.settings.read(RecorderController.gesturesEnabledKey),
      'true',
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets('leaving the app cancels the countdown', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('mode-photo')));
    await tester.pumpAndSettle();
    controller.startPhotoCountdown();
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(controller.countdownSeconds, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 4));
    expect(camera.photosTaken, 0);
  });

  testWidgets('a crash in the previous session offers the report once', (
    tester,
  ) async {
    CrashLog.crashedLastSession = true;
    addTearDown(() => CrashLog.crashedLastSession = false);
    await pumpScreen(tester);
    expect(find.byKey(const Key('crash-notice-share')), findsOneWidget);

    await tester.tap(find.byKey(const Key('crash-notice-later')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('crash-notice-share')), findsNothing);
    expect(CrashLog.crashedLastSession, isFalse, reason: 'offered once');
    expect(controller.gesturesSuspended, isFalse);
  });

  testWidgets('settings pick one sign per action, and signs stay unique', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.byTooltip('Configuración'));
    await tester.pumpAndSettle();
    final capture = find.byKey(const Key('action-gesture-capture'));
    await tester.ensureVisible(capture);
    await tester.pumpAndSettle();

    // Capture moves from 👌 to ✋.
    await tester.tap(find.descendant(of: capture, matching: find.text('✋')));
    await tester.pumpAndSettle();
    expect(
      controller.gestureActions[HandGesture.openPalm],
      GestureAction.capture,
    );
    expect(controller.gestureActions[HandGesture.ok], GestureAction.none);

    // Giving ✋ to switch-camera steals it from capture: unique per action.
    final switcher = find.byKey(const Key('action-gesture-switchCamera'));
    await tester.ensureVisible(switcher);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: switcher, matching: find.text('✋')));
    await tester.pumpAndSettle();
    expect(
      controller.gestureActions[HandGesture.openPalm],
      GestureAction.switchCamera,
    );
    expect(
      controller.gestureActions.values.where(
        (a) => a == GestureAction.capture,
      ),
      isEmpty,
      reason: 'capture was left without a sign',
    );

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await controller.handleGesture(HandGesture.ok);
    expect(controller.isRecording, isFalse);
  });

  group('teleprompter', () {
    Future<void> showScript(WidgetTester tester) async {
      await controller.setQuickScript('Hello there');
      await controller.setTeleprompterEnabled(true);
      await tester.pump();
    }

    testWidgets('shows over the camera in video mode with a script', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(find.byType(TeleprompterOverlay), findsNothing);

      await showScript(tester);
      expect(find.byType(TeleprompterOverlay), findsOneWidget);
      expect(find.text('Hello there'), findsOneWidget);
      // Over the whole preview; the reading line clears the fragment bar
      // and the torch, and the script's buttons sit on the right edge.
      final screen = tester.getRect(find.byType(Scaffold));
      final panel = tester.getRect(find.byKey(const Key('teleprompter-panel')));
      expect(panel.size, screen.size);
      final line = tester.getRect(
        find.byKey(const Key('teleprompter-reading-line')),
      );
      final torch = tester.getRect(find.byKey(const Key('torch')));
      expect(line.top, greaterThan(torch.bottom));
      expect(line.top, lessThan(screen.height / 4));
      final play = tester.getRect(find.byKey(const Key('teleprompter-play')));
      expect(play.right, greaterThan(screen.right - 64));

      // Recording starts the scroll; stopping pauses it.
      await controller.startSegment();
      await tester.pump();
      expect(controller.teleprompterPlaying, isTrue);
      await controller.stopSegment();
      await tester.pump();
      expect(controller.teleprompterPlaying, isFalse);
    });

    testWidgets('hidden in photo mode', (tester) async {
      await pumpScreen(tester);
      await showScript(tester);
      await tester.tap(find.byKey(const Key('mode-photo')));
      await tester.pumpAndSettle();
      expect(find.byType(TeleprompterOverlay), findsNothing);

      await tester.tap(find.byKey(const Key('mode-video')));
      await tester.pumpAndSettle();
      expect(find.byType(TeleprompterOverlay), findsOneWidget);
    });

    testWidgets('the settings row opens the picker, in video mode only', (
      tester,
    ) async {
      await pumpScreen(tester);
      await tester.tap(find.byKey(const Key('settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-teleprompter')));
      await tester.pumpAndSettle();
      expect(find.text('Resolución del video'), findsNothing);
      expect(find.byKey(const Key('teleprompter-quick')), findsOneWidget);
      expect(find.text('Temporal — se borra al cerrar la app'), findsOneWidget);
      expect(controller.gesturesSuspended, isTrue, reason: 'while open');

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(controller.gesturesSuspended, isFalse);

      await tester.tap(find.byKey(const Key('mode-photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('open-teleprompter')), findsNothing);
    });

    testWidgets('the panel opens the picker too', (tester) async {
      await pumpScreen(tester);
      await showScript(tester);
      await tester.tap(find.byKey(const Key('teleprompter-scripts')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('teleprompter-quick')), findsOneWidget);
    });

    testWidgets('the hide button turns it off, even while recording', (
      tester,
    ) async {
      await pumpScreen(tester);
      await showScript(tester);
      await controller.startSegment();
      await tester.pump();
      expect(controller.isRecording, isTrue);

      await tester.tap(find.byKey(const Key('teleprompter-hide')));
      await tester.pump();
      expect(controller.teleprompterEnabled, isFalse);
      expect(find.byType(TeleprompterOverlay), findsNothing);
      expect(controller.isRecording, isTrue, reason: 'recording untouched');
      await controller.stopSegment();
      await tester.pump();
    });
  });
}
