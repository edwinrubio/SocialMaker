import 'dart:async';
import 'dart:math' as math;

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../brand.dart';
import '../../l10n/app_localizations.dart';
import '../recorder/recorder_controller.dart';
import 'luminance_probe.dart';

/// Colors of the prompter text and chrome; defaults match the over-camera
/// look (white text with a dark shadow). The screen-only route swaps in its
/// dark or light theme.
class TeleprompterStyle {
  const TeleprompterStyle({
    this.textColor = Colors.white,
    this.textShadow = const Shadow(blurRadius: 6, color: Colors.black87),
    this.buttonBackground = Colors.black38,
    this.buttonForeground = Colors.white,
    this.disabledForeground = Colors.white30,
    this.panelBackground = Colors.black54,
    this.panelIconColor = Colors.white70,
  });

  final Color textColor;
  final Shadow? textShadow;
  final Color buttonBackground;
  final Color buttonForeground;
  final Color disabledForeground;
  final Color panelBackground;
  final Color panelIconColor;

  /// Light text on a black screen.
  static const dark = TeleprompterStyle(textShadow: null);

  /// Dark text on a white screen.
  static const light = TeleprompterStyle(
    textColor: Colors.black,
    textShadow: null,
    buttonBackground: Colors.black12,
    buttonForeground: Colors.black87,
    disabledForeground: Colors.black26,
    panelBackground: Color(0x14000000),
    panelIconColor: Colors.black54,
  );
}

/// The selected script over the whole camera preview, with a thin reading
/// line near the top and its buttons in a column on the right edge.
///
/// While [RecorderController.teleprompterPlaying] the text scrolls by itself:
/// toward the spoken words while [RecorderController.voiceFollowActive]
/// (see [RecorderController.speechCharIndex]), else at [RecorderController.teleprompterSpeed]. The user
/// can also drag it, which holds the automatic scroll until [resumeDelay]
/// after letting go.
class TeleprompterOverlay extends StatefulWidget {
  const TeleprompterOverlay({
    super.key,
    required this.controller,
    this.onOpenScripts,
    this.onOpenScreenMode,
    this.showHideButton = true,
    this.style = const TeleprompterStyle(),
    this.autoContrast = false,
    this.contrastFrames,
    this.resumeDelay = const Duration(seconds: 1),
  });

  final RecorderController controller;

  /// Opens the script picker; the button is disabled without it.
  final VoidCallback? onOpenScripts;

  /// Opens the camera-free, full-screen prompter; no button without it.
  final VoidCallback? onOpenScreenMode;

  /// Shows the button that turns the teleprompter off. Off where hiding
  /// would leave nothing on screen (the full-screen prompter).
  final bool showHideButton;

  /// Text and chrome colors.
  final TeleprompterStyle style;

  /// Flips the text between light and dark against the live camera frame
  /// (via the composited-frame tap), for maximum contrast. Over-camera only.
  final bool autoContrast;

  /// Frames for [autoContrast] in tests; the camera's tap otherwise.
  final Stream<PreviewFrame>? contrastFrames;

  /// How long after a drag the automatic scroll waits to resume.
  final Duration resumeDelay;

  /// Where the reading line sits, as a share of the height...
  static const readingLineFactor = 0.12;

  /// ...but never higher than this, so it clears the fragment bar and the
  /// torch.
  static const minReadingLineTop = 76.0;

  /// Text margins; the right one leaves room for the button column.
  static const textLeft = 16.0;
  static const textRight = 72.0;

  /// How fast voice follow closes the gap to the spoken word, per second.
  static const chaseRate = 4.0;

  static double readingLineTop(double height) =>
      math.max(minReadingLineTop, height * readingLineFactor);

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

  /// Voice follow was steering on the last controller change.
  bool _voiceMode = false;

  /// The text as laid out on screen, to find where a char sits; rebuilt when
  /// any of [_layoutKey] changes.
  TextPainter? _painter;
  Object? _layoutKey;
  TextStyle _style = const TextStyle();
  TextScaler _scaler = TextScaler.noScaling;
  double _textWidth = 0;

  RecorderController get _c => widget.controller;

