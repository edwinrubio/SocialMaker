import 'package:flutter/material.dart';

import '../../brand.dart';

/// One stop of the guided tour: dims everything but [targetKey]'s widget
/// and explains it. A step either waits for the user to actually use the
/// control under the hole ([advanceWhen] turns true) or, when
/// [advanceWhen] is null, shows a "next" button.
class TourStep {
  const TourStep({
    required this.targetKey,
    required this.title,
    required this.body,
    this.advanceWhen,
  });

  final GlobalKey targetKey;
  final String title;
  final String body;

  /// Checked whenever [FeatureTour.listenable] fires; true moves the tour
  /// on. Null makes this an informational step with a "next" button.
  final bool Function()? advanceWhen;
}

/// Full-screen overlay that walks the user through the real controls:
/// everything is dimmed except the current step's target, which keeps
/// working — the user presses the real button to try the feature.
class FeatureTour extends StatefulWidget {
  const FeatureTour({
    super.key,
    required this.steps,
    required this.listenable,
    required this.onDone,
    required this.nextLabel,
    required this.skipLabel,
    required this.stepLabel,
  });

  final List<TourStep> steps;

  /// Fires when the app's state changes (the recorder controller); each
  /// step's [TourStep.advanceWhen] is re-checked then.
  final Listenable listenable;

  final VoidCallback onDone;
  final String nextLabel;
  final String skipLabel;

  /// E.g. (2, 6) -> "2 / 6".
  final String Function(int current, int total) stepLabel;

  @override
  State<FeatureTour> createState() => _FeatureTourState();
}

class _FeatureTourState extends State<FeatureTour> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_check);
    // Target rects are only known after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_check);
    super.dispose();
  }

  void _check() {
    if (!mounted || _index >= widget.steps.length) return;
    if (widget.steps[_index].advanceWhen?.call() ?? false) _advance();
  }

  void _advance() {
    if (_index + 1 >= widget.steps.length) {
      widget.onDone();
      return;
    }
    setState(() => _index++);
  }

  /// Where the step's widget sits on screen, or null while it has none
  /// (not built yet or gone); the step is skipped then.
  Rect? _targetRect(TourStep step) {
    final object = step.targetKey.currentContext?.findRenderObject();
    if (object is! RenderBox || !object.hasSize || !object.attached) {
      return null;
    }
    final origin = object.localToGlobal(Offset.zero);
    return (origin & object.size).inflate(6);
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.steps[_index];
    final rect = _targetRect(step);
    if (rect == null) {
      // The control is not on screen (unsupported device, hidden row):
      // move on after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _targetRect(widget.steps[_index]) == null) _advance();
      });
      return const SizedBox.shrink();
    }
    final screen = MediaQuery.sizeOf(context);
    final interactive = step.advanceWhen != null;
    // Four shades around the hole: they dim and swallow taps everywhere
    // but the target, which stays live underneath.
    Widget shade(Rect r) => Positioned.fromRect(
      rect: r,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: const ColoredBox(color: Colors.black54),
      ),
    );
    final bubbleAbove = rect.center.dy > screen.height / 2;
    return Stack(
      key: const Key('feature-tour'),
      children: [
        shade(Rect.fromLTRB(0, 0, screen.width, rect.top)),
        shade(Rect.fromLTRB(0, rect.bottom, screen.width, screen.height)),
        shade(Rect.fromLTRB(0, rect.top, rect.left, rect.bottom)),
        shade(Rect.fromLTRB(rect.right, rect.top, screen.width, rect.bottom)),
        // The halo marks the live control without covering it.
        Positioned.fromRect(
          rect: rect,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Brand.pink, width: 3),
              ),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          top: bubbleAbove ? null : rect.bottom + 16,
          bottom: bubbleAbove ? screen.height - rect.top + 16 : null,
          child: _Bubble(
            title: step.title,
            body: step.body,
            stepLabel: widget.stepLabel(_index + 1, widget.steps.length),
            nextLabel: interactive ? null : widget.nextLabel,
            skipLabel: widget.skipLabel,
            onNext: _advance,
            onSkip: widget.onDone,
          ),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.title,
    required this.body,
    required this.stepLabel,
    required this.nextLabel,
    required this.skipLabel,
    required this.onNext,
    required this.onSkip,
  });

  final String title;
  final String body;
  final String stepLabel;

  /// Null on interactive steps: the real control advances the tour.
  final String? nextLabel;
  final String skipLabel;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: const Color(0xEE1C1C1E),
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                Text(
                  stepLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Colors.white54,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(body, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  key: const Key('tour-skip'),
                  onPressed: onSkip,
                  child: Text(skipLabel),
                ),
                if (nextLabel != null)
                  FilledButton(
                    key: const Key('tour-next'),
                    onPressed: onNext,
                    child: Text(nextLabel!),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
