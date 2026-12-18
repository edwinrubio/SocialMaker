import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Which physical camera to capture from.
enum CameraLens { front, back }

/// What is drawn behind the segmented person.
enum BackgroundType { none, image, video, blur }

/// Side of the second camera's window in dual mode, as a fraction of the
/// recorded frame. The window has the frame's aspect ratio, so it is square
/// in these units.
const pipSize = 0.28;

/// Where the window starts: right side, above the bottom controls.
const defaultPipOrigin = Offset(0.58, 0.42);

/// The window at [origin] (its top-left corner, in fractions of the frame,
/// kept inside it). The native renderer draws it there and the app's overlay
/// uses the same rect, so both always agree.
Rect pipRectAt(Offset origin) => Rect.fromLTWH(
  origin.dx.clamp(0.0, 1 - pipSize),
  origin.dy.clamp(0.0, 1 - pipSize),
  pipSize,
  pipSize,
);

/// Result of [BgCamera.shareToApp].
enum ShareOutcome {
  /// The app opened with the video loaded.
  opened,

  /// The app opened; the video was saved to Photos for the user to pick.
  openedSaved,

  notInstalled,
}

/// Frames per second of the recorded video.
enum VideoFrameRate {
  fps24(24),
  fps30(30),
  fps60(60);

  const VideoFrameRate(this.fps);

  final int fps;

  String get label => '$fps fps';
}

/// Output resolution of the recorded video (portrait).
enum VideoResolution {
  p720(720, 1280, '720p'),
  p1080(1080, 1920, '1080p'),
  p2160(2160, 3840, '4K');

  const VideoResolution(this.width, this.height, this.label);

  final int width;
  final int height;
  final String label;
}

/// Preview texture returned by [BgCamera.initialize].
@immutable
class CameraPreviewInfo {
  const CameraPreviewInfo({
    required this.textureId,
    required this.width,
    required this.height,
  });

  final int textureId;

  /// Size of the composited frame in pixels (portrait).
  final int width;
  final int height;

  double get aspectRatio => width / height;
}

/// A recorded video fragment on local storage.
@immutable
class RecordedSegment {
  const RecordedSegment({
    required this.path,
    required this.duration,
    this.thumbnailPath,
    this.start = Duration.zero,
    Duration? end,
    this.reactionOffsetMs,
  }) : _end = end; // ignore: prefer_initializing_formals

  final String path;

  /// Length of the recorded file.
  final Duration duration;

  /// JPEG of the fragment's first frame, when one could be extracted.
  final String? thumbnailPath;

  /// In reaction mode, where in the reacted-to video this take started,
  /// for mixing that video's audio in when merging.
  final int? reactionOffsetMs;

  /// Part of the file that goes into the video; the rest is trimmed away
  /// when merging. The file itself is never cut, so a trim can be undone.
  final Duration start;
  final Duration? _end;
  Duration get end => _end ?? duration;

  /// Length after trimming.
  Duration get length => end - start;

  bool get isTrimmed => start > Duration.zero || end < duration;

  RecordedSegment trimmed(Duration start, Duration end) => RecordedSegment(
    path: path,
    duration: duration,
    thumbnailPath: thumbnailPath,
    start: start < Duration.zero ? Duration.zero : start,
    end: end > duration ? duration : end,
    reactionOffsetMs: reactionOffsetMs,
  );
}

/// Playback state of the reacted-to video, from [BgCamera.reactionUpdates].
@immutable
class ReactionUpdate {
  const ReactionUpdate({required this.position, required this.ended});

  final Duration position;
  final bool ended;
}

/// One subtitle phrase and when it is shown.
@immutable
class Caption {
  const Caption({required this.start, required this.end, required this.text});

  final Duration start;
  final Duration end;
  final String text;

  Caption copyWith({String? text}) =>
      Caption(start: start, end: end, text: text ?? this.text);

  Map<String, Object> toMap() => {
    'startMs': start.inMilliseconds,
    'endMs': end.inMilliseconds,
    'text': text,
  };

  static Caption fromMap(Map<Object?, Object?> map) => Caption(
    start: Duration(milliseconds: map['startMs'] as int),
    end: Duration(milliseconds: map['endMs'] as int),
    text: map['text'] as String,
  );

