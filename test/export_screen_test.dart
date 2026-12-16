import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/export/export_screen.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/l10n/app_localizations.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'recorder_controller_test.dart';

/// Camera fake that records speed and subtitle renders.
class SpeedCamera extends FakeBgCamera {
  int speedCalls = 0;
  final speedsAsked = <double>[];
  final burnt = <List<Caption>>[];
  List<Caption> transcript = const [];

  @override
  Future<bool> subtitlesSupported() async => true;

  @override
  Future<List<Caption>> transcribe(
    String path, {
    required String localeId,
  }) async => transcript;

  @override
  Future<String> changeSpeed(String path, double speed) async {
    speedCalls++;
    speedsAsked.add(speed);
    return '/fake/fast_$speed.mp4';
  }

  @override
  Future<String> burnSubtitles(String path, List<Caption> captions) async {
    burnt.add(captions);
    return '/fake/burned.mp4';
  }
}

/// In-memory video player: enough for ExportScreen's preview.
class FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  final speeds = <double>[];

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource dataSource) async => 1;

  @override
  Future<void> dispose(int textureId) async {}

  @override
  Stream<VideoEvent> videoEventsFor(int textureId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 2),
      size: const Size(720, 1280),
    ),
  );

  @override
  Future<void> setLooping(int textureId, bool looping) async {}

  @override
  Future<void> play(int textureId) async {}

  @override
  Future<void> pause(int textureId) async {}

  @override
  Future<void> setVolume(int textureId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int textureId, double speed) async =>
      speeds.add(speed);

  @override
  Future<void> seekTo(int textureId, Duration position) async {}

  @override
  Future<Duration> getPosition(int textureId) async => Duration.zero;

  @override
  Widget buildView(int textureId) => Container(color: Colors.black);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SpeedCamera camera;
  late FakeVideoPlayerPlatform player;
  final saved = <String>[];

  setUp(() {
    camera = SpeedCamera();
    player = FakeVideoPlayerPlatform();
    VideoPlayerPlatform.instance = player;
    saved.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('gal'), (call) async {
          if (call.method == 'putVideo') {
            saved.add((call.arguments as Map)['path'] as String);
          }
          return null;
        });
  });

  Future<void> pumpExport(WidgetTester tester) async {
    final controller = RecorderController(
      camera: camera,
      settings: MemorySettingsStore(),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ExportScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.download));
    await tester.pumpAndSettle();
  }

  Future<void> setSpeed(WidgetTester tester, double speed) async {
    final slider = tester.widget<Slider>(
      find.byKey(const Key('speed-slider')),
    );
    slider.onChanged!(speed);
    await tester.pump();
  }

  testWidgets('the speed slider previews the speed without rendering', (
    tester,
  ) async {
    await pumpExport(tester);

    expect(find.byKey(const Key('speed-slider')), findsOneWidget);
    await setSpeed(tester, 1.5);

    // play() itself sets 1.0 first; the slider adds the new speed.
    expect(player.speeds.last, 1.5);
    expect(camera.speedCalls, 0);
    expect(find.text('1.5×'), findsOneWidget);
  });

  testWidgets('saving at 1x does not re-render', (tester) async {
    await pumpExport(tester);
    await save(tester);

    expect(camera.speedCalls, 0);
    expect(saved, ['/fake/out.mp4']);
  });

  testWidgets('saving at 1.5x renders once and reuses the copy', (
    tester,
  ) async {
    await pumpExport(tester);
    await setSpeed(tester, 1.5);
    await save(tester);

    expect(camera.speedsAsked, [1.5]);
    expect(saved, ['/fake/fast_1.5.mp4']);

    // Saving again (after a speed round-trip) reuses the rendered file.
    await setSpeed(tester, 1.0);
    await setSpeed(tester, 1.5);
    await save(tester);
    expect(camera.speedCalls, 1);
  });

  testWidgets('subtitle times are compressed to the chosen speed', (
    tester,
  ) async {
    camera.transcript = const [
      Caption(
        start: Duration(milliseconds: 1500),
        end: Duration(milliseconds: 3000),
        text: 'hola',
      ),
    ];
    await pumpExport(tester);
    await tester.tap(find.byIcon(Icons.closed_caption_outlined).first);
    await tester.pumpAndSettle();
    await setSpeed(tester, 1.5);
    await save(tester);

    expect(camera.burnt.single.single.start.inMilliseconds, 1000);
    expect(camera.burnt.single.single.end.inMilliseconds, 2000);
    expect(saved, ['/fake/burned.mp4']);
  });
}
