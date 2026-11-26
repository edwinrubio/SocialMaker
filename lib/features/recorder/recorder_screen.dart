import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../export/export_screen.dart';
import '../filters/filters_sheet.dart';
import '../gestures/gesture_action.dart';
import '../gestures/hand_gesture.dart';
import '../../l10n/app_localizations.dart';
import '../photo/photo_decision.dart';
import '../photo/photo_preview_screen.dart';
import '../photo/photo_strip.dart';
import '../settings/settings_sheet.dart';
import '../segments/segment_strip.dart';
import '../segments/segment_viewer.dart';
import '../beauty/beauty_live_overlay.dart';
import '../beauty/beauty_panel.dart';
import '../teleprompter/teleprompter_overlay.dart';
import '../teleprompter/teleprompter_screen.dart';
import '../teleprompter/teleprompter_sheet.dart';
import 'pip_overlay.dart';
import 'record_button.dart';
import 'recorder_controller.dart';
import 'segment_bar.dart';
import 'shutter_button.dart';
import '../../brand.dart';

class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key, this.controller});

  /// Injected by tests; the screen makes its own otherwise.
  @visibleForTesting
  final RecorderController? controller;

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen>
    with WidgetsBindingObserver {
  late final _controller = widget.controller ?? RecorderController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _keepScreenOn(true);
    _controller.initialize();
  }

  /// Like the system camera, the screen stays on while the camera is open:
  /// the user frames, reads the prompter or records without touching it.
  void _keepScreenOn(bool on) {
    (on ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Voice follow listens in the language the app speaks.
    _controller.voiceLocale = Localizations.localeOf(context).toLanguageTag();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _keepScreenOn(true);
      _controller.resumeForeground();
    } else {
      _controller.suspendForeground();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keepScreenOn(false);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openFilters() => showFiltersSheet(
    context,
    current: _controller.backgroundType,
    onBackground: (choice) =>
        _controller.setBackground(choice.type, path: choice.path),
    blurStrength: _controller.blurStrength,
    onBlurStrength: _controller.setBlurStrength,
  );

  Future<void> _openBeauty() => showBeautyPanel(
    context,
    beautySmoothing: _controller.beautySmoothing,
    onBeautySmoothing: _controller.setBeautySmoothing,
    beautyBrightness: _controller.beautyBrightness,
    onBeautyBrightness: _controller.setBeautyBrightness,
    beautyLook: _controller.beautyLook,
    onBeautyLook: _controller.setBeautyLook,
    beautyPhotoParams: _controller.beautyPhotoParams,
    onBeautyPhotoParam: _controller.setBeautyPhotoParam,
    onBeautyReset: _controller.resetBeauty,
  );

  /// The teleprompter switch and script picker. Hand signs are ignored
  /// while it is open (the user may be typing).
  Future<void> _openTeleprompter() async {
    _controller.gesturesSuspended = true;
    await showTeleprompterSheet(context, _controller);
    if (!mounted) return;
    _controller.gesturesSuspended = false;
  }

  /// The camera-free, full-screen prompter: the camera shuts down while it
  /// is up (recorded segments survive) and comes back on return.
  Future<void> _openPrompterScreen() async {
    final c = _controller;
    c.gesturesSuspended = true;
    await c.suspendCamera();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TeleprompterScreen(controller: c)),
    );
    if (!mounted) return;
    // The prompter screen releases the wake lock when it closes.
    _keepScreenOn(true);
    c.gesturesSuspended = false;
    await c.resumeCamera();
  }

  /// Shows the fragment full screen (highlighted in the strip meanwhile);
  /// the user keeps, trims, replaces or deletes it there.
  Future<void> _openSegment(int index) async {
    final c = _controller;
    if (c.selectedIndex != index) c.toggleSelection(index);
    final decision = await showSegmentViewer(context, c.segments, index);
    if (c.selectedIndex == index) c.toggleSelection(index);
    switch (decision) {
      case DeleteSegment():
        c.removeSegmentAt(index);
      case TrimSegment(:final start, :final end):
        c.trimSegmentAt(index, start, end);
      case RerecordSegment():
        c.beginReplace(index);
      case ReplaceFromGallery():
        final video = await ImagePicker().pickVideo(
          source: ImageSource.gallery,
        );
        if (video != null) await c.replaceWithImported(index, video.path);
      case ReplaceWithSegment(:final sourceIndex):
        c.replaceWithCopy(index, sourceIndex);
      case null:
    }
  }

  static const _gesturesHelpKey = 'gestures-help-seen';

  /// The first time, explains the signs before turning gestures on.
  Future<void> _toggleGestures() async {
    final c = _controller;
    if (!c.gesturesEnabled && await c.settings.read(_gesturesHelpKey) == null) {
      if (!mounted) return;
      final ok = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: Brand.night,
        showDragHandle: true,
        builder: (context) => _GesturesHelp(actions: c.gestureActions),
      );
      if (ok != true) return;
      await c.settings.write(_gesturesHelpKey, '1');
    }
    await c.toggleGestures();
  }

  /// From the settings sheet: turns gestures to [enable] (with the help the
  /// first time) and returns the state reached.
  Future<bool> _setGestures(bool enable) async {
    if (enable != _controller.gesturesEnabled) await _toggleGestures();
    return _controller.gesturesEnabled;
  }

  Future<void> _deleteAllSegments() async {
    final count = _controller.segments.length;
    final l = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.deleteAllTitle),
        content: Text(l.deleteAllBody(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Brand.pink),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.deleteAll),
          ),
        ],
      ),
    );
    if (confirmed ?? false) _controller.clearSegments();
  }

  Future<void> _openSettings() async {
    final c = _controller;
    await showSettingsSheet(
      context,
      // The sheet shows the user's choice even while the beauty cap holds
      // the camera at 1080p / 30 fps.
      current: (
        resolution: c.configuredResolution,
        frameRate: c.configuredFrameRate,
      ),
      onSettings: (choice) async {
        if (choice.resolution != c.configuredResolution) {
          await c.changeResolution(choice.resolution);
        } else if (choice.frameRate != c.configuredFrameRate) {
          await c.changeFrameRate(choice.frameRate);
        }
        return (
          resolution: c.configuredResolution,
          frameRate: c.configuredFrameRate,
        );
      },
      supportedResolutions: c.supportedResolutions,
      frameRatesFor: c.frameRatesFor,
      fragmentCount: c.segments.length,
      dualEnabled: c.dualEnabled,
      dualResolutions: c.dualResolutions,
      gestureActions: c.gestureActions,
      onGestureAction: c.setGestureAction,
      onOpenFilters: _openFilters,
      filtersActive: c.backgroundType != BackgroundType.none || c.beautyActive,
      onOpenTeleprompter: c.captureMode == CaptureMode.video
          ? _openTeleprompter
          : null,
      teleprompterActive: c.teleprompterVisible,
      gesturesEnabled: c.gesturesEnabled,
      onGesturesEnabled: _setGestures,
      beautyPersist: c.beautyPersist,
      onBeautyPersist: c.setBeautyPersist,
      beautyCapped: c.beautyResolutionCapped,
    );
  }

  /// Shows the photo full screen (highlighted in the strip meanwhile) to
  /// save, share or delete it. Hand signs are ignored while it is open.
  Future<void> _openPhotoAt(int index) async {
    final c = _controller;
    if (c.selectedPhotoIndex != index) c.togglePhotoSelection(index);
    c.gesturesSuspended = true;
    final decision = await Navigator.of(context).push<PhotoDecision>(
      MaterialPageRoute(
        builder: (_) =>
            PhotoPreviewScreen(photos: c.photos, initialIndex: index),
      ),
    );
    if (!mounted) return;
    c.gesturesSuspended = false;
    if (c.selectedPhotoIndex == index) c.togglePhotoSelection(index);
    switch (decision) {
      case DeletePhoto(:final photo):
        // The photo shown when deleting, wherever it is in the list now.
        final current = c.photos.indexOf(photo);
        if (current != -1) c.removePhotoAt(current);
      case null:
    }
  }

  Future<void> _deleteAllPhotos() async {
    final count = _controller.photos.length;
    final l = AppLocalizations.of(context);
    // A hand sign must not add or capture photos under the dialog.
    _controller.gesturesSuspended = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.deleteAllPhotosTitle),
        content: Text(l.deleteAllPhotosBody(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Brand.pink),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.deleteAll),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _controller.gesturesSuspended = false;
    if (confirmed ?? false) _controller.clearPhotos();
  }

  Future<void> _finish() async {
    _controller.gesturesSuspended = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ExportScreen(controller: _controller),
      ),
    );
    _controller.gesturesSuspended = false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final preview = _controller.preview;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (preview != null)
                _CameraPreview(preview: preview)
              else
                _Placeholder(
                  error: _errorText(context),
                  onRetry: _controller.initialize,
                ),
              // Live render of the engine effects over the native preview
              // (visual only; photos and recordings keep their own paths).
              // Keyed by nothing: it mounts when the first engine value is
              // set and unmounts when beauty resets.
              if (preview != null && _controller.dartBeautyActive)
                BeautyLiveOverlay(controller: _controller),
              // Video only, so it never shares the screen with the countdown.
              if (_controller.teleprompterVisible)
                // The whole preview; its reading line clears the fragment bar
                // and the torch, and the recorder controls stay on top.
                Positioned.fill(
                  child: SafeArea(
                    bottom: false,
                    child: TeleprompterOverlay(
                      controller: _controller,
                      onOpenScripts: _controller.isRecording
                          ? null
                          : _openTeleprompter,
                      onOpenScreenMode: _controller.isRecording
                          ? null
                          : _openPrompterScreen,
                      autoContrast: true,
                    ),
                  ),
                ),
              // Above the teleprompter, so the window stays draggable over
              // the script.
              if (preview != null && _controller.dualEnabled)
                PipOverlay(
                  frameSize: Size(
                    preview.width.toDouble(),
                    preview.height.toDouble(),
                  ),
                  origin: _controller.pipOrigin,
                  onMove: _controller.setPipOrigin,
                  onSwap: _controller.switchCamera,
                ),
              // Beauty lives on the side column, TikTok style; above the
              // teleprompter (which centers its own column lower) and
              // usable while recording.
              if (preview != null)
                SafeArea(
                  child: Align(
                    alignment: const Alignment(1, -0.5),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _SideButton(
                        key: const Key('open-beauty-panel'),
                        icon: Icons.face_retouching_natural,
                        label: AppLocalizations.of(context).beauty,
                        active: _controller.beautyActive,
                        onTap: _openBeauty,
                      ),
                    ),
                  ),
                ),
              // A tap outside the controls cancels the countdown; the
              // shutter sits above and takes the photo right away instead.
              if (_controller.countdownSeconds != null)
                Positioned.fill(
                  child: GestureDetector(
                    key: const Key('countdown-cancel'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _controller.cancelPhotoCountdown,
                  ),
                ),
              SafeArea(child: _buildOverlay()),
            ],
          );
        },
      ),
    );
  }

  /// The controller's last error, in the user's language.
  String? _errorText(BuildContext context) {
    final error = _controller.error;
    if (error == null) return null;
    final l = AppLocalizations.of(context);
    return switch (error) {
      RecorderError.permissions => l.errorPermissions,
      RecorderError.cameraOpen => l.errorCameraOpen,
      RecorderError.startFailed => l.errorStart,
      RecorderError.stopFailed => l.errorStop,
      RecorderError.importTooLong => l.errorImportTooLong,
      RecorderError.importFailed => l.errorImport,
      RecorderError.background => l.errorBackground,
      RecorderError.dualUnsupported => l.errorDualUnsupported,
      RecorderError.dualResolution => l.errorDualResolution(
        _controller.resolution.label,
      ),
      RecorderError.dualFailed => l.errorDualFailed,
      RecorderError.photoFailed => l.errorPhoto,
      RecorderError.beautyNoFace => l.errorBeautyNoFace,
      RecorderError.beautyFailed => l.errorBeautyFailed,
      RecorderError.beautyVideoFailed => l.errorBeautyVideo,
    };
  }

  /// The controller's transient heads-up, in the user's language.
  String? _noticeText(BuildContext context) {
    final notice = _controller.notice;
    if (notice == null) return null;
    final l = AppLocalizations.of(context);
    return switch (notice) {
      RecorderNotice.beautyCapped => l.beautyCappedNotice,
      RecorderNotice.beautyCapRestored => l.beautyCapRestoredNotice,
    };
  }

  Widget _buildOverlay() {
    final c = _controller;
    final l = AppLocalizations.of(context);
    final error = _errorText(context);
    final idle = !c.isRecording;
    final hasSegments = c.segments.isNotEmpty;
    final video = c.captureMode == CaptureMode.video;
    final countdown = c.countdownSeconds;
    final photoIdle = idle && !c.takingPhoto && countdown == null;
    // Video-only controls keep their space in photo mode, so the shutter
    // stays where the record button was.
    Widget videoOnly(Widget child) => Visibility(
      visible: video,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: child,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        children: [
          videoOnly(
            SegmentBar(
              segments: [for (final s in c.segments) s.length],
              current: c.currentSegmentDuration,
              max: c.maxDuration,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _ControlButton(
              key: const Key('torch'),
              icon: c.torchOn ? Icons.flash_on : Icons.flash_off,
              tooltip: !c.torchSupported
                  ? l.torchUnavailable
                  : c.torchOn
                  ? l.torchTurnOff
                  : l.torchTurnOn,
              color: c.torchOn ? Brand.orange : Colors.white,
              onPressed: c.torchSupported ? c.toggleTorch : null,
            ),
          ),
          if (error != null && c.preview != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(error, textAlign: TextAlign.center),
                ),
              ),
            ),
          if (_noticeText(context) case final noticeText?)
            Padding(
              key: const Key('recorder-notice'),
              padding: const EdgeInsets.only(top: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(noticeText, textAlign: TextAlign.center),
                ),
              ),
            ),
          const Spacer(),
          if (countdown != null)
            _Countdown(seconds: countdown, hint: l.countdownCancelHint)
          else if (c.lastGesture case final gesture?)
            Text(
              gesture.emoji,
              key: const Key('gesture-feedback'),
              style: const TextStyle(fontSize: 64),
            ),
          if (c.importing)
            _Banner(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Brand.pink,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(l.preparingVideo),
                ],
              ),
            ),
          if (c.replaceTarget case final target?)
            _Banner(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l.recordToReplace(target + 1)),
                  if (idle)
                    TextButton(
                      key: const Key('cancel-replace'),
                      style: TextButton.styleFrom(
                        foregroundColor: Brand.orange,
                      ),
                      onPressed: c.cancelReplace,
                      child: Text(l.cancel),
                    ),
                ],
              ),
            ),
          if (hasSegments && video) ...[
            Row(
              children: [
                Expanded(
                  child: SegmentStrip(
                    segments: c.segments,
                    selectedIndex: c.selectedIndex,
                    replacingIndex: c.replaceTarget,
                    progressOf: c.segmentRetouchProgress,
                    onTap: idle && !c.importing ? _openSegment : (_) {},
                    onReorder: idle && !c.importing && !c.retouchBusy
                        ? c.moveSegment
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                _ControlButton(
                  key: const Key('delete-all-segments'),
                  icon: Icons.delete_sweep_outlined,
                  tooltip: l.deleteAllTooltip,
                  onPressed: idle ? _deleteAllSegments : null,
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (c.photos.isNotEmpty && !video) ...[
            Row(
              children: [
                Expanded(
                  child: PhotoStrip(
                    photos: c.photos,
                    selectedIndex: c.selectedPhotoIndex,
                    isProcessing: c.photoLookPending,
                    onTap: photoIdle ? _openPhotoAt : (_) {},
                  ),
                ),
                const SizedBox(width: 8),
                _ControlButton(
                  key: const Key('delete-all-photos'),
                  icon: Icons.delete_sweep_outlined,
                  tooltip: l.deleteAllPhotosTooltip,
                  onPressed: photoIdle ? _deleteAllPhotos : null,
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              videoOnly(
                _Timer(duration: c.liveDuration, recording: c.isRecording),
              ),
              videoOnly(
                _ControlButton(
                  icon: Icons.backspace_outlined,
                  tooltip: c.selectedIndex == null
                      ? l.deleteLastSegment
                      : l.deleteSegment(c.selectedIndex! + 1),
                  onPressed: hasSegments && idle && video
                      ? c.removeSelectedOrLastSegment
                      : null,
                ),
              ),
              if (video)
                RecordButton(
                  recording: c.isRecording,
                  enabled: c.canRecord,
                  onStart: c.startSegment,
                  onStop: c.stopSegment,
                  onZoom: c.setZoom,
                )
              else
                ShutterButton(enabled: c.canTakePhoto, onCapture: c.takePhoto),
              videoOnly(
                _ControlButton(
                  icon: Icons.check_circle,
                  tooltip: l.finishTooltip,
                  color: Brand.pink,
                  // Not while a segment is being retouched: the export
                  // would read the file mid-write.
                  onPressed: hasSegments && idle && video && !c.retouchBusy
                      ? _finish
                      : null,
                ),
              ),
              _ControlButton(
                icon: Icons.cameraswitch_outlined,
                tooltip: c.dualEnabled ? l.swapCameras : l.switchCamera,
                onPressed: c.preview != null ? c.switchCamera : null,
              ),
            ],
          ),
          _ModeSelector(
            mode: c.captureMode,
            onChanged: c.canChangeMode ? c.setCaptureMode : null,
          ),
          const SizedBox(height: 8),
          // One line; shrinks a little on narrow phones instead of overflowing.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Open during recording too: beauty and background apply to
                // the frames as they are composited, so changes land in the
                // video being recorded.
                _PillButton(
                  key: const Key('open-filters-pill'),
                  icon: Icons.auto_awesome,
                  label: l.filters,
                  tooltip: l.filtersHint,
                  active:
                      c.backgroundType != BackgroundType.none || c.beautyActive,
                  onPressed: c.preview != null ? _openFilters : null,
                ),
                const SizedBox(width: 8),
                _PillButton(
                  key: const Key('settings'),
                  icon: Icons.settings_outlined,
                  label: l.settings,
                  tooltip: l.settings,
                  onPressed: idle && c.preview != null ? _openSettings : null,
                ),
                const SizedBox(width: 8),
                _PillButton(
                  key: const Key('dual-cameras-pill'),
                  icon: Icons.picture_in_picture_alt_outlined,
                  label: l.dualCameras,
                  tooltip: c.dualSupported
                      ? l.dualCamerasTooltip
                      : l.errorDualUnsupported,
                  active: c.dualEnabled,
                  busy: c.switchingDual,
                  onPressed:
                      c.dualSupported &&
                          idle &&
                          c.preview != null &&
                          !c.switchingDual
                      ? c.toggleDual
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// TikTok-style "Video · Photo" text tabs; null [onChanged] locks them.
class _ModeSelector extends StatelessWidget {
  const _ModeSelector({required this.mode, required this.onChanged});

  final CaptureMode mode;
  final ValueChanged<CaptureMode>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final onChanged = this.onChanged;
    Widget tab(CaptureMode value, String label) {
      final selected = value == mode;
      return Semantics(
        button: true,
        selected: selected,
        enabled: onChanged != null,
        child: InkWell(
          key: Key('mode-${value.name}'),
          borderRadius: BorderRadius.circular(8),
          onTap: onChanged == null || selected ? null : () => onChanged(value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? Colors.white
                        : onChanged == null
                        ? Colors.white30
                        : Colors.white60,
                    shadows: const [Shadow(blurRadius: 6)],
                  ),
                ),
                const SizedBox(height: 4),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: selected ? 5 : 0,
                  height: 5,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        tab(CaptureMode.video, l.modeVideo),
        tab(CaptureMode.photo, l.modePhoto),
      ],
    );
  }
}

/// The seconds left before a photo, big, one digit at a time.
class _Countdown extends StatelessWidget {
  const _Countdown({required this.seconds, required this.hint});

  final int seconds;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('countdown'),
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: Tween(begin: 1.4, end: 1.0).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: Text(
            '$seconds',
            key: ValueKey(seconds),
            style: const TextStyle(
              fontSize: 120,
              fontWeight: FontWeight.w800,
              height: 1,
              shadows: [Shadow(blurRadius: 16)],
            ),
          ),
        ),
        Text(
          hint,
          style: const TextStyle(
            color: Colors.white70,
            shadows: [Shadow(blurRadius: 6)],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _Timer extends StatelessWidget {
  const _Timer({required this.duration, required this.recording});

  final Duration duration;
  final bool recording;

  @override
  Widget build(BuildContext context) {
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: recording ? Brand.pink : Colors.black45,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$minutes:$seconds',
        style: const TextStyle(
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = Colors.white,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 32,
      color: color,
      disabledColor: Colors.white30,
      icon: Icon(icon, shadows: const [Shadow(blurRadius: 6)]),
    );
  }
}

/// Round side-column button (TikTok style): icon in a dark circle with a
/// small label below; pink when its feature is on.
class _SideButton extends StatelessWidget {
  const _SideButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 32,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black45,
                border: Border.all(
                  color: active ? Brand.pink : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Icon(icon, size: 24, color: Colors.white),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: active ? Brand.pink : Colors.white,
                shadows: const [Shadow(blurRadius: 4)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
    this.busy = false,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final bool active;

  /// Shows a spinner in place of the icon while the change takes effect.
  final bool busy;
  final String? tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Colors.black45,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox.square(
                  dimension: 20,
                  child: Padding(
                    padding: EdgeInsets.all(2),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Brand.pink,
                    ),
                  ),
                )
              else
                Icon(icon, size: 20, color: active ? Brand.pink : Colors.white),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: onPressed == null && !busy
                      ? Colors.white38
                      : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final tooltip = this.tooltip;
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

/// Short notice above the fragment strip.
class _Banner extends StatelessWidget {
  const _Banner({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Center(widthFactor: 1, child: child),
          ),
        ),
      ),
    );
  }
}

/// What each hand sign does, shown before gestures are first turned on.
class _GesturesHelp extends StatelessWidget {
  const _GesturesHelp({required this.actions});

  /// What each sign is set to do (in Settings).
  final Map<HandGesture, GestureAction> actions;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget row(HandGesture gesture) => ListTile(
      leading: Text(gesture.emoji, style: const TextStyle(fontSize: 32)),
      title: Text(switch (actions[gesture] ?? GestureAction.none) {
        GestureAction.capture => l.gestureDoesCapture,
        GestureAction.stop => l.gestureDoesStop,
        GestureAction.none => l.gestureDoesNone,
      }),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                l.gesturesHelpTitle,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                l.gesturesHelpBody,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
            for (final gesture in HandGesture.values) row(gesture),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: FilledButton(
                key: const Key('gestures-help-ok'),
                style: FilledButton.styleFrom(
                  backgroundColor: Brand.pink,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.pop(context, true),
                child: Text(l.gotIt),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraPreview extends StatelessWidget {
  const _CameraPreview({required this.preview});

  final CameraPreviewInfo preview;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: preview.width.toDouble(),
        height: preview.height.toDouble(),
        child: Texture(textureId: preview.textureId),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.error, required this.onRetry});

  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    if (error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onRetry,
              child: Text(AppLocalizations.of(context).retry),
            ),
          ],
        ),
      ),
    );
  }
}