  @override
  bool operator ==(Object other) =>
      other is Caption &&
      other.start == start &&
      other.end == end &&
      other.text == text;

  @override
  int get hashCode => Object.hash(start, end, text);
}

/// A photo saved by [BgCamera.takePhoto] in the app's persistent photos
/// folder (`getApplicationSupportDirectory()/photos`).
@immutable
class CapturedPhoto {
  const CapturedPhoto({required this.path, this.thumbnailPath});

  /// Full-resolution JPEG.
  final String path;

  /// Small JPEG preview (longest side 240 px), or null if it couldn't be
  /// written.
  final String? thumbnailPath;

  @override
  bool operator ==(Object other) =>
      other is CapturedPhoto &&
      other.path == path &&
      other.thumbnailPath == thumbnailPath;

  @override
  int get hashCode => Object.hash(path, thumbnailPath);

  @override
  String toString() => 'CapturedPhoto($path, thumbnail: $thumbnailPath)';
}

/// What the on-device speech recognizer has heard so far; see
/// [BgCamera.speechUpdates].
class SpeechUpdate {
  const SpeechUpdate({required this.words, this.reset = false});

  /// The words of the current recognition session, oldest first. Later
  /// updates can rewrite earlier words as the recognizer refines its guess.
  final List<String> words;

  /// True when a new recognition session started and [words] begins again.
  final bool reset;

  @override
  String toString() => 'SpeechUpdate(${words.length} words, reset: $reset)';
}

/// One downscaled composited preview frame (background and PiP included),
/// as shown on screen; see [BgCamera.previewFrames].
class PreviewFrame {
  const PreviewFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.timestampMs,
  });

  /// Tight-row BGRA pixels, [width] * [height] * 4 bytes.
  final Uint8List bytes;
  final int width;
  final int height;
  final int timestampMs;
}

/// An open frame-by-frame retouch of a recorded segment; see
/// [BgCamera.retouchBegin].
class RetouchSession {
  const RetouchSession({
    required this.id,
    required this.width,
    required this.height,
    required this.frameCount,
  });

  final String id;
  final int width;
  final int height;

  /// Estimated (duration x frame rate), for progress only.
  final int frameCount;
}

/// One decoded frame of a retouch session, tight-row RGBA.
class RetouchFrame {
  const RetouchFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.ptsMs,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int ptsMs;
}

/// Camera that segments the person and composites them over a background
/// natively, so both the preview and the recorded segments already have the
/// background replaced.
///
/// Call [requestPermissions] before [initialize].
class BgCamera {
  BgCamera({
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting EventChannel? handsChannel,
    @visibleForTesting EventChannel? speechChannel,
    @visibleForTesting EventChannel? framesChannel,
    @visibleForTesting EventChannel? reactionChannel,
    @visibleForTesting MethodChannel? faceChannel,
  }) : _channel = channel ?? const MethodChannel('bg_camera'),
       _faceChannel =
           faceChannel ?? const MethodChannel('beauty_studio/face_landmarker'),
       _handsChannel = handsChannel ?? const EventChannel('bg_camera/hands'),
       _framesChannel =
           framesChannel ?? const EventChannel('bg_camera/frames'),
       _speechChannel =
           speechChannel ?? const EventChannel('bg_camera/speech'),
       _reactionChannel =
           reactionChannel ?? const EventChannel('bg_camera/reaction');

  final MethodChannel _channel;
  final MethodChannel _faceChannel;
  final EventChannel _handsChannel;
  final EventChannel _framesChannel;
  final EventChannel _speechChannel;
  final EventChannel _reactionChannel;

  /// Asks for camera and microphone access; true when both are granted.
  Future<bool> requestPermissions() async =>
      await _channel.invokeMethod<bool>('requestPermissions') ?? false;

  /// Opens this app's page in the system settings, where the user can grant
  /// the camera and microphone access they previously denied.
  Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');

  /// Resolutions this device can record (camera and encoder).
  Future<List<VideoResolution>> supportedResolutions() async {
    final names =
        await _channel.invokeListMethod<String>('supportedResolutions') ??
        const <String>[];
    return [
      for (final resolution in VideoResolution.values)
        if (names.contains(resolution.name)) resolution,
    ];
  }

