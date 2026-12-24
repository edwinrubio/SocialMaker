import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:beauty_engine/beauty_engine.dart' show BeautyParams;
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, FileImage, WidgetsBinding;
import 'package:path_provider/path_provider.dart';

import '../beauty/photo_look.dart';
import '../beauty/video_retouch.dart';
import '../gestures/gesture_action.dart';
import '../gestures/gesture_debouncer.dart';
import '../gestures/hand_gesture.dart';
import '../photo/photo_revisions.dart';
import '../settings/settings_store.dart';
import '../teleprompter/script.dart';
import '../teleprompter/speech_matcher.dart';

/// What went wrong last; the screen shows it in the user's language.
enum RecorderError {
  permissions,
  cameraOpen,
  startFailed,
  stopFailed,
  importTooLong,
  importFailed,
  background,
  dualUnsupported,

  /// The current resolution is not available with both cameras.
  dualResolution,
  dualFailed,

  /// The camera had no frame to save yet, or writing it failed.
  photoFailed,

  /// The beauty effects found no face in the captured photo.
  beautyNoFace,

  /// The beauty effects could not be applied to the captured photo.
  beautyFailed,

  /// The beauty effects could not be rendered into the recorded video.
  beautyVideoFailed,
}

/// A transient heads-up (not an error); the screen shows it briefly.
enum RecorderNotice {
  /// Live beauty turned on above 1080p: recording dropped to 1080p / 30 fps.
  beautyCapped,

  /// All live beauty is off again: back to the configured quality.
  beautyCapRestored,
}

/// What the shutter makes: video fragments, or single photos of the
/// composited frame (background, blur, second camera included).
enum CaptureMode { video, photo }

/// State of a recording session: camera preview, the recorded fragments and
/// the selected background.
class RecorderController extends ChangeNotifier {
  RecorderController({
    BgCamera? camera,
    SettingsStore? settings,
    PhotoLookProcessor? lookProcessor,
    VideoRetouchService? videoRetoucher,
    this.maxDuration = const Duration(minutes: 10),
    Future<Directory> Function()? photosDirProvider,
    Future<Directory> Function()? backgroundsDirProvider,
    Future<Directory> Function()? scriptsDirProvider,
    AppLifecycleState? Function()? lifecycleState,
  }) : camera = camera ?? BgCamera(),
       settings = settings ?? PrefsSettingsStore(),
       lookProcessor = lookProcessor ?? PhotoLookProcessor(),
       videoRetoucher = videoRetoucher ?? VideoRetouchService(),
       _photosDirProvider = photosDirProvider ?? _defaultPhotosDir,
       _backgroundsDirProvider =
           backgroundsDirProvider ?? _defaultBackgroundsDir,
       _scriptsDirProvider = scriptsDirProvider ?? _defaultScriptsDir,
       _lifecycleState =
           lifecycleState ?? (() => WidgetsBinding.instance.lifecycleState);

  /// Whether the app is in front; tests inject it.
  final AppLifecycleState? Function() _lifecycleState;

  /// Null before the first lifecycle report (startup) counts as in front.
  bool get _inForeground {
    final state = _lifecycleState();
    return state == null || state == AppLifecycleState.resumed;
  }

  /// Where the camera writes photos (native uses the same folder); scanned
  /// on launch to bring back the photos not saved or deleted yet.
  final Future<Directory> Function() _photosDirProvider;

  static Future<Directory> _defaultPhotosDir() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/photos');

  /// Where the chosen background photo or video is copied, so it is still
  /// there on the next launch (the picker's copy is temporary).
  final Future<Directory> Function() _backgroundsDirProvider;

  static Future<Directory> _defaultBackgroundsDir() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/backgrounds');

  /// Where the saved teleprompter scripts live, as one [scriptsFileName].
  final Future<Directory> Function() _scriptsDirProvider;

  static Future<Directory> _defaultScriptsDir() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/scripts');

  static const scriptsFileName = 'scripts.json';

  static const resolutionKey = 'resolution';
  static const resolutionMigratedKey = 'resolution.migratedMax';
  static const blurStrengthKey = 'blur-strength';
  static const beautyPersistKey = 'beauty.persist';
  static const beautySmoothingKey = 'beauty-smoothing';
  static const beautyBrightnessKey = 'beauty-brightness';
  static const beautyLookKey = 'beauty-look';
  static const beautyPhotoParamsKey = 'beauty-photo-params';
  static const pipOriginKey = 'pip-origin';
  static const frameRateKey = 'frame-rate';
  static const captureModeKey = 'capture-mode';
  static const gestureActionsKey = 'gesture-actions';
  static const gesturesEnabledKey = 'gestures-enabled';
  static const backgroundTypeKey = 'background-type';
  static const backgroundPathKey = 'background-path';
  static const teleprompterEnabledKey = 'teleprompter-enabled';
  static const prompterThemeKey = 'teleprompter-screen-theme';
  static const teleprompterSpeedKey = 'teleprompter-speed';
  static const teleprompterFontSizeKey = 'teleprompter-font-size';

  /// '' for the quick script (or nothing), else a saved script's id.
  static const teleprompterScriptIdKey = 'teleprompter-script-id';
  static const voiceFollowKey = 'teleprompter-voice-follow';

  static const minTeleprompterSpeed = 10.0;
  static const maxTeleprompterSpeed = 120.0;
  static const minTeleprompterFontSize = 14.0;
  static const maxTeleprompterFontSize = 36.0;

  final BgCamera camera;
  final SettingsStore settings;
  final Duration maxDuration;

  CameraPreviewInfo? preview;
  RecorderError? error;
  BackgroundType backgroundType = BackgroundType.none;
  String? _backgroundPath;

  /// 0 (subtle) to 1 (strong), for [BackgroundType.blur].
  double blurStrength = 0.5;

  /// Front camera skin smoothing and tone lift, 0 (off) to 1 (strong).
  /// Whether beauty filters and makeup survive relaunching the app.
  bool beautyPersist = false;

  double beautySmoothing = 0;
  double beautyBrightness = 0;

  /// Name of the beauty look (a beauty_engine preset) applied to every
  /// captured photo, or '' for none. Looks run the full engine (makeup,
  /// reshape, retouch), which is too heavy per frame: video keeps the
  /// native skin chain driven by [beautySmoothing].
  String beautyLook = '';

  /// Engine slider values (key → intensity) applied to every captured
  /// photo. Picking a look seeds it with the preset's values; moving a
  /// slider afterwards keeps the values but clears [beautyLook] (custom),
  /// which also drops the look's makeup colors back to the engine's
  /// defaults.
  Map<String, double> beautyPhotoParams = {};

  /// Runs the look over just-captured photos; tests inject it.
  final PhotoLookProcessor lookProcessor;

  /// Re-renders recorded segments with the engine effects; tests inject it.
  final VideoRetouchService videoRetoucher;

  /// Retouch progress (0..1) by segment path while one is being
  /// re-rendered; the file still holds the plain recording meanwhile.
  final Map<String, double> _retouching = {};
  double? segmentRetouchProgress(String path) => _retouching[path];
  bool get retouchBusy => _retouching.isNotEmpty;

  /// Paths of photos whose look is still being applied (spinner on the
  /// strip; the file still has the unretouched pixels meanwhile).
  final Set<String> _pendingLooks = {};
  bool photoLookPending(String path) => _pendingLooks.contains(path);

  bool get beautyActive =>
      beautySmoothing > 0 ||
      beautyBrightness > 0 ||
      beautyLook.isNotEmpty ||
      beautyPhotoParams.isNotEmpty;

  /// Both cameras at once: the other one in a window at [pipOrigin]
  /// (top-left corner, fractions of the frame).
  bool dualSupported = false;
  bool dualEnabled = false;

  /// While the camera restarts for [toggleDual] (about a second).
  bool switchingDual = false;

  /// Sizes the device can record with both cameras (4K only on some).
  List<VideoResolution> dualResolutions = const [];
  Offset pipOrigin = defaultPipOrigin;

  VideoResolution resolution = VideoResolution.p1080;
  List<VideoResolution> supportedResolutions = const [];

  VideoFrameRate frameRate = VideoFrameRate.fps30;
  Map<VideoResolution, List<VideoFrameRate>> supportedFrameRates = const {};

  /// Rates available at [value] (30 fps when the device didn't say).
  List<VideoFrameRate> frameRatesFor(VideoResolution value) =>
      supportedFrameRates[value] ?? const [VideoFrameRate.fps30];

  double _lastZoom = 0;

  final List<RecordedSegment> _segments = [];
  List<RecordedSegment> get segments => List.unmodifiable(_segments);

  /// Fragment picked in the strip; the delete button removes it.
  int? selectedIndex;

  /// Fragment the next recording takes the place of (see [beginReplace]).
  int? replaceTarget;

  /// While a gallery video is converted for [replaceWithImported].
  bool importing = false;

