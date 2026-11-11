import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/photo/photo_preview_screen.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  late Directory dir;
  late File photo;
  late List<String> saved;
  late List<String> shared;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('photo_preview_test');
    photo = File('${dir.path}/photo.jpg')..writeAsBytesSync([0xFF, 0xD8]);
    saved = [];
    shared = [];
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// Opens the preview over a home page, like the recorder does.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PhotoPreviewScreen(
                  path: photo.path,
                  saveImage: (path) async => saved.add(path),
                  shareImage: (path, _) async => shared.add(path),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewScreen), findsOneWidget);
  }

  testWidgets('discarding deletes the photo', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('photo-discard')));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewScreen), findsNothing);
    expect(photo.existsSync(), isFalse);
  });

  testWidgets('closing without keeping it deletes the photo', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('photo-close')));
    await tester.pumpAndSettle();
    expect(photo.existsSync(), isFalse);
  });

  testWidgets('saving puts it in the gallery and keeps the file', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('photo-save')));
    await tester.pump();
    expect(saved, [photo.path]);
    expect(find.text('Guardada en Fotos'), findsOneWidget);
    expect(find.text('Guardado'), findsOneWidget);

    await tester.tap(find.byKey(const Key('photo-close')));
    await tester.pumpAndSettle();
    expect(photo.existsSync(), isTrue);
  });

  testWidgets('sharing sends the photo and keeps the file', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('photo-share')));
    await tester.pump();
    expect(shared, [photo.path]);

    await tester.tap(find.byKey(const Key('photo-discard')));
    await tester.pumpAndSettle();
    expect(photo.existsSync(), isTrue);
  });
}
