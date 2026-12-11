import 'package:flutter/material.dart';

import '../brand.dart';

/// Design tokens shared by every screen: surfaces, text emphasis, radii and
/// spacing. Widgets read these (or the [ThemeData] built from them in
/// main.dart) instead of hardcoding colors and sizes, so the whole app moves
/// together.
abstract final class Tokens {
  // --- Surfaces ---

  /// Translucent panel over the camera (bottom sheets): lets a hint of the
  /// preview through while keeping text readable.
  static const surfaceSheet = Color(0xF216121C);

  /// Opaque panel (dialogs, editors, snackbars): [surfaceSheet] without the
  /// translucency, tinted like [Brand.night].
  static const surfaceSolid = Color(0xFF16121C);

  /// Dark veil behind controls drawn on top of the camera preview.
  static const scrim = Color(0x8A000000);

  // --- Text emphasis on dark ---

  static const textHigh = Colors.white;
  static const textMid = Colors.white70;
  static const textLow = Colors.white38;

  // --- Selection tints (thumbnails, active options) ---

  /// Veil over the selected thumbnail in the strips.
  static const selectedTint = Color(0x55FE2C55);

  /// Veil over the fragment being replaced.
  static const replacingTint = Color(0x55FF8A3D);

  // --- Radii ---

  /// Small boxes: timers, notices, thumbnails.
  static const radiusS = 10.0;

  /// Cards and dialogs.
  static const radiusM = 16.0;

  /// Top corners of bottom sheets.
  static const radiusSheet = 24.0;

  // --- Spacing scale ---

  static const space1 = 4.0;
  static const space2 = 8.0;
  static const space3 = 12.0;
  static const space4 = 16.0;
  static const space6 = 24.0;

  /// Shadow that keeps white text and icons readable over the camera.
  static const textShadows = [Shadow(blurRadius: 6)];
}