  /// The camera filling the frame has a torch (back camera only).
  bool torchSupported = false;

  /// The flash is chosen: the torch lights while recording (not idle).
  bool torchOn = false;

  /// Whether the torch is lit right now.
  bool _torchLit = false;

  /// Video fragments or photos; remembered between launches.
  CaptureMode captureMode = CaptureMode.video;

  /// While the camera writes a photo.
  bool takingPhoto = false;

  /// Photos taken and not deleted yet, oldest first; they survive restarts.
  final List<CapturedPhoto> _photos = [];
  List<CapturedPhoto> get photos => List.unmodifiable(_photos);

  /// Photo picked in the photo strip.
  int? selectedPhotoIndex;
  bool _photosRestored = false;

  /// Seconds left before a photo is taken, or null with no countdown.
  int? countdownSeconds;
  Timer? _countdownTimer;

  /// Hands-free control: what each sign does (see [GestureAction]).
  bool gesturesEnabled = false;

  /// The user's own choice (see [setGesturesPreference]), remembered between
  /// launches. Leaving the app turns gestures off for safety without
  /// changing it, so they come back on the next launch.
  bool gesturesPreferred = false;

  /// Remembered between launches; ✋ captures and 👌 stops by default.
  Map<HandGesture, GestureAction> gestureActions = Map.of(
    defaultGestureActions,
  );

  /// The last sign acted on, shown briefly as feedback.
  HandGesture? lastGesture;
  Timer? _lastGestureTimer;
  StreamSubscription<List<Offset>?>? _hands;
  final _debouncer = GestureDebouncer();
  final Stopwatch _gestureClock = Stopwatch();

  /// Shows the script over the camera in video mode; remembered.
  bool teleprompterEnabled = false;

  /// How fast the script scrolls, in logical pixels per second; remembered.
  double teleprompterSpeed = 40;

  /// Remembered between launches.
  double teleprompterFontSize = 22;

  /// The saved scripts, in the order they were created.
  List<Script> scripts = const [];

  /// The script shown: null for none, '' for [quickScriptText], else the id
  /// of one of [scripts]. A saved one is remembered between launches.
  String? selectedScriptId;

  /// Pasted for one session only; never written anywhere.
  String? quickScriptText;

  /// Whether the script is scrolling. Recording starts and stops it, and the
  /// panel's play button toggles it at any time. Not remembered.
  bool teleprompterPlaying = false;

  bool _teleprompterRestored = false;

  /// The script follows the spoken words instead of a fixed speed while it
  /// plays; remembered, on by default.
  bool voiceFollowPreferred = true;

  /// False once this device turned out unable to recognize speech on-device
  /// (or the user refused it); the timed scroll takes over. Not remembered.
  bool voiceFollowAvailable = true;

  /// The language spoken to the recognizer, as a BCP-47 tag; the screen sets
  /// it from the app's locale.
  String voiceLocale = 'en';

  /// Where the reader is in [activeScriptText] (the char that belongs at the
  /// reading line) while voice follow runs; null when it does not.
  int? speechCharIndex;

  /// Voice follow was asked to run (it may still be starting).
  bool _voiceOn = false;

  /// Voice follow steers the script, or is about to: the timed scroll holds
  /// off meanwhile.
  bool get voiceFollowActive => _voiceOn;

  /// Bumped on every start and stop so a late start can tell it is stale.
  int _voiceGeneration = 0;
  SpeechMatcher? _matcher;
  StreamSubscription<SpeechUpdate>? _speech;

  /// Words heard in the current recognition session, for a rebuilt matcher.
  int _heardWords = 0;

  /// The text of the selected script, or null when there is none.
  String? get activeScriptText {
    final id = selectedScriptId;
    if (id == null) return null;
    if (id.isEmpty) return quickScriptText;
    for (final script in scripts) {
      if (script.id == id) return script.text;
    }
    return null;
  }

  bool get teleprompterVisible =>
      teleprompterEnabled &&
      (captureMode == CaptureMode.video || prompterScreenActive) &&
      activeScriptText != null;

  /// The camera-free, full-screen prompter route is on top.
  bool prompterScreenActive = false;

  /// Black screen with light text (true) or the inverse, in that route.
  bool prompterDarkTheme = true;

  void setPrompterScreenActive(bool active) {
    if (prompterScreenActive == active) return;
    prompterScreenActive = active;
    notifyListeners();
  }

  Future<void> setPrompterDarkTheme(bool dark) async {
    prompterDarkTheme = dark;
    notifyListeners();
    await settings.write(prompterThemeKey, dark ? 'dark' : 'light');
  }

  /// Shuts the camera down (keeping the recorded segments) so the prompter
  /// can run alone; [resumeCamera] brings it back.
  Future<void> suspendCamera() async {
    if (preview == null) return;
    // Disposing the camera cancels (deletes) an in-flight segment; closing
    // it first saves the take instead.
    if (_recording) await stopSegment();
    cancelPhotoCountdown();
    preview = null;
    notifyListeners();
    await camera.dispose();
  }

  Future<void> resumeCamera() => initialize();

  bool _recording = false;
  bool get isRecording => _recording;

  final Stopwatch _stopwatch = Stopwatch();
  Future<void>? _starting;
  Timer? _limitTimer;
  Timer? _ticker;

  Duration get recordedDuration =>
      _segments.fold(Duration.zero, (total, s) => total + s.length);

  /// Recorded time plus the fragment currently being recorded.
  Duration get liveDuration =>
      recordedDuration + (_recording ? _stopwatch.elapsed : Duration.zero);

  Duration get currentSegmentDuration =>
      _recording ? _stopwatch.elapsed : Duration.zero;

  bool get canRecord =>
      captureMode == CaptureMode.video &&
      preview != null &&
      !_recording &&
      !importing &&
      _available > Duration.zero;

  bool get canTakePhoto =>
      captureMode == CaptureMode.photo &&
      preview != null &&
      !_recording &&
      !importing &&
      !switchingDual &&
      !takingPhoto;

  /// The video/photo switch is locked while something is in progress.
  bool get canChangeMode =>
      !_recording &&
      !importing &&
      !switchingDual &&
      !takingPhoto &&
      countdownSeconds == null;

  /// Time left to record; a fragment being replaced gives its time back.
  Duration get _available {
    final target = replaceTarget;
    final freed = target == null ? Duration.zero : _segments[target].length;
    return maxDuration - recordedDuration + freed;
  }

  Future<void> initialize() async {
    error = null;
    if (!await camera.requestPermissions()) {
      // The prompter works without the camera: its settings still load.
      await _restoreTeleprompter();
      error = RecorderError.permissions;
      notifyListeners();
      return;
    }
    try {
      if (supportedResolutions.isEmpty) {
        await _restorePhotos();
        final mode = await settings.read(captureModeKey);
        captureMode = CaptureMode.values.firstWhere(
          (m) => m.name == mode,
          orElse: () => CaptureMode.video,
        );
        gestureActions = decodeGestureActions(
          await settings.read(gestureActionsKey),
        );
        gesturesPreferred = await settings.read(gesturesEnabledKey) == 'true';
        await _restoreBackground();
        await _restoreTeleprompter();
        supportedResolutions = await camera.supportedResolutions();
        // One-time lift to the device's best: older builds saved 1080p as
        // the default, pinning capable phones below their maximum. After the
        // migration the settings sheet rules again.
        if (await settings.read(resolutionMigratedKey) == null) {
          resolution = _pickResolution(null);
          await settings.write(resolutionKey, resolution.name);
          await settings.write(resolutionMigratedKey, 'true');
        } else {
          resolution = _pickResolution(await settings.read(resolutionKey));
        }
        supportedFrameRates = {
          for (final r in supportedResolutions)
            r: await camera.supportedFrameRates(r),
        };
        frameRate = _pickFrameRate(await settings.read(frameRateKey));
        blurStrength =
            double.tryParse(await settings.read(blurStrengthKey) ?? '') ??
            blurStrength;
        // Beauty starts clean on every launch unless the user opted into
        // keeping it (the values are still saved live, so turning the
        // option on later restores the current ones).
        beautyPersist = await settings.read(beautyPersistKey) == 'true';
        if (beautyPersist) {
          beautySmoothing =
              double.tryParse(await settings.read(beautySmoothingKey) ?? '') ??
              beautySmoothing;
          beautyBrightness =
              double.tryParse(await settings.read(beautyBrightnessKey) ?? '') ??
              beautyBrightness;
          beautyLook = await settings.read(beautyLookKey) ?? beautyLook;
          beautyPhotoParams = _decodePhotoParams(
            await settings.read(beautyPhotoParamsKey),
          );
        }
        // Restored live beauty above 1080p starts capped right away (no
        // notice: the camera is not even up yet).
        _updateBeautyCapFields();
        dualSupported = await camera.dualCameraSupported();
        dualResolutions = await camera.dualCameraResolutions();
        final saved = (await settings.read(pipOriginKey))?.split(',');
        final x = double.tryParse(saved?.first ?? '');
        final y = double.tryParse(saved?.last ?? '');
        if (x != null && y != null) pipOrigin = pipRectAt(Offset(x, y)).topLeft;
      }
      preview = await camera.initialize(
        resolution: resolution,
        frameRate: frameRate,
        // Reopening (resume, dual, settings) must keep this session's
        // recorded fragments; only a fresh session sweeps leftovers.
        clearLeftovers: segments.isEmpty,
      );
      // A fresh native pipeline starts with the frame tap off.
      _previewFramesOn = false;
      if (dualEnabled) {
        await camera.setPictureInPicture(pipRectAt(pipOrigin));
        await camera.setDualCamera(true);
      }
      if (backgroundType != BackgroundType.none) await _reapplyBackground();
      if (beautyActive) await _applyBeauty();
      if (beautyPhotoParams.isNotEmpty) await _applyNativeEngineBeauty();
    } on PlatformException catch (e) {
      debugPrint('initialize failed: ${e.message}');
      error = RecorderError.cameraOpen;
    }
    // Not if the app went to the background meanwhile: leaving it already
    // turned gestures off, and the camera must not watch hands from behind.
    // The choice stays for the next launch.
    if (preview != null && gesturesPreferred && _inForeground) {
      await setGesturesEnabled(true);
    }
    notifyListeners();
    // The answer waits for the camera to start; show the preview meanwhile.
    if (preview != null) {
      unawaited(_refreshTorch().then((_) => notifyListeners()));
    }
  }

