/// MediaPipe FaceMesh landmark groups ("right"/"left" are the subject's sides).
abstract final class Regions {
  static const faceOval = [
    10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, //
    152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109,
  ];
  static const rightEye = [33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246];
  static const leftEye = [263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466];
  static const rightLowerLid = [33, 7, 163, 144, 145, 153, 154, 155, 133];
  static const leftLowerLid = [263, 249, 390, 373, 374, 380, 381, 382, 362];
  static const rightBrow = [46, 53, 52, 65, 55, 107, 66, 105, 63, 70];
  static const leftBrow = [276, 283, 282, 295, 285, 336, 296, 334, 293, 300];
  static const lipsOuter = [61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185];
  static const lipsInner = [78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191];

  // Nasolabial fold guides: nose wing -> mouth corner.
  static const rightNoseWing = 129;
  static const leftNoseWing = 358;
  static const rightMouthCorner = 61;
  static const leftMouthCorner = 291;
  static const upperLipInner = 13;
  static const lowerLipInner = 14;
  static const forehead = 10;
  static const chin = 152;
}
