import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/teleprompter/teleprompter_overlay.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  late MemorySettingsStore settings;
  late FakeBgCamera camera;
  late RecorderController controller;
  late Directory scriptsDir;

  /// Long enough to scroll for a while at any size.
  final script = List.generate(
    80,
    (i) => 'Line number $i of the script.',
  ).join('\n');

  setUp(() async {
    // The timed scroll unless a test turns voice follow on.
    settings = MemorySettingsStore()
      ..values[RecorderController.voiceFollowKey] = 'false';
    scriptsDir = Directory.systemTemp.createTempSync('teleprompter_overlay');
    camera = FakeBgCamera();
    controller = RecorderController(
      camera: camera,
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
            body: TeleprompterOverlay(
              controller: controller,
              onOpenScripts: onScripts,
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

  testWidgets('the hide button turns the teleprompter off', (tester) async {
    await pumpOverlay(tester);
    expect(controller.teleprompterVisible, isTrue);
    await tester.tap(find.byKey(const Key('teleprompter-hide')));
    await tester.pump();
    expect(controller.teleprompterEnabled, isFalse);
    expect(controller.teleprompterVisible, isFalse);
    expect(settings.values[RecorderController.teleprompterEnabledKey], 'false');
  });

  testWidgets('covers the whole area: no box, a reading line, side buttons', (
    tester,
  ) async {
    await pumpOverlay(tester);
    final screen = tester.getRect(find.byType(Scaffold));
    expect(tester.getRect(find.byKey(const Key('teleprompter-panel'))), screen);
    expect(
      find.descendant(
        of: find.byType(TeleprompterOverlay),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration != null,
        ),
      ),
      findsNothing,
    );

    final line = tester.getRect(
      find.byKey(const Key('teleprompter-reading-line')),
    );
    expect(line.height, 2);
    expect(
      line.top,
      closeTo(TeleprompterOverlay.readingLineTop(screen.height) - 4, 0.5),
    );
    expect(line.right, screen.right - TeleprompterOverlay.textRight);

    // The text starts on the line, clear of the buttons.
    final text = tester.getRect(find.byKey(const Key('teleprompter-text')));
    expect(text.top, closeTo(line.bottom + 2, 0.5));
    expect(text.right, lessThanOrEqualTo(line.right));
    final style = tester
        .widget<Text>(find.byKey(const Key('teleprompter-text')))
        .style!;
    expect(style.color, Colors.white);
    expect(style.fontWeight, FontWeight.w700);
    expect(style.shadows, isNotEmpty);

    // One column on the right edge, centered vertically.
    final keys = [
      'teleprompter-play',
      'teleprompter-restart',
      'teleprompter-voice',
      'teleprompter-tune',
      'teleprompter-scripts',
      'teleprompter-hide',
    ];
    final rects = [for (final k in keys) tester.getRect(find.byKey(Key(k)))];
    for (var i = 0; i < rects.length; i++) {
      expect(rects[i].center.dx, closeTo(rects[0].center.dx, 0.5));
      expect(rects[i].right, greaterThan(screen.right - 64));
      if (i > 0) expect(rects[i].top, greaterThan(rects[i - 1].top));
    }
    final middle = (rects.first.top + rects.last.bottom) / 2;
    expect(middle, closeTo(screen.center.dy, 1));
  });

  testWidgets('the sliders float next to the column, mid-screen', (
    tester,
  ) async {
    await pumpOverlay(tester);
    await tester.tap(find.byKey(const Key('teleprompter-tune')));
    await tester.pump();
    final speed = tester.getRect(find.byKey(const Key('teleprompter-speed')));
    final column = tester.getRect(find.byKey(const Key('teleprompter-tune')));
    final screen = tester.getRect(find.byType(Scaffold));
    expect(speed.right, lessThanOrEqualTo(column.left));
    expect(speed.top, greaterThan(screen.height / 4));
    expect(speed.bottom, lessThan(screen.height * 3 / 4));
  });

  group('voice follow', () {
    setUp(() async {
      await controller.toggleVoiceFollow();
      expect(controller.voiceFollowPreferred, isTrue);
    });

    Future<void> play(WidgetTester tester) async {
      controller.toggleTeleprompterPlaying();
      await tester.pump();
      await tester.pump();
      expect(controller.speechCharIndex, isNotNull);
    }

    /// The scroll offset that puts the line of [charIndex] on the reading
    /// line, laid out like the overlay does.
    double targetFor(WidgetTester tester, int charIndex) {
      final text = tester.widget<Text>(
        find.byKey(const Key('teleprompter-text')),
      );
      final width = tester
          .getSize(find.byKey(const Key('teleprompter-text')))
          .width;
      final painter = TextPainter(
        text: TextSpan(
          text: text.data,
          style: DefaultTextStyle.of(
            tester.element(find.byKey(const Key('teleprompter-text'))),
          ).style.merge(text.style),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width);
      double caretY(int i) =>
          painter.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dy;
      final y = caretY(charIndex) - caretY(0);
      painter.dispose();
      return y;
    }

    testWidgets('the mic button toggles it', (tester) async {
      await pumpOverlay(tester);
      final voice = find.byKey(const Key('teleprompter-voice'));
      expect(tester.widget<IconButton>(voice).isSelected, isTrue);
      await tester.tap(voice);
      await tester.pump();
      expect(controller.voiceFollowPreferred, isFalse);
      expect(tester.widget<IconButton>(voice).isSelected, isFalse);
    });

    testWidgets('the text chases the spoken words, not the clock', (
      tester,
    ) async {
      await pumpOverlay(tester);
      await play(tester);
      await run(tester, const Duration(seconds: 1));
      expect(offset(tester), 0, reason: 'nothing said yet');

      final words =
          'Line number 0 of the script. Line number 1 of the script. '
                  'Line number 2 of the script. Line number 3'
              .split(' ');
      camera.speech.add(SpeechUpdate(words: words));
      await tester.pump();
      final index = controller.speechCharIndex!;
      // The last word ("3") may still change, so it is not read yet.
      expect(index, script.indexOf('3 of the script.\nLine number 4'));
      final target = targetFor(tester, index);
      expect(target, greaterThan(50));

      await run(tester, const Duration(milliseconds: 200));
      final partway = offset(tester);
      expect(partway, greaterThan(0));
      expect(partway, lessThan(target));
      await run(tester, const Duration(seconds: 2));
      expect(offset(tester), closeTo(target, 1));

      controller.toggleTeleprompterPlaying();
      await tester.pump();
    });

    testWidgets('restart and drags tell voice follow where the reader is', (
      tester,
    ) async {
      await pumpOverlay(tester);
      await play(tester);
      await tester.drag(
        find.byKey(const Key('teleprompter-scroll')),
        const Offset(0, -300),
      );
      await tester.pump();
      expect(controller.speechCharIndex, greaterThan(0));
      final dragged = offset(tester);
      await run(tester, const Duration(seconds: 3));
      expect(
        offset(tester),
        closeTo(dragged, 40),
        reason: 'stays near where it was left, within a line',
      );

      await tester.tap(find.byKey(const Key('teleprompter-restart')));
      await tester.pump();
      expect(controller.speechCharIndex, 0);
      expect(offset(tester), 0);

      controller.toggleTeleprompterPlaying();
      await tester.pump();
    });

    testWidgets('unavailable: no mic button, timed scroll', (tester) async {
      camera.voiceFollowError = PlatformException(code: 'speech_unsupported');
      await pumpOverlay(tester);
      controller.toggleTeleprompterPlaying();
      await tester.pump();
      await tester.pump();
      expect(controller.voiceFollowAvailable, isFalse);
      expect(find.byKey(const Key('teleprompter-voice')), findsNothing);
      final start = offset(tester);
      await run(tester, const Duration(seconds: 1));
      expect(offset(tester) - start, closeTo(40, 3));

      controller.toggleTeleprompterPlaying();
      await tester.pump();
    });
  });
}
