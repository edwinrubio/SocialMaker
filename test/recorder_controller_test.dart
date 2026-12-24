import 'dart:async';
import 'dart:io';

import 'package:beauty_engine/beauty_engine.dart' show BeautyParams, Fx, Mk;
import 'package:bg_camera/bg_camera.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/beauty/photo_look.dart';
import 'package:social_maker/features/beauty/video_retouch.dart';
import 'package:social_maker/features/gestures/gesture_action.dart';
import 'package:social_maker/features/gestures/hand_gesture.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/settings/settings_store.dart';
import 'package:social_maker/features/teleprompter/script.dart';

class MemorySettingsStore implements SettingsStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class FakeLookProcessor extends PhotoLookProcessor {
  final applied = <(String, BeautyParams, Map<String, Color>)>[];
  Completer<bool>? gate;

  @override
  Future<bool> apply(
    String path,
    BeautyParams params, {
    Map<String, Color> colors = const {},
  }) async {
    applied.add((path, params, colors));
    return await (gate?.future ?? Future.value(true));
  }
}

class FakeVideoRetoucher extends VideoRetouchService {
  final retouched = <(String, BeautyParams)>[];
  Completer<String?>? gate;

  @override
  Future<String?> retouch(
    RecordedSegment segment,
    BeautyParams params, {
    Map<String, Color> colors = const {},
    void Function(double progress)? onProgress,
  }) async {
    retouched.add((segment.path, params));
    onProgress?.call(0.5);
    return await (gate?.future ?? Future.value(null));
  }
}

/// Records fragments whose duration is set by the test.
class FakeBgCamera implements BgCamera {
  bool grantPermissions = true;
  bool systemSettingsOpened = false;
  final logs = <String>[];

  @override
  Future<void> openAppSettings() async => systemSettingsOpened = true;

  @override
  Future<void> log(String message) async => logs.add(message);
  Duration nextDuration = const Duration(seconds: 2);
  bool failNextStop = false;
  List<String>? mergedPaths;
  List<RecordedSegment>? merged;
  List<VideoResolution> supported = const [
    VideoResolution.p720,
    VideoResolution.p1080,
  ];
  VideoResolution? initializedWith;
  final zooms = <double>[];
  final backgrounds = <BackgroundType>[];
  final backgroundPaths = <String?>[];
  bool failSetBackground = false;
  final blurStrengths = <double>[];

  /// (smoothing, brightness) per setBeauty call.
  final beauties = <(double, double)>[];
  int disposeCount = 0;
  int _count = 0;

  @override
  Future<List<VideoResolution>> supportedResolutions() async => supported;

  @override
  Future<void> setZoom(double fraction) async => zooms.add(fraction);

  @override
  Future<bool> subtitlesSupported() async => false;

  @override
  Future<ShareOutcome> shareToApp(String path, {required String app}) async =>
      ShareOutcome.notInstalled;

  @override
  Future<List<Caption>> transcribe(
    String path, {
    required String localeId,
  }) async => const [];

  @override
  Future<String> burnSubtitles(String path, List<Caption> captions) async =>
      path;

  @override
  Future<String> changeSpeed(String path, double speed) async => path;

  final reactions = <String?>[];
  Duration reactionDuration = const Duration(seconds: 5);
  final reactionUpdatesController =
      StreamController<ReactionUpdate>.broadcast();

  @override
  Future<Duration> changeReaction(String? path) async {
    reactions.add(path);
    return path == null ? Duration.zero : reactionDuration;
  }

  @override
  Stream<ReactionUpdate> reactionUpdates() =>
      reactionUpdatesController.stream;

  @override
  Future<bool> requestPermissions() async => grantPermissions;

  VideoFrameRate? initializedFrameRate;
  Map<VideoResolution, List<VideoFrameRate>> frameRates = {
    VideoResolution.p720: VideoFrameRate.values,
    VideoResolution.p1080: VideoFrameRate.values,
    VideoResolution.p2160: const [VideoFrameRate.fps24, VideoFrameRate.fps30],
  };

  @override
  Future<List<VideoFrameRate>> supportedFrameRates(
    VideoResolution resolution,
  ) async => frameRates[resolution] ?? const [];

  final clearLeftoversCalls = <bool>[];

  @override
  Future<CameraPreviewInfo> initialize({
    CameraLens lens = CameraLens.front,
    VideoResolution resolution = VideoResolution.p1080,
    VideoFrameRate frameRate = VideoFrameRate.fps30,
    bool clearLeftovers = true,
  }) async {
    initializedWith = resolution;
    initializedFrameRate = frameRate;
    clearLeftoversCalls.add(clearLeftovers);
    return CameraPreviewInfo(
      textureId: 1,
      width: resolution.width,
      height: resolution.height,
    );
  }

  bool failNextStart = false;

  @override
  Future<void> startSegment() async {
    if (failNextStart) {
      failNextStart = false;
      throw PlatformException(code: 'record_failed', message: 'no frame');
    }
  }

  int photosTaken = 0;
  bool failNextPhoto = false;

  /// Where photos are "written"; the paths are unique and increasing.
  String photosDir = '/fake';

  @override
  Future<CapturedPhoto> takePhoto() async {
    if (failNextPhoto) {
      failNextPhoto = false;
      throw PlatformException(code: 'photo_failed', message: 'no frame');
    }
    final n = photosTaken++;
    return CapturedPhoto(
      path: '$photosDir/photo_$n.jpg',
      thumbnailPath: '$photosDir/photo_${n}_thumb.jpg',
    );
  }

  final updatedPhotos = <String>[];

  @override
  Future<void> updatePhoto(String path, Uint8List png) async {
    updatedPhotos.add(path);
  }

  final detectedFaces = <Uint8List>[];

  @override
  Future<String> detectFaces(Uint8List imageBytes) async {
    detectedFaces.add(imageBytes);
    return '{"faces":[]}';
  }

  @override
  Future<RecordedSegment> stopSegment() async {
    if (failNextStop) {
      failNextStop = false;
      throw PlatformException(code: 'record_failed', message: 'too short');
    }
    return RecordedSegment(
      path: '/fake/segment_${_count++}.mp4',
      duration: nextDuration,
    );
  }

  String? mergedReactionPath;

  @override
  Future<String> mergeSegments(
    List<RecordedSegment> segments, {
    String? reactionPath,
  }) async {
    mergedReactionPath = reactionPath;
    return _merge(segments);
  }

  Future<String> _merge(List<RecordedSegment> segments) async {
    merged = segments;
    mergedPaths = [for (final s in segments) s.path];
    return '/fake/out.mp4';
  }

  @override
  Future<void> setBackground(
    BackgroundType type, {
    String? path,
    double blurStrength = 0.5,
  }) async {
    if (failSetBackground) {
      throw PlatformException(code: 'background', message: 'unreadable');
    }
    backgrounds.add(type);
    backgroundPaths.add(path);
    blurStrengths.add(blurStrength);
  }

  @override
  Future<void> setBeauty({double smoothing = 0, double brightness = 0}) async =>
      beauties.add((smoothing, brightness));

  int cameraSwitches = 0;

  @override
  Future<void> switchCamera() async {
    cameraSwitches++;
  }

  bool dualSupported = true;
  final dualCalls = <bool>[];
  final pipRects = <Rect>[];

  @override
  Future<bool> dualCameraSupported() async => dualSupported;

  List<VideoResolution> dualResolutions = const [
    VideoResolution.p720,
    VideoResolution.p1080,
  ];

  @override
  Future<List<VideoResolution>> dualCameraResolutions() async =>
      dualSupported ? dualResolutions : const [];

  /// Completes [setDualCamera] when set; null answers at once.
  Completer<void>? dualSwitch;

  @override
  Future<void> setDualCamera(bool enabled) async {
    dualCalls.add(enabled);
    await dualSwitch?.future;
  }

  @override
  Future<void> setPictureInPicture(Rect rect) async => pipRects.add(rect);

  @override
  Future<void> dispose() async => disposeCount++;

  bool hasTorch = false;
  final torchCalls = <bool>[];

  @override
  Future<bool> torchAvailable() async => hasTorch;

  @override
  Future<void> setTorch(bool on) async => torchCalls.add(on);

  final handTrackingCalls = <bool>[];
  final hands = StreamController<List<Offset>?>.broadcast();

  @override
  Future<void> setHandTracking(bool enabled) async =>
      handTrackingCalls.add(enabled);

  @override
  Stream<List<Offset>?> handLandmarks() => hands.stream;

  final engineBeautyCalls = <(Map<String, double>, Map<String, int>)>[];

  @override
  Future<void> setEngineBeauty(
    Map<String, double> params, {
    Map<String, int> colors = const {},
  }) async => engineBeautyCalls.add((params, colors));

  final previewFramesCalls = <bool>[];
  final frames = StreamController<PreviewFrame>.broadcast();

  @override
  Future<RetouchSession> retouchBegin(String path) async =>
      const RetouchSession(id: 'r', width: 4, height: 4, frameCount: 1);

  @override
  Future<RetouchFrame?> retouchNext(RetouchSession session) async => null;

  @override
  Future<void> retouchWrite(
    RetouchSession session,
    Uint8List rgba,
    int ptsMs,
  ) async {}

  @override
  Future<String?> retouchFinish(RetouchSession session) async => null;

  @override
  Future<void> retouchCancel(RetouchSession session) async {}

  @override
  Future<String> detectFacesRgba(
    Uint8List rgba, {
    required int width,
    required int height,
    required int timestampMs,
    String stream = '',
  }) async => '{"faces":[]}';

  @override
  Future<void> setPreviewFrames(bool enabled) async =>
      previewFramesCalls.add(enabled);

  @override
  Stream<PreviewFrame> previewFrames() => frames.stream;

  final voiceFollowCalls = <(bool, String)>[];
  final speech = StreamController<SpeechUpdate>.broadcast();

  /// Thrown by the next setVoiceFollow(true) when set, e.g. a
  /// PlatformException with 'speech_unsupported'.
  Object? voiceFollowError;

  @override
  Future<void> setVoiceFollow(bool enabled, {String locale = 'en'}) async {
    voiceFollowCalls.add((enabled, locale));
    final error = voiceFollowError;
    if (enabled && error != null) throw error;
  }

  @override
  Stream<SpeechUpdate> speechUpdates() => speech.stream;

  RecordedSegment? nextImport;
  final imported = <String>[];

  @override
  Future<RecordedSegment> importVideo(String path) async {
    imported.add(path);
    final segment = nextImport;
    if (segment == null) {
      throw PlatformException(code: 'import_failed');
    }
    return segment;
  }
}

