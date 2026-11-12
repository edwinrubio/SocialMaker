import '../core/intensity.dart';
import '../makeup/makeup.dart';
import '../reshape/features.dart';

/// One slider in the editor. Display names are the app's job: it maps [key]
/// to a localized label.
class SliderSpec {
  const SliderSpec(this.key, {this.min = 0, this.max = 1});
  final String key;
  final double min;
  final double max;
  bool get signed => min < 0;
}

class SliderGroup {
  const SliderGroup(this.key, this.items);

  /// Stable identifier for the tab ('retouch', 'face', 'features', 'makeup');
  /// the app localizes the title.
  final String key;
  final List<SliderSpec> items;
}

/// Panels and ranges mirror CapCut's Retouch panels (keys are ours).
const kCatalog = [
  SliderGroup('retouch', [
    SliderSpec(Fx.smooth),
    SliderSpec(Fx.blemishes),
    SliderSpec(Fx.clarity),
    SliderSpec(Fx.brightEye),
    SliderSpec(Fx.darkCircles),
    SliderSpec(Fx.smileLines),
    SliderSpec(Fx.teeth),
  ]),
  SliderGroup('face', [
    SliderSpec(Rs.slim, min: -1),
    SliderSpec(Rs.smallFace),
    SliderSpec(Rs.vShape),
    SliderSpec(Rs.width, min: -1),
    SliderSpec(Rs.cheekbones),
    SliderSpec(Rs.jaw),
    SliderSpec(Rs.chin, min: -1),
    SliderSpec(Rs.shorten),
    SliderSpec(Rs.forehead, min: -1),
    SliderSpec(Rs.upperThird, min: -1),
    SliderSpec(Rs.middleThird, min: -1),
    SliderSpec(Rs.lowerThird, min: -1),
  ]),
  SliderGroup('features', [
    SliderSpec(Rs.eyeSize, min: -1),
    SliderSpec(Rs.eyeDistance, min: -1),
    SliderSpec(Rs.eyePosition, min: -1),
    SliderSpec(Rs.eyeSlant, min: -1),
    SliderSpec(Rs.eyeInnerCorner),
    SliderSpec(Rs.noseWidth, min: -1),
    SliderSpec(Rs.noseBridge, min: -1),
    SliderSpec(Rs.noseLength, min: -1),
    SliderSpec(Rs.noseRoot, min: -1),
    SliderSpec(Rs.noseTip, min: -1),
    SliderSpec(Rs.mouthSize, min: -1),
    SliderSpec(Rs.mouthWidth, min: -1),
    SliderSpec(Rs.mouthPosition, min: -1),
    SliderSpec(Rs.smile, min: -1),
    SliderSpec(Rs.lipsPlump),
    SliderSpec(Rs.mouthLopsided, min: -1),
    SliderSpec(Rs.browPosition, min: -1),
    SliderSpec(Rs.browDistance, min: -1),
    SliderSpec(Rs.browTilt, min: -1),
    SliderSpec(Rs.browArch, min: -1),
  ]),
  SliderGroup('makeup', [
    SliderSpec(Mk.lips),
    SliderSpec(Mk.blush),
    SliderSpec(Mk.eyeshadow),
    SliderSpec(Mk.eyeliner),
    SliderSpec(Mk.brows),
    SliderSpec(Mk.contour),
    SliderSpec(Mk.highlight),
  ]),
];
