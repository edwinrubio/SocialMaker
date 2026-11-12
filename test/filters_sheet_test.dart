import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/filters/filters_sheet.dart';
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

  Future<void> openSheet(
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
              onPressed: () => showFiltersSheet(
                context,
                current: BackgroundType.none,
                onBackground: (_) async {},
                blurStrength: 0.5,
                onBlurStrength: (value, {done = false}) async {},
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

  Finder sliderOf(String key) =>
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(Slider));

  testWidgets('the category chips switch between backgrounds and beauty', (
    tester,
  ) async {
    await openSheet(tester);
    expect(find.text('Blur'), findsOneWidget);
    expect(find.byKey(const Key('beauty-smoothing')), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();
    expect(find.text('Blur'), findsNothing);
    // The live slider and the retouch chip both say "Smooth".
    expect(find.text('Smooth'), findsWidgets);
    expect(find.text('Brighten'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Backgrounds'));
    await tester.pumpAndSettle();
    expect(find.text('Blur'), findsOneWidget);
  });

  testWidgets('beauty sliders report live values and the release', (
    tester,
  ) async {
    await openSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();

    await tester.drag(sliderOf('beauty-smoothing'), const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(smoothing, isNotEmpty);
    expect(smoothing.last.$2, isTrue);
    expect(smoothing.last.$1, greaterThan(0));
    expect(smoothing.where((c) => !c.$2), isNotEmpty);
    expect(brightness, isEmpty);

    await tester.drag(sliderOf('beauty-brightness'), const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(brightness.last.$2, isTrue);
    expect(brightness.last.$1, greaterThan(0));
  });

  testWidgets('reset is offered only while beauty is on', (tester) async {
    await openSheet(tester, beautySmoothing: 0.5, beautyBrightness: 0.2);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('beauty-reset')));
    await tester.pumpAndSettle();
    expect(resets, 1);
    expect(tester.widget<Slider>(sliderOf('beauty-smoothing')).value, 0);
    expect(tester.widget<Slider>(sliderOf('beauty-brightness')).value, 0);
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('beauty-reset')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('a look chip reports the preset and None clears it', (
    tester,
  ) async {
    await openSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('beauty-look-Soft Glam')));
    await tester.tap(find.byKey(const Key('beauty-look-Soft Glam')));
    await tester.pumpAndSettle();
    expect(looks, ['Soft Glam']);

    await tester.ensureVisible(find.byKey(const Key('beauty-look-none')));
    await tester.tap(find.byKey(const Key('beauty-look-none')));
    await tester.pumpAndSettle();
    expect(looks, ['Soft Glam', '']);
  });

  testWidgets('the catalog groups expose their sliders for photos', (
    tester,
  ) async {
    await openSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();

    // Retouch is the default group; its first key is selected.
    expect(find.byKey(const Key('beauty-group-retouch')), findsOneWidget);
    expect(find.byKey(const Key('beauty-param-skin.smooth')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('beauty-group-face')));
    await tester.tap(find.byKey(const Key('beauty-group-face')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('beauty-param-shape.slim')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('beauty-param-slider')));
    await tester.drag(
      find.byKey(const Key('beauty-param-slider')),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    expect(params, isNotEmpty);
    expect(params.last.$1, 'shape.slim');
    expect(params.last.$3, isTrue, reason: 'release reports done');
    expect(params.last.$2, greaterThan(0));
  });

  testWidgets('picking a look seeds the slider values', (tester) async {
    await openSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('beauty-look-Natural')));
    await tester.tap(find.byKey(const Key('beauty-look-Natural')));
    await tester.pumpAndSettle();
    expect(looks, ['Natural']);

    // Natural sets skin.smooth: the retouch slider shows it.
    await tester.ensureVisible(find.byKey(const Key('beauty-group-retouch')));
    await tester.tap(find.byKey(const Key('beauty-group-retouch')));
    await tester.pumpAndSettle();
    final slider = tester.widget<Slider>(
      find.byKey(const Key('beauty-param-slider')),
    );
    expect(slider.value, greaterThan(0));
  });

  testWidgets('an active look alone enables reset and reset clears it', (
    tester,
  ) async {
    await openSheet(tester, beautyLook: 'Natural');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Beauty'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('beauty-reset')));
    await tester.pumpAndSettle();
    expect(resets, 1);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const Key('beauty-look-none')))
          .selected,
      isTrue,
    );
  });
}