  // Auto contrast: the camera frame's brightness under the text.
  final _probe = ContrastProbe();
  StreamSubscription<PreviewFrame>? _frames;
  Brightness _background = Brightness.dark;

  @override
  void initState() {
    super.initState();
    _scriptId = _c.selectedScriptId;
    _text = _c.activeScriptText;
    _voiceMode = _c.speechCharIndex != null;
    _c.addListener(_onControllerChanged);
    if (widget.autoContrast) {
      _frames = (widget.contrastFrames ?? _c.camera.previewFrames()).listen((
        frame,
      ) {
        final background = _probe.update(frame);
        if (background != _background && mounted) {
          setState(() => _background = background);
        }
      });
    }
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
    _frames?.cancel();
    _resume?.cancel();
    _ticker.dispose();
    _scroll.dispose();
    _painter?.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    _followController();
    if (mounted) setState(() {});
  }

  /// Back to the top for another script, voice follow told where the reader
  /// is when it starts, and the ticker in step. Editing a saved script in
  /// place keeps the reading position; pasting a new quick text counts as
  /// another script.
  void _followController() {
    final id = _c.selectedScriptId;
    final text = _c.activeScriptText;
    final changed = id != _scriptId || (id == '' && text != _text);
    _scriptId = id;
    _text = text;
    if (changed && _scroll.hasClients) _scroll.jumpTo(0);
    final voice = _c.speechCharIndex != null;
    final started = voice && !_voiceMode;
    _voiceMode = voice;
    // Voice follow picks up from wherever the text is now.
    if (started && !changed) _seekSpeechHere();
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
    if (_c.voiceFollowActive) {
      // Still starting: hold still rather than run off on the clock.
      final charIndex = _c.speechCharIndex;
      if (charIndex == null) return;
      final target = _offsetOf(charIndex)
          ?.clamp(0.0, position.maxScrollExtent)
          .toDouble();
      if (target == null) return;
      final gap = target - position.pixels;
      if (gap.abs() < 0.5) {
        if (gap != 0) _scroll.jumpTo(target);
        return;
      }
      final step = gap * math.min(1.0, dt * TeleprompterOverlay.chaseRate);
      _scroll.jumpTo(position.pixels + step);
      return;
    }
    final next = math.min(
      position.pixels + _c.teleprompterSpeed * dt,
      position.maxScrollExtent,
    );
    if (next > position.pixels) _scroll.jumpTo(next);
  }

  /// The laid-out text, or null before the first layout.
  TextPainter? _layout() {
    if (_textWidth <= 0) return null;
    final text = _c.activeScriptText ?? '';
    final key = (text, _style, _scaler, _textWidth);
    if (_painter == null || key != _layoutKey) {
      _painter?.dispose();
      _painter = TextPainter(
        text: TextSpan(text: text, style: _style),
        textDirection: Directionality.of(context),
        textScaler: _scaler,
      )..layout(maxWidth: _textWidth);
      _layoutKey = key;
    }
    return _painter;
  }

  /// The scroll offset that puts [charIndex]'s line on the reading line (the
  /// text's top padding equals the line's height, so it is the line's top).
  double? _offsetOf(int charIndex) {
    final painter = _layout();
    if (painter == null) return null;
    final length = (_c.activeScriptText ?? '').length;
    double caretY(int offset) =>
        painter.getOffsetForCaret(TextPosition(offset: offset), Rect.zero).dy;
    // The caret sits a little below its line's top (line height leading);
    // the same on every line, so measured against the first.
    return caretY(charIndex.clamp(0, length)) - caretY(0);
  }