  /// Puts the current background back on a freshly opened camera. One the
  /// camera can't load (e.g. a corrupt file) is dropped and forgotten, so it
  /// doesn't break every launch; the camera itself is fine.
  Future<void> _reapplyBackground() async {
    try {
      await camera.setBackground(
        backgroundType,
        path: _backgroundPath,
        blurStrength: blurStrength,
      );
    } on PlatformException catch (e) {
      debugPrint('restoring the background failed: ${e.message}');
      backgroundType = BackgroundType.none;
      _backgroundPath = null;
      await _saveBackground(BackgroundType.none, null);
    }
  }

  /// The background saved last time; a photo or video that is gone falls
  /// back to none.
  Future<void> _restoreBackground() async {
    final name = await settings.read(backgroundTypeKey);
    final type = BackgroundType.values.firstWhere(
      (t) => t.name == name,
      orElse: () => BackgroundType.none,
    );
    final path = await settings.read(backgroundPathKey);
    final needsFile =
        type == BackgroundType.image || type == BackgroundType.video;
    if (needsFile && (path == null || !File(path).existsSync())) return;
    backgroundType = type;
    _backgroundPath = needsFile ? path : null;
  }

  Future<void> startSegment() async {
    if (!canRecord) return;
    // Diagnostics lines land in the native log next to the plugin's own.
    unawaited(
      camera.log('start tapped, available=${_available.inMilliseconds}ms'),
    );
    selectedIndex = null;
    _recording = true;
    teleprompterPlaying = true;
    _stopwatch
      ..reset()
      ..start();
    _limitTimer = Timer(_available, () {
      unawaited(camera.log('limit timer fired'));
      stopSegment();
    });
    _ticker = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => notifyListeners(),
    );
    notifyListeners();
    _syncTorch();
    _starting = camera.startSegment();
    try {
      await _starting;
      unawaited(camera.log('start confirmed'));
    } on PlatformException catch (e) {
      unawaited(camera.log('start failed: ${e.message}'));
      _finishRecordingState();
      _syncTorch();
      debugPrint('startSegment failed: ${e.message}');
      error = RecorderError.startFailed;
      notifyListeners();
    }
  }

  Future<void> stopSegment() async {
    unawaited(
      camera.log(
        'stop tapped, recording=$_recording, '
        'elapsed=${_stopwatch.elapsed.inMilliseconds}ms',
      ),
    );
    if (!_recording) return;
    _finishRecordingState();
    notifyListeners();
    _syncTorch();
    try {
      await _starting;
      unawaited(camera.log('stop: start awaited'));
      final segment = await camera.stopSegment();
      unawaited(
        camera.log(
          'stop: native returned ${segment.duration.inMilliseconds}ms',
        ),
      );
      if (segment.duration <= Duration.zero) {
        // An empty clip would only confuse: treat it as a failed take.
        _deleteSegmentFiles(segment);
        error = RecorderError.stopFailed;
      } else {
        final target = replaceTarget;
        if (target != null) {
          _deleteSegmentFiles(_segments[target]);
          _segments[target] = segment;
          replaceTarget = null;
        } else {
          _segments.add(segment);
        }
        error = null;
        // Fire-and-forget: only the effects the native pipeline doesn't
        // already render (makeup records directly) need the extra pass.
        if (dartBeautyActive) unawaited(_retouchSegment(segment));
      }
    } on PlatformException catch (e) {
      // Usually a release before the first frame arrived: nothing recorded.
      unawaited(camera.log('stop failed: ${e.message}'));
      debugPrint('stopSegment failed: ${e.message}');
      error = RecorderError.stopFailed;
    }
    notifyListeners();
    if (_pendingBeautyCapSync) {
      _pendingBeautyCapSync = false;
      await _syncBeautyResolutionCap();
    }
  }

  /// Retouches run one at a time: two readers decoding at once while the
  /// camera records contend for the hardware decoder, which aborts with
  /// "operation interrupted".
  Future<void> _retouchQueue = Future.value();

  /// Pause before the single retry of a failed retouch; tests shorten it.
  @visibleForTesting
  Duration retouchRetryDelay = const Duration(seconds: 2);

  /// Re-renders [segment] in place with the current engine values (audio
  /// and timestamps untouched). Failure keeps the plain recording and says
  /// so; the segment can't be deleted or exported while it runs.
  Future<void> _retouchSegment(RecordedSegment segment) {
    final params = engineBeautyParams();
    final colors = lookColors;
    _retouching[segment.path] = 0;
    notifyListeners();
    return _retouchQueue = _retouchQueue.then(
      (_) => _runRetouch(segment, params, colors),
    );
  }

  Future<void> _runRetouch(
    RecordedSegment segment,
    BeautyParams params,
    Map<String, Color> colors,
  ) async {
    // Deleted (or gone) while waiting in the queue: nothing to do.
    if (!_segments.any((s) => s.path == segment.path)) {
      _retouching.remove(segment.path);
      notifyListeners();
      return;
    }
    PhotoLookProcessor.trace(
      'video retouch start: ${segment.path} params $beautyPhotoParams',
    );
    try {
      Future<String?> attempt() => videoRetoucher.retouch(
        segment,
        params,
        colors: colors,
        onProgress: (progress) {
          _retouching[segment.path] = progress;
          notifyListeners();
        },
      );
      String? thumbnail;
      try {
        thumbnail = await attempt();
      } catch (e) {
        // One retry: a decoder hiccup ("operation interrupted") while the
        // camera runs is transient.
        PhotoLookProcessor.trace('video retouch retrying: $e');
        await Future<void>.delayed(retouchRetryDelay);
        thumbnail = await attempt();
      }
      final index = _segments.indexWhere((s) => s.path == segment.path);
      if (index >= 0) {
        _segments[index] = RecordedSegment(
          path: segment.path,
          duration: segment.duration,
          thumbnailPath: thumbnail ?? segment.thumbnailPath,
        );
      }
      // Same thumbnail path, new pixels: drop the cached decode.
      final thumb = thumbnail ?? segment.thumbnailPath;
      if (thumb != null) await FileImage(File(thumb)).evict();
      PhotoLookProcessor.trace('video retouch done: ${segment.path}');
    } catch (e, stack) {
      PhotoLookProcessor.trace('video retouch FAILED: $e\n$stack');
      error = RecorderError.beautyVideoFailed;
    } finally {
      _retouching.remove(segment.path);
      notifyListeners();
    }
  }

  /// Selects the fragment at [index], or clears the selection if it was selected.
  void toggleSelection(int index) {
    selectedIndex = selectedIndex == index ? null : index;
    notifyListeners();
  }

  void removeSegmentAt(int index) {
    if (index < 0 || index >= _segments.length) return;
    // Mid-retouch the native writer holds the file: leave it alone.
    if (_retouching.containsKey(_segments[index].path)) return;
    replaceTarget = null;
    _deleteSegmentFiles(_segments.removeAt(index));
    final selected = selectedIndex;
    if (selected == index) {
      selectedIndex = null;
    } else if (selected != null && selected > index) {
      selectedIndex = selected - 1;
    }
    notifyListeners();
  }

  /// Moves fragment [from] to index [dest] in the final video.
  void moveSegment(int from, int dest) {
    if (_recording || dest == from) return;
    final selected = selectedIndex;
    final target = replaceTarget;
    _segments.insert(dest, _segments.removeAt(from));
    int? follow(int? i) {
      if (i == null) return null;
      if (i == from) return dest;
      if (from < i && i <= dest) return i - 1;
      if (dest <= i && i < from) return i + 1;
      return i;
    }

    selectedIndex = follow(selected);
    replaceTarget = follow(target);
    notifyListeners();
  }

  /// The next recording takes the place of fragment [index].
  void beginReplace(int index) {
    if (_recording) return;
    replaceTarget = index;
    selectedIndex = null;
    error = null;
    notifyListeners();
  }

  void cancelReplace() {
    if (_recording) return;
    replaceTarget = null;
    notifyListeners();
  }

  /// Puts a copy of fragment [source] (trim included) in place of [target].
  /// The copy has its own files, so deleting either keeps the other.
  void replaceWithCopy(int target, int source) {
    if (_recording || target == source) return;
    final original = _segments[source];
    final copy = RecordedSegment(
      path: _copyFile(original.path),
      duration: original.duration,
      thumbnailPath: original.thumbnailPath == null
          ? null
          : _copyFile(original.thumbnailPath!),
      start: original.start,
      end: original.end,
    );
    _deleteSegmentFiles(_segments[target]);
    _segments[target] = copy;
    notifyListeners();
  }

  /// Converts the video at [path] to this recording's format and puts it in
  /// place of fragment [index]. It must fit in the time left.
  Future<void> replaceWithImported(int index, String path) async {
    if (_recording || importing) return;
    importing = true;
    error = null;
    notifyListeners();
    try {
      final segment = await camera.importVideo(path);
      final free = maxDuration - recordedDuration + _segments[index].length;
      if (segment.length > free) {
        _deleteSegmentFiles(segment);
        error = RecorderError.importTooLong;
      } else {
        _deleteSegmentFiles(_segments[index]);
        _segments[index] = segment;
      }
    } on PlatformException catch (e) {
      debugPrint('importVideo failed: ${e.message}');
      error = RecorderError.importFailed;
    } finally {
      importing = false;
    }
    notifyListeners();
  }

  /// Keeps only [start]..[end] of fragment [index] in the final video.
  void trimSegmentAt(int index, Duration start, Duration end) {
    _segments[index] = _segments[index].trimmed(start, end);
    notifyListeners();
  }

  /// Removes the selected fragment, or the last one when none is selected.
  void removeSelectedOrLastSegment() {
    if (_segments.isEmpty) return;
    removeSegmentAt(selectedIndex ?? _segments.length - 1);
  }

  /// Deletes every fragment: after the final video was exported, or when the
  /// user starts over.
  void clearSegments() {
    _segments.forEach(_deleteSegmentFiles);
    _segments.clear();
    selectedIndex = null;
    replaceTarget = null;
    notifyListeners();
  }

  /// Changes the output size (and the frame rate, if the current one isn't
  /// available at it). Fragments can only be merged in one format, so the
  /// existing ones are deleted; ask the user before calling this.
  Future<void> changeResolution(VideoResolution value) async {
    if (value == configuredResolution || _recording) return;
    if (dualEnabled && !dualResolutions.contains(value)) return;
    if (beautyResolutionCapped) {
      // The user's choice is remembered; the cap stays until beauty is off.
      _userResolution = value;
      if (!frameRatesFor(value).contains(_userFrameRate)) {
        _userFrameRate = frameRatesFor(value).last;
        await settings.write(frameRateKey, _userFrameRate!.name);
      }
      await settings.write(resolutionKey, value.name);
      await _syncBeautyResolutionCap();
      notifyListeners();
      return;
    }
    resolution = value;
    await settings.write(resolutionKey, value.name);
    if (!frameRatesFor(value).contains(frameRate)) {
      frameRate = _pickFrameRate(frameRate.name);
      await settings.write(frameRateKey, frameRate.name);
    }
    clearSegments();
    // Raising the resolution with live beauty on caps right back.
    if (_updateBeautyCapFields() && beautyResolutionCapped) {
      _showNotice(RecorderNotice.beautyCapped);
    }
    await _reopenKeepingSegments();
  }

  /// Changes the frames per second; deletes the fragments like
  /// [changeResolution].
  Future<void> changeFrameRate(VideoFrameRate value) async {
    if (value == configuredFrameRate || _recording) return;
    if (!frameRatesFor(configuredResolution).contains(value)) return;
    if (beautyResolutionCapped) {
      _userFrameRate = value;
      await settings.write(frameRateKey, value.name);
      final capped = _cappedRateFor(value);
      if (capped != frameRate) {
        frameRate = capped;
        await _reopenKeepingSegments();
      }
      notifyListeners();
      return;
    }
    frameRate = value;
    await settings.write(frameRateKey, value.name);
    await _reopen();
  }

  Future<void> _reopen() async {
    clearSegments();
    await _reopenKeepingSegments();
  }

  /// Reopens the camera at the current in-memory settings without touching
  /// the recorded fragments (the beauty cap switches mid-session).
  Future<void> _reopenKeepingSegments() async {
    cancelPhotoCountdown();
    await setGesturesEnabled(false);
    preview = null;
    notifyListeners();
    await camera.dispose();
    await initialize();
  }

  // --- Automatic 1080p/30 while live beauty is on -------------------------

  /// The user's configured quality while the beauty cap holds it down.
  VideoResolution? _userResolution;
  VideoFrameRate? _userFrameRate;
  bool _pendingBeautyCapSync = false;

  /// Whether recording quality is lowered because live beauty is active.
  bool get beautyResolutionCapped => _userResolution != null;

  /// The resolution the user picked, whatever the cap did to the camera.
  VideoResolution get configuredResolution => _userResolution ?? resolution;
  VideoFrameRate get configuredFrameRate => _userFrameRate ?? frameRate;

  static const _capResolution = VideoResolution.p1080;

  /// Whether any effect runs on the camera frames natively (the costly
  /// per-frame work; mirrors the native pipeline's own fps cap).
  bool get _liveBeautyActive =>
      beautySmoothing > 0 ||
      beautyPhotoParams.entries.any(
        (e) => _nativeBeautyKey(e.key) && e.value.abs() >= 1e-3,
      );

  /// [user]'s rate, lowered to 30 fps while the cap is on.
  VideoFrameRate _cappedRateFor(VideoFrameRate user) {
    if (user.fps <= 30) return user;
    final rates = frameRatesFor(_capResolution).where((r) => r.fps <= 30);
    return rates.isEmpty ? user : rates.reduce((a, b) => a.fps > b.fps ? a : b);
  }

  /// Moves the resolution/frame rate fields with the cap state; returns
  /// whether the effective values changed (the camera needs a reopen).
  bool _updateBeautyCapFields() {
    final wasResolution = resolution;
    final wasRate = frameRate;
    // The cap protects RECORDING: photos want the full configured size, and
    // a choppier preview is fine while framing one.
    final want =
        captureMode == CaptureMode.video &&
        _liveBeautyActive &&
        configuredResolution.width > _capResolution.width &&
        supportedResolutions.contains(_capResolution) &&
        (!dualEnabled || dualResolutions.contains(_capResolution));
    if (want && !beautyResolutionCapped) {
      _userResolution = resolution;
      _userFrameRate = frameRate;
    } else if (!want && beautyResolutionCapped) {
      resolution = _userResolution!;
      frameRate = _userFrameRate!;
      _userResolution = null;
      _userFrameRate = null;
    }
    if (beautyResolutionCapped) {
      resolution = _capResolution;
      frameRate = _cappedRateFor(_userFrameRate!);
    }
    return resolution != wasResolution || frameRate != wasRate;
  }

  /// Applies or releases the cap, reopening the camera when needed. Waits
  /// until the current take ends: a reopen would destroy it.
  Future<void> _syncBeautyResolutionCap() async {
    if (_recording) {
      _pendingBeautyCapSync = true;
      return;
    }
    final wasCapped = beautyResolutionCapped;
    if (!_updateBeautyCapFields()) return;
    if (beautyResolutionCapped != wasCapped) {
      _showNotice(
        beautyResolutionCapped
            ? RecorderNotice.beautyCapped
            : RecorderNotice.beautyCapRestored,
      );
    }
    await _reopenKeepingSegments();
  }

  /// What the screen briefly shows; clears itself.
  RecorderNotice? notice;
  Timer? _noticeTimer;

  void _showNotice(RecorderNotice value) {
    notice = value;
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      notice = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Zoom while recording; [fraction] 0..1. Small changes are not sent.
  void setZoom(double fraction) {
    final value = fraction.clamp(0.0, 1.0);
    if (value != 0 && (value - _lastZoom).abs() < 0.01) return;
    if (value == 0 && _lastZoom == 0) return;
    _lastZoom = value;
    camera.setZoom(value);
  }

  Future<void> setBackground(BackgroundType type, {String? path}) async {
    try {
      await camera.setBackground(type, path: path, blurStrength: blurStrength);
      backgroundType = type;
      _backgroundPath = path;
      error = null;
    } on PlatformException catch (e) {
      debugPrint('setBackground failed: ${e.message}');
      error = RecorderError.background;
      notifyListeners();
      return;
    }
    notifyListeners();
    await _saveBackground(type, path);
  }

  /// Bumped by each [_saveBackground]; only the latest one may write.
  int _backgroundGeneration = 0;

  /// Remembers the background; a photo or video is copied to app storage
  /// first, then older copies are deleted. If copying fails, the original
  /// path is remembered.
  ///
  /// Quick changes can overlap (a big video copies slowly): a save that a
  /// newer one overtook deletes its own copy and writes nothing.
  Future<void> _saveBackground(BackgroundType type, String? path) async {
    final generation = ++_backgroundGeneration;
    bool stale() => generation != _backgroundGeneration;
    var saved = path;
    String? copy;
    try {
      final dir = await _backgroundsDirProvider();
      if (path != null && !path.startsWith('${dir.path}/')) {
        await dir.create(recursive: true);
        final name = path.substring(path.lastIndexOf('/') + 1);
        final stamp = DateTime.now().millisecondsSinceEpoch;
        copy = '${dir.path}/${stamp}_${generation}_$name';
        await File(path).copy(copy);
        if (stale()) {
          _deleteIfExists(copy);
          return;
        }
        saved = copy;
        if (_backgroundPath == path) _backgroundPath = saved;
      }
      if (stale()) return;
      if (dir.existsSync()) {
        for (final old in dir.listSync()) {
          if (old is File && old.path != saved) old.deleteSync();
        }
      }
    } catch (e) {
      debugPrint('saving the background failed: $e');
      if (copy != null && (stale() || saved != copy)) _deleteIfExists(copy);
    }
    if (stale()) return;
    await settings.write(backgroundTypeKey, type.name);
    if (stale()) return;
    await settings.write(backgroundPathKey, saved ?? '');
  }

  static void _deleteIfExists(String path) {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  }

  /// Applies a new blur level live while the slider moves (skipping tiny
  /// steps); with [done], also remembers it.
  /// Keeps (or stops keeping) beauty filters and makeup across sessions.
  /// The values themselves are always saved live, so enabling this takes
  /// whatever is currently set.
  Future<void> setBeautyPersist(bool enabled) async {
    beautyPersist = enabled;
    await settings.write(beautyPersistKey, enabled.toString());
    notifyListeners();
  }

  Future<void> setBlurStrength(double value, {bool done = false}) async {
    final changed = (value - blurStrength).abs() >= 0.02;
    if (changed || done) {
      blurStrength = value;
      if (backgroundType == BackgroundType.blur) {
        await camera.setBackground(
          BackgroundType.blur,
          blurStrength: blurStrength,
        );
      }
    }
    if (done) await settings.write(blurStrengthKey, value.toString());
  }

  /// Applies a new smoothing level live while the slider moves (skipping
  /// tiny steps); with [done], also remembers it.
  Future<void> setBeautySmoothing(double value, {bool done = false}) async {
    if ((value - beautySmoothing).abs() >= 0.02 || done) {
      beautySmoothing = value;
      await _applyBeauty();
    }
    if (done) {
      await settings.write(beautySmoothingKey, value.toString());
      // Only once the slider settles: the cap reopens the camera.
      await _syncBeautyResolutionCap();
    }
  }

  /// Like [setBeautySmoothing], for the tone lift.
  Future<void> setBeautyBrightness(double value, {bool done = false}) async {
    if ((value - beautyBrightness).abs() >= 0.02 || done) {
      beautyBrightness = value;
      await _applyBeauty();
    }
    if (done) await settings.write(beautyBrightnessKey, value.toString());
  }

  /// Picks the beauty look applied to captured photos ('' for none) and
  /// remembers it, seeding the photo sliders with the preset's values.
  Future<void> setBeautyLook(String name) async {
    beautyLook = name;
    final preset = PhotoLookProcessor.presetNamed(name);
    beautyPhotoParams = preset == null ? {} : Map.of(preset.values);
    notifyListeners();
    await _applyNativeEngineBeauty();
    await settings.write(beautyLookKey, name);
    await settings.write(beautyPhotoParamsKey, jsonEncode(beautyPhotoParams));
    await _syncBeautyResolutionCap();
  }

  /// Sets one engine slider for captured photos. Any manual change makes
  /// the values custom (no look chip selected). Persists on [done], like
  /// the live sliders.
  Future<void> setBeautyPhotoParam(
    String key,
    double value, {
    bool done = false,
  }) async {
    if (value.abs() < 1e-3) {
      beautyPhotoParams.remove(key);
    } else {
      beautyPhotoParams[key] = value;
    }
    beautyLook = '';
    notifyListeners();
    if (_nativeBeautyKey(key)) await _applyNativeEngineBeauty();
    if (done) {
      await settings.write(beautyLookKey, '');
      await settings.write(beautyPhotoParamsKey, jsonEncode(beautyPhotoParams));
      await _syncBeautyResolutionCap();
    }
  }

  /// The stored slider map, or empty when missing or corrupt.
  static Map<String, double> _decodePhotoParams(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      return {
        for (final e in decoded.entries)
          if (e.value is num) e.key: (e.value as num).toDouble(),
      };
    } catch (_) {
      return {};
    }
  }

  /// Turns beauty off and remembers it.
  Future<void> resetBeauty() async {
    beautySmoothing = 0;
    beautyBrightness = 0;
    beautyLook = '';
    beautyPhotoParams = {};
    await _applyBeauty();
    await _applyNativeEngineBeauty();
    await settings.write(beautySmoothingKey, '0.0');
    await settings.write(beautyBrightnessKey, '0.0');
    await settings.write(beautyLookKey, '');
    await settings.write(beautyPhotoParamsKey, '{}');
    await _syncBeautyResolutionCap();
  }

  Future<void> _applyBeauty() => camera.setBeauty(
    smoothing: beautySmoothing,
    brightness: beautyBrightness,
  );

  /// Allowed while recording; in dual mode it swaps the two cameras.
  Future<void> switchCamera() async {
    await camera.switchCamera();
    await _refreshTorch();
    notifyListeners();
  }

  /// Whether the camera now filling the frame has a torch; switching
  /// cameras turns it off.
  Future<void> _refreshTorch() async {
    _torchLit = false;
    try {
      torchSupported = await camera.torchAvailable();
    } on PlatformException {
      torchSupported = false;
    }
    await _syncTorch();
  }

  /// Chooses or drops the flash; it lights once recording starts.
  Future<void> toggleTorch() async {
    if (!torchSupported) return;
    torchOn = !torchOn;
    notifyListeners();
    await _syncTorch();
  }

  /// Lights the torch while recording with the flash chosen, else turns it
  /// off.
  Future<void> _syncTorch() async {
    final lit = torchSupported && torchOn && _recording;
    if (lit == _torchLit) return;
    _torchLit = lit;
    try {
      await camera.setTorch(lit);
    } on PlatformException catch (e) {
      debugPrint('setTorch failed: ${e.message}');
    }
  }

  /// One quick flash (or blink off, when the torch is lit) to confirm a
  /// gesture was received. Nothing without a torch.
  Future<void> blinkTorch({
    Duration pulse = const Duration(milliseconds: 150),
  }) async {
    if (!torchSupported) return;
    try {
      await camera.setTorch(!_torchLit);
      await Future<void>.delayed(pulse);
      // Back to however it should be now (recording may have changed).
      await camera.setTorch(_torchLit);
    } on PlatformException catch (e) {
      debugPrint('blinkTorch failed: ${e.message}');
    }
  }

  /// The user turns gestures on or off; remembered between launches.
  Future<void> toggleGestures() => setGesturesPreference(!gesturesEnabled);

  /// The user's explicit choice: remembered, then applied.
  Future<void> setGesturesPreference(bool enabled) async {
    gesturesPreferred = enabled;
    await settings.write(gesturesEnabledKey, '$enabled');
    await setGesturesEnabled(enabled);
  }

  /// The app left the foreground: the take in progress is saved, a photo
  /// countdown stops and the camera stops watching hands. The remembered
  /// gesture choice is kept for [resumeForeground].
  Future<void> suspendForeground() async {
    // Started first, but gestures go off without waiting for the save.
    final stopping = stopSegment();
    cancelPhotoCountdown();
    await setGesturesEnabled(false);
    await stopping;
  }

  /// The app is back in front: gestures come back on if the user had them
  /// on, with the same rule as [initialize]. When the camera never opened
  /// because access was denied, tries again — the user may just have
  /// granted it in the system settings.
  Future<void> resumeForeground() async {
    if (preview == null && error == RecorderError.permissions) {
      await initialize();
      return;
    }
    if (preview != null && gesturesPreferred && _inForeground) {
      await setGesturesEnabled(true);
    }
  }

  /// Starts or stops watching the camera for hand signs, without changing
  /// the remembered choice (e.g. when leaving the app).
  Future<void> setGesturesEnabled(bool enabled) async {
    if (enabled == gesturesEnabled) return;
    if (enabled && preview == null) return;
    gesturesEnabled = enabled;
    _debouncer.reset();
    await _hands?.cancel();
    _hands = null;
    if (enabled) {
      _gestureClock
        ..reset()
        ..start();
      _hands = camera.handLandmarks().listen(_onHand);
    } else {
      _gestureClock.stop();
    }
    notifyListeners();
    try {
      await camera.setHandTracking(enabled);
    } on PlatformException catch (e) {
      debugPrint('setHandTracking failed: ${e.message}');
    }
  }

  /// While true, hand signs are ignored (a screen such as the photo preview
  /// or export is covering the recorder).
  bool gesturesSuspended = false;

  void _onHand(List<Offset>? joints) {
    if (gesturesSuspended) return;
    final seen = joints == null ? null : classifyHand(joints);
    final gesture = _debouncer.add(seen, _gestureClock.elapsed);
    if (gesture != null) handleGesture(gesture);
  }

  /// Acts on a hand sign already confirmed by the debouncer, as set in
  /// [gestureActions]; with the back camera the flash blinks to confirm it.
  /// A sign that changes nothing gives no feedback.
  @visibleForTesting
  Future<void> handleGesture(HandGesture gesture) async {
    final acted = switch (gestureActions[gesture] ?? GestureAction.none) {
      GestureAction.capture => await _actCapture(),
      GestureAction.stop => await _actStop(),
      GestureAction.switchCamera => await _actSwitchCamera(),
      GestureAction.none => false,
    };
    if (!acted) return;
    _showGesture(gesture);
    await blinkTorch();
  }

  /// Video: starts or stops a fragment. Photo: starts the countdown (a sign
  /// held while it runs is ignored).
  Future<bool> _actCapture() async {
    if (captureMode == CaptureMode.photo) {
      if (countdownSeconds != null || !canTakePhoto) return false;
      startPhotoCountdown();
      return true;
    }
    if (_recording) {
      await stopSegment();
    } else if (canRecord) {
      await startSegment();
    } else {
      return false;
    }
    return true;
  }

  /// Flips the camera (or swaps them in dual mode); not during a photo
  /// countdown, which the flip would reframe mid-count.
  Future<bool> _actSwitchCamera() async {
    if (countdownSeconds != null || preview == null) return false;
    await switchCamera();
    return true;
  }

  /// Cancels the countdown, or else stops the fragment being recorded.
  Future<bool> _actStop() async {
    if (countdownSeconds != null) {
      cancelPhotoCountdown();
      return true;
    }
    if (!_recording) return false;
    await stopSegment();
    return true;
  }

  /// Changes what [gesture] does and remembers it.
  Future<void> setGestureAction(
    HandGesture gesture,
    GestureAction action,
  ) async {
    if (gestureActions[gesture] == action) return;
    gestureActions = {...gestureActions, gesture: action};
    notifyListeners();
    await settings.write(
      gestureActionsKey,
      encodeGestureActions(gestureActions),
    );
  }

  /// Switches between video and photo (not while anything is in progress)
  /// and remembers it. A pending re-record is dropped.
  Future<void> setCaptureMode(CaptureMode mode) async {
    if (mode == captureMode) return;
    if (_recording || importing || switchingDual || takingPhoto) return;
    cancelPhotoCountdown();
    captureMode = mode;
    // The teleprompter only lives in video mode; a rehearsal left playing
    // would silently scroll on when coming back.
    teleprompterPlaying = false;
    selectedIndex = null;
    replaceTarget = null;
    notifyListeners();
    await settings.write(captureModeKey, mode.name);
    // Photos escape the beauty cap; back in video mode it returns.
    await _syncBeautyResolutionCap();
  }

  /// Saves the composited frame as a JPEG and adds it to [photos].
  Future<void> takePhoto() async {
    if (!canTakePhoto) return;
    unawaited(camera.log('photo tapped'));
    cancelPhotoCountdown();
    takingPhoto = true;
    error = null;
    notifyListeners();
    try {
      final photo = await camera.takePhoto();
      unawaited(camera.log('photo returned'));
      _photos.add(photo);
      // Fire-and-forget: the shutter is free again while the look renders.
      unawaited(_applyLook(photo));
    } catch (e) {
      // Any failure (platform error, missing plugin, bad reply shape) must
      // release the shutter; this can run unawaited from the countdown timer.
      unawaited(camera.log('photo failed: $e'));
      debugPrint('takePhoto failed: $e');
      error = RecorderError.photoFailed;
    } finally {
      takingPhoto = false;
      notifyListeners();
    }
  }

  /// Keys the native pipeline renders live into preview, recordings and
  /// photos; the Dart engine must NOT apply them again. Everything is
  /// native now (makeup, reshape, retouch, smoothing) except the neural
  /// blemish stage, which only runs on stills.
  static bool _nativeBeautyKey(String key) => key != 'skin.blemishes';

  /// The engine slider values the DART side still applies (capture-time
  /// photos, segment retouch, live overlay): everything the native pipeline
  /// doesn't render itself.
  BeautyParams engineBeautyParams() {
    var params = BeautyParams();
    beautyPhotoParams.forEach((key, value) {
      if (!_nativeBeautyKey(key)) params = params.set(key, value);
    });
    return params;
  }

  /// Whether any Dart-side engine value is set (gates the overlay, the
  /// photo pass and the segment retouch).
  bool get dartBeautyActive =>
      beautyPhotoParams.keys.any((k) => !_nativeBeautyKey(k));

  /// The makeup colors only exist on the look that seeded the values;
  /// custom values use the engine's defaults.
  Map<String, Color> get lookColors =>
      PhotoLookProcessor.presetNamed(beautyLook)?.colors ?? const {};

  /// Pushes the natively rendered keys (and their look colors) to the
  /// camera; safe to call with the camera not yet initialized.
  Future<void> _applyNativeEngineBeauty() async {
    final params = {
      for (final e in beautyPhotoParams.entries)
        if (_nativeBeautyKey(e.key)) e.key: e.value,
    };
    final colors = {
      for (final e in lookColors.entries)
        if (_nativeBeautyKey(e.key)) e.key: e.value.toARGB32() & 0xFFFFFF,
    };
    try {
      await camera.setEngineBeauty(params, colors: colors);
    } catch (e) {
      debugPrint('setEngineBeauty failed: $e');
    }
  }

  /// Runs the chosen beauty values over [photo] in place. A failure leaves
  /// the photo as the camera wrote it, never the shutter blocked, and the
  /// user sees why nothing changed.
  Future<void> _applyLook(CapturedPhoto photo) async {
    if (!dartBeautyActive) return;
    final params = engineBeautyParams();
    _pendingLooks.add(photo.path);
    notifyListeners();
    try {
      if (await lookProcessor.apply(photo.path, params, colors: lookColors)) {
        await PhotoRevisions.instance.markEdited(photo);
      } else {
        error = RecorderError.beautyNoFace;
      }
    } catch (e, stack) {
      PhotoLookProcessor.trace('FAILED: $e\n$stack');
      error = RecorderError.beautyFailed;
    } finally {
      _pendingLooks.remove(photo.path);
      notifyListeners();
    }
  }

  /// Counts [seconds] down, one per second, then takes a photo if still
  /// possible. Nothing if a countdown already runs.
  void startPhotoCountdown({int seconds = 3}) {
    if (countdownSeconds != null || !canTakePhoto) return;
    if (seconds <= 0) {
      takePhoto();
      return;
    }
    countdownSeconds = seconds;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = (countdownSeconds ?? 1) - 1;
      if (left > 0) {
        countdownSeconds = left;
        notifyListeners();
        return;
      }
      cancelPhotoCountdown();
      if (canTakePhoto) takePhoto();
    });
    notifyListeners();
  }

  /// Selects the photo at [index], or clears the selection if it was selected.
  void togglePhotoSelection(int index) {
    selectedPhotoIndex = selectedPhotoIndex == index ? null : index;
    notifyListeners();
  }

  /// Deletes the photo at [index] and its files.
  void removePhotoAt(int index) {
    if (index < 0 || index >= _photos.length) return;
    _deletePhotoFiles(_photos.removeAt(index));
    final selected = selectedPhotoIndex;
    if (selected == index) {
      selectedPhotoIndex = null;
    } else if (selected != null && selected > index) {
      selectedPhotoIndex = selected - 1;
    }
    notifyListeners();
  }

  /// Deletes every photo and its files.
  void clearPhotos() {
    _photos.forEach(_deletePhotoFiles);
    _photos.clear();
    selectedPhotoIndex = null;
    notifyListeners();
  }

  /// Brings back the photos left in the photos folder by an earlier run,
  /// ordered by name (the name starts with the time it was taken). Orphan
  /// thumbnails are deleted. A failure only loses the strip, not the camera.
  Future<void> _restorePhotos() async {
    if (_photosRestored) return;
    _photosRestored = true;
    try {
      final dir = await _photosDirProvider();
      if (!dir.existsSync()) return;
      final names = <String>{
        for (final entity in dir.listSync())
          if (entity is File) entity.uri.pathSegments.last,
      };
      bool isPhoto(String name) =>
          name.startsWith('photo_') &&
          name.endsWith('.jpg') &&
          !name.endsWith('_thumb.jpg');
      String thumbOf(String name) =>
          '${name.substring(0, name.length - 4)}_thumb.jpg';
      final photoNames = names.where(isPhoto).toList()..sort();
      final thumbs = {for (final n in photoNames) thumbOf(n)};
      for (final name in names) {
        if (name.endsWith('_thumb.jpg') && !thumbs.contains(name)) {
          final orphan = File('${dir.path}/$name');
          if (orphan.existsSync()) orphan.deleteSync();
        }
      }
      for (final name in photoNames) {
        final path = '${dir.path}/$name';
        if (!File(path).existsSync()) continue;
        final thumb = '${dir.path}/${thumbOf(name)}';
        _photos.add(
          CapturedPhoto(
            path: path,
            thumbnailPath: File(thumb).existsSync() ? thumb : null,
          ),
        );
      }
    } catch (e) {
      debugPrint('restoring photos failed: $e');
    }
  }

  void cancelPhotoCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (countdownSeconds == null) return;
    countdownSeconds = null;
    notifyListeners();
  }

  void _showGesture(HandGesture gesture) {
    lastGesture = gesture;
    _lastGestureTimer?.cancel();
    _lastGestureTimer = Timer(const Duration(seconds: 1), () {
      lastGesture = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Turns recording with both cameras on or off (not while recording).
  /// Video being reacted to; null when reaction mode is off. The video
  /// fills the frame and the camera records in the small window.
  String? reactionPath;
  Duration reactionDuration = Duration.zero;
  Duration reactionPosition = Duration.zero;
  StreamSubscription<ReactionUpdate>? _reactionSub;

  bool get reactionEnabled => reactionPath != null;

  /// Enters reaction mode on [path], or leaves it with null.
  Future<void> setReaction(String? path) async {
    cancelPhotoCountdown();
    try {
      if (path == null) {
        await camera.changeReaction(null);
        await _reactionSub?.cancel();
        _reactionSub = null;
        reactionPath = null;
        reactionPosition = Duration.zero;
        reactionDuration = Duration.zero;
      } else {
        // Dual mode also wants the window; one owner at a time.
        if (dualEnabled) await toggleDual();
        await camera.setPictureInPicture(pipRectAt(pipOrigin));
        reactionDuration = await camera.changeReaction(path);
        reactionPath = path;
        reactionPosition = Duration.zero;
        _reactionSub ??= camera.reactionUpdates().listen(_onReactionUpdate);
      }
      error = null;
    } on PlatformException catch (e) {
      debugPrint('setReaction failed: ${e.message}');
      error = RecorderError.importFailed;
    }
    notifyListeners();
  }

  void _onReactionUpdate(ReactionUpdate update) {
    reactionPosition = update.position;
    // The reacted-to video ended: the take is over too.
    if (update.ended && _recording) unawaited(stopSegment());
    notifyListeners();
  }

  Future<void> toggleDual() async {
    if (_recording || preview == null || switchingDual) return;
    cancelPhotoCountdown();
    if (!dualSupported) {
      error = RecorderError.dualUnsupported;
      notifyListeners();
      return;
    }
    final enable = !dualEnabled;
    if (enable && !dualResolutions.contains(resolution)) {
      error = RecorderError.dualResolution;
      notifyListeners();
      return;
    }
    switchingDual = true;
    notifyListeners();
    try {
      // Reaction mode also owns the small window; one owner at a time
      // (setReaction does the same in the other direction).
      if (enable && reactionEnabled) await setReaction(null);
      if (enable) await camera.setPictureInPicture(pipRectAt(pipOrigin));
      await camera.setDualCamera(enable);
      dualEnabled = enable;
      error = null;
      await _refreshTorch();
    } on PlatformException catch (e) {
      debugPrint('setDualCamera failed: ${e.message}');
      error = RecorderError.dualFailed;
    } finally {
      switchingDual = false;
    }
    notifyListeners();
  }

  /// Moves the second camera's window (live while dragging, also while
  /// recording); with [done], remembers where it was left.
  Future<void> setPipOrigin(Offset origin, {bool done = false}) async {
    final rect = pipRectAt(origin);
    pipOrigin = rect.topLeft;
    notifyListeners();
    await camera.setPictureInPicture(rect);
    if (done) {
      await settings.write(pipOriginKey, '${pipOrigin.dx},${pipOrigin.dy}');
    }
  }

  /// The teleprompter settings and saved scripts from last time. A script
  /// selection that no longer exists (or was the quick script, which is not
  /// kept) is dropped. A failure only loses the scripts, not the camera.
  Future<void> _restoreTeleprompter() async {
    if (_teleprompterRestored) return;
    _teleprompterRestored = true;
    try {
      teleprompterEnabled =
          await settings.read(teleprompterEnabledKey) == 'true';
      final speed = double.tryParse(
        await settings.read(teleprompterSpeedKey) ?? '',
      );
      if (speed != null) teleprompterSpeed = _clampSpeed(speed);
      final fontSize = double.tryParse(
        await settings.read(teleprompterFontSizeKey) ?? '',
      );
      if (fontSize != null) teleprompterFontSize = _clampFontSize(fontSize);
      voiceFollowPreferred = await settings.read(voiceFollowKey) != 'false';
      prompterDarkTheme = await settings.read(prompterThemeKey) != 'light';
      final dir = await _scriptsDirProvider();
      final file = File('${dir.path}/$scriptsFileName');
      if (file.existsSync()) {
        final raw = file.readAsStringSync();
        scripts = decodeScripts(raw);
        if (scripts.isEmpty && raw.trim().isNotEmpty && raw.trim() != '[]') {
          // Unreadable library: set it aside so the next save does not
          // overwrite whatever it still holds.
          file.renameSync('${file.path}.bak');
        }
      } else {
        scripts = const [];
      }
      final id = await settings.read(teleprompterScriptIdKey);
      selectedScriptId = scripts.any((s) => s.id == id) ? id : null;
    } catch (e) {
      debugPrint('restoring the teleprompter failed: $e');
    }
  }

  static double _clampSpeed(double value) =>
      value.clamp(minTeleprompterSpeed, maxTeleprompterSpeed).toDouble();

  static double _clampFontSize(double value) =>
      value.clamp(minTeleprompterFontSize, maxTeleprompterFontSize).toDouble();

  /// Shows or hides the teleprompter (video mode only) and remembers it.
  Future<void> setTeleprompterEnabled(bool enabled) async {
    teleprompterEnabled = enabled;
    if (!enabled) teleprompterPlaying = false;
    notifyListeners();
    await settings.write(teleprompterEnabledKey, '$enabled');
  }

  /// Applies a new speed live while the slider moves; with [done], also
  /// remembers it.
  Future<void> setTeleprompterSpeed(double value, {bool done = false}) async {
    teleprompterSpeed = _clampSpeed(value);
    notifyListeners();
    if (done) {
      await settings.write(teleprompterSpeedKey, teleprompterSpeed.toString());
    }
  }

  /// Like [setTeleprompterSpeed], for the text size.
  Future<void> setTeleprompterFontSize(
    double value, {
    bool done = false,
  }) async {
    teleprompterFontSize = _clampFontSize(value);
    notifyListeners();
    if (done) {
      await settings.write(
        teleprompterFontSizeKey,
        teleprompterFontSize.toString(),
      );
    }
  }

  /// Starts or pauses the scrolling, recording or not.
  void toggleTeleprompterPlaying() {
    teleprompterPlaying = !teleprompterPlaying;
    notifyListeners();
  }

  /// Turns following the voice on or off and remembers it.
  Future<void> toggleVoiceFollow() async {
    voiceFollowPreferred = !voiceFollowPreferred;
    notifyListeners();
    await settings.write(voiceFollowKey, '$voiceFollowPreferred');
  }

  /// Tells voice follow the reader moved to [charIndex] by hand (a drag, the
  /// restart button, or the text at the reading line when it starts).
  void seekSpeech(int charIndex) {
    final matcher = _matcher;
    if (matcher == null) return;
    matcher.seek(charIndex);
    speechCharIndex = matcher.charIndex;
    notifyListeners();
  }

  bool get _wantsVoiceFollow =>
      !_disposed &&
      teleprompterPlaying &&
      teleprompterVisible &&
      voiceFollowPreferred &&
      voiceFollowAvailable &&
      !_voiceFailedThisPlay;

  /// The last start failed for a reason that may pass; voice follow is tried
  /// again on the next play.
  bool _voiceFailedThisPlay = false;

  /// [selectedScriptId] when [_matcher] was built.
  String? _matcherScriptId;

  /// Starts or stops voice follow to match the teleprompter's state, and
  /// keeps the matcher on the script shown. Runs on every notification, so
  /// every way the state changes is covered.
  void _syncVoiceFollow() {
    if (!teleprompterPlaying) _voiceFailedThisPlay = false;
    final want = _wantsVoiceFollow;
    if (want && !_voiceOn) {
      _voiceOn = true;
      unawaited(_startVoiceFollow(++_voiceGeneration));
    } else if (!want && _voiceOn) {
      _stopVoiceFollow();
    } else if (want && _matcher != null) {
      final text = activeScriptText ?? '';
      final old = _matcher!;
      if (old.text != text) {
        // Without replaying what was already heard. The saved script being
        // edited keeps its place (as the overlay keeps its scroll); another
        // script, or a new quick paste, starts over.
        final id = selectedScriptId;
        final matcher = SpeechMatcher(text, heardWords: _heardWords);
        if (id == _matcherScriptId && id != null && id.isNotEmpty) {
          matcher.seek(old.charIndex ?? 0);
        }
        _matcher = matcher;
        _matcherScriptId = id;
        speechCharIndex = matcher.charIndex;
      }
    }
  }

  Future<void> _startVoiceFollow(int generation) async {
    try {
      await camera.setVoiceFollow(true, locale: voiceLocale);
    } on PlatformException catch (e) {
      if (generation != _voiceGeneration) return;
      debugPrint('voice follow failed: ${e.code} ${e.message}');
      _voiceFailed(sticky: _stickyVoiceErrors.contains(e.code));
      return;
    } on MissingPluginException {
      if (generation != _voiceGeneration) return;
      _voiceFailed(sticky: true);
      return;
    }
    if (generation != _voiceGeneration || _disposed) return;
    _heardWords = 0;
    _matcher = SpeechMatcher(activeScriptText ?? '');
    _matcherScriptId = selectedScriptId;
    speechCharIndex = _matcher!.charIndex;
    _speech = camera.speechUpdates().listen(
      _onSpeech,
      onError: (Object e) => debugPrint('speech updates failed: $e'),
    );
    notifyListeners();
  }

  /// Errors that will not go away while the app runs.
  static const _stickyVoiceErrors = {'speech_unsupported', 'speech_denied'};

  /// Falls back to the timed scroll: for the rest of the app session when
  /// [sticky], else until the script plays again.
  void _voiceFailed({required bool sticky}) {
    if (sticky) {
      voiceFollowAvailable = false;
    } else {
      _voiceFailedThisPlay = true;
    }
    _voiceOn = false;
    _matcher = null;
    speechCharIndex = null;
    notifyListeners();
  }

  void _onSpeech(SpeechUpdate update) {
    final matcher = _matcher;
    if (matcher == null) return;
    _heardWords = update.words.length;
    if (matcher.feed(update)) {
      speechCharIndex = matcher.charIndex;
      notifyListeners();
    }
  }

  void _stopVoiceFollow() {
    _voiceOn = false;
    _voiceGeneration++;
    _speech?.cancel();
    _speech = null;
    _matcher = null;
    speechCharIndex = null;
    camera.setVoiceFollow(false).catchError((Object e) {
      debugPrint('stopping voice follow failed: $e');
    });
  }

  /// Shows the saved script [id] ('' for the quick one, null for none).
  Future<void> selectScript(String? id) async {
    selectedScriptId = id;
    notifyListeners();
    await settings.write(teleprompterScriptIdKey, id ?? '');
  }

  /// Adds a script, or replaces the one with the same [id], saves the list
  /// and shows it. Returns what was saved.
  Future<Script> saveScript({
    String? id,
    required String name,
    required String text,
  }) async {
    final script = Script(
      id: id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      text: text,
    );
    final index = scripts.indexWhere((s) => s.id == script.id);
    scripts = index == -1
        ? [...scripts, script]
        : [...scripts.sublist(0, index), script, ...scripts.sublist(index + 1)];
    await _writeScripts();
    await selectScript(script.id);
    return script;
  }

  /// Deletes the saved script [id]; nothing is shown if it was.
  Future<void> deleteScript(String id) async {
    scripts = [
      for (final s in scripts)
        if (s.id != id) s,
    ];
    notifyListeners();
    // The file first: a failed settings write must not resurrect the script.
    await _writeScripts();
    if (selectedScriptId == id) await selectScript(null);
  }

  /// Shows [text] as a temporary script, kept only until the app closes.
  Future<void> setQuickScript(String text) async {
    quickScriptText = text;
    await selectScript('');
  }

  /// Rewrites the whole scripts file with the current [scripts] (to a
  /// temporary file, then renamed so a crash never leaves half a file). The
  /// file is small, so it is written synchronously; overlapping saves each
  /// write the latest list.
  Future<void> _writeScripts() async {
    try {
      final dir = await _scriptsDirProvider();
      dir.createSync(recursive: true);
      File('${dir.path}/$scriptsFileName.tmp')
        ..writeAsStringSync(encodeScripts(scripts), flush: true)
        ..renameSync('${dir.path}/$scriptsFileName');
    } catch (e) {
      debugPrint('saving scripts failed: $e');
    }
  }

  /// Merges the remaining fragments, in order, and returns the video path.
  Future<String> export() =>
      camera.mergeSegments(_segments, reactionPath: reactionPath);

  @override
  void dispose() {
    _disposed = true;
    _finishRecordingState();
    if (_voiceOn) _stopVoiceFollow();
    _hands?.cancel();
    _reactionSub?.cancel();
    _lastGestureTimer?.cancel();
    _countdownTimer?.cancel();
    _noticeTimer?.cancel();
    camera.dispose();
    super.dispose();
  }

  bool _disposed = false;

  /// Async work can finish after the screen is gone.
  @override
  void notifyListeners() {
    if (_disposed) return;
    _syncVoiceFollow();
    _syncPreviewFrames();
    super.notifyListeners();
  }

  /// Whether the native composited-frame tap is on. Two features consume the
  /// frames (the beauty overlay and the prompter's contrast probe), so the
  /// controller owns the switch instead of either of them.
  bool _previewFramesOn = false;

  void _syncPreviewFrames() {
    final want =
        preview != null &&
        (dartBeautyActive || (teleprompterVisible && !prompterScreenActive));
    if (want == _previewFramesOn) return;
    _previewFramesOn = want;
    camera.setPreviewFrames(want).catchError((Object e) {
      debugPrint('preview frames unavailable: $e');
    });
  }

  void _finishRecordingState() {
    _recording = false;
    teleprompterPlaying = false;
    _stopwatch.stop();
    _limitTimer?.cancel();
    _ticker?.cancel();
  }

  /// The saved choice if this device supports it, else the device's best
  /// (the settings sheet can always lower it).
  VideoResolution _pickResolution(String? saved) {
    final supported = supportedResolutions.isEmpty
        ? const [VideoResolution.p720]
        : supportedResolutions;
    for (final candidate in supported) {
      if (candidate.name == saved) return candidate;
    }
    return supported.last;
  }

  /// [saved] if available at the current resolution, else the highest rate
  /// up to it; nothing saved picks the resolution's best.
  VideoFrameRate _pickFrameRate(String? saved) {
    final available = frameRatesFor(resolution);
    if (saved == null) return available.last;
    final wanted = VideoFrameRate.values.firstWhere(
      (r) => r.name == saved,
      orElse: () => VideoFrameRate.fps30,
    );
    if (available.contains(wanted)) return wanted;
    return available.lastWhere(
      (r) => r.fps <= wanted.fps,
      orElse: () => available.first,
    );
  }

  /// Copies [path] next to itself under a new name; returns the copy's path.
  static String _copyFile(String path) {
    final dot = path.lastIndexOf('.');
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final copy = dot > path.lastIndexOf('/')
        ? '${path.substring(0, dot)}_copy$stamp${path.substring(dot)}'
        : '${path}_copy$stamp';
    File(path).copySync(copy);
    return copy;
  }

  static void _deletePhotoFiles(CapturedPhoto photo) {
    for (final path in [photo.path, ?photo.thumbnailPath]) {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    }
  }

  static void _deleteSegmentFiles(RecordedSegment segment) {
    for (final path in [segment.path, ?segment.thumbnailPath]) {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    }
  }
}
