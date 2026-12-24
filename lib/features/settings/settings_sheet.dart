import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../diagnostics/crash_log.dart';
import '../../l10n/app_localizations.dart';
import '../gestures/gesture_action.dart';
import '../gestures/hand_gesture.dart';

/// What the recording settings sheet changes.
typedef VideoSettings = ({
  VideoResolution resolution,
  VideoFrameRate frameRate,
});

/// The recorder's one settings hub: filters, resolution, frame rate and hand
/// gestures. Every choice applies AT ONCE through [onSettings] (which
/// returns the settings actually reached) while the sheet stays open.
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
/// [onGestureAction].
///
/// With [onBeautyPersist], a switch chooses whether beauty filters and
/// makeup survive relaunching the app.
Future<void> showSettingsSheet(
  BuildContext context, {
  required VideoSettings current,
  required Future<VideoSettings> Function(VideoSettings) onSettings,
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
  bool beautyPersist = false,
  Future<void> Function(bool enable)? onBeautyPersist,
  bool beautyCapped = false,
  VoidCallback? onOpenGuide,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    // Always leaves a strip of barrier above the sheet to dismiss it.
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
    ),
    builder: (_) => _SettingsSheet(
      current: current,
      onSettings: onSettings,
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
      beautyPersist: beautyPersist,
      onBeautyPersist: onBeautyPersist,
      beautyCapped: beautyCapped,
      onOpenGuide: onOpenGuide,
    ),
  );
}

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet({
    required this.current,
    required this.onSettings,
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
    required this.beautyPersist,
    required this.onBeautyPersist,
    required this.beautyCapped,
    required this.onOpenGuide,
  });

  final VideoSettings current;

  /// Applies the choice and returns what the recorder actually reached.
  final Future<VideoSettings> Function(VideoSettings) onSettings;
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
  final bool beautyPersist;
  final Future<void> Function(bool enable)? onBeautyPersist;

  /// Live beauty is holding the recording at 1080p / 30 fps; the chips show
  /// the user's choice, with a hint about the limit.
  final bool beautyCapped;

  /// Closes this sheet and reopens the first-run guide.
  final VoidCallback? onOpenGuide;

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late VideoSettings current = widget.current;
  late int _fragments = widget.fragmentCount;
  bool _busy = false;

  bool _available(VideoResolution value) =>
      widget.supportedResolutions.contains(value) &&
      (!widget.dualEnabled || widget.dualResolutions.contains(value));

  /// Applies [value] right away; the sheet stays open and shows what the
  /// recorder reached.
  Future<void> _choose(BuildContext context, VideoSettings value) async {
    if (value == current || _busy) return;
    if (_fragments > 0) {
      final l = AppLocalizations.of(context);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.changeSettingsTitle),
          content: Text(l.changeSettingsBody(_fragments)),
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
    setState(() => _busy = true);
    final reached = await widget.onSettings(value);
    if (!mounted) return;
    setState(() {
      current = reached;
      // Changing settings clears the recorded fragments.
      _fragments = 0;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final supportedResolutions = widget.supportedResolutions;
    final frameRatesFor = widget.frameRatesFor;
    final filtersActive = widget.filtersActive;
    final teleprompterActive = widget.teleprompterActive;
    final gesturesEnabled = widget.gesturesEnabled;
    final beautyPersist = widget.beautyPersist;
    final onBeautyPersist = widget.onBeautyPersist;
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(color: Colors.white60);
    final rates = frameRatesFor(current.resolution);
    final gestureActions = widget.gestureActions;
    final onGestureAction = widget.onGestureAction;
    final onOpenFilters = widget.onOpenFilters;
    final onOpenTeleprompter = widget.onOpenTeleprompter;
    final onGesturesEnabled = widget.onGesturesEnabled;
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
            if (onBeautyPersist != null) ...[
              _BeautyPersistSwitch(
                initial: beautyPersist,
                onChanged: onBeautyPersist,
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
            if (widget.beautyCapped) ...[
              const SizedBox(height: 4),
              Text(
                l.beautyCapHint,
                key: const Key('beauty-cap-hint'),
                style: hint,
              ),
            ],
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
            const SizedBox(height: 12),
            if (widget.onOpenGuide case final onOpenGuide?)
              ListTile(
                key: const Key('open-guide'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.help_outline),
                title: Text(l.quickGuideTitle),
                subtitle: Text(l.quickGuideHint, style: hint),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context);
                  onOpenGuide();
                },
              ),
            ListTile(
              key: const Key('diagnostics'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bug_report_outlined),
              title: Text(l.diagnosticsTitle),
              subtitle: Text(l.diagnosticsHint, style: hint),
              trailing: const Icon(Icons.ios_share),
              onTap: () => _shareDiagnostics(context),
            ),
          ],
        ),
      ),
    );
  }

  /// Shares the on-device error log (plus the rotated backup when one
  /// exists); the user picks where it goes.
  Future<void> _shareDiagnostics(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final file = CrashLog.file;
    if (file == null || !await file.exists() || await file.length() == 0) {
      messenger.showSnackBar(SnackBar(content: Text(l.diagnosticsEmpty)));
      return;
    }
    final files = [XFile(file.path, mimeType: 'text/plain')];
    final names = ['socialmaker.log'];
    final backup = CrashLog.backupFile;
    if (backup != null && await backup.exists()) {
      files.add(XFile(backup.path, mimeType: 'text/plain'));
      names.add('socialmaker-previous.log');
    }
    await SharePlus.instance.share(
      ShareParams(files: files, fileNameOverrides: names),
    );
  }
}

