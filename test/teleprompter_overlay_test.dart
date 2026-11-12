import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/teleprompter/teleprompter_overlay.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  late MemorySettingsStore settings;
  late RecorderController controller;
  late Directory scriptsDir;

  /// Long enough to scroll for a while at any size.
  final script = List.generate(
    80,
    (i) => 'Line number $i of the script.',
  ).join('\n');

  setUp(() async {
    settings = MemorySettingsStore();
    scriptsDir = Directory.systemTemp.createTempSync('teleprompter_overlay');
    controller = RecorderController(
      camera: FakeBgCamera(),
      settings: settings,
      photosDirProvider: () async => scriptsDir,
      scriptsDirProvider: () async => scriptsDir,
    );
    await controller.initialize();
    await controller.setTeleprompterEnabled(true);
    await controller.setQuickScript(script);
  });

  tearDown(() {
    controller.dispose();
    if (scriptsDir.existsSync()) scriptsDir.deleteSync(recursive: true);
  });

  Future<void> pumpOverlay(WidgetTester tester, {VoidCallback? onScripts}) =>
      tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.topCenter,
              child: TeleprompterOverlay(
                controller: controller,
                onOpenScripts: onScripts,
              ),
            ),
          ),
        ),
      );

  double offset(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byKey(const Key('teleprompter-scroll')),
          matching: find.byType(Scrollable),
        ),
      )
      .position
      .pixels;

  Future<void> run(WidgetTester tester, Duration total) async {
    const step = Duration(milliseconds: 50);
    for (var t = Duration.zero; t < total; t += step) {
      await tester.pump(step);
    }
  }

  testWidgets('scrolls at the set speed while playing, stops on pause', (
    tester,
  ) async {
    await pumpOverlay(tester);
    await run(tester, const Duration(milliseconds: 500));
    expect(offset(tester), 0, reason: 'not playing yet');

    controller.toggleTeleprompterPlaying();
    await tester.pump();
    await run(tester, const Duration(seconds: 1));
    expect(offset(tester), closeTo(40, 3), reason: '40 px/s by default');

    await tester.tap(find.byKey(const Key('teleprompter-play')));
    expect(controller.teleprompterPlaying, isFalse);
    await tester.pump();
    final paused = offset(tester);
    await run(tester, const Duration(seconds: 1));
    expect(offset(tester), paused);

    await tester.tap(find.byKey(const Key('teleprompter-restart')));
    await tester.pump();
    expect(offset(tester), 0);
  });

  testWidgets('dragging holds the scroll, which resumes after a moment', (
    tester,
  ) async {
    await pumpOverlay(tester);
    controller.toggleTeleprompterPlaying();
    await tester.pump();
    await run(tester, const Duration(milliseconds: 500));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('teleprompter-scroll'))),
    );
    await gesture.moveBy(const Offset(0, -30));
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump();
    final held = offset(tester);
    await run(tester, const Duration(milliseconds: 500));
    expect(offset(tester), held, reason: 'the finger rules while down');

    await gesture.up();
    await tester.pump();
    final released = offset(tester);
    await run(tester, const Duration(milliseconds: 600));
    expect(offset(tester), released, reason: 'grace period');

    await run(tester, const Duration(seconds: 1));
    expect(offset(tester), greaterThan(released + 10), reason: 'resumed');
    expect(controller.teleprompterPlaying, isTrue);

    controller.toggleTeleprompterPlaying();
    await tester.pump();
  });

  testWidgets('a drag that ends after pausing does not resume', (tester) async {
    await pumpOverlay(tester);
    controller.toggleTeleprompterPlaying();
    await tester.pump();
    await tester.drag(
      find.byKey(const Key('teleprompter-scroll')),
      const Offset(0, -80),
    );
    controller.toggleTeleprompterPlaying();
    await tester.pumpAndSettle();
    final stopped = offset(tester);
    await run(tester, const Duration(seconds: 2));
    expect(offset(tester), stopped);
  });

  testWidgets('the text uses the chosen size', (tester) async {
    await pumpOverlay(tester);
    Text text() =>
        tester.widget<Text>(find.byKey(const Key('teleprompter-text')));
    expect(text().style?.fontSize, 22);
    expect(text().data, script);

    await controller.setTeleprompterFontSize(30);
    await tester.pump();
    expect(text().style?.fontSize, 30);
  });

  testWidgets('sliders change speed and size, saved on release', (
    tester,
  ) async {
    await pumpOverlay(tester);
    expect(find.byKey(const Key('teleprompter-speed')), findsNothing);
    await tester.tap(find.byKey(const Key('teleprompter-tune')));
    await tester.pump();

    await tester.drag(
      find.byKey(const Key('teleprompter-speed')),
      const Offset(60, 0),
    );
    await tester.pump();
    expect(controller.teleprompterSpeed, greaterThan(40));
    expect(
      settings.values[RecorderController.teleprompterSpeedKey],
      controller.teleprompterSpeed.toString(),
    );

    await tester.drag(
      find.byKey(const Key('teleprompter-font')),
      const Offset(-400, 0),
    );
    await tester.pump();
    expect(controller.teleprompterFontSize, 14);
    expect(settings.values[RecorderController.teleprompterFontSizeKey], '14.0');
  });

  testWidgets('the scripts button opens the picker', (tester) async {
    var opened = 0;
    await pumpOverlay(tester, onScripts: () => opened++);
    await tester.tap(find.byKey(const Key('teleprompter-scripts')));
    expect(opened, 1);
  });
}
