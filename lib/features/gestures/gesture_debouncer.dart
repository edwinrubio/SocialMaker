import 'hand_gesture.dart';

/// Turns the per-frame signs into deliberate commands: a sign counts once
/// it is held for [stableSamples] readings in a row, at most once per
/// [cooldown], and the same sign again only after the hand changed.
class GestureDebouncer {
  GestureDebouncer({
    this.stableSamples = 4,
    this.cooldown = const Duration(milliseconds: 1500),
  });

  final int stableSamples;
  final Duration cooldown;

  HandGesture? _candidate;
  int _count = 0;
  HandGesture? _lastFired;
  Duration? _lastFiredAt;

  /// Feeds the sign seen at [now]; returns it when it should act.
  HandGesture? add(HandGesture? gesture, Duration now) {
    if (gesture == _candidate) {
      _count++;
    } else {
      _candidate = gesture;
      _count = 1;
    }
    if (gesture != _lastFired && _count >= 2) _lastFired = null;
    if (gesture == null || _count < stableSamples) return null;
    if (gesture == _lastFired) return null;
    final last = _lastFiredAt;
    if (last != null && now - last < cooldown) return null;
    _lastFired = gesture;
    _lastFiredAt = now;
    return gesture;
  }

  void reset() {
    _candidate = null;
    _count = 0;
    _lastFired = null;
    _lastFiredAt = null;
  }
}
