import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/recorder/shutter_button.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  late int captures;

  setUp(() {
    captures = 0;
  });

  Widget button({bool enabled = true}) => MaterialApp(
    locale: const Locale('es'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Center(
        child: ShutterButton(enabled: enabled, onCapture: () => captures++),
      ),
    ),
  );

  testWidgets('a tap takes one photo', (tester) async {
    await tester.pumpWidget(button());
    await tester.tap(find.byType(ShutterButton));
    expect(captures, 1);
    expect(find.bySemanticsLabel('Tomar foto'), findsOneWidget);
  });

  testWidgets('does nothing while a photo is being taken', (tester) async {
    await tester.pumpWidget(button(enabled: false));
    await tester.tap(find.byType(ShutterButton));
    expect(captures, 0);
  });

  testWidgets('the disc dips while pressed', (tester) async {
    await tester.pumpWidget(button());
    double scale() =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale(), 1);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ShutterButton)),
    );
    await tester.pumpAndSettle();
    expect(scale(), lessThan(1));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scale(), 1);
    expect(captures, 1);
  });

  double coreScale(WidgetTester tester) => tester
      .widget<AnimatedScale>(
        find.ancestor(
          of: find.byKey(const Key('shutter-button-core')),
          matching: find.byType(AnimatedScale),
        ),
      )
      .scale;

  testWidgets('the disc comes back up when disabled mid-press', (tester) async {
    await tester.pumpWidget(button());
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ShutterButton)),
    );
    await tester.pumpAndSettle();
    expect(coreScale(tester), 0.85);

    // A countdown or the 👌 sign takes the photo while the finger is down.
    await tester.pumpWidget(button(enabled: false));
    await tester.pumpAndSettle();
    expect(coreScale(tester), 1);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(coreScale(tester), 1);

    await tester.pumpWidget(button());
    await tester.pumpAndSettle();
    expect(coreScale(tester), 1);
    expect(captures, 0);
  });

  testWidgets('press and release takes one photo and restores the disc', (
    tester,
  ) async {
    await tester.pumpWidget(button());
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ShutterButton)),
    );
    await tester.pumpAndSettle();
    expect(coreScale(tester), 0.85);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(captures, 1);
    expect(coreScale(tester), 1);
  });
}