  /// Frame rates this device can record at [resolution].
  Future<List<VideoFrameRate>> supportedFrameRates(
    VideoResolution resolution,
  ) async {
    final rates =
        await _channel.invokeListMethod<int>('supportedFrameRates', {
          'resolution': resolution.name,
        }) ??
        const <int>[];
    return [
      for (final rate in VideoFrameRate.values)
        if (rates.contains(rate.fps)) rate,
    ];
  }

  Future<CameraPreviewInfo> initialize({
    CameraLens lens = CameraLens.front,
    VideoResolution resolution = VideoResolution.p1080,
    VideoFrameRate frameRate = VideoFrameRate.fps30,
    bool clearLeftovers = true,
  }) async {
    final info = await _invokeMap('initialize', {
      'lens': lens.name,
      'resolution': resolution.name,
      'frameRate': frameRate.fps,
      'clearLeftovers': clearLeftovers,
    });
    return CameraPreviewInfo(
      textureId: info['textureId'] as int,
      width: info['width'] as int,
      height: info['height'] as int,
    );
  }

  /// [path] is required for [BackgroundType.image] and [BackgroundType.video].
  /// [blurStrength] (0 subtle to 1 strong) applies to [BackgroundType.blur].
  Future<void> setBackground(
    BackgroundType type, {
    String? path,
    double blurStrength = 0.5,
  }) {
    assert(
      type == BackgroundType.none ||
          type == BackgroundType.blur ||
          path != null,
    );
    return _channel.invokeMethod<void>('setBackground', {
      'type': type.name,
      'path': path,
      'blurStrength': blurStrength.clamp(0.0, 1.0),
    });
  }

  /// Softens skin ([smoothing]) and lifts the tone ([brightness]) of the
  /// front camera, both from 0 (off) to 1 (strong). Applies to the preview,
  /// the recorded video and photos; all zeros turns the stage off entirely.
  Future<void> setBeauty({double smoothing = 0, double brightness = 0}) =>
      _channel.invokeMethod<void>('setBeauty', {
        'smoothing': smoothing.clamp(0.0, 1.0),
        'brightness': brightness.clamp(0.0, 1.0),
      });

  /// Works while recording; in dual mode it swaps the two cameras.
  Future<void> switchCamera() => _channel.invokeMethod<void>('switchCamera');

  /// Whether both cameras can record at once on this device.
  Future<bool> dualCameraSupported() async =>
      await _channel.invokeMethod<bool>('dualCameraSupported') ?? false;

  /// Sizes both cameras can record at once (empty without dual mode); 4K
  /// only on devices whose front and back cameras both offer it together.
  Future<List<VideoResolution>> dualCameraResolutions() async {
    final names =
        await _channel.invokeListMethod<String>('dualCameraResolutions') ??
        const <String>[];
    return [
      for (final resolution in VideoResolution.values)
        if (names.contains(resolution.name)) resolution,
    ];
  }

  /// Records the other camera in a window at [setPictureInPicture]'s rect.
  /// Not while recording.
  Future<void> setDualCamera(bool enabled) =>
      _channel.invokeMethod<void>('setDualCamera', {'enabled': enabled});

  /// [rect] in fractions of the frame; see [pipRectAt].
  Future<void> setPictureInPicture(Rect rect) => _channel.invokeMethod<void>(
    'setPictureInPicture',
    {'x': rect.left, 'y': rect.top, 'width': rect.width, 'height': rect.height},
  );

  /// [fraction] goes from 0 (no zoom) to 1 (the camera's useful maximum).
  Future<void> setZoom(double fraction) => _channel.invokeMethod<void>(
    'setZoom',
    {'fraction': fraction.clamp(0.0, 1.0)},
  );

  /// Whether the camera filling the frame has a torch (back cameras only).
  Future<bool> torchAvailable() async =>
      await _channel.invokeMethod<bool>('torchAvailable') ?? false;

  /// Turns the torch of the camera filling the frame on or off. Switching
  /// cameras turns it off.
  Future<void> setTorch(bool on) =>
      _channel.invokeMethod<void>('setTorch', {'on': on});

