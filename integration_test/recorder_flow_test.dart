// Drives the real app on a simulator/device: records fragments by holding the
// button, selects and deletes one, applies a photo background and merges.
//
// On the iOS Simulator the camera is fed from ~/Library/Caches/SocialMaker/
// fake_camera.mp4 on the Mac; the background photo is bg_test.jpg in the same
// folder (or in the app's Documents on a device).
//
//   flutter test integration_test/recorder_flow_test.dart -d <device>
//
// Each step prints "STEP <name>" and pauses so screenshots can be taken.
import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:social_maker/features/recorder/record_button.dart';
import 'package:social_maker/features/recorder/shutter_button.dart';
import 'package:social_maker/features/subtitles/caption_grouper.dart';
import 'package:social_maker/main.dart';
import 'package:video_player/video_player.dart' hide Caption;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> wait(WidgetTester tester, Duration duration) async {
    final end = DateTime.now().add(duration);
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> step(WidgetTester tester, String name) async {
    // ignore: avoid_print
    print('STEP $name');
    await wait(tester, const Duration(seconds: 4));
  }

  /// Holds the record button; with [slideUp], drags the finger up halfway
  /// through (zoom).
  Future<void> hold(
    WidgetTester tester,
    Duration duration, {
    double slideUp = 0,
  }) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(RecordButton)),
    );
    await wait(tester, duration ~/ 2);
    if (slideUp > 0) await gesture.moveBy(Offset(0, -slideUp));
    await wait(tester, duration ~/ 2);
    await gesture.up();
    await wait(tester, const Duration(seconds: 2));
  }

  /// Taps to start recording and taps again after [duration] to stop.
  Future<void> tapRecord(WidgetTester tester, Duration duration) async {
    await tester.tap(find.byType(RecordButton));
    await wait(tester, duration);
    await tester.tap(find.byType(RecordButton));
    await wait(tester, const Duration(seconds: 2));
  }

  testWidgets('record, select and delete, background, merge', (tester) async {
    await tester.pumpWidget(const SocialMakerApp(locale: Locale('es')));
    await wait(tester, const Duration(seconds: 5));

    // A fresh install greets with the welcome guide; walk it to the end
    // ("Solo grabar" closes it) so the camera controls are reachable.
    if (find.byKey(const Key('welcome-next')).evaluate().isNotEmpty) {
      await step(tester, 'welcome');
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('welcome-next')));
        await wait(tester, const Duration(seconds: 1));
      }
    }
    await step(tester, 'preview');

    // On the simulator the app container lives under the Mac's home folder.
    final documents = (await getApplicationDocumentsDirectory()).path;
    final simulatorAt = documents.indexOf('/Library/Developer/CoreSimulator/');
    final folder = simulatorAt >= 0
        ? '${documents.substring(0, simulatorAt)}/Library/Caches/SocialMaker'
        : documents;
    final background = File('$folder/bg_test.jpg');
    if (background.existsSync()) {
      await BgCamera().setBackground(
        BackgroundType.image,
        path: background.path,
      );
      await step(tester, 'background');
    } else {
      // ignore: avoid_print
      print('SKIP background: no ${background.path}');
    }

    // Frame rate: 24 fps is offered everywhere we test (iOS sim, emulator).
    await tester.tap(find.byTooltip('Configuración'));
    await wait(tester, const Duration(seconds: 1));
    final fps24 = find.widgetWithText(ChoiceChip, '24 fps');
    // ignore: avoid_print
    print(
      'FPS chips: ${[for (final r in VideoFrameRate.values) '${r.fps}=${tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, r.label)).onSelected != null}']}',
    );
    if (tester.widget<ChoiceChip>(fps24).onSelected != null) {
      await tester.tap(fps24);
      await wait(tester, const Duration(seconds: 4));
      expect(tester.widget<ChoiceChip>(fps24).selected, isTrue);
    }
    await tester.tapAt(const Offset(10, 100)); // close the sheet
    await wait(tester, const Duration(seconds: 1));
    await step(tester, 'frame-rate');

    // Start over: record one fragment and delete them all.
    await tapRecord(tester, const Duration(milliseconds: 1500));
    expect(find.bySemanticsLabel(RegExp('^Fragmento 1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('delete-all-segments')));
    await wait(tester, const Duration(seconds: 1));
    await step(tester, 'delete-all-confirm');
    await tester.tap(find.text('Borrar todo'));
    await wait(tester, const Duration(seconds: 1));
    expect(find.bySemanticsLabel(RegExp('^Fragmento 1')), findsNothing);
    await step(tester, 'deleted-all');

    await hold(tester, const Duration(milliseconds: 2500));
    await tapRecord(tester, const Duration(milliseconds: 1500));
    await hold(tester, const Duration(seconds: 3), slideUp: 250);
    expect(find.bySemanticsLabel(RegExp('^Fragmento 3')), findsOneWidget);
    await step(tester, 'three-fragments');

    await tester.tap(find.bySemanticsLabel(RegExp('^Fragmento 2')));
    await wait(tester, const Duration(seconds: 1));
    expect(find.text('Borrar'), findsOneWidget);
    await step(tester, 'viewer-2');

    // Pause (so it doesn't loop back to 0), then drag the scrubber.
    await tester.tap(find.byKey(const Key('segment-viewer-video')));
    await wait(tester, const Duration(milliseconds: 500));
    final scrubber = find.byKey(const Key('segment-scrubber'));
    await tester.drag(scrubber, const Offset(60, 0));
    await wait(tester, const Duration(seconds: 1));
    final slider = tester.widget<Slider>(scrubber);
    expect(slider.value, greaterThan(0), reason: 'scrubbing did not seek');
    await step(tester, 'scrubbed-2');

    await tester.tap(find.text('Borrar'));
    await wait(tester, const Duration(seconds: 1));
    expect(find.bySemanticsLabel(RegExp('^Fragmento 3')), findsNothing);
    await step(tester, 'deleted-2');

    // Trim the start of fragment 1.
    String header() => tester
        .widget<Text>(find.textContaining(RegExp(r'^Fragmento 1 · ')))
        .data!;
    double seconds(String text) =>
        double.parse(RegExp(r'([\d.]+) s$').firstMatch(text)!.group(1)!);
    await tester.tap(find.bySemanticsLabel(RegExp('^Fragmento 1')));
    await wait(tester, const Duration(seconds: 1));
    final before = seconds(header());
    await tester.tap(find.text('Recortar'));
    await wait(tester, const Duration(seconds: 1));
    final trimmer = find.byKey(const Key('segment-trimmer'));
    final track = tester.getRect(trimmer);
    await tester.dragFrom(
      Offset(track.left + 24, track.center.dy),
      Offset(track.width * 0.3, 0),
    );
    await wait(tester, const Duration(seconds: 1));
    await step(tester, 'trimming-1');
    await tester.tap(find.text('Aplicar'));
    await wait(tester, const Duration(seconds: 2));
    final after = seconds(header());
    expect(after, lessThan(before - 0.3), reason: 'trim did not apply');
    await step(tester, 'trimmed-1');
    await tester.tap(find.text('Conservar'));
    await wait(tester, const Duration(seconds: 1));

    // Switch cameras in the middle of a fragment.
    await tester.tap(find.byType(RecordButton));
    await wait(tester, const Duration(milliseconds: 1500));
    await tester.tap(find.byIcon(Icons.cameraswitch_outlined));
    await wait(tester, const Duration(milliseconds: 1500));
    await tester.tap(find.byType(RecordButton));
    await wait(tester, const Duration(seconds: 2));
    expect(find.bySemanticsLabel(RegExp('^Fragmento 3')), findsOneWidget);
    await step(tester, 'switched-while-recording');

    if (await BgCamera().dualCameraSupported()) {
      await tester.tap(find.text('2 cámaras'));
      await wait(tester, const Duration(seconds: 2));
      expect(find.byKey(const Key('pip-window')), findsOneWidget);
      await step(tester, 'dual');

      final before = tester.getTopLeft(find.byKey(const Key('pip-window')));
      await tester.drag(
        find.byKey(const Key('pip-window')),
        const Offset(-150, -150),
      );
      await wait(tester, const Duration(seconds: 1));
      final after = tester.getTopLeft(find.byKey(const Key('pip-window')));
      expect(after.dx, lessThan(before.dx - 50), reason: 'window did not move');
      expect(after.dy, lessThan(before.dy - 50), reason: 'window did not move');
      await step(tester, 'dual-moved');

      // Swap the cameras in the middle of a fragment.
      await tester.tap(find.byType(RecordButton));
      await wait(tester, const Duration(milliseconds: 1500));
      await tester.tap(find.byIcon(Icons.cameraswitch_outlined));
      await wait(tester, const Duration(milliseconds: 1500));
      await tester.tap(find.byType(RecordButton));
      await wait(tester, const Duration(seconds: 2));
      expect(find.bySemanticsLabel(RegExp('^Fragmento 4')), findsOneWidget);
      await step(tester, 'dual-recorded');

      // The blur follows the front camera, whichever one fills the frame.
      // (The simulator's scene has no person, so the front one blurs whole.)
      await BgCamera().setBackground(BackgroundType.blur, blurStrength: 1);
      await wait(tester, const Duration(seconds: 1));
      await step(tester, 'dual-blur');
      await tester.tap(find.byKey(const Key('pip-window')));
      await wait(tester, const Duration(seconds: 1));
      await step(tester, 'dual-blur-swapped');
      await BgCamera().setBackground(BackgroundType.none);
    }

    // A photo of the composited frame; the fragments stay for the export.
    await tester.tap(find.byKey(const Key('mode-photo')));
    await wait(tester, const Duration(seconds: 1));
    await tester.tap(find.byType(ShutterButton));
    await wait(tester, const Duration(seconds: 3));
    expect(
      find.byKey(const Key('photo-preview')),
      findsOneWidget,
      reason: 'photo failed',
    );
    await step(tester, 'photo');
    await tester.tap(find.byKey(const Key('photo-close')));
    await wait(tester, const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('mode-video')));
    await wait(tester, const Duration(seconds: 1));
    expect(find.bySemanticsLabel(RegExp('^Fragmento 1')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.check_circle));
    await wait(tester, const Duration(seconds: 8));
    expect(find.text('Tu video'), findsOneWidget);
    expect(find.byType(VideoPlayer), findsOneWidget, reason: 'export failed');
    await step(tester, 'exported');

    final camera = BgCamera();
    if (!await camera.subtitlesSupported()) return;

    final merged =
        Directory.systemTemp
            .listSync()
            .whereType<File>()
            .where((f) => f.path.contains('socialmaker_'))
            .toList()
          ..sort(
            (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
          );

    List<Caption> captions;
    if (simulatorAt >= 0) {
      // The Simulator has no SpeechTranscriber model and the fallback asks
      // for a permission no tool can grant there; burn known captions.
      captions = const [
        Caption(
          start: Duration.zero,
          end: Duration(milliseconds: 1800),
          text: 'Hola a todos',
        ),
        Caption(
          start: Duration(milliseconds: 1800),
          end: Duration(milliseconds: 4000),
          text: 'bienvenidos a mi canal',
        ),
      ];
    } else {
      await tester.tap(find.byKey(const Key('subtitles-language')));
      await wait(tester, const Duration(seconds: 1));
      await tester.tap(find.text('Español').last);
      await wait(tester, const Duration(seconds: 1));
      await tester.tap(find.text('Generar subtítulos con IA'));
      for (
        var i = 0;
        i < 120 && find.text('Subtítulos en el video').evaluate().isEmpty;
        i++
      ) {
        await wait(tester, const Duration(seconds: 1));
      }
      expect(
        find.text('Subtítulos en el video'),
        findsOneWidget,
        reason: 'no captions',
      );
      await step(tester, 'captions');
      captions = groupWords(
        await camera.transcribe(merged.first.path, localeId: 'es-MX'),
      );
    }
    // ignore: avoid_print
    print(
      'CAPTIONS ${[for (final c in captions) '${c.start.inMilliseconds}-${c.end.inMilliseconds} ${c.text}']}',
    );
    final burned = await camera.burnSubtitles(merged.first.path, captions);
    // ignore: avoid_print
    print('BURNED $burned');
    expect(File(burned).existsSync(), isTrue);
    // The app (and its tmp) is removed after the run; keep a copy to inspect.
    if (simulatorAt >= 0) {
      File(burned).copySync('$folder/burned_test.mp4');
      merged.first.copySync('$folder/merged_test.mp4');
    }
  });
}
