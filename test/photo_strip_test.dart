import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/photo/photo_strip.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  final photos = [
    for (var i = 0; i < 3; i++)
      CapturedPhoto(
        path: '/fake/photo_$i.jpg',
        thumbnailPath: i == 1 ? null : '/fake/photo_${i}_thumb.jpg',
      ),
  ];

  Future<void> pump(
    WidgetTester tester, {
    int? selectedIndex,
    ValueChanged<int>? onTap,
    ValueChanged<int>? onDelete,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: PhotoStrip(
                photos: photos,
                selectedIndex: selectedIndex,
                onTap: onTap ?? (_) {},
                onDelete: onDelete,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows one numbered tile per photo; a tap gives its index', (
    tester,
  ) async {
    final taps = <int>[];
    await pump(tester, onTap: taps.add);

    for (final n in ['1', '2', '3']) {
      expect(find.text(n), findsOneWidget);
    }
    await tester.tap(find.text('2'));
    await tester.tap(find.text('3'));
    expect(taps, [1, 2]);
  });

  testWidgets('tiles are labelled for screen readers', (tester) async {
    await pump(tester, selectedIndex: 0);

    expect(find.bySemanticsLabel(RegExp('^Foto 1')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Foto 3')), findsOneWidget);
  });

  testWidgets('the ✕ on a tile gives its index; hidden without onDelete', (
    tester,
  ) async {
    final deleted = <int>[];
    await pump(tester, onDelete: deleted.add);

    for (final n in [1, 2, 3]) {
      expect(find.byKey(ValueKey('delete-photo-$n')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('delete-photo-2')));
    expect(deleted, [1]);
    expect(find.bySemanticsLabel('Borrar foto 2'), findsOneWidget);

    await pump(tester);
    expect(find.byKey(const ValueKey('delete-photo-1')), findsNothing);
  });

  testWidgets('missing image files fall back to a placeholder', (tester) async {
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(Image), findsNWidgets(3));
  });
}
