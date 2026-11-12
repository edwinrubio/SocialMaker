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

/// The recorder's one settings hub: filters, resolution, frame rate and hand
/// gestures. Resolves to the new video settings, or null if the sheet was
/// dismissed, nothing changed or the filters were opened.
///
/// With [onOpenFilters], a row closes this sheet and calls it (the filters
/// sheet opens in its place).
///
/// With [onOpenTeleprompter], a row closes this sheet and opens the
/// teleprompter's script picker the same way.
///
/// With [onGesturesEnabled], a switch turns gesture control on or off; it
/// gets the wanted state and resolves to the state reached (the user may
/// back out of the first-time help). With [gestureActions], also lists what
/// each hand sign does; a change is applied at once through
/// [onGestureAction] (the sheet stays open).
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
  VoidCallback? onOpenFilters,
  bool filtersActive = false,
  VoidCallback? onOpenTeleprompter,
  bool teleprompterActive = false,
  bool gesturesEnabled = false,
  Future<bool> Function(bool enable)? onGesturesEnabled,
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
      onOpenFilters: onOpenFilters,
      filtersActive: filtersActive,
      onOpenTeleprompter: onOpenTeleprompter,
      teleprompterActive: teleprompterActive,
      gesturesEnabled: gesturesEnabled,
      onGesturesEnabled: onGesturesEnabled,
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
    required this.onOpenFilters,
    required this.filtersActive,
    required this.onOpenTeleprompter,
    required this.teleprompterActive,
    required this.gesturesEnabled,
    required this.onGesturesEnabled,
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
  final VoidCallback? onOpenFilters;

  /// A background or beauty filter is on.
  final bool filtersActive;
  final VoidCallback? onOpenTeleprompter;

  /// The teleprompter shows a script over the camera.
  final bool teleprompterActive;
  final bool gesturesEnabled;
  final Future<bool> Function(bool enable)? onGesturesEnabled;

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
    final onOpenFilters = this.onOpenFilters;
    final onOpenTeleprompter = this.onOpenTeleprompter;
    final onGesturesEnabled = this.onGesturesEnabled;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.settings, style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            if (onOpenFilters != null) ...[
              ListTile(
                key: const Key('open-filters'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.auto_awesome,
                  color: filtersActive ? theme.colorScheme.primary : null,
                ),
                title: Text(l.filters),
                subtitle: Text(l.filtersHint, style: hint),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context);
                  onOpenFilters();
                },
              ),
              const SizedBox(height: 12),
            ],
            if (onOpenTeleprompter != null) ...[
              ListTile(
                key: const Key('open-teleprompter'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.subject,
                  color: teleprompterActive ? theme.colorScheme.primary : null,
                ),
                title: Text(l.teleprompter),
                subtitle: Text(l.teleprompterHint, style: hint),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context);
                  onOpenTeleprompter();
                },
              ),
              const SizedBox(height: 12),
            ],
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
            if (onGesturesEnabled != null ||
                (gestureActions != null && onGestureAction != null)) ...[
              const SizedBox(height: 20),
              Text(l.gestures, style: theme.textTheme.titleSmall),
              if (onGesturesEnabled != null)
                _GesturesSwitch(
                  initial: gesturesEnabled,
                  onChanged: onGesturesEnabled,
                ),
              const SizedBox(height: 8),
              if (gestureActions != null && onGestureAction != null)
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

/// Turns gesture control on or off; shows the state the recorder reached.
class _GesturesSwitch extends StatefulWidget {
  const _GesturesSwitch({required this.initial, required this.onChanged});

  final bool initial;
  final Future<bool> Function(bool enable) onChanged;

  @override
  State<_GesturesSwitch> createState() => _GesturesSwitchState();
}

class _GesturesSwitchState extends State<_GesturesSwitch> {
  late bool _enabled = widget.initial;
  bool _busy = false;

  /// Shows [enable] at once; the first-time help may still turn it back.
  Future<void> _set(bool enable) async {
    setState(() {
      _enabled = enable;
      _busy = true;
    });
    final reached = await widget.onChanged(enable);
    if (!mounted) return;
    setState(() {
      _enabled = reached;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SwitchListTile(
      key: const Key('gestures'),
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.back_hand_outlined),
      title: Text(l.gesturesTurnOn),
      value: _enabled,
      onChanged: _busy ? null : _set,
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
