import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/teleprompter/teleprompter_screen.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  late MemorySettingsStore settings;
  late FakeBgCamera camera;
  late RecorderController controller;
  late Directory scriptsDir;

  setUp(() async {
    settings = MemorySettingsStore()
      ..values[RecorderController.voiceFollowKey] = 'false';
    scriptsDir = Directory.systemTemp.createTempSync('teleprompter_screen');
    camera = FakeBgCamera();
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => scriptsDir,
      scriptsDirProvider: () async => scriptsDir,
    );
    await controller.initialize();
    await controller.setTeleprompterEnabled(true);
    await controller.setQuickScript('One line.\nAnother line.');
  });

  tearDown(() {
    controller.dispose();
    if (scriptsDir.existsSync()) scriptsDir.deleteSync(recursive: true);
  });

  Future<void> pumpScreen(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: TeleprompterScreen(controller: controller),
    ),
  );

  /// Orientation requests sent through the platform channel.
  List<List<String>> watchOrientations(WidgetTester tester) {
    final calls = <List<String>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          calls.add((call.arguments as List).cast<String>());
        }
        return null;
      },
    );
    return calls;
  }

  testWidgets('shows the script without the camera and marks the mode', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(controller.prompterScreenActive, isTrue);
    expect(controller.teleprompterVisible, isTrue);
    expect(find.textContaining('One line.'), findsOneWidget);
    // Hiding would leave a blank screen; the close button leaves instead.
    expect(find.byKey(const Key('teleprompter-hide')), findsNothing);
    expect(find.byKey(const Key('prompter-close')), findsOneWidget);

    // Photo mode would normally hide the prompter; the screen mode doesn't.
    await controller.setCaptureMode(CaptureMode.photo);
    await tester.pump();
    expect(controller.teleprompterVisible, isTrue);
    await controller.setCaptureMode(CaptureMode.video);
  });

  testWidgets('unlocks landscape while up and restores portrait on close', (
    tester,
  ) async {
    final orientations = watchOrientations(tester);
    await pumpScreen(tester);
    expect(
      orientations.last,
      containsAll([
        'DeviceOrientation.portraitUp',
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]),
    );
    await tester.pumpWidget(const SizedBox());
    expect(orientations.last, ['DeviceOrientation.portraitUp']);
    expect(controller.prompterScreenActive, isFalse);
  });

  testWidgets('the theme toggles and is remembered', (tester) async {
    await pumpScreen(tester);
    expect(controller.prompterDarkTheme, isTrue);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      Colors.black,
    );

    await tester.tap(find.byKey(const Key('prompter-theme')));
    await tester.pump();
    expect(controller.prompterDarkTheme, isFalse);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      Colors.white,
    );
    expect(settings.values[RecorderController.prompterThemeKey], 'light');
  });

  test('the frame tap turns on over the camera and off in screen mode', () async {
    // The prompter over the camera wants frames for the contrast probe.
    expect(camera.previewFramesCalls.last, isTrue);
    controller.setPrompterScreenActive(true);
    await Future<void>.delayed(Duration.zero);
    expect(camera.previewFramesCalls.last, isFalse);
    controller.setPrompterScreenActive(false);
    await Future<void>.delayed(Duration.zero);
    expect(camera.previewFramesCalls.last, isTrue);
  });

  test('voice follow still runs with the camera suspended', () async {
    await controller.suspendCamera();
    controller.setPrompterScreenActive(true);
    await controller.toggleVoiceFollow();
    controller.toggleTeleprompterPlaying();
    await Future<void>.delayed(Duration.zero);
    expect(camera.voiceFollowCalls, isNotEmpty);
    expect(camera.voiceFollowCalls.last.$1, isTrue);
  });

  test('suspending the camera keeps segments; resuming keeps them too', () async {
    expect(camera.clearLeftoversCalls, [true]);
    await controller.startSegment();
    await controller.stopSegment();
    expect(controller.segments, hasLength(1));

    await controller.suspendCamera();
    expect(controller.preview, isNull);
    expect(camera.disposeCount, 1);
    expect(controller.segments, hasLength(1), reason: 'segments survive');

    await controller.resumeCamera();
    expect(controller.preview, isNotNull);
    expect(camera.clearLeftoversCalls, [true, false]);
    expect(controller.segments, hasLength(1));
  });
}