  /// Tells voice follow which word is on the reading line now.
  void _seekSpeechHere() {
    if (_c.speechCharIndex == null || !_scroll.hasClients) return;
    final painter = _layout();
    if (painter == null) return;
    final position = painter.getPositionForOffset(
      Offset(0, _scroll.position.pixels + 1),
    );
    _c.seekSpeech(position.offset);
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
      _seekSpeechHere();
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
    if (_c.speechCharIndex != null) _c.seekSpeech(0);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = _c;
    final style = widget.style;
    // Against a bright camera frame the text flips to dark with a light
    // outline, and back; hysteresis in the probe keeps it from flickering.
    final lightBackground =
        widget.autoContrast && _background == Brightness.light;
    final textColor = lightBackground ? Colors.black : style.textColor;
    final textShadow = lightBackground
        ? const Shadow(blurRadius: 6, color: Colors.white70)
        : style.textShadow;
    final textStyle = TextStyle(
      color: textColor,
      fontSize: c.teleprompterFontSize,
      height: 1.3,
      fontWeight: FontWeight.w700,
      shadows: [?textShadow],
    );
    _style = DefaultTextStyle.of(context).style.merge(textStyle);
    _scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      key: const Key('teleprompter-panel'),
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final lineTop = TeleprompterOverlay.readingLineTop(height);
        _textWidth = math.max(
          0,
          constraints.maxWidth -
              TeleprompterOverlay.textLeft -
              TeleprompterOverlay.textRight,
        );
        return Stack(
          children: [
            Positioned.fill(
              // Lines already read fade out above the reading line.
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: const [Colors.white24, Colors.white],
                  stops: [0, (lineTop / rect.height).clamp(0.0, 1.0)],
                ).createShader(rect),
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: SingleChildScrollView(
                    key: const Key('teleprompter-scroll'),
                    controller: _scroll,
                    physics: const ClampingScrollPhysics(),
                    // The first line starts on the reading line; the room
                    // below lets the last one scroll up to it.
                    padding: EdgeInsets.fromLTRB(
                      TeleprompterOverlay.textLeft,
                      lineTop,
                      TeleprompterOverlay.textRight,
                      height,
                    ),
                    child: Text(
                      c.activeScriptText ?? '',
                      key: const Key('teleprompter-text'),
                      style: textStyle,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              key: const Key('teleprompter-reading-line'),
              top: lineTop - 4,
              left: TeleprompterOverlay.textLeft,
              right: TeleprompterOverlay.textRight,
              height: 2,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Brand.pink.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 0,
              bottom: 0,
              child: Center(child: _controls(l)),
            ),
            if (_showSliders)
              Positioned(
                right: TeleprompterOverlay.textRight - 8,
                top: 0,
                bottom: 0,
                child: Center(child: _sliders(l)),
              ),
          ],
        );
      },
    );
  }

  Widget _controls(AppLocalizations l) {
    final c = _c;
    final style = widget.style;
    Widget button({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback? onPressed,
      bool active = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: IconButton(
        key: key,
        tooltip: tooltip,
        onPressed: onPressed,
        isSelected: active,
        style: IconButton.styleFrom(
          backgroundColor: style.buttonBackground,
          foregroundColor: active ? Brand.pink : style.buttonForeground,
          disabledForegroundColor: style.disabledForeground,
        ),
        icon: Icon(icon),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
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
        if (c.voiceFollowAvailable)
          button(
            key: const Key('teleprompter-voice'),
            icon: c.voiceFollowPreferred ? Icons.mic : Icons.mic_off,
            tooltip: l.teleprompterVoiceFollow,
            active: c.voiceFollowPreferred,
            onPressed: c.toggleVoiceFollow,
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
        if (widget.onOpenScreenMode != null)
          button(
            key: const Key('teleprompter-screen-mode'),
            icon: Icons.smart_display_outlined,
            tooltip: l.teleprompterScreenMode,
            onPressed: widget.onOpenScreenMode,
          ),
        // Only hides the overlay; a recording in progress keeps going.
        if (widget.showHideButton)
          button(
            key: const Key('teleprompter-hide'),
            icon: Icons.visibility_off,
            tooltip: l.teleprompterHide,
            onPressed: () => c.setTeleprompterEnabled(false),
          ),
      ],
    );
  }

  Widget _sliders(AppLocalizations l) {
    final c = _c;
    final style = widget.style;
    Widget row({
      required Key key,
      required IconData icon,
      required String label,
      required double value,
      required double min,
      required double max,
      required Future<void> Function(double, {bool done}) onChanged,
    }) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: label,
          child: Icon(icon, size: 20, color: style.panelIconColor),
        ),
        SizedBox(
          width: 180,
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
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.panelBackground,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Column(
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
        ),
      ),
    );
  }
}
