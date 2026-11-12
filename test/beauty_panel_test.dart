import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/beauty/beauty_panel.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  late List<(double, bool)> smoothing;
  late List<(double, bool)> brightness;
  late List<String> looks;
  late List<(String, double, bool)> params;
  late int resets;

  setUp(() {
    smoothing = [];
    brightness = [];
    looks = [];
    params = [];
    resets = 0;
  });

  Future<void> openPanel(
    WidgetTester tester, {
    double beautySmoothing = 0,
    double beautyBrightness = 0,
    String beautyLook = '',
    Map<String, double> beautyPhotoParams = const {},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBeautyPanel(
                context,
                beautySmoothing: beautySmoothing,
                onBeautySmoothing: (value, {done = false}) async =>
                    smoothing.add((value, done)),
                beautyBrightness: beautyBrightness,
                onBeautyBrightness: (value, {done = false}) async =>
                    brightness.add((value, done)),
                beautyLook: beautyLook,
                onBeautyLook: (name) async => looks.add(name),
                beautyPhotoParams: beautyPhotoParams,
                onBeautyPhotoParam: (key, value, {done = false}) async =>
                    params.add((key, value, done)),
                onBeautyReset: () async => resets++,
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

  testWidgets('tabs switch between appearance, makeup and looks', (
    tester,
  ) async {
    await openPanel(tester);
    // Appearance is the default: the live smoothing button shows.
    expect(find.byKey(const Key('beauty-effect-live.smoothing')),
        findsOneWidget);

    await tester.tap(find.byKey(const Key('beauty-tab-makeup')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('beauty-effect-makeup.lips')), findsOneWidget);

    await tester.tap(find.byKey(const Key('beauty-tab-looks')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('beauty-look-Natural')), findsOneWidget);
  });

  testWidgets('selecting an effect shows its slider and reports moves', (
    tester,
  ) async {
    await openPanel(tester);
    expect(find.byKey(const Key('beauty-panel-slider')), findsNothing);

    await tester.tap(find.byKey(const Key('beauty-effect-live.smoothing')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('beauty-panel-slider')),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    expect(smoothing, isNotEmpty);
    expect(smoothing.last.$2, isTrue);
    expect(smoothing.last.$1, greaterThan(0));

    await tester.tap(find.byKey(const Key('beauty-tab-makeup')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('beauty-effect-makeup.lips')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('beauty-panel-slider')),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    expect(params.last.$1, 'makeup.lips');
    expect(params.last.$3, isTrue);
    expect(params.last.$2, greaterThan(0));
  });

  testWidgets('off turns off every effect of the open tab', (tester) async {
    await openPanel(
      tester,
      beautySmoothing: 0.5,
      beautyPhotoParams: const {'skin.clarity': 0.4, 'makeup.lips': 0.6},
    );
    await tester.tap(find.byKey(const Key('beauty-off-appearance')));
    await tester.pumpAndSettle();
    expect(smoothing.last, (0.0, true));
    expect(params, contains(('skin.clarity', 0.0, true)));
    // Makeup belongs to the other tab: untouched.
    expect(params.any((p) => p.$1 == 'makeup.lips'), isFalse);
  });

  testWidgets('a look seeds values and reset clears everything', (
    tester,
  ) async {
    await openPanel(tester);
    await tester.tap(find.byKey(const Key('beauty-tab-looks')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('beauty-look-Soft Glam')));
    await tester.pumpAndSettle();
    expect(looks, ['Soft Glam']);

    await tester.tap(find.byKey(const Key('beauty-panel-reset')));
    await tester.pumpAndSettle();
    expect(resets, 1);
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('beauty-panel-reset')))
          .onPressed,
      isNull,
    );
  });
}
