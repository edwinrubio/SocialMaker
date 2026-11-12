import 'package:beauty_engine/beauty_engine.dart';

import '../../l10n/app_localizations.dart';

/// Localized labels for the beauty_engine catalog, shared by the photo
/// editor and the camera's filters sheet.

String beautyGroupLabel(AppLocalizations l, String key) => switch (key) {
  'retouch' => l.beautyTabRetouch,
  'face' => l.beautyTabFace,
  'features' => l.beautyTabFeatures,
  'makeup' => l.beautyTabMakeup,
  _ => key,
};

String beautyPresetLabel(AppLocalizations l, String name) => switch (name) {
  'Natural' => l.beautyPresetNatural,
  'Soft Glam' => l.beautyPresetSoftGlam,
  'Gentleman' => l.beautyPresetGentleman,
  'Foxy Eyes' => l.beautyPresetFoxyEyes,
  _ => name,
};

String beautySliderLabel(AppLocalizations l, String key) => switch (key) {
  Fx.smooth => l.beautySmooth,
  Fx.blemishes => l.beautyBlemishesAi,
  Fx.clarity => l.beautyClarity,
  Fx.brightEye => l.beautyBrightEyes,
  Fx.darkCircles => l.beautyDarkCircles,
  Fx.smileLines => l.beautySmileLines,
  Fx.teeth => l.beautyTeeth,
  Rs.slim => l.beautyFaceSlim,
  Rs.smallFace => l.beautySmallFace,
  Rs.vShape => l.beautyVShape,
  Rs.width => l.beautyFaceWidth,
  Rs.cheekbones => l.beautyCheekbones,
  Rs.jaw => l.beautyJaw,
  Rs.chin => l.beautyChin,
  Rs.shorten => l.beautyShorten,
  Rs.forehead => l.beautyForehead,
  Rs.upperThird => l.beautyUpperThird,
  Rs.middleThird => l.beautyMiddleThird,
  Rs.lowerThird => l.beautyLowerThird,
  Rs.eyeSize => l.beautyEyeSize,
  Rs.eyeDistance => l.beautyEyeDistance,
  Rs.eyePosition => l.beautyEyeHeight,
  Rs.eyeSlant => l.beautyEyeSlant,
  Rs.eyeInnerCorner => l.beautyEyeInnerCorner,
  Rs.noseWidth => l.beautyNoseWidth,
  Rs.noseBridge => l.beautyNoseBridge,
  Rs.noseLength => l.beautyNoseLength,
  Rs.noseRoot => l.beautyNoseRoot,
  Rs.noseTip => l.beautyNoseTip,
  Rs.mouthSize => l.beautyMouthSize,
  Rs.mouthWidth => l.beautyMouthWidth,
  Rs.mouthPosition => l.beautyMouthHeight,
  Rs.smile => l.beautySmile,
  Rs.lipsPlump => l.beautyLips,
  Rs.mouthLopsided => l.beautyMouthLopsided,
  Rs.browPosition => l.beautyBrowHeight,
  Rs.browDistance => l.beautyBrowDistance,
  Rs.browTilt => l.beautyBrowTilt,
  Rs.browArch => l.beautyBrowArch,
  Mk.lips => l.beautyMkLips,
  Mk.blush => l.beautyMkBlush,
  Mk.eyeshadow => l.beautyMkEyeshadow,
  Mk.eyeliner => l.beautyMkEyeliner,
  Mk.brows => l.beautyMkBrows,
  Mk.contour => l.beautyMkContour,
  Mk.highlight => l.beautyMkHighlight,
  _ => key,
};
