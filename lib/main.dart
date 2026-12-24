import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'diagnostics/crash_log.dart';
import 'features/recorder/recorder_screen.dart';
import 'firebase_options.dart';
import 'l10n/app_localizations.dart';
import 'brand.dart';
import 'ui/tokens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashLog.init();
  // Crashlytics mirrors every error the local log records; the app works
  // the same when Firebase cannot start (no network, missing config).
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    CrashLog.reporter = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack);
    };
  } catch (_) {}
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const SocialMakerApp());
}

/// The app theme: one visual family for every screen. Brand pink marks
/// state and the primary action; surfaces share the night tint; pills and
/// buttons share the stadium shape. Widgets should need no inline styling.
ThemeData buildTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: Brand.pink,
        brightness: Brightness.dark,
      ).copyWith(
        primary: Brand.pink,
        onPrimary: Colors.white,
        secondary: Brand.orange,
        surface: Tokens.surfaceSolid,
      );
  return ThemeData(
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Brand.night,
    textTheme: const TextTheme(
      titleLarge: TextStyle(fontWeight: FontWeight.w700),
      titleMedium: TextStyle(fontWeight: FontWeight.w600),
      titleSmall: TextStyle(fontWeight: FontWeight.w600, color: Tokens.textMid),
      bodySmall: TextStyle(color: Tokens.textMid),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Tokens.surfaceSheet,
      modalBackgroundColor: Tokens.surfaceSheet,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(Tokens.radiusSheet),
        ),
      ),
      dragHandleColor: Colors.white24,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Tokens.surfaceSolid,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(Tokens.radiusM)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Tokens.surfaceSolid,
      contentTextStyle: const TextStyle(color: Tokens.textHigh),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Tokens.radiusS),
      ),
    ),
    sliderTheme: const SliderThemeData(inactiveTrackColor: Colors.white24),
    chipTheme: const ChipThemeData(
      selectedColor: Color(0x2EFE2C55),
      checkmarkColor: Brand.pink,
      side: BorderSide(color: Colors.white12),
      shape: StadiumBorder(),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Brand.pink),
    dividerTheme: const DividerThemeData(color: Colors.white12),
  );
}

class SocialMakerApp extends StatelessWidget {
  const SocialMakerApp({super.key, this.locale});

  /// Forces a language (tests); null follows the phone.
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SocialMaker',
      debugShowCheckedModeBanner: false,
      locale: locale,
      // Follows the phone's language; English when it is none of these.
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(),
      home: const RecorderScreen(),
    );
  }
}