/// Whether beauty filters and makeup survive relaunching the app.
class _BeautyPersistSwitch extends StatefulWidget {
  const _BeautyPersistSwitch({required this.initial, required this.onChanged});

  final bool initial;
  final Future<void> Function(bool enable) onChanged;

  @override
  State<_BeautyPersistSwitch> createState() => _BeautyPersistSwitchState();
}

class _BeautyPersistSwitchState extends State<_BeautyPersistSwitch> {
  late bool _enabled = widget.initial;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hint = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Colors.white60);
    return SwitchListTile(
      key: const Key('beauty-persist'),
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.face_retouching_natural),
      title: Text(l.beautyPersistTitle),
      subtitle: Text(l.beautyPersistHint, style: hint),
      value: _enabled,
      onChanged: (enable) {
        setState(() => _enabled = enable);
        widget.onChanged(enable);
      },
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

  /// The sign doing [action], or null when none does.
  HandGesture? _gestureFor(GestureAction action) {
    for (final gesture in HandGesture.values) {
      if ((_actions[gesture] ?? defaultGestureActions[gesture]!) == action) {
        return gesture;
      }
    }
    return null;
  }

  /// Gives [action] to [gesture] (or to nobody with null). A sign does one
  /// thing and a thing has one sign: the action's old sign goes inert, and
  /// the chosen sign is taken away from whatever it did before.
  void _choose(GestureAction action, HandGesture? gesture) {
    final previous = _gestureFor(action);
    if (previous == gesture) return;
    if (previous != null) _set(previous, GestureAction.none);
    if (gesture != null) _set(gesture, action);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    String label(GestureAction action) => switch (action) {
      GestureAction.capture => l.gestureActionCapture,
      GestureAction.switchCamera => l.gestureActionSwitchCamera,
      GestureAction.none => l.gestureActionNone,
    };
    // One row per action with the signs to pick from; HandGesture? and
    // null stands for "no sign".
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final action in GestureAction.values)
          if (action != GestureAction.none)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(label(action), style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 6),
                  SegmentedButton<HandGesture?>(
                    key: Key('action-gesture-${action.name}'),
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      padding: WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 4),
                      ),
                    ),
                    segments: [
                      ButtonSegment<HandGesture?>(
                        value: null,
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(l.gestureNoSign),
                        ),
                      ),
                      for (final gesture in HandGesture.values)
                        ButtonSegment<HandGesture?>(
                          value: gesture,
                          label: Text(
                            gesture.emoji,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                    ],
                    selected: {_gestureFor(action)},
                    onSelectionChanged: (s) => _choose(action, s.single),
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
