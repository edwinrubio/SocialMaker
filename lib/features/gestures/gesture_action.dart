import 'hand_gesture.dart';

/// What a hand sign does. The same action adapts to the capture mode, so the
/// user picks one thing instead of a gesture × mode matrix.
enum GestureAction {
  /// Video: starts a fragment, or stops the one being recorded.
  /// Photo: starts the countdown to a photo, or cancels the one running.
  /// One sign toggles; there is no separate stop.
  capture,

  /// Flips between the front and back camera.
  switchCamera,

  /// Ignored.
  none,
}

/// 👌 captures and stops (an open palm shows up too easily by accident);
/// the other signs start inert.
const defaultGestureActions = <HandGesture, GestureAction>{
  HandGesture.openPalm: GestureAction.none,
  HandGesture.ok: GestureAction.capture,
  HandGesture.peace: GestureAction.none,
  HandGesture.thumbsUp: GestureAction.none,
  HandGesture.fist: GestureAction.none,
};

/// `openPalm:none,ok:capture`.
String encodeGestureActions(Map<HandGesture, GestureAction> actions) => [
  for (final gesture in HandGesture.values)
    '${gesture.name}:${(actions[gesture] ?? defaultGestureActions[gesture]!).name}',
].join(',');

/// Reads [encodeGestureActions]; unknown or missing entries keep their
/// default, so a corrupt value never leaves a sign without an action.
Map<HandGesture, GestureAction> decodeGestureActions(String? saved) {
  final actions = Map.of(defaultGestureActions);
  for (final entry in (saved ?? '').split(',')) {
    final parts = entry.split(':');
    if (parts.length != 2) continue;
    final gesture = HandGesture.values.where((g) => g.name == parts[0]);
    final action = GestureAction.values.where((a) => a.name == parts[1]);
    if (gesture.isEmpty || action.isEmpty) continue;
    actions[gesture.single] = action.single;
  }
  // One sign per action: values saved before an action's default changed
  // could leave two signs doing the same thing; the first in enum order
  // keeps it.
  final seen = <GestureAction>{};
  for (final gesture in HandGesture.values) {
    final action = actions[gesture]!;
    if (action == GestureAction.none) continue;
    if (!seen.add(action)) actions[gesture] = GestureAction.none;
  }
  return actions;
}