void main() {
  late FakeBgCamera camera;
  late MemorySettingsStore settings;
  late RecorderController controller;
  late Directory photosDir;
  late Directory backgroundsDir;
  late Directory scriptsDir;

  /// What the app's lifecycle reports; null (startup) counts as in front.
  AppLifecycleState? lifecycle;

  setUp(() async {
    lifecycle = null;
    camera = FakeBgCamera();
    settings = MemorySettingsStore();
    photosDir = Directory.systemTemp.createTempSync('recorder_photos_test');
    backgroundsDir = Directory(
      '${Directory.systemTemp.createTempSync('recorder_bg_test').path}/bg',
    );
    scriptsDir = Directory(
      '${Directory.systemTemp.createTempSync('recorder_scripts_test').path}/s',
    );
    controller = RecorderController(
      camera: camera,
      settings: settings,
      maxDuration: const Duration(seconds: 10),
      photosDirProvider: () async => photosDir,
      backgroundsDirProvider: () async => backgroundsDir,
      scriptsDirProvider: () async => scriptsDir,
      lifecycleState: () => lifecycle,
    );
    await controller.initialize();
  });

  tearDown(() {
    if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
    backgroundsDir.parent.deleteSync(recursive: true);
    scriptsDir.parent.deleteSync(recursive: true);
  });

  Future<void> record(Duration duration) async {
    camera.nextDuration = duration;
    await controller.startSegment();
    await controller.stopSegment();
  }

  test('each hold creates a segment and durations add up', () async {
    await record(const Duration(seconds: 2));
    await record(const Duration(seconds: 3));
    await record(const Duration(seconds: 1));

    expect(controller.segments, hasLength(3));
    expect(controller.recordedDuration, const Duration(seconds: 6));
    expect(controller.isRecording, isFalse);
  });

  test(
    'deleting the middle segment keeps the others in order for export',
    () async {
      await record(const Duration(seconds: 1));
      await record(const Duration(seconds: 1));
      await record(const Duration(seconds: 1));

      controller.removeSegmentAt(1);
      await controller.export();

      expect(camera.mergedPaths, [
        '/fake/segment_0.mp4',
        '/fake/segment_2.mp4',
      ]);
      expect(controller.recordedDuration, const Duration(seconds: 2));
    },
  );

  test('remove last and clear', () async {
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 2));

    controller.removeSelectedOrLastSegment();
    expect(controller.segments.single.path, '/fake/segment_0.mp4');

    controller.clearSegments();
    expect(controller.segments, isEmpty);
  });

  test('trimming shortens the total and is sent to the merge', () async {
    await record(const Duration(seconds: 4));
    await record(const Duration(seconds: 2));

    controller.trimSegmentAt(
      0,
      const Duration(milliseconds: 500),
      const Duration(seconds: 3),
    );
    expect(controller.recordedDuration, const Duration(milliseconds: 4500));
    expect(controller.segments.first.isTrimmed, isTrue);
    expect(controller.segments.last.isTrimmed, isFalse);

    await controller.export();
    final first = camera.merged!.first;
    expect(first.start, const Duration(milliseconds: 500));
    expect(first.end, const Duration(seconds: 3));
    expect(camera.merged!.last.end, const Duration(seconds: 2));

    // Undoing the trim restores the whole fragment.
    controller.trimSegmentAt(0, Duration.zero, const Duration(seconds: 4));
    expect(controller.segments.first.isTrimmed, isFalse);
  });

  test('delete button removes the selected fragment', () async {
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 1));

    controller.toggleSelection(0);
    controller.removeSelectedOrLastSegment();
    expect(
      [for (final s in controller.segments) s.path],
      ['/fake/segment_1.mp4', '/fake/segment_2.mp4'],
    );
    expect(controller.selectedIndex, isNull);

    controller.toggleSelection(1);
    controller.toggleSelection(1);
    expect(controller.selectedIndex, isNull);
  });

  test('selection follows when an earlier fragment is removed', () async {
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 1));

    controller.toggleSelection(2);
    controller.removeSegmentAt(0);
    expect(controller.selectedIndex, 1);
  });

  test('cannot record once the limit is reached', () async {
    await record(const Duration(seconds: 10));

    expect(controller.canRecord, isFalse);
    await controller.startSegment();
    expect(controller.isRecording, isFalse);
  });

  test('a failed stop records nothing and reports the error', () async {
    camera.failNextStop = true;
    await controller.startSegment();
    await controller.stopSegment();

    expect(controller.segments, isEmpty);
    expect(controller.error, RecorderError.stopFailed);
  });

  test(
    'a failed start resets the state and lets the next take record',
    () async {
      camera.failNextStart = true;
      await controller.startSegment();

      expect(controller.isRecording, isFalse);
      expect(controller.error, RecorderError.startFailed);

      await record(const Duration(seconds: 1));
      expect(controller.segments, hasLength(1));
    },
  );

  test('an empty segment is rejected instead of saved', () async {
    camera.nextDuration = Duration.zero;
    await controller.startSegment();
    await controller.stopSegment();

    expect(controller.segments, isEmpty);
    expect(controller.error, RecorderError.stopFailed);
  });

  test('suspending the camera mid-recording saves the take first', () async {
    await controller.startSegment();
    expect(controller.isRecording, isTrue);

    await controller.suspendCamera();

    expect(controller.isRecording, isFalse);
    expect(
      controller.segments,
      hasLength(1),
      reason: 'take saved, not canceled',
    );
    expect(controller.preview, isNull);
    expect(camera.disposeCount, 1);
  });

  test('denied permissions leave no preview and an error', () async {
    final denied = FakeBgCamera()..grantPermissions = false;
    final c = RecorderController(
      camera: denied,
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await c.initialize();

    expect(c.preview, isNull);
    expect(c.error, RecorderError.permissions);
    expect(c.canRecord, isFalse);
  });

  test('defaults to 1080p, or the saved resolution when supported', () async {
    expect(camera.initializedWith, VideoResolution.p1080);

    final saved = MemorySettingsStore()
      ..values[RecorderController.resolutionKey] = 'p720'
      ..values[RecorderController.resolutionMigratedKey] = 'true';
    final other = FakeBgCamera();
    await RecorderController(
      camera: other,
      settings: saved,
      photosDirProvider: () async => photosDir,
    ).initialize();
    expect(other.initializedWith, VideoResolution.p720);

    final unsupported = MemorySettingsStore()
      ..values[RecorderController.resolutionKey] = 'p2160'
      ..values[RecorderController.resolutionMigratedKey] = 'true';
    final third = FakeBgCamera();
    await RecorderController(
      camera: third,
      settings: unsupported,
      photosDirProvider: () async => photosDir,
    ).initialize();
    expect(third.initializedWith, VideoResolution.p1080);
  });

  test('old saved resolutions migrate once to the device best', () async {
    final saved = MemorySettingsStore()
      ..values[RecorderController.resolutionKey] = 'p1080';
    final capable = FakeBgCamera()..supported = VideoResolution.values;
    final c = RecorderController(
      camera: capable,
      settings: saved,
      photosDirProvider: () async => photosDir,
    );
    await c.initialize();
    expect(capable.initializedWith, VideoResolution.p2160);
    expect(saved.values[RecorderController.resolutionKey], 'p2160');
    expect(saved.values[RecorderController.resolutionMigratedKey], 'true');
    c.dispose();

    // After the one-time lift the user's choice rules again.
    saved.values[RecorderController.resolutionKey] = 'p720';
    final again = FakeBgCamera()..supported = VideoResolution.values;
    final c2 = RecorderController(
      camera: again,
      settings: saved,
      photosDirProvider: () async => photosDir,
    );
    await c2.initialize();
    expect(again.initializedWith, VideoResolution.p720);
    c2.dispose();
  });

  test('blur strength applies live and is remembered on release', () async {
    await controller.setBackground(BackgroundType.blur);
    camera.blurStrengths.clear();

    await controller.setBlurStrength(0.51); // too small a step
    await controller.setBlurStrength(0.8);
    await controller.setBlurStrength(0.8, done: true);

    expect(camera.blurStrengths, [0.8, 0.8]);
    expect(settings.values[RecorderController.blurStrengthKey], '0.8');
  });

  test(
    'beauty applies live, skips tiny steps and is remembered on release',
    () async {
      await controller.setBeautySmoothing(0.01); // too small a step
      await controller.setBeautySmoothing(0.6);
      await controller.setBeautySmoothing(0.6, done: true);
      await controller.setBeautyBrightness(0.3, done: true);

      expect(camera.beauties, [(0.6, 0.0), (0.6, 0.0), (0.6, 0.3)]);
      expect(settings.values[RecorderController.beautySmoothingKey], '0.6');
      expect(settings.values[RecorderController.beautyBrightnessKey], '0.3');
    },
  );

  test('initialize re-applies the saved beauty, and only when on', () async {
    expect(camera.beauties, isEmpty);

    final saved = MemorySettingsStore()
      ..values[RecorderController.beautyPersistKey] = 'true'
      ..values[RecorderController.beautySmoothingKey] = '0.4'
      ..values[RecorderController.beautyBrightnessKey] = '0.2';
    final other = FakeBgCamera();
    final c = RecorderController(
      camera: other,
      settings: saved,
      photosDirProvider: () async => photosDir,
    );
    await c.initialize();

    expect(c.beautySmoothing, 0.4);
    expect(c.beautyBrightness, 0.2);
    expect(other.beauties, [(0.4, 0.2)]);

    // Reopening the camera (e.g. for dual mode) keeps it.
    await c.changeResolution(VideoResolution.p720);
    expect(other.beauties, [(0.4, 0.2), (0.4, 0.2)]);
  });

  test('beauty starts clean by default; persisting is opt-in', () async {
    final saved = MemorySettingsStore()
      ..values[RecorderController.beautySmoothingKey] = '0.4'
      ..values[RecorderController.beautyLookKey] = 'soft_glam'
      ..values[RecorderController.beautyPhotoParamsKey] = '{"makeup.lips":0.5}';
    final other = FakeBgCamera();
    final c = RecorderController(
      camera: other,
      settings: saved,
      photosDirProvider: () async => photosDir,
    );
    await c.initialize();
    expect(c.beautySmoothing, 0);
    expect(c.beautyLook, '');
    expect(c.beautyPhotoParams, isEmpty);
    expect(other.beauties, isEmpty);
    expect(c.beautyPersist, isFalse);

    // Opting in keeps whatever is saved for the next launch.
    await c.setBeautyPersist(true);
    expect(saved.values[RecorderController.beautyPersistKey], 'true');
    c.dispose();

    final third = FakeBgCamera();
    final again = RecorderController(
      camera: third,
      settings: saved,
      photosDirProvider: () async => photosDir,
    );
    await again.initialize();
    expect(again.beautySmoothing, 0.4);
    expect(again.beautyLook, 'soft_glam');
    expect(again.beautyPhotoParams['makeup.lips'], 0.5);
    again.dispose();
  });

  test('resetting beauty turns it off and remembers it', () async {
    await controller.setBeautySmoothing(0.5, done: true);
    await controller.setBeautyBrightness(0.5, done: true);

    await controller.resetBeauty();

    expect(controller.beautyActive, isFalse);
    expect(camera.beauties.last, (0.0, 0.0));
    expect(settings.values[RecorderController.beautySmoothingKey], '0.0');
    expect(settings.values[RecorderController.beautyBrightnessKey], '0.0');

    camera.beauties.clear();
    await controller.initialize();
    expect(camera.beauties, isEmpty);
  });

  test('reaction mode: enter, record with offset, auto-stop, leave', () async {
    await controller.setReaction('/fake/screen.mp4');
    expect(controller.reactionEnabled, isTrue);
    expect(camera.reactions, ['/fake/screen.mp4']);
    expect(controller.reactionDuration, const Duration(seconds: 5));

    // The take stops itself when the reacted-to video ends.
    await controller.startSegment();
    expect(controller.isRecording, isTrue);
    camera.reactionUpdatesController.add(
      const ReactionUpdate(position: Duration(seconds: 5), ended: true),
    );
    await pumpEventQueue();
    expect(controller.isRecording, isFalse);
    expect(controller.reactionPosition, const Duration(seconds: 5));

    // The merge carries the reacted-to video for the audio mix.
    await controller.export();
    expect(camera.mergedReactionPath, '/fake/screen.mp4');

    await controller.setReaction(null);
    expect(controller.reactionEnabled, isFalse);
    expect(camera.reactions.last, isNull);
  });

  test('entering reaction mode turns dual mode off', () async {
    await controller.toggleDual();
    expect(controller.dualEnabled, isTrue);

    await controller.setReaction('/fake/screen.mp4');
    expect(controller.dualEnabled, isFalse);
    expect(controller.reactionEnabled, isTrue);
  });

  test('turning dual mode on leaves reaction mode first', () async {
    await controller.setReaction('/fake/screen.mp4');
    expect(controller.reactionEnabled, isTrue);

    await controller.toggleDual();
    expect(controller.dualEnabled, isTrue);
    expect(controller.reactionEnabled, isFalse);
    expect(camera.reactions.last, isNull, reason: 'native side left too');
  });

  test('dual camera turns on at the saved spot, not while recording', () async {
    settings.values[RecorderController.pipOriginKey] = '0.1,0.2';
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await controller.initialize();

    await controller.toggleDual();
    expect(controller.dualEnabled, isTrue);
    expect(camera.dualCalls, [true]);
    expect(camera.pipRects.last, pipRectAt(const Offset(0.1, 0.2)));

    await controller.startSegment();
    await controller.toggleDual();
    expect(controller.dualEnabled, isTrue, reason: 'locked while recording');
  });

  test('a second tap while dual mode switches is ignored', () async {
    camera.dualSwitch = Completer<void>();
    final first = controller.toggleDual();
    expect(controller.switchingDual, isTrue);

    await controller.toggleDual();
    camera.dualSwitch!.complete();
    await first;

    expect(camera.dualCalls, [true]);
    expect(controller.dualEnabled, isTrue);
    expect(controller.switchingDual, isFalse);
  });

  test('dual camera at 4K only where both cameras offer it', () async {
    camera.supported = VideoResolution.values;
    settings.values[RecorderController.resolutionKey] = 'p2160';
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await controller.initialize();
    expect(controller.resolution, VideoResolution.p2160);

    await controller.toggleDual();
    expect(controller.dualEnabled, isFalse);
    expect(camera.dualCalls, isEmpty);
    expect(controller.error, RecorderError.dualResolution);

    final capable = FakeBgCamera()
      ..supported = VideoResolution.values
      ..dualResolutions = VideoResolution.values;
    final other = RecorderController(
      camera: capable,
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await other.initialize();
    await other.toggleDual();
    expect(other.dualEnabled, isTrue);
  });

  test('4K cannot be picked while dual mode lacks it', () async {
    camera.supported = VideoResolution.values;
    // Not the (new) 4K default: dual must toggle on at 1080p first.
    settings.values[RecorderController.resolutionKey] = 'p1080';
    settings.values[RecorderController.resolutionMigratedKey] = 'true';
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await controller.initialize();
    await controller.toggleDual();

    await controller.changeResolution(VideoResolution.p2160);
    expect(controller.resolution, VideoResolution.p1080);
  });

  test('dual camera explains itself on phones without it', () async {
    camera.dualSupported = false;
    controller = RecorderController(
      camera: camera,
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await controller.initialize();

    await controller.toggleDual();
    expect(controller.dualEnabled, isFalse);
    expect(camera.dualCalls, isEmpty);
    expect(controller.error, RecorderError.dualUnsupported);
  });

  test('the window moves live, stays in the frame, saved on release', () async {
    await controller.setPipOrigin(const Offset(0.3, 0.3));
    expect(camera.pipRects.last.topLeft, const Offset(0.3, 0.3));
    expect(settings.values[RecorderController.pipOriginKey], isNull);

    await controller.setPipOrigin(const Offset(0.95, -1), done: true);
    expect(controller.pipOrigin, const Offset(1 - pipSize, 0));
    expect(
      settings.values[RecorderController.pipOriginKey],
      '${1 - pipSize},0.0',
    );
  });

  test(
    'frame rate: saved, applied on reopen, lowered when 4K lacks it',
    () async {
      // The default is now the device's best (60 here): start lower so the
      // change below actually reopens the camera.
      await controller.changeFrameRate(VideoFrameRate.fps30);
      await record(const Duration(seconds: 1));
      await controller.changeFrameRate(VideoFrameRate.fps60);
      expect(controller.segments, isEmpty);
      expect(camera.initializedFrameRate, VideoFrameRate.fps60);
      expect(settings.values[RecorderController.frameRateKey], 'fps60');

      camera.supported = VideoResolution.values;
      controller.supportedResolutions = VideoResolution.values;
      await controller.changeResolution(VideoResolution.p2160);
      expect(controller.frameRate, VideoFrameRate.fps30);
      expect(camera.initializedFrameRate, VideoFrameRate.fps30);
    },
  );

  test('changing resolution clears fragments, saves it and reopens', () async {
    await record(const Duration(seconds: 1));
    await controller.setBackground(BackgroundType.blur);

    await controller.changeResolution(VideoResolution.p720);

    expect(controller.segments, isEmpty);
    expect(settings.values[RecorderController.resolutionKey], 'p720');
    expect(camera.disposeCount, 1);
    expect(camera.initializedWith, VideoResolution.p720);
    expect(controller.preview!.width, 720);
    // The background survives reopening the camera.
    expect(camera.backgrounds, [BackgroundType.blur, BackgroundType.blur]);
  });

  test('zoom ignores tiny changes and resets once', () {
    controller
      ..setZoom(0.5)
      ..setZoom(0.505)
      ..setZoom(0.6)
      ..setZoom(1.4)
      ..setZoom(0)
      ..setZoom(0);
    expect(camera.zooms, [0.5, 0.6, 1.0, 0]);
  });

  List<String> paths() => [for (final s in controller.segments) s.path];

  test(
    'moving a fragment changes the merge order; selection follows',
    () async {
      await record(const Duration(seconds: 1));
      await record(const Duration(seconds: 1));
      await record(const Duration(seconds: 1));
      controller.toggleSelection(0);

      controller.moveSegment(2, 0);
      expect(paths(), [
        '/fake/segment_2.mp4',
        '/fake/segment_0.mp4',
        '/fake/segment_1.mp4',
      ]);
      expect(controller.selectedIndex, 1);

      controller.moveSegment(0, 2);
      await controller.export();
      expect(camera.mergedPaths, [
        '/fake/segment_0.mp4',
        '/fake/segment_1.mp4',
        '/fake/segment_2.mp4',
      ]);
      expect(controller.selectedIndex, 0);
    },
  );

  test('fragments do not move while recording', () async {
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 1));
    await controller.startSegment();

    controller.moveSegment(1, 0);
    expect(paths(), ['/fake/segment_0.mp4', '/fake/segment_1.mp4']);
  });

  test('re-recording puts the new take in the same place', () async {
    await record(const Duration(seconds: 3));
    await record(const Duration(seconds: 3));
    await record(const Duration(seconds: 3));

    controller.beginReplace(1);
    // The fragment being replaced gives its time back: 10 - 9 + 3.
    await record(const Duration(seconds: 4));

    expect(paths(), [
      '/fake/segment_0.mp4',
      '/fake/segment_3.mp4',
      '/fake/segment_2.mp4',
    ]);
    expect(controller.replaceTarget, isNull);
    expect(controller.recordedDuration, const Duration(seconds: 10));
  });

  test('replacing can be cancelled; the next take is added', () async {
    await record(const Duration(seconds: 1));
    controller.beginReplace(0);
    controller.cancelReplace();
    await record(const Duration(seconds: 1));

    expect(paths(), ['/fake/segment_0.mp4', '/fake/segment_1.mp4']);
  });

  test('replace target follows a move and clears on delete', () async {
    await record(const Duration(seconds: 1));
    await record(const Duration(seconds: 1));
    controller.beginReplace(0);

    controller.moveSegment(0, 1);
    expect(controller.replaceTarget, 1);

    controller.removeSegmentAt(0);
    expect(controller.replaceTarget, isNull);
  });

  test('a copy of another fragment has its own files and trim', () async {
    final dir = Directory.systemTemp.createTempSync('copy_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/a.mp4').writeAsStringSync('a');
    File('${dir.path}/a.jpg').writeAsStringSync('a');
    File('${dir.path}/b.mp4').writeAsStringSync('b');
    final c = RecorderController(
      camera: _Files(dir),
      settings: settings,
      photosDirProvider: () async => photosDir,
    );
    await c.initialize();
    await c.startSegment();
    await c.stopSegment();
    await c.startSegment();
    await c.stopSegment();
    c.trimSegmentAt(
      0,
      const Duration(milliseconds: 500),
      const Duration(seconds: 2),
    );

    c.replaceWithCopy(1, 0);

    final copy = c.segments[1];
    expect(copy.path, isNot(c.segments[0].path));
    expect(File(copy.path).readAsStringSync(), 'a');
    expect(File(copy.thumbnailPath!).existsSync(), isTrue);
    expect(copy.start, const Duration(milliseconds: 500));
    expect(File('${dir.path}/b.mp4').existsSync(), isFalse);

    c.removeSegmentAt(0);
    expect(File(c.segments.single.path).existsSync(), isTrue);
  });

  test('a gallery video replaces the fragment when it fits', () async {
    await record(const Duration(seconds: 4));
    await record(const Duration(seconds: 4));

    camera.nextImport = const RecordedSegment(
      path: '/fake/imported.mp4',
      duration: Duration(seconds: 6),
    );
    await controller.replaceWithImported(0, '/gallery/clip.mov');
    expect(camera.imported, ['/gallery/clip.mov']);
    expect(paths(), ['/fake/imported.mp4', '/fake/segment_1.mp4']);
    expect(controller.importing, isFalse);

    camera.nextImport = const RecordedSegment(
      path: '/fake/too_long.mp4',
      duration: Duration(seconds: 9),
    );
    await controller.replaceWithImported(1, '/gallery/long.mov');
    expect(paths(), ['/fake/imported.mp4', '/fake/segment_1.mp4']);
    expect(controller.error, RecorderError.importTooLong);

    camera.nextImport = null;
    await controller.replaceWithImported(1, '/gallery/broken.mov');
    expect(controller.error, RecorderError.importFailed);
  });

  test('flash lights only while recording, with a back camera', () async {
    expect(controller.torchSupported, isFalse);
    await controller.toggleTorch();
    expect(controller.torchOn, isFalse);
    expect(camera.torchCalls, isEmpty);

    camera.hasTorch = true;
    await controller.switchCamera();
    await controller.toggleTorch();
    expect(controller.torchOn, isTrue);
    expect(camera.torchCalls, isEmpty, reason: 'idle: not lit');

    await controller.startSegment();
    expect(camera.torchCalls, [true]);
    await controller.stopSegment();
    expect(camera.torchCalls, [true, false]);

    // Recording without the flash chosen leaves it off.
    await controller.toggleTorch();
    await record(const Duration(seconds: 1));
    expect(camera.torchCalls, [true, false]);
  });

  test(
    'switching to the back camera while recording lights the flash',
    () async {
      await controller.toggleTorch(); // front camera: no flash
      camera.hasTorch = true;
      await controller.switchCamera();
      await controller.toggleTorch();
      await controller.startSegment();
      expect(camera.torchCalls, [true]);

      camera.hasTorch = false;
      await controller.switchCamera();
      expect(controller.torchSupported, isFalse);
      await controller.stopSegment();
      expect(camera.torchCalls, [true], reason: 'the switch turned it off');
    },
  );

  test('blinking returns the torch to how it should be', () async {
    camera.hasTorch = true;
    await controller.switchCamera();
    await controller.blinkTorch(pulse: Duration.zero);
    expect(camera.torchCalls, [true, false], reason: 'one flash');

    camera.torchCalls.clear();
    await controller.toggleTorch();
    await controller.startSegment();
    await controller.blinkTorch(pulse: Duration.zero);
    expect(camera.torchCalls, [true, false, true]);
  });

  test('the OK sign starts and stops a fragment', () async {
    await controller.setGesturesEnabled(true);

    await controller.handleGesture(HandGesture.ok);
    expect(controller.isRecording, isTrue);

    await controller.handleGesture(HandGesture.ok);
    expect(controller.isRecording, isFalse);
    expect(controller.segments, hasLength(1));
    expect(controller.gesturesEnabled, isTrue);
  });

  test('a sign set to switch camera flips it, also mid recording', () async {
    await controller.setGesturesEnabled(true);
    await controller.setGestureAction(
      HandGesture.peace,
      GestureAction.switchCamera,
    );

    await controller.handleGesture(HandGesture.peace);
    expect(camera.cameraSwitches, 1);

    await controller.startSegment();
    await controller.handleGesture(HandGesture.peace);
    expect(camera.cameraSwitches, 2, reason: 'allowed while recording');
    expect(controller.isRecording, isTrue);

    await controller.stopSegment();
    controller.captureMode = CaptureMode.photo;
    controller.startPhotoCountdown();
    expect(controller.countdownSeconds, isNotNull);
    await controller.handleGesture(HandGesture.peace);
    expect(camera.cameraSwitches, 2, reason: 'not during the countdown');
    controller.cancelPhotoCountdown();
  });

  test('every gesture blinks the flash with the back camera', () async {
    camera.hasTorch = true;
    await controller.switchCamera();
    await controller.setGesturesEnabled(true);
    expect(camera.handTrackingCalls, [true]);

    await controller.handleGesture(HandGesture.openPalm);
    expect(controller.isRecording, isFalse, reason: 'inert by default');
    expect(camera.torchCalls, isEmpty, reason: 'ignored: no blink');

    await controller.handleGesture(HandGesture.ok);
    expect(controller.isRecording, isTrue);
    expect(controller.lastGesture, HandGesture.ok);
    expect(camera.torchCalls, [true, false], reason: 'one flash');

    await controller.handleGesture(HandGesture.ok);
    expect(controller.isRecording, isFalse);
    expect(controller.segments, hasLength(1));
    expect(camera.torchCalls, hasLength(4));

    await controller.handleGesture(HandGesture.ok);
    await controller.handleGesture(HandGesture.ok);
    expect(controller.segments, hasLength(2));
    expect(controller.gesturesEnabled, isTrue, reason: 'only the button');
    expect(camera.torchCalls, hasLength(8));
    expect(camera.torchCalls.last, isFalse, reason: 'ends off when idle');
  });

  test('gestures do not blink with the front camera', () async {
    await controller.setGesturesEnabled(true);
    await controller.handleGesture(HandGesture.ok);
    await controller.handleGesture(HandGesture.ok);
    expect(controller.segments, hasLength(1));
    expect(camera.torchCalls, isEmpty);
  });

  group('photo mode', () {
    test('is remembered and restored', () async {
      await controller.setCaptureMode(CaptureMode.photo);
      expect(controller.captureMode, CaptureMode.photo);
      expect(settings.values['capture-mode'], 'photo');
      expect(controller.canRecord, isFalse, reason: 'no fragments in photo');

      final next = RecorderController(
        camera: camera,
        settings: settings,
        photosDirProvider: () async => photosDir,
      );
      await next.initialize();
      expect(next.captureMode, CaptureMode.photo);
      expect(next.canTakePhoto, isTrue);
    });

    test('an unknown saved mode falls back to video', () async {
      settings.values['capture-mode'] = 'hologram';
      final next = RecorderController(
        camera: camera,
        settings: settings,
        photosDirProvider: () async => photosDir,
      );
      await next.initialize();
      expect(next.captureMode, CaptureMode.video);
    });

    test('mode does not change while recording', () async {
      await controller.startSegment();
      await controller.setCaptureMode(CaptureMode.photo);
      expect(controller.captureMode, CaptureMode.video);
      expect(controller.canChangeMode, isFalse);
      expect(settings.values['capture-mode'], isNull);
      await controller.stopSegment();
      expect(controller.canChangeMode, isTrue);
    });

    test('switching to photo drops a pending re-record', () async {
      await record(const Duration(seconds: 1));
      controller.beginReplace(0);
      await controller.setCaptureMode(CaptureMode.photo);
      expect(controller.replaceTarget, isNull);
      expect(controller.segments, hasLength(1), reason: 'fragments stay');
    });

    test('a photo is taken only in photo mode', () async {
      await controller.takePhoto();
      expect(camera.photosTaken, 0);

      await controller.setCaptureMode(CaptureMode.photo);
      await controller.takePhoto();
      expect(camera.photosTaken, 1);
      expect(controller.photos, [
        const CapturedPhoto(
          path: '/fake/photo_0.jpg',
          thumbnailPath: '/fake/photo_0_thumb.jpg',
        ),
      ]);
      expect(controller.takingPhoto, isFalse);
      expect(controller.segments, isEmpty, reason: 'not a fragment');
    });

    test('each photo is added to the end of the strip', () async {
      await controller.setCaptureMode(CaptureMode.photo);
      await controller.takePhoto();
      await controller.takePhoto();
      await controller.takePhoto();
      expect(
        [for (final p in controller.photos) p.path],
        ['/fake/photo_0.jpg', '/fake/photo_1.jpg', '/fake/photo_2.jpg'],
      );
      expect(controller.selectedPhotoIndex, isNull);
      expect(controller.photos.clear, throwsUnsupportedError);
    });

    test('a failed photo reports the error', () async {
      await controller.setCaptureMode(CaptureMode.photo);
      camera.failNextPhoto = true;
      await controller.takePhoto();
      expect(controller.photos, isEmpty);
      expect(controller.error, RecorderError.photoFailed);
      expect(controller.takingPhoto, isFalse);
    });

    test('the countdown ticks each second and then takes the photo', () {
      fakeAsync((async) {
        controller.setCaptureMode(CaptureMode.photo);
        async.flushMicrotasks();
        controller.startPhotoCountdown();
        expect(controller.countdownSeconds, 3);
        expect(controller.canChangeMode, isFalse);

        async.elapse(const Duration(seconds: 1));
        expect(controller.countdownSeconds, 2);
        async.elapse(const Duration(seconds: 1));
        expect(controller.countdownSeconds, 1);
        expect(camera.photosTaken, 0);

        async.elapse(const Duration(seconds: 1));
        expect(controller.countdownSeconds, isNull);
        expect(camera.photosTaken, 1);
        expect(controller.photos.single.path, '/fake/photo_0.jpg');

        async.elapse(const Duration(seconds: 5));
        expect(camera.photosTaken, 1, reason: 'the timer stopped');
      });
    });

    test('a countdown already running is not restarted', () {
      fakeAsync((async) {
        controller.setCaptureMode(CaptureMode.photo);
        async.flushMicrotasks();
        controller.startPhotoCountdown();
        async.elapse(const Duration(seconds: 1));
        controller.startPhotoCountdown();
        expect(controller.countdownSeconds, 2);
        async.elapse(const Duration(seconds: 2));
        expect(camera.photosTaken, 1);
      });
    });

    test(
      'the countdown is cancelled by hand, by a mode switch or a reopen',
      () {
        fakeAsync((async) {
          controller.setCaptureMode(CaptureMode.photo);
          async.flushMicrotasks();

          controller.startPhotoCountdown();
          async.elapse(const Duration(seconds: 1));
          controller.cancelPhotoCountdown();
          expect(controller.countdownSeconds, isNull);
          async.elapse(const Duration(seconds: 5));
          expect(camera.photosTaken, 0);

          controller.startPhotoCountdown();
          controller.setCaptureMode(CaptureMode.video);
          async.flushMicrotasks();
          expect(controller.countdownSeconds, isNull);
          expect(controller.captureMode, CaptureMode.video);
          async.elapse(const Duration(seconds: 5));
          expect(camera.photosTaken, 0);

          controller.setCaptureMode(CaptureMode.photo);
          async.flushMicrotasks();
          controller.startPhotoCountdown();
          controller.changeResolution(VideoResolution.p720);
          async.flushMicrotasks();
          expect(controller.countdownSeconds, isNull);
          async.elapse(const Duration(seconds: 5));
          expect(camera.photosTaken, 0);
          expect(camera.initializedWith, VideoResolution.p720);
        });
      },
    );

    test('no photo if the camera went away during the countdown', () {
      fakeAsync((async) {
        controller.setCaptureMode(CaptureMode.photo);
        async.flushMicrotasks();
        controller.startPhotoCountdown();
        controller.preview = null; // e.g. the camera is reopening
        async.elapse(const Duration(seconds: 3));
        expect(controller.countdownSeconds, isNull);
        expect(camera.photosTaken, 0);
      });
    });

    group('the photo strip', () {
      /// Writes [name] into the photos folder.
      File put(String name) =>
          File('${photosDir.path}/$name')..writeAsBytesSync([0xFF, 0xD8]);

      Future<RecorderController> relaunch() async {
        final next = RecorderController(
          camera: FakeBgCamera(),
          settings: settings,
          photosDirProvider: () async => photosDir,
        );
        await next.initialize();
        addTearDown(next.dispose);
        return next;
      }

      test('photos left by an earlier run come back in name order', () async {
        put('photo_200_b.jpg');
        put('photo_100_a.jpg');
        put('photo_100_a_thumb.jpg');
        put('photo_300_c.jpg');
        put('photo_300_c_thumb.jpg');
        put('notes.txt');

        final next = await relaunch();
        expect(next.photos, [
          CapturedPhoto(
            path: '${photosDir.path}/photo_100_a.jpg',
            thumbnailPath: '${photosDir.path}/photo_100_a_thumb.jpg',
          ),
          CapturedPhoto(path: '${photosDir.path}/photo_200_b.jpg'),
          CapturedPhoto(
            path: '${photosDir.path}/photo_300_c.jpg',
            thumbnailPath: '${photosDir.path}/photo_300_c_thumb.jpg',
          ),
        ]);
      });

      test('a thumbnail without its photo is deleted, not restored', () async {
        put('photo_1_x.jpg');
        final orphan = put('photo_2_y_thumb.jpg');

        final next = await relaunch();
        expect(
          [for (final p in next.photos) p.path],
          ['${photosDir.path}/photo_1_x.jpg'],
        );
        expect(orphan.existsSync(), isFalse);
      });

      test('a missing folder restores nothing and the camera opens', () async {
        photosDir.deleteSync(recursive: true);
        final next = await relaunch();
        expect(next.photos, isEmpty);
        expect(next.preview, isNotNull);
      });

      test('a failing folder lookup does not block the camera', () async {
        final next = RecorderController(
          camera: FakeBgCamera(),
          settings: settings,
          photosDirProvider: () async => throw const FileSystemException('x'),
        );
        await next.initialize();
        addTearDown(next.dispose);
        expect(next.photos, isEmpty);
        expect(next.preview, isNotNull);
        expect(next.error, isNull);
      });

      test('restoring happens once, not on every camera restart', () async {
        put('photo_1_x.jpg');
        final next = await relaunch();
        await next.changeResolution(VideoResolution.p720);
        expect(next.photos, hasLength(1));
      });

      test(
        'removing a photo deletes its files and fixes the selection',
        () async {
          final a = put('photo_1_a.jpg');
          final aThumb = put('photo_1_a_thumb.jpg');
          final b = put('photo_2_b.jpg');
          final c = put('photo_3_c.jpg');
          final next = await relaunch();

          next.togglePhotoSelection(2);
          next.removePhotoAt(0);
          expect(a.existsSync(), isFalse);
          expect(aThumb.existsSync(), isFalse);
          expect(b.existsSync(), isTrue);
          expect(next.photos, hasLength(2));
          expect(next.selectedPhotoIndex, 1, reason: 'follows photo 3');

          next.removePhotoAt(1);
          expect(c.existsSync(), isFalse);
          expect(next.selectedPhotoIndex, isNull);
        },
      );

      test('selecting a photo again clears the selection', () async {
        put('photo_1_a.jpg');
        final next = await relaunch();
        next.togglePhotoSelection(0);
        expect(next.selectedPhotoIndex, 0);
        next.togglePhotoSelection(0);
        expect(next.selectedPhotoIndex, isNull);
      });

      test('clearing deletes every photo file', () async {
        final files = [
          put('photo_1_a.jpg'),
          put('photo_1_a_thumb.jpg'),
          put('photo_2_b.jpg'),
        ];
        final next = await relaunch();
        next.togglePhotoSelection(1);
        next.clearPhotos();
        expect(next.photos, isEmpty);
        expect(next.selectedPhotoIndex, isNull);
        for (final f in files) {
          expect(f.existsSync(), isFalse);
        }
      });

      test('photos taken are restored after a restart', () async {
        camera.photosDir = photosDir.path;
        await controller.setCaptureMode(CaptureMode.photo);
        await controller.takePhoto();
        // The fake camera doesn't write; do it like the native side would.
        put('photo_0.jpg');
        put('photo_0_thumb.jpg');

        final next = await relaunch();
        expect(next.photos, controller.photos);
      });
    });
  });

  group('gesture actions', () {
    test('default to OK capturing and stopping, the rest inert', () {
      expect(controller.gestureActions, defaultGestureActions);
      expect(defaultGestureActions, {
        HandGesture.openPalm: GestureAction.none,
        HandGesture.ok: GestureAction.capture,
        HandGesture.peace: GestureAction.none,
        HandGesture.thumbsUp: GestureAction.none,
        HandGesture.fist: GestureAction.none,
      });
    });

    test('in photo mode the sign starts the countdown and cancels it', () {
      fakeAsync((async) {
        controller.setCaptureMode(CaptureMode.photo);
        controller.setGesturesEnabled(true);
        async.flushMicrotasks();

        controller.handleGesture(HandGesture.ok);
        async.flushMicrotasks();
        expect(controller.countdownSeconds, 3);
        expect(controller.isRecording, isFalse);
        expect(controller.lastGesture, HandGesture.ok);

        // The same sign again cancels: one toggle for everything.
        async.elapse(const Duration(seconds: 1));
        controller.handleGesture(HandGesture.ok);
        async.flushMicrotasks();
        expect(controller.countdownSeconds, isNull);
        async.elapse(const Duration(seconds: 5));
        expect(camera.photosTaken, 0);

        controller.handleGesture(HandGesture.ok);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 3));
        expect(camera.photosTaken, 1);
      });
    });

    test('a sign set to nothing is ignored, without feedback', () async {
      camera.hasTorch = true;
      await controller.switchCamera();
      await controller.setGestureAction(
        HandGesture.openPalm,
        GestureAction.none,
      );
      await controller.handleGesture(HandGesture.openPalm);
      expect(controller.isRecording, isFalse);
      expect(controller.lastGesture, isNull);
      expect(camera.torchCalls, isEmpty);
    });

    test('reassigned signs are respected', () async {
      await controller.setGestureAction(HandGesture.ok, GestureAction.none);
      await controller.setGestureAction(
        HandGesture.fist,
        GestureAction.capture,
      );

      await controller.handleGesture(HandGesture.ok);
      expect(controller.isRecording, isFalse, reason: 'OK does nothing now');
      await controller.handleGesture(HandGesture.fist);
      expect(controller.isRecording, isTrue);
      await controller.handleGesture(HandGesture.fist);
      expect(controller.isRecording, isFalse);
      expect(controller.segments, hasLength(1));
    });

    test('are remembered and restored', () async {
      await controller.setGestureAction(
        HandGesture.peace,
        GestureAction.switchCamera,
      );
      expect(
        settings.values['gesture-actions'],
        'openPalm:none,ok:capture,peace:switchCamera,thumbsUp:none,fist:none',
      );

      final next = RecorderController(
        camera: camera,
        settings: settings,
        photosDirProvider: () async => photosDir,
      );
      await next.initialize();
      expect(next.gestureActions, {
        ...defaultGestureActions,
        HandGesture.peace: GestureAction.switchCamera,
      });
    });

    test('a corrupt saved value falls back to the defaults', () async {
      settings.values['gesture-actions'] = 'garbage,ok:bogus,:,wave:stop';
      final next = RecorderController(
        camera: camera,
        settings: settings,
        photosDirProvider: () async => photosDir,
      );
      await next.initialize();
      expect(next.gestureActions, defaultGestureActions);

      expect(decodeGestureActions('ok:capture'), {
        ...defaultGestureActions,
        HandGesture.ok: GestureAction.capture,
      });
      expect(decodeGestureActions(null), defaultGestureActions);
      // A pre-merge value ('stop' is gone): the invalid entry falls back
      // to the default, and the dedupe keeps one sign per action.
      expect(decodeGestureActions('openPalm:capture,ok:stop'), {
        ...defaultGestureActions,
        HandGesture.openPalm: GestureAction.capture,
        HandGesture.ok: GestureAction.none,
      });
    });
  });

  group('leaving and returning to the app', () {
    test('leaving turns gestures off and keeps the choice', () async {
      await controller.toggleGestures();
      camera.handTrackingCalls.clear();

      lifecycle = AppLifecycleState.paused;
      await controller.suspendForeground();
      expect(controller.gesturesEnabled, isFalse);
      expect(controller.gesturesPreferred, isTrue);
      expect(camera.handTrackingCalls, [false]);
    });

    test('leaving mid-take saves it', () async {
      camera.nextDuration = const Duration(seconds: 1);
      await controller.startSegment();
      lifecycle = AppLifecycleState.paused;
      await controller.suspendForeground();
      expect(controller.segments, hasLength(1));
    });

    test('returning turns gestures back on when preferred', () async {
      await controller.toggleGestures();
      lifecycle = AppLifecycleState.paused;
      await controller.suspendForeground();
      camera.handTrackingCalls.clear();

      lifecycle = AppLifecycleState.resumed;
      await controller.resumeForeground();
      expect(controller.gesturesEnabled, isTrue);
      expect(camera.handTrackingCalls, [true]);
    });

    test('returning leaves gestures off when not preferred', () async {
      lifecycle = AppLifecycleState.paused;
      await controller.suspendForeground();

      lifecycle = AppLifecycleState.resumed;
      await controller.resumeForeground();
      expect(controller.gesturesEnabled, isFalse);
      expect(camera.handTrackingCalls, isEmpty);
    });

    test(
      'a resume reported while still in the background does nothing',
      () async {
        await controller.toggleGestures();
        lifecycle = AppLifecycleState.paused;
        await controller.suspendForeground();
        camera.handTrackingCalls.clear();

        await controller.resumeForeground();
        expect(controller.gesturesEnabled, isFalse);
        expect(camera.handTrackingCalls, isEmpty);
      },
    );
  });

  test('a held sign from the camera acts once', () async {
    await controller.setGesturesEnabled(true);
    for (var i = 0; i < 8; i++) {
      camera.hands.add(okJoints);
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.isRecording, isTrue);
    await controller.stopSegment();
    for (var i = 0; i < 8; i++) {
      camera.hands.add(okJoints);
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.isRecording, isFalse);
  });
  group('settings survive a relaunch', () {
    /// A fresh controller and camera on the same saved settings, like the
    /// next launch of the app.
    Future<(RecorderController, FakeBgCamera)> relaunch() async {
      final next = FakeBgCamera();
      final c = RecorderController(
        camera: next,
        settings: settings,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        lifecycleState: () => lifecycle,
      );
      await c.initialize();
      addTearDown(c.dispose);
      return (c, next);
    }

    test('resolution and frame rate', () async {
      await controller.changeResolution(VideoResolution.p720);
      await controller.changeFrameRate(VideoFrameRate.fps60);

      final (c, next) = await relaunch();
      expect(c.resolution, VideoResolution.p720);
      expect(c.frameRate, VideoFrameRate.fps60);
      expect(next.initializedWith, VideoResolution.p720);
      expect(next.initializedFrameRate, VideoFrameRate.fps60);
    });

    test('gestures turned on come back on', () async {
      await controller.toggleGestures();
      expect(settings.values[RecorderController.gesturesEnabledKey], 'true');

      final (c, next) = await relaunch();
      expect(c.gesturesEnabled, isTrue);
      expect(next.handTrackingCalls, [true]);
    });

    test('gestures turned off stay off', () async {
      await controller.toggleGestures();
      await controller.toggleGestures();

      final (c, next) = await relaunch();
      expect(c.gesturesEnabled, isFalse);
      expect(next.handTrackingCalls, isEmpty);
    });

    test('turning gestures off for safety keeps the choice', () async {
      await controller.toggleGestures();
      // What leaving the app does.
      await controller.setGesturesEnabled(false);
      expect(controller.gesturesEnabled, isFalse);
      expect(controller.gesturesPreferred, isTrue);
      expect(settings.values[RecorderController.gesturesEnabledKey], 'true');

      final (c, _) = await relaunch();
      expect(c.gesturesEnabled, isTrue);
    });

    test('a camera restart brings the chosen gestures back', () async {
      await controller.toggleGestures();
      await controller.changeResolution(VideoResolution.p720);
      expect(controller.gesturesEnabled, isTrue);
    });

    test('blur background and its strength', () async {
      await controller.setBackground(BackgroundType.blur);
      await controller.setBlurStrength(0.8, done: true);

      final (c, next) = await relaunch();
      expect(c.backgroundType, BackgroundType.blur);
      expect(next.backgrounds, [BackgroundType.blur]);
      expect(next.blurStrengths, [0.8]);
    });

    test('a background photo is copied to app storage and restored', () async {
      final picked = File('${photosDir.path}/picked.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      await controller.setBackground(BackgroundType.image, path: picked.path);
      final saved = settings.values[RecorderController.backgroundPathKey]!;
      expect(saved, startsWith('${backgroundsDir.path}/'));
      expect(File(saved).readAsBytesSync(), [1, 2, 3]);

      picked.deleteSync(); // The picker's temporary copy is gone.
      final (c, next) = await relaunch();
      expect(c.backgroundType, BackgroundType.image);
      expect(next.backgroundPaths, [saved]);
    });

    test('a new background replaces the old copy', () async {
      final first = File('${photosDir.path}/a.jpg')..writeAsBytesSync([1]);
      final second = File('${photosDir.path}/b.mp4')..writeAsBytesSync([2]);
      await controller.setBackground(BackgroundType.image, path: first.path);
      await controller.setBackground(BackgroundType.video, path: second.path);
      expect(backgroundsDir.listSync(), hasLength(1));

      await controller.setBackground(BackgroundType.none);
      expect(backgroundsDir.listSync(), isEmpty);
      final (c, next) = await relaunch();
      expect(c.backgroundType, BackgroundType.none);
      expect(next.backgrounds, isEmpty);
    });

    test('a background file that is gone falls back to none', () async {
      settings.values[RecorderController.backgroundTypeKey] = 'video';
      settings.values[RecorderController.backgroundPathKey] = '/gone.mp4';

      final (c, next) = await relaunch();
      expect(c.backgroundType, BackgroundType.none);
      expect(next.backgrounds, isEmpty);
    });

    test('gestures are not turned on if the app left meanwhile', () async {
      await controller.toggleGestures();
      lifecycle = AppLifecycleState.paused;

      final (c, next) = await relaunch();
      expect(c.gesturesEnabled, isFalse);
      expect(next.handTrackingCalls, isEmpty);
      expect(c.gesturesPreferred, isTrue, reason: 'kept for next launch');
      expect(settings.values[RecorderController.gesturesEnabledKey], 'true');
    });

    test('nor after a camera restart in the background', () async {
      await controller.toggleGestures();
      lifecycle = AppLifecycleState.inactive;
      await controller.changeResolution(VideoResolution.p720);
      expect(controller.gesturesEnabled, isFalse);
      expect(controller.gesturesPreferred, isTrue);
    });

    test(
      'a background the camera cannot load is dropped and forgotten',
      () async {
        final picked = File('${photosDir.path}/bad.jpg')..writeAsBytesSync([0]);
        await controller.setBackground(BackgroundType.image, path: picked.path);
        await controller.setBeautyPersist(true);
        await controller.setBeautySmoothing(0.5, done: true);
        expect(backgroundsDir.listSync(), hasLength(1));

        final next = FakeBgCamera()..failSetBackground = true;
        final c = RecorderController(
          camera: next,
          settings: settings,
          photosDirProvider: () async => photosDir,
          backgroundsDirProvider: () async => backgroundsDir,
          lifecycleState: () => lifecycle,
        );
        await c.initialize();
        addTearDown(c.dispose);
        expect(c.error, isNull, reason: 'the camera itself opened');
        expect(c.preview, isNotNull);
        expect(c.backgroundType, BackgroundType.none);
        expect(next.beauties, [(0.5, 0.0)], reason: 'beauty still applied');
        expect(settings.values[RecorderController.backgroundTypeKey], 'none');
        expect(backgroundsDir.listSync(), isEmpty, reason: 'copy deleted');

        // The launch after that opens with no background at all.
        final (again, third) = await relaunch();
        expect(again.backgroundType, BackgroundType.none);
        expect(third.backgrounds, isEmpty);
      },
    );

    test('overlapping background saves keep only the last choice', () async {
      final first = File('${photosDir.path}/a.mp4')..writeAsBytesSync([1]);
      final second = File('${photosDir.path}/b.jpg')..writeAsBytesSync([2]);
      final slow = Completer<void>();
      var calls = 0;
      final c = RecorderController(
        camera: FakeBgCamera(),
        settings: settings,
        photosDirProvider: () async => photosDir,
        // The first save (a big video) is still copying when the second
        // one runs.
        backgroundsDirProvider: () async {
          if (calls++ == 0) await slow.future;
          return backgroundsDir;
        },
        lifecycleState: () => lifecycle,
      );
      await c.initialize();
      addTearDown(c.dispose);

      final firstSave = c.setBackground(BackgroundType.video, path: first.path);
      await Future<void>.delayed(Duration.zero);
      await c.setBackground(BackgroundType.image, path: second.path);
      slow.complete();
      await firstSave;

      final saved = settings.values[RecorderController.backgroundPathKey]!;
      expect(settings.values[RecorderController.backgroundTypeKey], 'image');
      expect(File(saved).readAsBytesSync(), [2]);
      expect([for (final f in backgroundsDir.listSync()) f.path], [saved]);

      final (again, next) = await relaunch();
      expect(again.backgroundType, BackgroundType.image);
      expect(next.backgroundPaths, [saved]);
    });

    test('capture mode and gesture actions', () async {
      await controller.setCaptureMode(CaptureMode.photo);
      await controller.setGestureAction(
        HandGesture.openPalm,
        GestureAction.none,
      );

      final (c, _) = await relaunch();
      expect(c.captureMode, CaptureMode.photo);
      expect(c.gestureActions[HandGesture.openPalm], GestureAction.none);
    });
  });

  group('teleprompter', () {
    /// The next launch of the app, on the same settings and scripts folder.
    Future<RecorderController> relaunch() async {
      final c = RecorderController(
        camera: FakeBgCamera(),
        settings: settings,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await c.initialize();
      addTearDown(c.dispose);
      return c;
    }

    File scriptsFile() =>
        File('${scriptsDir.path}/${RecorderController.scriptsFileName}');

    test('starts off, with default speed and size and no script', () {
      expect(controller.teleprompterEnabled, isFalse);
      expect(controller.teleprompterSpeed, 40);
      expect(controller.teleprompterFontSize, 22);
      expect(controller.scripts, isEmpty);
      expect(controller.selectedScriptId, isNull);
      expect(controller.teleprompterVisible, isFalse);
    });

    test('restores the four saved settings and the scripts file', () async {
      scriptsDir.createSync(recursive: true);
      scriptsFile().writeAsStringSync(
        encodeScripts(const [Script(id: 'a', name: 'A', text: 'Hello')]),
      );
      settings.values
        ..[RecorderController.teleprompterEnabledKey] = 'true'
        ..[RecorderController.teleprompterSpeedKey] = '75.5'
        ..[RecorderController.teleprompterFontSizeKey] = '30.0'
        ..[RecorderController.teleprompterScriptIdKey] = 'a';

      final c = await relaunch();
      expect(c.teleprompterEnabled, isTrue);
      expect(c.teleprompterSpeed, 75.5);
      expect(c.teleprompterFontSize, 30);
      expect(c.scripts.single.name, 'A');
      expect(c.selectedScriptId, 'a');
      expect(c.activeScriptText, 'Hello');
      expect(c.teleprompterVisible, isTrue);
    });

    test('out-of-range or corrupt saved values are kept sane', () async {
      scriptsDir.createSync(recursive: true);
      scriptsFile().writeAsStringSync('{broken');
      settings.values
        ..[RecorderController.teleprompterSpeedKey] = '999'
        ..[RecorderController.teleprompterFontSizeKey] = 'big'
        ..[RecorderController.teleprompterScriptIdKey] = 'gone';

      final c = await relaunch();
      expect(c.teleprompterSpeed, RecorderController.maxTeleprompterSpeed);
      expect(c.teleprompterFontSize, 22);
      expect(c.scripts, isEmpty);
      expect(c.selectedScriptId, isNull, reason: 'orphan selection dropped');
      expect(c.preview, isNotNull);
    });

    test('a corrupt scripts file is set aside, not overwritten', () async {
      scriptsDir.createSync(recursive: true);
      scriptsFile().writeAsStringSync('{broken');

      final c = await relaunch();
      expect(c.scripts, isEmpty);
      expect(scriptsFile().existsSync(), isFalse);
      expect(
        File('${scriptsFile().path}.bak').readAsStringSync(),
        '{broken',
        reason: 'the unreadable library is kept for recovery',
      );

      await c.saveScript(name: 'New', text: 'Fresh');
      expect(decodeScripts(scriptsFile().readAsStringSync()), hasLength(1));
      expect(File('${scriptsFile().path}.bak').existsSync(), isTrue);
    });

    test('switching capture mode stops the scrolling', () async {
      await controller.setQuickScript('Line');
      controller.toggleTeleprompterPlaying();
      expect(controller.teleprompterPlaying, isTrue);

      await controller.setCaptureMode(CaptureMode.photo);
      expect(controller.teleprompterPlaying, isFalse);
    });

    test('a failing scripts folder does not block the camera', () async {
      settings.values[RecorderController.teleprompterEnabledKey] = 'true';
      final c = RecorderController(
        camera: FakeBgCamera(),
        settings: settings,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => throw const FileSystemException('no'),
      );
      await c.initialize();
      addTearDown(c.dispose);
      expect(c.preview, isNotNull);
      expect(c.error, isNull);
      expect(c.teleprompterEnabled, isTrue);
      expect(c.scripts, isEmpty);
    });

    test('speed and size apply live and are remembered on release', () async {
      await controller.setTeleprompterSpeed(60);
      await controller.setTeleprompterFontSize(28);
      expect(controller.teleprompterSpeed, 60);
      expect(controller.teleprompterFontSize, 28);
      expect(
        settings.values.containsKey(RecorderController.teleprompterSpeedKey),
        isFalse,
      );
      expect(
        settings.values.containsKey(RecorderController.teleprompterFontSizeKey),
        isFalse,
      );

      await controller.setTeleprompterSpeed(65, done: true);
      await controller.setTeleprompterFontSize(500, done: true);
      expect(settings.values[RecorderController.teleprompterSpeedKey], '65.0');
      expect(
        settings.values[RecorderController.teleprompterFontSizeKey],
        '36.0',
        reason: 'clamped',
      );
    });

    test('enabled is remembered at once', () async {
      await controller.setTeleprompterEnabled(true);
      expect(
        settings.values[RecorderController.teleprompterEnabledKey],
        'true',
      );
      expect((await relaunch()).teleprompterEnabled, isTrue);
    });

    test(
      'saved scripts are written to the file and survive a relaunch',
      () async {
        final first = await controller.saveScript(name: 'One', text: 'First');
        final second = await controller.saveScript(name: 'Two', text: 'Second');
        expect(controller.selectedScriptId, second.id, reason: 'auto-selected');
        expect(decodeScripts(scriptsFile().readAsStringSync()), [
          first,
          second,
        ]);

        // Editing keeps the place in the list.
        await controller.saveScript(id: first.id, name: 'Uno', text: 'Primero');
        expect([for (final s in controller.scripts) s.name], ['Uno', 'Two']);
        expect(controller.selectedScriptId, first.id);

        final c = await relaunch();
        expect([for (final s in c.scripts) s.name], ['Uno', 'Two']);
        expect(c.selectedScriptId, first.id);
        expect(c.activeScriptText, 'Primero');
      },
    );

    test(
      'deleting a script rewrites the file and clears its selection',
      () async {
        final first = await controller.saveScript(name: 'One', text: 'First');
        final second = await controller.saveScript(name: 'Two', text: 'Second');

        await controller.deleteScript(first.id);
        expect(controller.selectedScriptId, second.id, reason: 'not the one');
        await controller.deleteScript(second.id);
        expect(controller.selectedScriptId, isNull);
        expect(controller.activeScriptText, isNull);
        expect(decodeScripts(scriptsFile().readAsStringSync()), isEmpty);

        final c = await relaunch();
        expect(c.scripts, isEmpty);
        expect(c.selectedScriptId, isNull);
      },
    );

    test('the quick script is shown but never saved', () async {
      await controller.saveScript(name: 'Kept', text: 'Kept text');
      await controller.setQuickScript('Just for now');
      expect(controller.selectedScriptId, '');
      expect(controller.activeScriptText, 'Just for now');
      expect(scriptsFile().readAsStringSync(), isNot(contains('Just for now')));
      expect(
        settings.values.values.any((v) => v.contains('Just for now')),
        isFalse,
      );

      final c = await relaunch();
      expect(c.quickScriptText, isNull);
      expect(c.selectedScriptId, isNull, reason: 'the quick one is gone');
      expect(c.scripts.single.name, 'Kept');
    });

    test('recording starts the scroll and stopping pauses it', () async {
      expect(controller.teleprompterPlaying, isFalse);
      await controller.startSegment();
      expect(controller.teleprompterPlaying, isTrue);
      await controller.stopSegment();
      expect(controller.teleprompterPlaying, isFalse);

      controller.toggleTeleprompterPlaying();
      expect(controller.teleprompterPlaying, isTrue, reason: 'manual play');
      controller.toggleTeleprompterPlaying();
      expect(controller.teleprompterPlaying, isFalse);
    });

    test('a failed start pauses the scroll again', () async {
      final failing = _FailingStart();
      final c = RecorderController(
        camera: failing,
        settings: settings,
        photosDirProvider: () async => photosDir,
        scriptsDirProvider: () async => scriptsDir,
      );
      await c.initialize();
      addTearDown(c.dispose);
      await c.startSegment();
      expect(c.teleprompterPlaying, isFalse);
    });

    test('shown only when on, in video mode, with a script', () async {
      await controller.setQuickScript('Text');
      expect(controller.teleprompterVisible, isFalse, reason: 'disabled');

      await controller.setTeleprompterEnabled(true);
      expect(controller.teleprompterVisible, isTrue);

      await controller.setCaptureMode(CaptureMode.photo);
      expect(controller.teleprompterVisible, isFalse, reason: 'photo mode');

      await controller.setCaptureMode(CaptureMode.video);
      await controller.selectScript(null);
      expect(controller.teleprompterVisible, isFalse, reason: 'no script');
    });
  });

  group('voice follow', () {
    const text = 'Hello there my friends. Today we talk about cameras.';

    Future<void> showScript() async {
      await controller.setTeleprompterEnabled(true);
      await controller.setQuickScript(text);
    }

    /// Lets the async start of voice follow finish.
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('is preferred by default and starts when the script plays', () async {
      expect(controller.voiceFollowPreferred, isTrue);
      expect(controller.voiceFollowAvailable, isTrue);
      await showScript();
      expect(camera.voiceFollowCalls, isEmpty, reason: 'not playing yet');

      controller.voiceLocale = 'es-MX';
      controller.toggleTeleprompterPlaying();
      await settle();
      expect(camera.voiceFollowCalls, [(true, 'es-MX')]);
      expect(controller.speechCharIndex, 0);

      camera.speech.add(const SpeechUpdate(words: ['hello', 'there']));
      await settle();
      // The last word heard may still change, so it waits.
      expect(controller.speechCharIndex, text.indexOf('there'));
      camera.speech.add(
        const SpeechUpdate(words: ['hello', 'there', 'my', 'friends']),
      );
      await settle();
      expect(controller.speechCharIndex, text.indexOf('friends'));

      controller.toggleTeleprompterPlaying();
      await settle();
      expect(camera.voiceFollowCalls.last, (false, 'en'));
      expect(controller.speechCharIndex, isNull);
      camera.speech.add(const SpeechUpdate(words: ['today'], reset: true));
      await settle();
      expect(controller.speechCharIndex, isNull, reason: 'unsubscribed');
    });

    test('recording starts it and stopping stops it', () async {
      await showScript();
      await controller.startSegment();
      await settle();
      expect(camera.voiceFollowCalls, [(true, 'en')]);
      expect(controller.speechCharIndex, isNotNull);
      await controller.stopSegment();
      await settle();
      expect(camera.voiceFollowCalls.last.$1, isFalse);
      expect(controller.speechCharIndex, isNull);
    });

    test('stops on a switch to photo mode', () async {
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      await controller.setCaptureMode(CaptureMode.photo);
      await settle();
      expect(camera.voiceFollowCalls.last.$1, isFalse);
      expect(controller.speechCharIndex, isNull);
    });

    test('stops when the teleprompter is turned off', () async {
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      await controller.setTeleprompterEnabled(false);
      await settle();
      expect(camera.voiceFollowCalls.last.$1, isFalse);
      expect(controller.speechCharIndex, isNull);
    });

    for (final code in ['speech_unsupported', 'speech_denied']) {
      test('$code falls back to the timed scroll', () async {
        camera.voiceFollowError = PlatformException(code: code);
        await showScript();
        controller.toggleTeleprompterPlaying();
        await settle();
        expect(controller.voiceFollowAvailable, isFalse);
        expect(controller.speechCharIndex, isNull);
        expect(controller.teleprompterPlaying, isTrue);

        // Not tried again on the next play.
        controller.toggleTeleprompterPlaying();
        controller.toggleTeleprompterPlaying();
        await settle();
        expect(camera.voiceFollowCalls.where((c) => c.$1), hasLength(1));
      });
    }

    test('a missing plugin counts as unavailable', () async {
      camera.voiceFollowError = MissingPluginException();
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      expect(controller.voiceFollowAvailable, isFalse);
      expect(controller.speechCharIndex, isNull);
    });

    test('toggling it off stops it and is remembered', () async {
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      await controller.toggleVoiceFollow();
      await settle();
      expect(controller.voiceFollowPreferred, isFalse);
      expect(camera.voiceFollowCalls.last.$1, isFalse);
      expect(controller.speechCharIndex, isNull);
      expect(settings.values[RecorderController.voiceFollowKey], 'false');

      final next = RecorderController(
        camera: FakeBgCamera(),
        settings: settings,
        photosDirProvider: () async => photosDir,
        scriptsDirProvider: () async => scriptsDir,
      );
      await next.initialize();
      addTearDown(next.dispose);
      expect(next.voiceFollowPreferred, isFalse);

      await controller.toggleVoiceFollow();
      await settle();
      expect(controller.voiceFollowPreferred, isTrue);
      expect(camera.voiceFollowCalls.last.$1, isTrue, reason: 'still playing');
    });

    test('another script while playing starts over on it', () async {
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      camera.speech.add(const SpeechUpdate(words: ['hello', 'there']));
      await settle();
      expect(controller.speechCharIndex, greaterThan(0));

      await controller.setQuickScript('Hello again everyone');
      expect(controller.speechCharIndex, 0);
      // What was heard before does not count against the new script.
      camera.speech.add(
        const SpeechUpdate(words: ['hello', 'there', 'hello', 'again']),
      );
      await settle();
      expect(controller.speechCharIndex, 'Hello '.length);
      expect(camera.voiceFollowCalls.where((c) => c.$1), hasLength(1));
    });

    test('seekSpeech moves the reading position', () async {
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      controller.seekSpeech(text.indexOf('Today'));
      expect(controller.speechCharIndex, text.indexOf('Today'));
      camera.speech.add(const SpeechUpdate(words: ['today', 'we']));
      await settle();
      expect(controller.speechCharIndex, text.indexOf('we'));
    });

    test('editing the saved script shown keeps the place', () async {
      await controller.setTeleprompterEnabled(true);
      final saved = await controller.saveScript(name: 'Talk', text: text);
      controller.toggleTeleprompterPlaying();
      await settle();
      controller.seekSpeech(text.indexOf('Today'));

      await controller.saveScript(
        id: saved.id,
        name: 'Talk',
        text: '$text And more.',
      );
      expect(controller.speechCharIndex, text.indexOf('Today'));

      // Another saved script starts over.
      await controller.saveScript(name: 'Other', text: 'Fresh start here.');
      expect(controller.speechCharIndex, 0);
    });

    test('a passing failure falls back for this play only', () async {
      camera.voiceFollowError = PlatformException(code: 'speech_unavailable');
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      expect(controller.voiceFollowAvailable, isTrue);
      expect(controller.voiceFollowActive, isFalse, reason: 'timed scroll');
      expect(controller.speechCharIndex, isNull);
      await settle();
      expect(
        camera.voiceFollowCalls.where((c) => c.$1),
        hasLength(1),
        reason: 'no retry while still playing',
      );

      camera.voiceFollowError = null;
      controller.toggleTeleprompterPlaying();
      controller.toggleTeleprompterPlaying();
      await settle();
      expect(camera.voiceFollowCalls.where((c) => c.$1), hasLength(2));
      expect(controller.voiceFollowActive, isTrue);
      expect(controller.speechCharIndex, 0);
    });

    test('dispose stops it', () async {
      await showScript();
      controller.toggleTeleprompterPlaying();
      await settle();
      controller.dispose();
      expect(camera.voiceFollowCalls.last.$1, isFalse);
    });
  });

  group('beauty look', () {
    late FakeLookProcessor looks;
    late RecorderController c;

    setUp(() async {
      looks = FakeLookProcessor();
      c = RecorderController(
        camera: camera,
        settings: settings,
        lookProcessor: looks,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await c.initialize();
      await c.setCaptureMode(CaptureMode.photo);
    });

    tearDown(() => c.dispose());

    test('a look renders natively and skips the Dart photo pass', () async {
      await c.setBeautyLook('Foxy Eyes');
      expect(settings.values[RecorderController.beautyLookKey], 'Foxy Eyes');
      expect(c.beautyActive, isTrue);
      // The whole preset went to the camera, with the look's colors.
      final call = camera.engineBeautyCalls.last;
      expect(call.$1[Mk.eyeliner], greaterThan(0));
      expect(call.$2, isNotEmpty);

      await c.takePhoto();
      expect(looks.applied, isEmpty, reason: 'nothing left for Dart');
      expect(c.photoLookPending(c.photos.single.path), isFalse);
    });

    test('the AI blemish slider still runs the Dart photo pass', () async {
      await c.setBeautyPhotoParam('skin.blemishes', 0.6, done: true);
      looks.gate = Completer<bool>();
      await c.takePhoto();
      final path = c.photos.single.path;
      expect(looks.applied, hasLength(1));
      expect(
        looks.applied.single.$2.value('skin.blemishes', BeautyParams.allFaces),
        0.6,
      );
      expect(c.photoLookPending(path), isTrue);
      looks.gate!.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(c.photoLookPending(path), isFalse);
    });

    test('a custom slider clears the look chip and goes native', () async {
      await c.setBeautyLook('Foxy Eyes');
      await c.setBeautyPhotoParam(Fx.teeth, 0.7, done: true);
      expect(c.beautyLook, isEmpty);
      expect(
        settings.values[RecorderController.beautyPhotoParamsKey],
        contains(Fx.teeth),
      );
      // Teeth whitening renders natively; custom values lose the look's
      // makeup colors.
      final call = camera.engineBeautyCalls.last;
      expect(call.$1[Fx.teeth], 0.7);
      expect(call.$2, isEmpty);

      await c.takePhoto();
      expect(looks.applied, isEmpty);
    });

    test('corrupt stored params fall back to empty', () async {
      settings.values[RecorderController.beautyPhotoParamsKey] = 'not json';
      final next = RecorderController(
        camera: camera,
        settings: settings,
        lookProcessor: looks,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await next.initialize();
      expect(next.beautyPhotoParams, isEmpty);
      next.dispose();
    });

    test('no look, no processing', () async {
      await c.takePhoto();
      expect(looks.applied, isEmpty);
      expect(c.photoLookPending(c.photos.single.path), isFalse);
    });

    test('a failed look keeps the photo and clears the spinner', () async {
      await c.setBeautyPhotoParam('skin.blemishes', 0.5, done: true);
      looks.gate = Completer<bool>();
      await c.takePhoto();
      looks.gate!.completeError(StateError('render failed'));
      await Future<void>.delayed(Duration.zero);
      expect(c.photos, hasLength(1));
      expect(c.photoLookPending(c.photos.single.path), isFalse);
    });

    test(
      'stopping a segment with effects retouches it and gates actions',
      () async {
        final retoucher = FakeVideoRetoucher();
        final v = RecorderController(
          camera: camera,
          settings: settings,
          lookProcessor: looks,
          videoRetoucher: retoucher,
          photosDirProvider: () async => photosDir,
          backgroundsDirProvider: () async => backgroundsDir,
          scriptsDirProvider: () async => scriptsDir,
          lifecycleState: () => lifecycle,
        );
        await v.initialize();
        await v.setCaptureMode(CaptureMode.video);
        // Only the AI stage still needs the Dart pass over the file.
        await v.setBeautyPhotoParam('skin.blemishes', 0.5, done: true);

        retoucher.gate = Completer<String?>();
        await v.startSegment();
        await v.stopSegment();
        // The retouch queue starts the job on the next microtask.
        await Future<void>.delayed(Duration.zero);
        final path = v.segments.single.path;
        expect(retoucher.retouched.single.$1, path);
        expect(v.segmentRetouchProgress(path), 0.5);
        expect(v.retouchBusy, isTrue);

        // Mid-retouch the segment can't be deleted.
        v.removeSegmentAt(0);
        expect(v.segments, hasLength(1));

        retoucher.gate!.complete(null);
        await Future<void>.delayed(Duration.zero);
        expect(v.retouchBusy, isFalse);
        expect(v.segmentRetouchProgress(path), isNull);
        v.dispose();
      },
    );

    test('a failed retouch keeps the segment and reports it', () async {
      final retoucher = FakeVideoRetoucher();
      final v = RecorderController(
        camera: camera,
        settings: settings,
        lookProcessor: looks,
        videoRetoucher: retoucher,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await v.initialize();
      await v.setCaptureMode(CaptureMode.video);
      await v.setBeautyPhotoParam('skin.blemishes', 0.6, done: true);

      v.retouchRetryDelay = Duration.zero;
      retoucher.gate = Completer<String?>();
      await v.startSegment();
      await v.stopSegment();
      await Future<void>.delayed(Duration.zero);
      retoucher.gate!.completeError(StateError('encode failed'));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(v.segments, hasLength(1));
      expect(v.error, RecorderError.beautyVideoFailed);
      expect(v.retouchBusy, isFalse);
      v.dispose();
    });

    test('no effects, no retouch', () async {
      final retoucher = FakeVideoRetoucher();
      final v = RecorderController(
        camera: camera,
        settings: settings,
        lookProcessor: looks,
        videoRetoucher: retoucher,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await v.initialize();
      await v.setCaptureMode(CaptureMode.video);
      await v.startSegment();
      await v.stopSegment();
      expect(retoucher.retouched, isEmpty);
      v.dispose();
    });

    test('reset clears the look everywhere', () async {
      await c.setBeautyLook('Natural');
      await c.resetBeauty();
      expect(c.beautyLook, isEmpty);
      expect(c.beautyPhotoParams, isEmpty);
      expect(settings.values[RecorderController.beautyLookKey], isEmpty);
      expect(settings.values[RecorderController.beautyPhotoParamsKey], '{}');
      await c.takePhoto();
      expect(looks.applied, isEmpty);
    });
  });

  group('beauty resolution cap', () {
    late RecorderController c;

    setUp(() async {
      camera = FakeBgCamera()
        ..supported = const [
          VideoResolution.p720,
          VideoResolution.p1080,
          VideoResolution.p2160,
        ];
      settings = MemorySettingsStore()
        ..values[RecorderController.resolutionKey] = 'p2160'
        ..values[RecorderController.resolutionMigratedKey] = 'true';
      c = RecorderController(
        camera: camera,
        settings: settings,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await c.initialize();
    });

    tearDown(() => c.dispose());

    test('a look drops 4K to 1080p/30 keeping the setting and takes', () async {
      expect(c.resolution, VideoResolution.p2160);
      await c.startSegment();
      await c.stopSegment();
      expect(c.segments, hasLength(1));

      await c.setBeautyLook('Foxy Eyes');

      expect(c.resolution, VideoResolution.p1080);
      expect(c.frameRate.fps, lessThanOrEqualTo(30));
      expect(c.beautyResolutionCapped, isTrue);
      expect(c.configuredResolution, VideoResolution.p2160);
      expect(settings.values[RecorderController.resolutionKey], 'p2160');
      expect(camera.initializedWith, VideoResolution.p1080);
      expect(c.segments, hasLength(1), reason: 'takes survive the cap');
      expect(camera.clearLeftoversCalls.last, isFalse);
      expect(c.notice, RecorderNotice.beautyCapped);
    });

    test('turning all beauty off restores the configured quality', () async {
      await c.setBeautyLook('Foxy Eyes');
      expect(c.resolution, VideoResolution.p1080);

      await c.resetBeauty();

      expect(c.resolution, VideoResolution.p2160);
      expect(c.beautyResolutionCapped, isFalse);
      expect(camera.initializedWith, VideoResolution.p2160);
      expect(c.notice, RecorderNotice.beautyCapRestored);
    });

    test('mid-recording the cap waits for the take to end', () async {
      final reopens = camera.disposeCount;
      await c.startSegment();
      await c.setBeautyLook('Foxy Eyes');
      expect(c.resolution, VideoResolution.p2160, reason: 'no reopen yet');
      expect(camera.disposeCount, reopens);

      await c.stopSegment();
      expect(c.segments, hasLength(1));
      expect(c.resolution, VideoResolution.p1080);
      expect(c.beautyResolutionCapped, isTrue);
    });

    test('at 1080p or below beauty changes nothing', () async {
      await c.changeResolution(VideoResolution.p1080);
      final reopens = camera.disposeCount;

      await c.setBeautyLook('Foxy Eyes');

      expect(c.resolution, VideoResolution.p1080);
      expect(c.beautyResolutionCapped, isFalse);
      expect(camera.disposeCount, reopens, reason: 'no reopen');
      expect(c.notice, isNull);
    });

    test(
      'picking 4K while capped stores the choice but stays at 1080p',
      () async {
        await c.changeResolution(VideoResolution.p1080);
        await c.setBeautyLook('Foxy Eyes');
        expect(c.beautyResolutionCapped, isFalse);

        await c.changeResolution(VideoResolution.p2160);

        expect(settings.values[RecorderController.resolutionKey], 'p2160');
        expect(c.configuredResolution, VideoResolution.p2160);
        expect(c.resolution, VideoResolution.p1080);
        expect(c.beautyResolutionCapped, isTrue);
        expect(c.notice, RecorderNotice.beautyCapped);
      },
    );

    test('photo mode escapes the cap; video mode brings it back', () async {
      await c.setBeautyLook('Foxy Eyes');
      expect(c.resolution, VideoResolution.p1080);

      await c.setCaptureMode(CaptureMode.photo);
      expect(c.resolution, VideoResolution.p2160, reason: 'full-size photos');
      expect(c.beautyResolutionCapped, isFalse);

      await c.setCaptureMode(CaptureMode.video);
      expect(c.resolution, VideoResolution.p1080);
      expect(c.beautyResolutionCapped, isTrue);
    });

    test('a restored session with persistent beauty starts capped', () async {
      await c.setBeautyPersist(true);
      await c.setBeautyLook('Foxy Eyes');

      final relaunch = FakeBgCamera()..supported = camera.supported;
      final again = RecorderController(
        camera: relaunch,
        settings: settings,
        photosDirProvider: () async => photosDir,
        backgroundsDirProvider: () async => backgroundsDir,
        scriptsDirProvider: () async => scriptsDir,
        lifecycleState: () => lifecycle,
      );
      await again.initialize();

      expect(again.resolution, VideoResolution.p1080);
      expect(again.configuredResolution, VideoResolution.p2160);
      expect(relaunch.initializedWith, VideoResolution.p1080);
      expect(again.notice, isNull, reason: 'no notice at startup');
      again.dispose();
    });
  });
}

/// The camera refuses to start recording.
class _FailingStart extends FakeBgCamera {
  @override
  Future<void> startSegment() async =>
      throw PlatformException(code: 'start_failed');
}

/// An open hand, palm to the camera, fingers up (y down).
/// 👌 for the camera: thumb and index tips touch, the rest extended.
final okJoints = [
  for (var i = 0; i < 21; i++)
    const {
      2: Offset(0.40, 0.68),
      3: Offset(0.41, 0.60),
      4: Offset(0.43, 0.55),
      6: Offset(0.42, 0.55),
      7: Offset(0.42, 0.53),
      8: Offset(0.43, 0.54),
    }[i] ??
        openPalmJoints[i],
];

final openPalmJoints = [
  const Offset(0.50, 0.80), // wrist
  const Offset(0.42, 0.75), const Offset(0.37, 0.70),
  const Offset(0.33, 0.65), const Offset(0.30, 0.60), // thumb
  const Offset(0.45, 0.62), const Offset(0.44, 0.54),
  const Offset(0.44, 0.49), const Offset(0.44, 0.45), // index
  const Offset(0.50, 0.61), const Offset(0.50, 0.52),
  const Offset(0.50, 0.46), const Offset(0.50, 0.42), // middle
  const Offset(0.55, 0.62), const Offset(0.56, 0.54),
  const Offset(0.56, 0.49), const Offset(0.56, 0.45), // ring
  const Offset(0.60, 0.64), const Offset(0.62, 0.58),
  const Offset(0.63, 0.54), const Offset(0.64, 0.51), // little
];

/// Records real files from [dir]: a.mp4 (with a.jpg), then b.mp4.
class _Files extends FakeBgCamera {
  _Files(this.dir);

  final Directory dir;
  int _n = 0;

  @override
  Future<RecordedSegment> stopSegment() async => _n++ == 0
      ? RecordedSegment(
          path: '${dir.path}/a.mp4',
          duration: const Duration(seconds: 2),
          thumbnailPath: '${dir.path}/a.jpg',
        )
      : RecordedSegment(
          path: '${dir.path}/b.mp4',
          duration: const Duration(seconds: 2),
        );
}