  /// Starts or stops looking for a hand in the camera filling the frame;
  /// results arrive on [handLandmarks].
  Future<void> setHandTracking(bool enabled) =>
      _channel.invokeMethod<void>('setHandTracking', {'enabled': enabled});

  /// About ten times a second while hand tracking is on: the 21 joints of
  /// one hand (MediaPipe order, wrist first) as fractions of the upright
  /// frame with y down, or null when no hand is seen.
  Stream<List<Offset>?> handLandmarks() =>
      _handsChannel.receiveBroadcastStream().map((event) {
        if (event is! List || event.length != 42) return null;
        return [
          for (var i = 0; i < 42; i += 2)
            Offset(
              (event[i] as num).toDouble(),
              (event[i + 1] as num).toDouble(),
            ),
        ];
      });

  /// Starts or stops live on-device speech recognition on the microphone
  /// feed (nothing ever leaves the phone). [locale] is a BCP-47 tag such as
  /// 'es' or 'en-US'. Fails with `speech_unsupported` when the device cannot
  /// recognize on-device in that language, `speech_denied` when the user
  /// refused the speech permission, `speech_unavailable` when the recognizer
  /// is momentarily out of service (worth retrying later), and
  /// `speech_cancelled` when a newer call superseded this one (harmless).
  Future<void> setVoiceFollow(bool enabled, {String locale = 'en'}) =>
      _channel.invokeMethod<void>('setVoiceFollow', {
        'enabled': enabled,
        'locale': locale,
      });

  /// While voice follow is on: the words heard so far in the current
  /// recognition session, oldest first. The recognizer refines its guess, so
  /// a new list can rewrite earlier words, and [SpeechUpdate.reset] marks a
  /// fresh session (the recognizer restarts itself every so often).
  Stream<SpeechUpdate> speechUpdates() =>
      _speechChannel.receiveBroadcastStream().map((event) {
        final map = event is Map ? event : const {};
        final words = map['words'];
        return SpeechUpdate(
          words: [
            if (words is List)
              for (final w in words)
                if (w is String) w,
          ],
          reset: map['reset'] == true,
        );
      });

  /// Appends [message] to the native diagnostics log (`tmp/bg_camera.log`
  /// on iOS) so Dart events line up with the native ones. Fire and forget:
  /// never throws, and is a no-op where the platform has no handler.
  Future<void> log(String message) async {
    try {
      await _channel.invokeMethod<void>('log', message);
    } on MissingPluginException {
      // No native handler (Android): nothing to log to.
    } on PlatformException {
      // Diagnostics must never break the caller.
    }
  }

  Future<void> startSegment() => _channel.invokeMethod<void>('startSegment');

  Future<RecordedSegment> stopSegment() async =>
      _segmentFrom(await _invokeMap('stopSegment'));

  /// Captures the current composited frame (background and picture in
  /// picture baked in) as a JPEG at the recording resolution, plus a small
  /// thumbnail, in the persistent photos folder. Fails with a `photo_failed`
  /// [PlatformException] before the first camera frame arrives.
  Future<CapturedPhoto> takePhoto() async =>
      _photoFrom(await _invokeMap('takePhoto'));

  /// Replaces the photo at [path] with [png] (re-encoded as a JPEG, written
  /// atomically over the same path) and regenerates its `<base>_thumb.jpg`
  /// thumbnail. Fails with an `update_failed` [PlatformException].
  Future<void> updatePhoto(String path, Uint8List png) =>
      _channel.invokeMethod<void>('updatePhoto', {'path': path, 'png': png});

  /// Turns the composited preview frame tap on or off; the frames arrive on
  /// [previewFrames].
  Future<void> setPreviewFrames(bool enabled) =>
      _channel.invokeMethod<void>('setPreviewFrames', {'enabled': enabled});

