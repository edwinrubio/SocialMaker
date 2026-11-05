import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/l10n/app_localizations.dart';
import 'package:social_maker/features/segments/segment_strip.dart';

void main() {
  final segments = [
    for (var i = 0; i < 3; i++)
      RecordedSegment(
        path: '/fake/$i.mp4',
        duration: const Duration(seconds: 1),
      ),
  ];

  Future<void> pump(
    WidgetTester tester, {
    ReorderCallback? onReorder,
    ValueChanged<int>? onTap,
  }) => tester.pumpWidget(
    MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: SegmentStrip(
              segments: segments,
              selectedIndex: null,
              onTap: onTap ?? (_) {},
              onReorder: onReorder,
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> drag(WidgetTester tester, String from, Offset by) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text(from)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(by / 5);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a long press drags a fragment to another place', (tester) async {
    final moves = <(int, int)>[];
    await pump(tester, onReorder: (from, to) => moves.add((from, to)));

    await drag(tester, '3', const Offset(-110, 0));
    expect(moves, [(2, 0)]);
  });

  testWidgets('without onReorder fragments stay put; taps still work', (
    tester,
  ) async {
    final taps = <int>[];
    await pump(tester, onTap: taps.add);

    await drag(tester, '3', const Offset(-110, 0));
    await tester.tap(find.text('2'));
    expect(taps, [1]);
  });
}
