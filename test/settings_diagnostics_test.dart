import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/settings/settings_sheet.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  testWidgets('the diagnostics row reports an empty log with a snack', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showSettingsSheet(
                  context,
                  current: (
                    resolution: VideoResolution.p1080,
                    frameRate: VideoFrameRate.fps30,
                  ),
                  onSettings: (value) async => value,
                  supportedResolutions: VideoResolution.values,
                  frameRatesFor: (_) => VideoFrameRate.values,
                  fragmentCount: 0,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    // Bounded pumps: the sheet's entrance animation settles within these.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final row = find.byKey(const Key('diagnostics'));
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pump();

    // CrashLog.init never ran in this isolate, so the log is absent: the
    // row answers with the "no errors" snack instead of a share sheet.
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No errors recorded.'), findsOneWidget);
  });
}