  /// Downscaled composited frames (as shown on screen: background and PiP
  /// included), ~12 fps, while [setPreviewFrames] is on. For the live
  /// beauty overlay.
  Stream<PreviewFrame> previewFrames() =>
      _framesChannel.receiveBroadcastStream().map((event) {
        final map = event is Map ? event : const {};
        return PreviewFrame(
          bytes: map['image'] is Uint8List ? map['image'] as Uint8List : Uint8List(0),
          width: map['width'] is int ? map['width'] as int : 0,
          height: map['height'] is int ? map['height'] as int : 0,
          timestampMs: map['timestampMs'] is int ? map['timestampMs'] as int : 0,
        );
      });

  /// Engine beauty sliders rendered natively per frame (preview, recording
  /// and photos alike): currently the makeup layers. [colors] are 0xRRGGBB
  /// per makeup key (a look's palette).
  Future<void> setEngineBeauty(
    Map<String, double> params, {
    Map<String, int> colors = const {},
  }) => _channel.invokeMethod<void>('setEngineBeauty', {
    'params': params,
    'colors': colors,
  });

  /// Opens the segment at [path] for frame-by-frame retouching. Pull frames
  /// with [retouchNext], push them back with [retouchWrite], close with
  /// [retouchFinish] (which keeps the original audio untouched).
  Future<RetouchSession> retouchBegin(String path) async {
    final info = await _invokeMap('retouchBegin', {'path': path});
    return RetouchSession(
      id: info['id'] as String,
      width: info['width'] as int,
      height: info['height'] as int,
      frameCount: info['frameCount'] as int,
    );
  }

  /// The next decoded frame of the retouch [session], or null after the
  /// last one. Pixels are tight-row RGBA.
  Future<RetouchFrame?> retouchNext(RetouchSession session) async {
    final info = await _invokeMap('retouchNext', {'id': session.id});
    if (info['done'] == true) return null;
    return RetouchFrame(
      bytes: info['image'] as Uint8List,
      width: info['width'] as int,
      height: info['height'] as int,
      ptsMs: info['ptsMs'] as int,
    );
  }

  /// Appends the processed RGBA frame with its original timestamp.
  Future<void> retouchWrite(
    RetouchSession session,
    Uint8List rgba,
    int ptsMs,
  ) => _channel.invokeMethod<void>('retouchWrite', {
    'id': session.id,
    'image': rgba,
    'ptsMs': ptsMs,
  });

  /// Copies the audio, swaps the retouched file over the original and
  /// refreshes its thumbnail; returns the new thumbnail path (if any).
  Future<String?> retouchFinish(RetouchSession session) async {
    final info = await _invokeMap('retouchFinish', {'id': session.id});
    return info['thumbnailPath'] as String?;
  }

  Future<void> retouchCancel(RetouchSession session) =>
      _channel.invokeMethod<void>('retouchCancel', {'id': session.id});

  /// Runs the native face landmarker on the upright raw RGBA [rgba] frame
  /// in VIDEO mode ([timestampMs] must increase per [stream]; each stream
  /// gets its own tracker) and returns the same raw JSON as [detectFaces].
  Future<String> detectFacesRgba(
    Uint8List rgba, {
    required int width,
    required int height,
    required int timestampMs,
    String stream = '',
  }) async =>
      await _faceChannel.invokeMethod<String>('detectRgba', {
        'image': rgba,
        'width': width,
        'height': height,
        'timestampMs': timestampMs,
        'stream': stream,
      }) ??
      '{"faces":[]}';

  /// Runs the native face landmarker on the encoded image [imageBytes] (PNG
  /// or JPEG) and returns its raw JSON
  /// (`{"faces": [{"points", "blendshapes", "matrix"}]}`), which
  /// `beauty_engine` parses.
  Future<String> detectFaces(Uint8List imageBytes) async =>
      await _faceChannel.invokeMethod<String>('detect', {
        'image': imageBytes,
      }) ??
      '{"faces":[]}';

  static CapturedPhoto _photoFrom(Map<Object?, Object?> info) => CapturedPhoto(
    path: info['path'] as String,
    thumbnailPath: info['thumbnailPath'] as String?,
  );

  /// Converts the video at [path] (e.g. from the gallery) to the size and
  /// frame rate being recorded, filling the frame, so it can be merged with
  /// the recorded fragments.
  Future<RecordedSegment> importVideo(String path) async =>
      _segmentFrom(await _invokeMap('importVideo', {'path': path}));

