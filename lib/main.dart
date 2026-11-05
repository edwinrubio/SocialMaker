import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'features/recorder/recorder_screen.dart';
import 'l10n/app_localizations.dart';
import 'brand.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const SocialMakerApp());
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
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Brand.night,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Brand.pink,
          brightness: Brightness.dark,
        ),
      ),
      home: const RecorderScreen(),
    );
  }
}
