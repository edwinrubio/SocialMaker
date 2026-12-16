import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('bg_camera');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'initialize':
              return {'textureId': 7, 'width': 720, 'height': 1280};
            case 'stopSegment':
              return {
                'path': '/tmp/a.mp4',
                'durationMs': 1500,
                'thumbnailPath': '/tmp/a.jpg',
              };
            case 'takePhoto':
              return {
                'path': '/photos/photo_1_2.jpg',
                'thumbnailPath': '/photos/photo_1_2_thumb.jpg',
              };
            case 'mergeSegments':
              return '/tmp/out.mp4';
            case 'supportedResolutions':
              return ['p720', 'p1080'];
            case 'dualCameraResolutions':
              return ['p1080', 'unknown', 'p720'];
            case 'transcribe':
              return [
                {'startMs': 0, 'endMs': 1200, 'text': 'Hola a todos'},
                {'startMs': 1500, 'endMs': 2800, 'text': 'bienvenidos'},
              ];
            case 'burnSubtitles':
              return '/tmp/subs.mp4';
            case 'changeSpeed':
              return '/tmp/fast.mp4';
          }
          return null;
        });
  });

  test('initialize returns preview info', () async {
    final info = await BgCamera().initialize(lens: CameraLens.back);

    expect(calls.single.arguments, {
      'lens': 'back',
      'resolution': 'p1080',
      'frameRate': 30,
      'clearLeftovers': true,
    });
    expect(info.textureId, 7);
    expect(info.aspectRatio, 720 / 1280);
  });

  test('stopSegment parses path and duration', () async {
    final segment = await BgCamera().stopSegment();

    expect(segment.path, '/tmp/a.mp4');
    expect(segment.duration, const Duration(milliseconds: 1500));
    expect(segment.thumbnailPath, '/tmp/a.jpg');
  });

  test('takePhoto returns the photo and its thumbnail', () async {
    final photo = await BgCamera().takePhoto();

    expect(calls.single.method, 'takePhoto');
    expect(
      photo,
      const CapturedPhoto(
        path: '/photos/photo_1_2.jpg',
        thumbnailPath: '/photos/photo_1_2_thumb.jpg',
      ),
    );
  });

  test('takePhoto tolerates a missing thumbnail', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return {'path': '/photos/photo_3_4.jpg', 'thumbnailPath': null};
        });

    final photo = await BgCamera().takePhoto();

    expect(photo.path, '/photos/photo_3_4.jpg');
    expect(photo.thumbnailPath, isNull);
  });

  test('takePhoto surfaces native failures', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(
            code: 'photo_failed',
            message: 'No camera frame yet',
          );
        });

    await expectLater(
      BgCamera().takePhoto(),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'photo_failed'),
      ),
    );
  });

  test('updatePhoto sends the path and the PNG bytes', () async {
    final png = Uint8List.fromList([137, 80, 78, 71]);
    await BgCamera().updatePhoto('/photos/photo_1_2.jpg', png);

    expect(calls.single.method, 'updatePhoto');
    expect(calls.single.arguments, {
      'path': '/photos/photo_1_2.jpg',
      'png': png,
    });
  });

  test('updatePhoto surfaces native failures', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'update_failed', message: 'bad png');
        });

    await expectLater(
      BgCamera().updatePhoto('/photos/x.jpg', Uint8List(0)),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'update_failed'),
      ),
    );
  });

  group('detectFaces', () {
    const faceChannel = MethodChannel('beauty_studio/face_landmarker');
    final faceCalls = <MethodCall>[];

    tearDown(() {
      faceCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(faceChannel, null);
    });

    test('calls detect with the image and returns the raw JSON', () async {
      const json = '{"width":4,"height":4,"faces":[]}';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(faceChannel, (call) async {
            faceCalls.add(call);
            return json;
          });
      final bytes = Uint8List.fromList([1, 2, 3]);

      final result = await BgCamera().detectFaces(bytes);

      expect(result, json);
      expect(faceCalls.single.method, 'detect');
      expect(faceCalls.single.arguments, {'image': bytes});
      expect(calls, isEmpty, reason: 'not on the main bg_camera channel');
    });

    test('a null reply reads as no faces', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(faceChannel, (call) async => null);

      expect(await BgCamera().detectFaces(Uint8List(0)), '{"faces":[]}');
    });
  });

  test('setBackground and mergeSegments send arguments', () async {
    final camera = BgCamera();
    await camera.setBackground(BackgroundType.image, path: '/tmp/bg.jpg');
    final merged = await camera.mergeSegments([
      const RecordedSegment(path: '/a.mp4', duration: Duration(seconds: 2)),
      const RecordedSegment(
        path: '/b.mp4',
        duration: Duration(seconds: 3),
      ).trimmed(
        const Duration(milliseconds: 250),
        const Duration(milliseconds: 2500),
      ),
    ]);

    expect(calls[0].arguments, {
      'type': 'image',
      'path': '/tmp/bg.jpg',
      'blurStrength': 0.5,
    });
    expect(calls[1].arguments, {
      'segments': [
        {'path': '/a.mp4', 'startMs': 0, 'endMs': 2000},
        {'path': '/b.mp4', 'startMs': 250, 'endMs': 2500},
      ],
    });
    expect(merged, '/tmp/out.mp4');
  });

  test('changeSpeed sends path and speed', () async {
    final out = await BgCamera().changeSpeed('/tmp/out.mp4', 1.5);

    expect(calls.single.arguments, {'path': '/tmp/out.mp4', 'speed': 1.5});
    expect(out, '/tmp/fast.mp4');
  });

  test('supportedResolutions keeps known values in order', () async {
    expect(await BgCamera().supportedResolutions(), [
      VideoResolution.p720,
      VideoResolution.p1080,
    ]);
  });

  test('dualCameraResolutions keeps known values in order', () async {
    expect(await BgCamera().dualCameraResolutions(), [
      VideoResolution.p720,
      VideoResolution.p1080,
    ]);
  });

  test('setZoom clamps the fraction', () async {
    await BgCamera().setZoom(1.7);
    expect(calls.single.arguments, {'fraction': 1.0});
  });

  test('setBeauty sends clamped intensities', () async {
    final camera = BgCamera();
    await camera.setBeauty(smoothing: 1.4, brightness: -0.2);
    await camera.setBeauty(brightness: 0.35);

    expect(calls.map((c) => c.method), ['setBeauty', 'setBeauty']);
    expect(calls[0].arguments, {'smoothing': 1.0, 'brightness': 0.0});
    expect(calls[1].arguments, {'smoothing': 0.0, 'brightness': 0.35});
  });

  test('transcribe parses captions and burnSubtitles sends them', () async {
    final camera = BgCamera();
    final captions = await camera.transcribe('/tmp/v.mp4', localeId: 'es-CO');

    expect(captions, [
      const Caption(
        start: Duration.zero,
        end: Duration(milliseconds: 1200),
        text: 'Hola a todos',
      ),
      const Caption(
        start: Duration(milliseconds: 1500),
        end: Duration(milliseconds: 2800),
        text: 'bienvenidos',
      ),
    ]);
    expect(calls.first.arguments, {'path': '/tmp/v.mp4', 'locale': 'es-CO'});

    final out = await camera.burnSubtitles('/tmp/v.mp4', [captions.first]);
    expect(out, '/tmp/subs.mp4');
    expect(calls.last.arguments, {
      'path': '/tmp/v.mp4',
      'captions': [
        {'startMs': 0, 'endMs': 1200, 'text': 'Hola a todos'},
      ],
    });
  });

  test('setVoiceFollow sends the switch and the locale', () async {
    final camera = BgCamera();
    await camera.setVoiceFollow(true, locale: 'es-CO');
    await camera.setVoiceFollow(false);
    expect(calls.map((c) => c.method), ['setVoiceFollow', 'setVoiceFollow']);
    expect(calls[0].arguments, {'enabled': true, 'locale': 'es-CO'});
    expect(calls[1].arguments, {'enabled': false, 'locale': 'en'});
  });

  test('setVoiceFollow surfaces native errors', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'speech_unsupported');
        });
    await expectLater(
      BgCamera().setVoiceFollow(true, locale: 'xx'),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'speech_unsupported',
        ),
      ),
    );
  });

  test('speechUpdates parses words and resets', () async {
    const speech = EventChannel('test/speech');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          speech,
          MockStreamHandler.inline(
            onListen: (arguments, sink) {
              sink.success({
                'words': ['Hola', 'a'],
                'reset': true,
              });
              sink.success({
                'words': ['Hola', 'a', 'todos', 7],
                'reset': false,
              });
              sink.success({'words': null});
              sink.endOfStream();
            },
          ),
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(speech, null),
    );

    final updates = await BgCamera(speechChannel: speech)
        .speechUpdates()
        .toList();
    expect(updates.map((u) => u.words), [
      ['Hola', 'a'],
      ['Hola', 'a', 'todos'],
      <String>[],
    ]);
    expect(updates.map((u) => u.reset), [true, false, false]);
  });
}
