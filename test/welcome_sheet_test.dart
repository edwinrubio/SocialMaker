import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/onboarding/welcome_sheet.dart';
import 'package:social_maker/features/recorder/record_button.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/recorder/recorder_screen.dart';
import 'package:social_maker/features/recorder/shutter_button.dart';
import 'package:social_maker/features/settings/settings_sheet.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  Widget app(Widget home) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  group('welcome sheet', () {
    late WelcomeAction? action;
    late bool closed;

    Widget host({bool dualSupported = true}) => app(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                action = await showWelcomeSheet(
                  context,
                  dualSupported: dualSupported,
                );
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    setUp(() {
      action = null;
      closed = false;
    });

    Future<void> open(WidgetTester tester, {bool dualSupported = true}) async {
      await tester.pumpWidget(host(dualSupported: dualSupported));
      await tester.tap(find.text('open'));
      await settle(tester);
    }

    Future<void> toLastStep(WidgetTester tester) async {
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('welcome-next')));
        await settle(tester);
      }
    }

    testWidgets('walks the three steps and closes with "just record"', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Record in fragments'), findsOneWidget);
      await toLastStep(tester);
      expect(find.text('What do you want to make?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('welcome-next')));
      await settle(tester);
      expect(closed, isTrue);
      expect(action, isNull);
    });

    testWidgets('a quick-start card resolves to its mode', (tester) async {
      await open(tester);
      await toLastStep(tester);
      await tester.tap(find.byKey(const Key('quick-teleprompter')));
      await settle(tester);
      expect(action, WelcomeAction.teleprompter);
    });

    testWidgets('hides the dual card when the device cannot', (tester) async {
      await open(tester, dualSupported: false);
      await toLastStep(tester);
      expect(find.byKey(const Key('quick-reaction')), findsOneWidget);
      expect(find.byKey(const Key('quick-dual')), findsNothing);
    });
  });

  group('first run', () {
    late FakeBgCamera camera;
    late MemorySettingsStore settings;
    late Directory photosDir;
    late Directory scriptsDir;

    setUp(() {
      camera = FakeBgCamera();
      settings = MemorySettingsStore();
      photosDir = Directory.systemTemp.createTempSync('welcome_photos');
      scriptsDir = Directory.systemTemp.createTempSync('welcome_scripts');
    });

    tearDown(() {
      if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
      if (scriptsDir.existsSync()) scriptsDir.deleteSync(recursive: true);
    });

    RecorderController controller() => RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
      scriptsDirProvider: () async => scriptsDir,
    );

    Future<void> pumpScreen(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1320, 2868);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      // The screen disposes the controller it was given.
      await tester.pumpWidget(app(RecorderScreen(controller: controller())));
      await settle(tester);
    }

    testWidgets('after the guide, the tour walks the real controls', (
      tester,
    ) async {
      await pumpScreen(tester);
      // Dismiss the welcome sheet without picking a mode.
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.byKey(const Key('feature-tour')), findsOneWidget);
      expect(settings.values['tour-seen'], '1');

      // Step 1: record a fragment with the real button (tap starts, tap
      // stops).
      await tester.tap(find.byType(RecordButton));
      await settle(tester);
      await tester.tap(find.byType(RecordButton));
      await settle(tester);

      // Step 2: delete it with the thumbnail's X.
      await tester.tap(find.byKey(const ValueKey('delete-segment-1')));
      await settle(tester);

      // Step 3: switch to photo mode.
      await tester.tap(find.byKey(const Key('mode-photo')));
      await settle(tester);

      // Step 4: take a photo with the shutter.
      await tester.tap(find.byType(ShutterButton));
      await settle(tester);

      // Steps 5 and 6 are informational.
      await tester.tap(find.byKey(const Key('tour-next')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('tour-next')));
      await settle(tester);
      expect(find.byKey(const Key('feature-tour')), findsNothing);

      // Relaunch: no tour again.
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester);
      expect(find.byKey(const Key('feature-tour')), findsNothing);
    });

    testWidgets('the tour can be skipped', (tester) async {
      await pumpScreen(tester);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.byKey(const Key('feature-tour')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tour-skip')));
      await settle(tester);
      expect(find.byKey(const Key('feature-tour')), findsNothing);
    });

    testWidgets('shows the guide once and never again', (tester) async {
      await pumpScreen(tester);
      expect(find.byKey(const Key('welcome-next')), findsOneWidget);
      expect(settings.values['welcome-seen'], '1');
      // Dismiss it, relaunch: no guide.
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester);
      expect(find.byKey(const Key('welcome-next')), findsNothing);
    });
  });

  testWidgets('the settings row reopens the guide', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showSettingsSheet(
                  context,
                  current: (
                    resolution: VideoResolution.p1080,
                    frameRate: VideoFrameRate.fps30,
                  ),
                  onSettings: (value) async => value,
                  supportedResolutions: VideoResolution.values,
                  frameRatesFor: (_) => VideoFrameRate.values,
                  fragmentCount: 0,
                  onOpenGuide: () => opened = true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    final row = find.byKey(const Key('open-guide'));
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await settle(tester);
    expect(opened, isTrue);
  });
}