  static RecordedSegment _segmentFrom(Map<Object?, Object?> info) =>
      RecordedSegment(
        path: info['path'] as String,
        duration: Duration(milliseconds: info['durationMs'] as int),
        thumbnailPath: info['thumbnailPath'] as String?,
        reactionOffsetMs: info['reactionOffsetMs'] as int?,
      );

  /// Concatenates the trimmed part of each of [segments], in order, into a
  /// single video and returns its path.
  /// [reactionPath] is the reacted-to video: its audio is mixed into each
  /// fragment that carries a [RecordedSegment.reactionOffsetMs].
  Future<String> mergeSegments(
    List<RecordedSegment> segments, {
    String? reactionPath,
  }) async {
    final path = await _channel.invokeMethod<String>('mergeSegments', {
      'segments': [
        for (final s in segments)
          {
            'path': s.path,
            'startMs': s.start.inMilliseconds,
            'endMs': s.end.inMilliseconds,
            'reactionOffsetMs': ?s.reactionOffsetMs,
          },
      ],
      'reactionPath': ?reactionPath,
    });
    return path!;
  }

  /// Enters reaction mode on the video at [path] (null leaves it): the video
  /// fills the frame, paused, and the camera moves to the picture-in-picture
  /// window; recording plays it. Returns the video's length.
  Future<Duration> changeReaction(String? path) async {
    final info = await _invokeMap('setReaction', {'path': path});
    return Duration(milliseconds: info['durationMs'] as int? ?? 0);
  }

  /// Playback updates of the reacted-to video, about twice a second while
  /// it plays and once more at the end.
  Stream<ReactionUpdate> reactionUpdates() =>
      _reactionChannel.receiveBroadcastStream().map((event) {
        final map = event as Map<Object?, Object?>;
        return ReactionUpdate(
          position: Duration(milliseconds: map['positionMs'] as int? ?? 0),
          ended: map['ended'] as bool? ?? false,
        );
      });

  /// Re-renders the video at [path] played [speed] times faster, keeping
  /// the voice pitch, and returns the new file's path.
  Future<String> changeSpeed(String path, double speed) async {
    final result = await _channel.invokeMethod<String>('changeSpeed', {
      'path': path,
      'speed': speed,
    });
    return result!;
  }

  /// Whether on-device subtitles ([transcribe], [burnSubtitles]) exist here.
  Future<bool> subtitlesSupported() async =>
      await _channel.invokeMethod<bool>('subtitlesSupported') ?? false;

  /// Transcribes the speech in [path] on the device, as timed words (group
  /// them into phrases for display).
  /// [localeId] is a BCP-47 tag such as `es-CO`.
  Future<List<Caption>> transcribe(
    String path, {
    required String localeId,
  }) async {
    final list =
        await _channel.invokeListMethod<Map<Object?, Object?>>('transcribe', {
          'path': path,
          'locale': localeId,
        }) ??
        const [];
    return [for (final map in list) Caption.fromMap(map)];
  }

  /// Renders [captions] into a copy of the video at [path]; returns its path.
  Future<String> burnSubtitles(String path, List<Caption> captions) async {
    final result = await _channel.invokeMethod<String>('burnSubtitles', {
      'path': path,
      'captions': [for (final caption in captions) caption.toMap()],
    });
    return result!;
  }

  /// Opens [app] (`tiktok`, `instagram`, `youtube`) with the video.
  ///
  /// Android hands the file straight to the app. iOS saves it to Photos
  /// first: Instagram opens with it, TikTok and YouTube open with it as the
  /// newest video in their gallery ([ShareOutcome.openedSaved]).
  Future<ShareOutcome> shareToApp(String path, {required String app}) async {
    final outcome = await _channel.invokeMethod<String>('shareToApp', {
      'path': path,
      'app': app,
    });
    return ShareOutcome.values.firstWhere(
      (o) => o.name == outcome,
      orElse: () => ShareOutcome.notInstalled,
    );
  }

  Future<void> dispose() => _channel.invokeMethod<void>('dispose');

  Future<Map<Object?, Object?>> _invokeMap(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      method,
      arguments,
    );
    return result!;
  }
}
