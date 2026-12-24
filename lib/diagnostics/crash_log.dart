import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Persistent on-device error log.
///
/// Captures every Dart error (framework errors, uncaught async errors and
/// everything the app already reports through [debugPrint]) into a small
/// rotating file the user can share from the settings sheet. Nothing ever
/// leaves the device by itself: the stores only ingest native crashes and
/// ANRs through their own opt-in OS pipelines (Play's Android vitals and
/// App Store Connect crash reports), which keep working untouched; this
/// file covers the Dart side those panels never see.
abstract final class CrashLog {
  /// Rotate when the live file grows past this size; one backup is kept.
  static const int _maxBytes = 512 * 1024;

  /// At most this many stack lines per entry.
  static const int _maxStackLines = 40;

  /// At most this many characters per message or error description.
  static const int _maxMessageChars = 2000;

  /// Entries logged before the file is ready are held here, at most this
  /// many, and written out once [init] resolves the directory.
  static const int _maxBuffered = 100;

  static File? _file;
  static String _header = '';
  static bool _handlersInstalled = false;
  static final List<String> _early = [];

  /// Marker file next to the log: it exists while a session that recorded
  /// an error has not been followed by a fresh launch yet.
  static File? _marker;
  static bool _markerWritten = false;

  /// True when an error was recorded before [init] resolved the directory;
  /// the marker is created as soon as it attaches.
  static bool _earlyError = false;

  /// Whether the previous session recorded an error (checked and cleared
  /// on [init]); the app offers to share the report then.
  static bool crashedLastSession = false;

  /// Optional remote reporter (Crashlytics): called once per recorded
  /// error, after the local log entry. Must never throw into [record].
  static void Function(Object error, StackTrace stack)? reporter;

  /// A repeating message (an error loop) collapses into one repeat line
  /// instead of flooding the file.
  static String? _lastBody;
  static int _repeats = 0;

  /// Serializes appends so entries never interleave.
  static Future<void> _writes = Future.value();

  /// The live log file, or null when [init] has not run (or failed).
  static File? get file => _file;

  /// The rotated backup next to [file], whether or not it exists yet.
  static File? get backupFile {
    final file = _file;
    return file == null ? null : File('${file.path}.1');
  }

  /// Completes when every append queued so far has been written.
  @visibleForTesting
  static Future<void> flush() => _writes;

  /// Detaches the file and clears buffered state; the handlers stay.
  @visibleForTesting
  static void resetForTesting() {
    _file = null;
    _early.clear();
    _lastBody = null;
    _repeats = 0;
    _marker = null;
    _markerWritten = false;
    _earlyError = false;
    crashedLastSession = false;
    reporter = null;
  }

  /// Installs the handlers and opens the log file. Call before [runApp].
  /// Never throws: a broken logger must not take the app down.
  static Future<void> init() async {
    // Handlers first: errors raised while the directory resolves are
    // buffered and land in the file once it opens.
    _installHandlers();
    try {
      final dir = await getApplicationSupportDirectory();
      PackageInfo? info;
      try {
        info = await PackageInfo.fromPlatform();
      } catch (_) {}
      final version = info == null
          ? 'unknown'
          : '${info.version}+${info.buildNumber}';
      _attach(dir, version: version);
    } catch (_) {}
  }

  /// The testable core of [init]: uses [directory] and [version] as given.
  @visibleForTesting
  static void initForDirectory(
    Directory directory, {
    required String version,
  }) {
    _installHandlers();
    _attach(directory, version: version);
  }

  static void _attach(Directory directory, {required String version}) {
    _file = File('${directory.path}/socialmaker.log');
    final marker = _marker = File('${directory.path}/crash-pending');
    try {
      crashedLastSession = marker.existsSync();
      if (crashedLastSession) marker.deleteSync();
    } catch (_) {}
    _markerWritten = false;
    if (_earlyError) _writeMarker();
    _header =
        'session ${DateTime.now().toIso8601String()} '
        'v$version ${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    _lastBody = null;
    _repeats = 0;
    _append('\n== $_header');
    for (final entry in _early) {
      _append(entry);
    }
    _early.clear();
  }

  static void _installHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      record(
        details.exception,
        details.stack ?? StackTrace.empty,
        context: 'FlutterError ${details.context ?? ''}'.trim(),
      );
      (previousFlutterError ?? FlutterError.presentError)(details);
    };

    ui.PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, context: 'uncaught');
      // Handled: the app stays alive. Native crashes still reach the
      // stores through the OS pipelines.
      return true;
    };

    // The app already narrates its failures through debugPrint; keep them.
    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.isNotEmpty) note(message);
      previousDebugPrint(message, wrapWidth: wrapWidth);
    };
  }

  /// Logs a caught [error] with its [stack]; [context] says where.
  static void record(Object error, StackTrace stack, {String? context}) {
    final lines = stack.toString().trimRight().split('\n');
    final kept = lines.take(_maxStackLines).join('\n');
    final cut = lines.length > _maxStackLines
        ? '\n... (${lines.length - _maxStackLines} more)'
        : '';
    final where = context == null || context.isEmpty ? '' : ' [$context]';
    _log('ERROR$where ${_clip('$error')}\n$kept$cut');
    _writeMarker();
    try {
      reporter?.call(error, stack);
    } catch (_) {}
  }

  /// Leaves the crash-pending marker for the next launch to find.
  static void _writeMarker() {
    final marker = _marker;
    if (marker == null) {
      _earlyError = true;
      return;
    }
    if (_markerWritten) return;
    _markerWritten = true;
    _earlyError = false;
    try {
      marker.createSync();
    } catch (_) {}
  }

  /// Logs a one-line breadcrumb.
  static void note(String message) => _log(_clip(message));

  static String _clip(String text) => text.length <= _maxMessageChars
      ? text
      : '${text.substring(0, _maxMessageChars)}'
        '... (+${text.length - _maxMessageChars} chars)';

  /// Timestamps [body] and appends it, collapsing consecutive repeats of
  /// the same body (an error loop) into one summary line.
  static void _log(String body) {
    if (body == _lastBody) {
      _repeats++;
      return;
    }
    if (_repeats > 0) {
      _append('${_now()} ... last message repeated $_repeats more times');
    }
    _repeats = 0;
    _lastBody = body;
    _append('${_now()} $body');
  }

  static String _now() => DateTime.now().toIso8601String();

  static void _append(String entry) {
    final file = _file;
    if (file == null) {
      if (_early.length < _maxBuffered) _early.add(entry);
      return;
    }
    _writes = _writes
        .then((_) async {
          if (await file.exists() && await file.length() > _maxBytes) {
            await file.rename('${file.path}.1');
            await file.writeAsString(
              '== rotated, continuing $_header\n',
              flush: false,
            );
          }
          await file.writeAsString('$entry\n', mode: FileMode.append);
        })
        .catchError((_) {});
  }
}
