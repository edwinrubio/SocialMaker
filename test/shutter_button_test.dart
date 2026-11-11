import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/recorder/shutter_button.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  late int captures;
  late int cancels;

  setUp(() {
    captures = 0;
    cancels = 0;
  });

  Widget button({bool enabled = true, bool countingDown = false}) =>
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: ShutterButton(
              enabled: enabled,
              countingDown: countingDown,
              onCapture: () => captures++,
              onCancel: () => cancels++,
            ),
          ),
        ),
      );

  testWidgets('a tap takes one photo', (tester) async {
    await tester.pumpWidget(button());
    await tester.tap(find.byType(ShutterButton));
    expect((captures, cancels), (1, 0));
    expect(find.bySemanticsLabel('Tomar foto'), findsOneWidget);
  });

  testWidgets('does nothing while a photo is being taken', (tester) async {
    await tester.pumpWidget(button(enabled: false));
    await tester.tap(find.byType(ShutterButton));
    expect((captures, cancels), (0, 0));
  });

  testWidgets('a tap during the countdown cancels it', (tester) async {
    await tester.pumpWidget(button(countingDown: true));
    await tester.tap(find.byType(ShutterButton));
    expect((captures, cancels), (0, 1));
    expect(find.bySemanticsLabel('Toca para cancelar'), findsOneWidget);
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
}
