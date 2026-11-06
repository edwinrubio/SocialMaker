import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../export/export_screen.dart';
import '../filters/filters_sheet.dart';
import '../gestures/hand_gesture.dart';
import '../../l10n/app_localizations.dart';
import '../settings/settings_sheet.dart';
import '../segments/segment_strip.dart';
import '../segments/segment_viewer.dart';
import 'pip_overlay.dart';
import 'record_button.dart';
import 'recorder_controller.dart';
import 'segment_bar.dart';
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
    _controller.initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _controller.stopSegment();
      _controller.setGesturesEnabled(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        builder: (context) => const _GesturesHelp(),
      );
      if (ok != true) return;
      await c.settings.write(_gesturesHelpKey, '1');
    }
    await c.toggleGestures();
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
    final choice = await showSettingsSheet(
      context,
      current: (resolution: c.resolution, frameRate: c.frameRate),
      supportedResolutions: c.supportedResolutions,
      frameRatesFor: c.frameRatesFor,
      fragmentCount: c.segments.length,
      dualEnabled: c.dualEnabled,
      dualResolutions: c.dualResolutions,
    );
    if (choice == null) return;
    if (choice.resolution != c.resolution) {
      await c.changeResolution(choice.resolution);
    } else {
      await c.changeFrameRate(choice.frameRate);
    }
  }

  void _finish() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ExportScreen(controller: _controller),
      ),
    );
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
    };
  }

  Widget _buildOverlay() {
    final c = _controller;
    final l = AppLocalizations.of(context);
    final error = _errorText(context);
    final idle = !c.isRecording;
    final hasSegments = c.segments.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        children: [
          SegmentBar(
            segments: [for (final s in c.segments) s.length],
            current: c.currentSegmentDuration,
            max: c.maxDuration,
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
          const Spacer(),
          if (c.lastGesture case final gesture?)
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
          if (hasSegments) ...[
            Row(
              children: [
                Expanded(
                  child: SegmentStrip(
                    segments: c.segments,
                    selectedIndex: c.selectedIndex,
                    replacingIndex: c.replaceTarget,
                    onTap: idle && !c.importing ? _openSegment : (_) {},
                    onReorder: idle && !c.importing ? c.moveSegment : null,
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _Timer(duration: c.liveDuration, recording: c.isRecording),
              _ControlButton(
                icon: Icons.backspace_outlined,
                tooltip: c.selectedIndex == null
                    ? l.deleteLastSegment
                    : l.deleteSegment(c.selectedIndex! + 1),
                onPressed: hasSegments && idle
                    ? c.removeSelectedOrLastSegment
                    : null,
              ),
              RecordButton(
                recording: c.isRecording,
                enabled: c.canRecord,
                onStart: c.startSegment,
                onStop: c.stopSegment,
                onZoom: c.setZoom,
              ),
              _ControlButton(
                icon: Icons.check_circle,
                tooltip: l.finishTooltip,
                color: Brand.pink,
                onPressed: hasSegments && idle ? _finish : null,
              ),
              _ControlButton(
                icon: Icons.cameraswitch_outlined,
                tooltip: c.dualEnabled ? l.swapCameras : l.switchCamera,
                onPressed: c.preview != null ? c.switchCamera : null,
              ),
            ],
          ),
          const SizedBox(height: 12),
          // One line; shrinks a little on narrow phones instead of overflowing.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PillButton(
                  icon: Icons.auto_awesome,
                  label: l.filters,
                  active: c.backgroundType != BackgroundType.none,
                  onPressed: idle && c.preview != null ? _openFilters : null,
                ),
                const SizedBox(width: 8),
                _PillButton(
                  icon: Icons.settings_outlined,
                  label: '${c.resolution.label} · ${c.frameRate.fps}',
                  tooltip: l.settings,
                  onPressed: idle && c.preview != null ? _openSettings : null,
                ),
                const SizedBox(width: 8),
                _PillButton(
                  icon: Icons.picture_in_picture_alt_outlined,
                  label: l.dualCameras,
                  tooltip: l.dualCamerasTooltip,
                  active: c.dualEnabled,
                  busy: c.switchingDual,
                  onPressed: idle && c.preview != null && !c.switchingDual
                      ? c.toggleDual
                      : null,
                ),
                const SizedBox(width: 8),
                _PillButton(
                  key: const Key('gestures'),
                  icon: Icons.back_hand_outlined,
                  label: l.gestures,
                  tooltip: c.gesturesEnabled
                      ? l.gesturesTurnOff
                      : l.gesturesTurnOn,
                  active: c.gesturesEnabled,
                  onPressed: c.preview != null ? _toggleGestures : null,
                ),
              ],
            ),
          ),
        ],
      ),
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
  const _GesturesHelp();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget row(HandGesture gesture, String text) => ListTile(
      leading: Text(gesture.emoji, style: const TextStyle(fontSize: 32)),
      title: Text(text),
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
            row(HandGesture.openPalm, l.gestureOpenPalm),
            row(HandGesture.ok, l.gestureOk),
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
