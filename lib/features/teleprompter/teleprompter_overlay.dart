import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/app_localizations.dart';
import '../recorder/recorder_controller.dart';

/// The selected script in a see-through panel near the front camera. It
/// scrolls by itself at [RecorderController.teleprompterSpeed] while
/// [RecorderController.teleprompterPlaying]; the user can also drag it, which
/// pauses the automatic scroll until [resumeDelay] after letting go.
class TeleprompterOverlay extends StatefulWidget {
  const TeleprompterOverlay({
    super.key,
    required this.controller,
    this.onOpenScripts,
    this.resumeDelay = const Duration(seconds: 1),
  });

  final RecorderController controller;

  /// Opens the script picker; the button is disabled without it.
  final VoidCallback? onOpenScripts;

  /// How long after a drag the automatic scroll waits to resume.
  final Duration resumeDelay;

  /// Share of the screen height the panel takes.
  static const heightFactor = 0.3;

  @override
  State<TeleprompterOverlay> createState() => _TeleprompterOverlayState();
}

class _TeleprompterOverlayState extends State<TeleprompterOverlay>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final Ticker _ticker = createTicker(_onTick);
  Duration _lastTick = Duration.zero;

  /// The user is dragging the text.
  bool _dragging = false;

  /// Waits [TeleprompterOverlay.resumeDelay] after a drag.
  Timer? _resume;

  bool _showSliders = false;
  String? _scriptId;
  String? _text;

  RecorderController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _scriptId = _c.selectedScriptId;
    _text = _c.activeScriptText;
    _c.addListener(_onControllerChanged);
    _syncTicker();
  }

  @override
  void didUpdateWidget(TeleprompterOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _followController();
    }
  }

  @override
  void dispose() {
    _c.removeListener(_onControllerChanged);
    _resume?.cancel();
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    _followController();
    if (mounted) setState(() {});
  }

  /// Back to the top for another script, and the ticker in step. Editing a
  /// saved script in place keeps the reading position; pasting a new quick
  /// text counts as another script.
  void _followController() {
    final id = _c.selectedScriptId;
    final text = _c.activeScriptText;
    final changed = id != _scriptId || (id == '' && text != _text);
    _scriptId = id;
    _text = text;
    if (changed && _scroll.hasClients) _scroll.jumpTo(0);
    _syncTicker();
  }

  /// The automatic scroll runs while playing and not held back by a drag.
  void _syncTicker() {
    final run = _c.teleprompterPlaying && !_dragging && _resume == null;
    if (run && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (!_scroll.hasClients || dt <= 0) return;
    final position = _scroll.position;
    final next = math.min(
      position.pixels + _c.teleprompterSpeed * dt,
      position.maxScrollExtent,
    );
    if (next > position.pixels) _scroll.jumpTo(next);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _dragging = true;
      _resume?.cancel();
      _resume = null;
      _syncTicker();
    } else if (notification is ScrollEndNotification && _dragging) {
      _dragging = false;
      _resume?.cancel();
      _resume = Timer(widget.resumeDelay, () {
        _resume = null;
        _syncTicker();
      });
    }
    return false;
  }

  void _restart() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = _c;
    final height =
        MediaQuery.sizeOf(context).height * TeleprompterOverlay.heightFactor;
    return Container(
      key: const Key('teleprompter-panel'),
      height: height,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: SingleChildScrollView(
                key: const Key('teleprompter-scroll'),
                controller: _scroll,
                physics: const ClampingScrollPhysics(),
                // The first line starts at the panel's bottom edge and
                // scrolls up into view.
                padding: EdgeInsets.fromLTRB(16, height, 16, 16),
                child: Text(
                  c.activeScriptText ?? '',
                  key: const Key('teleprompter-text'),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: c.teleprompterFontSize,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    shadows: const [Shadow(blurRadius: 4)],
                  ),
                ),
              ),
            ),
          ),
          if (_showSliders) _sliders(l),
          _controls(l),
        ],
      ),
    );
  }

  Widget _controls(AppLocalizations l) {
    final c = _c;
    Widget button({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback? onPressed,
      bool active = false,
    }) => IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      color: active ? Theme.of(context).colorScheme.primary : Colors.white,
      disabledColor: Colors.white30,
      icon: Icon(icon),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        button(
          key: const Key('teleprompter-play'),
          icon: c.teleprompterPlaying ? Icons.pause : Icons.play_arrow,
          tooltip: c.teleprompterPlaying
              ? l.teleprompterPause
              : l.teleprompterPlay,
          onPressed: c.toggleTeleprompterPlaying,
        ),
        button(
          key: const Key('teleprompter-restart'),
          icon: Icons.vertical_align_top,
          tooltip: l.teleprompterRestart,
          onPressed: _restart,
        ),
        button(
          key: const Key('teleprompter-tune'),
          icon: Icons.tune,
          tooltip: '${l.teleprompterSpeed} · ${l.teleprompterFontSize}',
          active: _showSliders,
          onPressed: () => setState(() => _showSliders = !_showSliders),
        ),
        button(
          key: const Key('teleprompter-scripts'),
          icon: Icons.subject,
          tooltip: l.teleprompterScripts,
          onPressed: widget.onOpenScripts,
        ),
      ],
    );
  }

  Widget _sliders(AppLocalizations l) {
    final c = _c;
    Widget row({
      required Key key,
      required IconData icon,
      required String label,
      required double value,
      required double min,
      required double max,
      required Future<void> Function(double, {bool done}) onChanged,
    }) => Row(
      children: [
        const SizedBox(width: 12),
        Tooltip(
          message: label,
          child: Icon(icon, size: 20, color: Colors.white70),
        ),
        Expanded(
          child: Slider(
            key: key,
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            label: label,
            onChanged: (v) => onChanged(v),
            onChangeEnd: (v) => onChanged(v, done: true),
          ),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        row(
          key: const Key('teleprompter-speed'),
          icon: Icons.speed,
          label: l.teleprompterSpeed,
          value: c.teleprompterSpeed,
          min: RecorderController.minTeleprompterSpeed,
          max: RecorderController.maxTeleprompterSpeed,
          onChanged: c.setTeleprompterSpeed,
        ),
        row(
          key: const Key('teleprompter-font'),
          icon: Icons.format_size,
          label: l.teleprompterFontSize,
          value: c.teleprompterFontSize,
          min: RecorderController.minTeleprompterFontSize,
          max: RecorderController.maxTeleprompterFontSize,
          onChanged: c.setTeleprompterFontSize,
        ),
      ],
    );
  }
}
