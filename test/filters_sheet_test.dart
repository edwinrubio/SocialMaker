import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/filters/filters_sheet.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  late List<(double, bool)> blur;
  late List<BackgroundChoice> backgrounds;

  setUp(() {
    blur = [];
    backgrounds = [];
  });

  Future<void> openSheet(
    WidgetTester tester, {
    BackgroundType current = BackgroundType.none,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showFiltersSheet(
                context,
                current: current,
                onBackground: (choice) async => backgrounds.add(choice),
                blurStrength: 0.5,
                onBlurStrength: (value, {done = false}) async =>
                    blur.add((value, done)),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the four background options', (tester) async {
    await openSheet(tester);
    expect(find.text('None'), findsOneWidget);
    expect(find.text('Photo'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Blur'), findsOneWidget);
  });

  testWidgets('choosing none reports it', (tester) async {
    await openSheet(tester, current: BackgroundType.blur);
    await tester.tap(find.text('None'));
    await tester.pumpAndSettle();
    expect(backgrounds, [(type: BackgroundType.none, path: null)]);
  });

  testWidgets('the blur slider reports live values and the release', (
    tester,
  ) async {
    await openSheet(tester, current: BackgroundType.blur);
    await tester.drag(
      find.byKey(const Key('blur-strength')),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    expect(blur, isNotEmpty);
    expect(blur.last.$2, isTrue);
  });
}
