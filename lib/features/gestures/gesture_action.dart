import 'hand_gesture.dart';

/// What a hand sign does. The same action adapts to the capture mode, so the
/// user picks one of three things instead of a gesture × mode matrix.
enum GestureAction {
  /// Video: starts a fragment, or stops the one being recorded.
  /// Photo: starts the countdown to a photo.
  capture,

  /// Stops the fragment being recorded, or cancels the photo countdown.
  stop,

  /// Flips between the front and back camera.
  switchCamera,

  /// Ignored.
  none,
}

/// ✋ captures and 👌 stops, as before the actions could be changed; the
/// newer signs start inert so nobody records by accident.
const defaultGestureActions = <HandGesture, GestureAction>{
  HandGesture.openPalm: GestureAction.capture,
  HandGesture.ok: GestureAction.stop,
  HandGesture.peace: GestureAction.none,
  HandGesture.thumbsUp: GestureAction.none,
  HandGesture.fist: GestureAction.none,
};

/// `openPalm:capture,ok:stop`.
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
  return actions;
}
