import 'dart:ui' show Offset;

import 'warp_ops.dart';

/// Our reshape sliders (behavior modelled on CapCut's "Face shape" and "Facial features" panels;
/// own op tables on MediaPipe indices). Unit = interocular distance, y = up, x = image-right.
/// Ops are written for the image-left half (subject's right) and mirrored.
abstract final class Rs {
  // Face shape
  static const slim = 'shape.slim'; // TotalFace ±
  static const smallFace = 'shape.small_face'; // YouTaiFace 0..1
  static const vShape = 'shape.v_shape'; // VFace 0..1
  static const width = 'shape.width'; // CutFace ±
  static const cheekbones = 'shape.cheekbones'; // ZoomCheekbone 0..1
  static const jaw = 'shape.jaw'; // ZoomJawbone 0..1
  static const chin = 'shape.chin'; // Chin ±
  static const shorten = 'shape.shorten'; // SmallFace 0..1
  static const forehead = 'shape.forehead'; // Forehead ±
  static const upperThird = 'shape.upper_third'; // upper_atrium ±
  static const middleThird = 'shape.middle_third'; // mid_atrium ±
  static const lowerThird = 'shape.lower_third'; // lower_atrium ±
  // Eyes
  static const eyeSize = 'eye.size';
  static const eyeDistance = 'eye.distance';
  static const eyePosition = 'eye.position';
  static const eyeSlant = 'eye.slant';
  static const eyeInnerCorner = 'eye.inner_corner'; // 0..1
  // Nose
  static const noseWidth = 'nose.width';
  static const noseBridge = 'nose.bridge';
  static const noseLength = 'nose.length';
  static const noseRoot = 'nose.root';
  static const noseTip = 'nose.tip';
  // Mouth
  static const mouthSize = 'mouth.size';
  static const mouthWidth = 'mouth.width';
  static const mouthPosition = 'mouth.position';
  static const smile = 'mouth.smile';
  static const lipsPlump = 'mouth.plump';
  static const mouthLopsided = 'mouth.lopsided'; // ±, asymmetric
  // Brows
  static const browPosition = 'brow.position';
  static const browDistance = 'brow.distance';
  static const browTilt = 'brow.tilt';
  static const browArch = 'brow.arch';
}

// Image-left contour (subject's right), top to bottom, and its mirror.
const _l = [234, 93, 132, 58, 172, 136, 150, 149, 176, 148];
const _r = [454, 323, 361, 288, 397, 365, 379, 378, 400, 377];

List<WarpOp> _sym(List<(int, int, WarpOp Function(List<int> a))> pairs) => [
      for (final (left, right, make) in pairs) ...[make([left]), make([left]).mirror([right])],
    ];

WarpOp _st(List<int> a, double dx, double dy, double r, double w) =>
    WarpOp(OpType.stretch, a, d: Offset(dx, dy), r: r, w: w);

List<WarpOp> _contour(List<int> which, double dx, double dy, double r, double w) => _sym([
      for (final i in which) (_l[i], _r[i], (a) => _st(a, dx, dy, r, w)),
    ]);

