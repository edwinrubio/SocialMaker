import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/gestures/gesture_debouncer.dart';
import 'package:social_maker/features/gestures/hand_gesture.dart';

import 'recorder_controller_test.dart' show openPalmJoints;

/// [openPalmJoints] with some joints moved.
List<Offset> palmWith(Map<int, Offset> changes) => [
  for (var i = 0; i < 21; i++) changes[i] ?? openPalmJoints[i],
];

/// 👌: thumb and index tips touch, the other three fingers stay up.
final okJoints = palmWith({
  2: const Offset(0.40, 0.68),
  3: const Offset(0.41, 0.60),
  4: const Offset(0.43, 0.55),
  6: const Offset(0.42, 0.55),
  7: const Offset(0.42, 0.53),
  8: const Offset(0.43, 0.54),
});

/// ✌️: index and middle up, ring and little curled to the palm.
final peaceJoints = palmWith({
  15: const Offset(0.55, 0.58),
  16: const Offset(0.55, 0.60),
  19: const Offset(0.61, 0.64),
  20: const Offset(0.61, 0.66),
});

/// 👍: a fist on its side with the thumb pointing up.
final thumbsUpJoints = [
  const Offset(0.50, 0.70), // wrist
  const Offset(0.46, 0.63), const Offset(0.45, 0.56),
  const Offset(0.45, 0.49), const Offset(0.45, 0.43), // thumb
  const Offset(0.52, 0.58), const Offset(0.58, 0.58),
  const Offset(0.56, 0.62), const Offset(0.53, 0.62), // index
  const Offset(0.53, 0.61), const Offset(0.59, 0.62),
  const Offset(0.57, 0.65), const Offset(0.54, 0.65), // middle
  const Offset(0.53, 0.64), const Offset(0.59, 0.65),
  const Offset(0.57, 0.68), const Offset(0.54, 0.67), // ring
  const Offset(0.53, 0.67), const Offset(0.58, 0.68),
  const Offset(0.56, 0.70), const Offset(0.54, 0.69), // little
];

/// ✊: like 👍 but with the thumb tucked against the fingers.
final fistJoints = [
  for (var i = 0; i < 21; i++)
    i == 4 ? const Offset(0.47, 0.62) : thumbsUpJoints[i],
];

void main() {
  test('recognises each sign', () {
    expect(classifyHand(openPalmJoints), HandGesture.openPalm);
    expect(classifyHand(okJoints), HandGesture.ok);
    expect(classifyHand(peaceJoints), HandGesture.peace);
    expect(classifyHand(thumbsUpJoints), HandGesture.thumbsUp);
    expect(classifyHand(fistJoints), HandGesture.fist);
  });

  test('bad input is no sign', () {
    expect(classifyHand(const []), isNull);
    expect(classifyHand(List.filled(21, const Offset(0.5, 0.5))), isNull);
  });

  test('works the same for a smaller (farther) hand', () {
    List<Offset> shrink(List<Offset> joints) => [
      for (final p in joints)
        Offset(0.5 + (p.dx - 0.5) / 3, 0.5 + (p.dy - 0.5) / 3),
    ];
    expect(classifyHand(shrink(openPalmJoints)), HandGesture.openPalm);
    expect(classifyHand(shrink(okJoints)), HandGesture.ok);
    expect(classifyHand(shrink(peaceJoints)), HandGesture.peace);
    expect(classifyHand(shrink(thumbsUpJoints)), HandGesture.thumbsUp);
    expect(classifyHand(shrink(fistJoints)), HandGesture.fist);
  });

  group('debouncer', () {
    Duration ms(int value) => Duration(milliseconds: value);

    test('acts once a sign is held for enough readings', () {
      final d = GestureDebouncer();
      expect(d.add(HandGesture.openPalm, ms(0)), isNull);
      expect(d.add(HandGesture.openPalm, ms(100)), isNull);
      expect(d.add(HandGesture.openPalm, ms(200)), isNull);
      expect(d.add(HandGesture.openPalm, ms(300)), HandGesture.openPalm);
      expect(d.add(HandGesture.openPalm, ms(400)), isNull);
    });

    test('a flicker resets the count', () {
      final d = GestureDebouncer();
      for (final t in [0, 100, 200]) {
        d.add(HandGesture.ok, ms(t));
      }
      expect(d.add(null, ms(300)), isNull);
      expect(d.add(HandGesture.ok, ms(400)), isNull);
    });

    test('waits out the cooldown, and the same sign needs a new hand', () {
      final d = GestureDebouncer();
      HandGesture? hold(HandGesture? g, int from) {
        HandGesture? fired;
        for (var i = 0; i < 4; i++) {
          fired ??= d.add(g, ms(from + i * 100));
        }
        return fired;
      }

      expect(hold(HandGesture.openPalm, 0), HandGesture.openPalm);
      expect(hold(HandGesture.ok, 400), isNull, reason: 'cooldown');
      expect(hold(HandGesture.ok, 1600), HandGesture.ok);
      expect(hold(HandGesture.ok, 3200), isNull, reason: 'still held');
      hold(null, 3600);
      expect(hold(HandGesture.ok, 4000), HandGesture.ok);
    });
  });
}
