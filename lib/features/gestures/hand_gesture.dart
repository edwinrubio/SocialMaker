import 'dart:ui';

/// Hand signs that control recording hands-free.
enum HandGesture {
  /// ✋ Starts a fragment, or stops the one being recorded.
  openPalm('✋'),

  /// 👌 Closes the fragment being recorded.
  ok('👌');

  const HandGesture(this.emoji);

  final String emoji;
}

// Joints in MediaPipe order.
const _wrist = 0;
const _thumbIp = 3;
const _thumbTip = 4;
const _fingers = [
  (mcp: 5, pip: 6, tip: 8), // index
  (mcp: 9, pip: 10, tip: 12), // middle
  (mcp: 13, pip: 14, tip: 16), // ring
  (mcp: 17, pip: 18, tip: 20), // little
];

/// The sign made by a hand's 21 joints (fractions of the frame, y down),
/// or null when it is none of them. Distances are relative to the size of
/// the hand, so it works near and far from the camera.
HandGesture? classifyHand(List<Offset> joints) {
  if (joints.length != 21) return null;
  Offset at(int i) => joints[i];
  double dist(int a, int b) => (at(a) - at(b)).distance;

  final size = dist(_wrist, _fingers[1].mcp);
  if (size < 0.02) return null;

  bool extended(({int mcp, int pip, int tip}) f) =>
      dist(_wrist, f.tip) > dist(_wrist, f.pip) * 1.1;
  final index = extended(_fingers[0]);
  final others = _fingers.skip(1).map(extended).toList();
  final thumbOut =
      dist(_thumbTip, _fingers[0].mcp) > 0.5 * size &&
      dist(_wrist, _thumbTip) > dist(_wrist, _thumbIp);

  if (dist(_thumbTip, _fingers[0].tip) < 0.35 * size &&
      others.every((e) => e)) {
    return HandGesture.ok;
  }
  if (index && others.every((e) => e) && thumbOut) return HandGesture.openPalm;
  return null;
}