final List<ReshapeFeature> kReshapeFeatures = [
  // ---- face shape -------------------------------------------------------------------------
  ReshapeFeature(Rs.slim, pos: _contour([1, 2, 3, 4, 5, 6], 0.10, 0, 0.45, 0.5)),
  ReshapeFeature(Rs.smallFace, pos: [
    ..._contour([0, 1, 2, 3, 4, 5], 0.08, 0.02, 0.45, 0.5),
    _st([152], 0, 0.08, 0.5, 0.5),
  ]),
  ReshapeFeature(Rs.vShape, pos: [
    ..._contour([4, 5, 6, 7], 0.12, 0.06, 0.35, 0.5),
    ..._contour([8, 9], 0.05, 0.03, 0.25, 0.5),
  ]),
  ReshapeFeature(Rs.width, pos: _contour([0, 1], 0.10, 0, 0.40, 0.5)),
  ReshapeFeature(Rs.cheekbones, pos: [
    ..._contour([0], 0.08, 0, 0.35, 0.5),
    ..._sym([(127, 356, (a) => _st(a, 0.06, 0, 0.30, 0.5))]),
  ]),
  ReshapeFeature(Rs.jaw, pos: _contour([3, 4], 0.12, 0.02, 0.35, 0.5)),
  ReshapeFeature(Rs.chin, pos: [_st([152], 0, -0.12, 0.50, 0.5)]),
  ReshapeFeature(Rs.shorten, pos: [
    _st([152], 0, 0.15, 0.90, 0.3),
    ..._contour([8, 9], 0, 0.10, 0.6, 0.3),
  ]),
  ReshapeFeature(Rs.forehead, pos: [_st([10], 0, 0.10, 0.70, 0.5)]),
  // Facial thirds: lengthen (+) or shorten (-) one band, the rest follows smoothly.
  ReshapeFeature(Rs.upperThird, pos: [_st([151], 0, 0.12, 0.60, 0.5)]),
  ReshapeFeature(Rs.middleThird, pos: [
    _st([2], 0, -0.08, 0.55, 0.5),
    _st([13, 14], 0, -0.05, 0.55, 0.5),
  ]),
  ReshapeFeature(Rs.lowerThird, pos: [
    _st([152], 0, -0.10, 0.70, 0.5),
    _st([17], 0, -0.04, 0.40, 0.5),
  ]),
  // ---- eyes -------------------------------------------------------------------------------
  ReshapeFeature(Rs.eyeSize,
      pos: _sym([(468, 473, (a) => WarpOp(OpType.enlarge, a, r: 0.38, w: 0.3))]),
      neg: _sym([(468, 473, (a) => WarpOp(OpType.narrow, a, r: 0.38, w: 0.3))])),
  ReshapeFeature(Rs.eyeDistance, pos: _sym([(468, 473, (a) => _st(a, -0.06, 0, 0.35, 0.6))])),
  ReshapeFeature(Rs.eyePosition, pos: _sym([(468, 473, (a) => _st(a, 0, 0.06, 0.35, 0.6))])),
  ReshapeFeature(Rs.eyeSlant, pos: [
    ..._sym([(33, 263, (a) => _st(a, 0, 0.05, 0.22, 0.6))]),
    ..._sym([(133, 362, (a) => _st(a, 0, -0.03, 0.18, 0.6))]),
  ]),
  ReshapeFeature(Rs.eyeInnerCorner, pos: _sym([(133, 362, (a) => _st(a, 0.04, 0, 0.12, 0.6))])),
  // ---- nose -------------------------------------------------------------------------------
  ReshapeFeature(Rs.noseWidth, pos: _sym([(129, 358, (a) => _st(a, 0.06, 0, 0.25, 0.6))])),
  ReshapeFeature(Rs.noseBridge, pos: _sym([(122, 351, (a) => _st(a, 0.045, 0, 0.18, 0.6))])),
  ReshapeFeature(Rs.noseLength, pos: [_st([4, 1, 2], 0, 0.06, 0.30, 0.5)]),
  ReshapeFeature(Rs.noseRoot, pos: _sym([(193, 417, (a) => _st(a, 0.045, 0, 0.15, 0.6))])),
  ReshapeFeature(Rs.noseTip,
      pos: [WarpOp(OpType.enlarge, const [4], r: 0.20, w: 0.4)],
      neg: [WarpOp(OpType.narrow, const [4], r: 0.20, w: 0.4)]),
  // ---- mouth ------------------------------------------------------------------------------
  ReshapeFeature(Rs.mouthSize,
      pos: [WarpOp(OpType.enlarge, const [13, 14], r: 0.50, w: 0.2)],
      neg: [WarpOp(OpType.narrow, const [13, 14], r: 0.50, w: 0.2)]),
  ReshapeFeature(Rs.mouthWidth, pos: _sym([(61, 291, (a) => _st(a, -0.08, 0, 0.25, 0.5))])),
  ReshapeFeature(Rs.mouthPosition, pos: [_st([13, 14], 0, 0.06, 0.45, 0.6)]),
  ReshapeFeature(Rs.smile, pos: _sym([(61, 291, (a) => _st(a, -0.02, 0.07, 0.18, 0.6))])),
  ReshapeFeature(Rs.lipsPlump, pos: [_st([0], 0, 0.03, 0.22, 0.6), _st([17], 0, -0.038, 0.22, 0.6)]),
  // Not mirrored on purpose: one corner up, the other down.
  ReshapeFeature(Rs.mouthLopsided, pos: [_st([61], 0, 0.05, 0.18, 0.6), _st([291], 0, -0.05, 0.18, 0.6)]),
  // ---- brows ------------------------------------------------------------------------------
  ReshapeFeature(Rs.browPosition, pos: _sym([(105, 334, (a) => _st(a, 0, 0.06, 0.40, 0.6))])),
  ReshapeFeature(Rs.browDistance, pos: _sym([(55, 285, (a) => _st(a, -0.05, 0, 0.25, 0.6))])),
  ReshapeFeature(Rs.browTilt, pos: [
    ..._sym([(46, 276, (a) => _st(a, 0, 0.05, 0.22, 0.6))]),
    ..._sym([(55, 285, (a) => _st(a, 0, -0.02, 0.18, 0.6))]),
  ]),
  ReshapeFeature(Rs.browArch, pos: _sym([(52, 282, (a) => _st(a, 0, 0.05, 0.15, 0.6))])),
];
