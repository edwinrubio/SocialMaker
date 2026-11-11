import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../gestures/gesture_action.dart';
import '../gestures/hand_gesture.dart';

/// What the recording settings sheet changes.
typedef VideoSettings = ({
  VideoResolution resolution,
  VideoFrameRate frameRate,
});

/// Resolution and frame-rate picker. Resolves to the new settings, or null if
/// the sheet was dismissed or nothing changed.
///
/// With [gestureActions], also lists what each hand sign does; a change is
/// applied at once through [onGestureAction] (the sheet stays open).
Future<VideoSettings?> showSettingsSheet(
  BuildContext context, {
  required VideoSettings current,
  required List<VideoResolution> supportedResolutions,
  required List<VideoFrameRate> Function(VideoResolution) frameRatesFor,
  required int fragmentCount,
  bool dualEnabled = false,
  List<VideoResolution> dualResolutions = const [],
  Map<HandGesture, GestureAction>? gestureActions,
  void Function(HandGesture, GestureAction)? onGestureAction,
}) {
  return showModalBottomSheet<VideoSettings>(
    context: context,
    backgroundColor: const Color(0xEE161616),
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _SettingsSheet(
      current: current,
      supportedResolutions: supportedResolutions,
      frameRatesFor: frameRatesFor,
      fragmentCount: fragmentCount,
      dualEnabled: dualEnabled,
      dualResolutions: dualResolutions,
      gestureActions: gestureActions,
      onGestureAction: onGestureAction,
    ),
  );
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({
    required this.current,
    required this.supportedResolutions,
    required this.frameRatesFor,
    required this.fragmentCount,
    required this.dualEnabled,
    required this.dualResolutions,
    required this.gestureActions,
    required this.onGestureAction,
  });

  final VideoSettings current;
  final List<VideoResolution> supportedResolutions;
  final List<VideoFrameRate> Function(VideoResolution) frameRatesFor;
  final int fragmentCount;
  final bool dualEnabled;

  /// What the device records with both cameras; only these while
  /// [dualEnabled].
  final List<VideoResolution> dualResolutions;

  final Map<HandGesture, GestureAction>? gestureActions;
  final void Function(HandGesture, GestureAction)? onGestureAction;

  bool _available(VideoResolution value) =>
      supportedResolutions.contains(value) &&
      (!dualEnabled || dualResolutions.contains(value));

  Future<void> _choose(BuildContext context, VideoSettings value) async {
    if (value == current) {
      Navigator.pop(context);
      return;
    }
    if (fragmentCount > 0) {
      final l = AppLocalizations.of(context);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.changeSettingsTitle),
          content: Text(l.changeSettingsBody(fragmentCount)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.change),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    if (context.mounted) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(color: Colors.white60);
    final rates = frameRatesFor(current.resolution);
    final gestureActions = this.gestureActions;
    final onGestureAction = this.onGestureAction;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.settings, style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            Text(l.videoResolution, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final resolution in VideoResolution.values)
                  ChoiceChip(
                    label: Text(resolution.label),
                    selected: resolution == current.resolution,
                    onSelected: _available(resolution)
                        ? (_) => _choose(context, (
                            resolution: resolution,
                            frameRate: current.frameRate,
                          ))
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              !supportedResolutions.contains(VideoResolution.p2160)
                  ? l.no4kEffects
                  : !_available(VideoResolution.p2160)
                  ? l.no4kDual
                  : l.resolutionHint,
              style: hint,
            ),
            const SizedBox(height: 20),
            Text(l.frameRateTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final rate in VideoFrameRate.values)
                  ChoiceChip(
                    label: Text(rate.label),
                    selected: rate == current.frameRate,
                    onSelected: rates.contains(rate)
                        ? (_) => _choose(context, (
                            resolution: current.resolution,
                            frameRate: rate,
                          ))
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              rates.contains(VideoFrameRate.fps60)
                  ? l.frameRateHint
                  : l.no60fps(current.resolution.label),
              style: hint,
            ),
            if (gestureActions != null && onGestureAction != null) ...[
              const SizedBox(height: 20),
              _GestureActions(
                initial: gestureActions,
                onChanged: onGestureAction,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One row per hand sign: its emoji and what it does.
class _GestureActions extends StatefulWidget {
  const _GestureActions({required this.initial, required this.onChanged});

  final Map<HandGesture, GestureAction> initial;
  final void Function(HandGesture, GestureAction) onChanged;

  @override
  State<_GestureActions> createState() => _GestureActionsState();
}

class _GestureActionsState extends State<_GestureActions> {
  late final _actions = Map.of(widget.initial);

  void _set(HandGesture gesture, GestureAction action) {
    setState(() => _actions[gesture] = action);
    widget.onChanged(gesture, action);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    String label(GestureAction action) => switch (action) {
      GestureAction.capture => l.gestureActionCapture,
      GestureAction.stop => l.gestureActionStop,
      GestureAction.none => l.gestureActionNone,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.gestureActions, style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        for (final gesture in HandGesture.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Text(gesture.emoji, style: const TextStyle(fontSize: 28)),
                const SizedBox(width: 12),
                Expanded(
                  child: SegmentedButton<GestureAction>(
                    key: Key('gesture-action-${gesture.name}'),
                    showSelectedIcon: false,
                    segments: [
                      for (final action in GestureAction.values)
                        ButtonSegment(
                          value: action,
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(label(action)),
                          ),
                        ),
                    ],
                    selected: {
                      _actions[gesture] ?? defaultGestureActions[gesture]!,
                    },
                    onSelectionChanged: (s) => _set(gesture, s.single),
                  ),
                ),
              ],
            ),
          ),
        Text(
          l.gestureActionsHint,
          style: theme.textTheme.bodySmall?.copyWith(color: Colors.white60),
        ),
      ],
    );
  }
}
