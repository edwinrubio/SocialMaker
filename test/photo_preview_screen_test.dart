import 'dart:async';
import 'dart:io';

import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/photo/photo_decision.dart';
import 'package:social_maker/features/photo/photo_preview_screen.dart';
import 'package:social_maker/features/photo/photo_revisions.dart';
import 'package:social_maker/l10n/app_localizations.dart';

void main() {
  late Directory dir;
  late List<CapturedPhoto> photos;
  late List<String> saved;
  late List<String> shared;
  late List<PhotoDecision?> popped;
  late List<CapturedPhoto> beautified;
  late Completer<bool?> beautyResult;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('photo_preview_test');
    photos = [
      for (var i = 0; i < 3; i++)
        CapturedPhoto(
          path: (File(
            '${dir.path}/photo_$i.jpg',
          )..writeAsBytesSync([0xFF, 0xD8])).path,
        ),
    ];
    saved = [];
    shared = [];
    popped = [];
    beautified = [];
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// Opens the preview at [index] over a home page, like the recorder does.
  Future<void> open(WidgetTester tester, {int index = 0}) async {
    // Created inside the test's fake async zone, so completing it is seen
    // by pump.
    beautyResult = Completer();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => popped.add(
              await Navigator.of(context).push(
                MaterialPageRoute<PhotoDecision>(
                  builder: (_) => PhotoPreviewScreen(
                    photos: photos,
                    initialIndex: index,
                    saveImage: (path) async => saved.add(path),
                    shareImage: (path, _) async => shared.add(path),
                    openBeautyEditor: (_, photo) {
                      beautified.add(photo);
                      return beautyResult.future;
                    },
                  ),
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

  Finder image(int i) =>
      find.byKey(ValueKey('photo-preview-${photos[i].path}'));

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.fling(
      find.byKey(const Key('photo-pages')),
      Offset(dx, 0),
      1000,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('opens at the tapped photo and swipes to its neighbours', (
    tester,
  ) async {
    await open(tester, index: 1);
    expect(image(1), findsOneWidget);
    expect(find.text('Foto 2'), findsOneWidget);

    await swipe(tester, -300);
    expect(find.text('Foto 3'), findsOneWidget);
    expect(image(2), findsOneWidget);

    await swipe(tester, 300);
    await swipe(tester, 300);
    expect(find.text('Foto 1'), findsOneWidget);
    expect(image(0), findsOneWidget);
  });

  testWidgets('delete pops the photo on screen; the file is left to the '
      'caller', (tester) async {
    await open(tester);
    await swipe(tester, -300);
    await tester.tap(find.byKey(const Key('photo-delete')));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewScreen), findsNothing);
    final decision = popped.single;
    expect(decision, isA<DeletePhoto>());
    expect((decision! as DeletePhoto).photo, photos[1]);
    expect(File(photos[1].path).existsSync(), isTrue);
  });

  testWidgets('closing keeps the photos', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('photo-close')));
    await tester.pumpAndSettle();
    expect(popped, [null]);
    for (final p in photos) {
      expect(File(p.path).existsSync(), isTrue);
    }
  });

  testWidgets('saving puts the photo on screen in the gallery, only it is '
      'marked saved', (tester) async {
    await open(tester);
    await swipe(tester, -300);
    await tester.tap(find.byKey(const Key('photo-save')));
    await tester.pump();
    expect(saved, [photos[1].path]);
    expect(
      find.text('Guardada en Fotos'),
      findsNothing,
      reason: 'no snackbar on success: it would cover the buttons',
    );
    expect(find.text('Guardado'), findsOneWidget);
    await tester.pumpAndSettle();

    await swipe(tester, -300);
    expect(find.text('Guardado'), findsNothing, reason: 'photo 3 not saved');
    await swipe(tester, 300);
    expect(find.text('Guardado'), findsOneWidget, reason: 'photo 2 still is');

    await tester.tap(find.byKey(const Key('photo-close')));
    await tester.pumpAndSettle();
    expect(File(photos[1].path).existsSync(), isTrue);
  });

  testWidgets('sharing sends the photo on screen and keeps the file', (
    tester,
  ) async {
    await open(tester, index: 2);
    await tester.tap(find.byKey(const Key('photo-share')));
    await tester.pump();
    expect(shared, [photos[2].path]);

    await tester.tap(find.byKey(const Key('photo-close')));
    await tester.pumpAndSettle();
    expect(popped, [null]);
    expect(File(photos[2].path).existsSync(), isTrue);
  });

  testWidgets('a single photo keeps the plain title', (tester) async {
    photos = photos.sublist(0, 1);
    await open(tester);
    expect(find.text('Foto'), findsOneWidget);
  });

  bool enabled(WidgetTester tester, String key) =>
      tester.widget<ButtonStyleButton>(find.byKey(Key(key))).enabled;

  testWidgets('beauty opens the editor for the photo on screen and the '
      'screen is busy until it returns', (tester) async {
    await open(tester);
    await swipe(tester, -300);
    await tester.tap(find.byKey(const Key('photo-beauty')));
    await tester.pump();
    expect(beautified, [photos[1]]);

    final beauty = tester.widget<IconButton>(
      find.byKey(const Key('photo-beauty')),
    );
    expect(beauty.onPressed, isNull);
    expect(enabled(tester, 'photo-save'), isFalse);
    expect(enabled(tester, 'photo-delete'), isFalse);

    beautyResult.complete(null);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('photo-beauty')))
          .onPressed,
      isNotNull,
    );
    expect(enabled(tester, 'photo-save'), isTrue);
  });

  testWidgets('an edited photo is read again and can be saved again', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('photo-save')));
    await tester.pumpAndSettle();
    expect(find.text('Guardado'), findsOneWidget);
    final before = tester.element(image(0));

    await tester.tap(find.byKey(const Key('photo-beauty')));
    await tester.pump();
    // What the editor does once it rewrote the file.
    await PhotoRevisions.instance.markEdited(photos[0]);
    beautyResult.complete(true);
    await tester.pumpAndSettle();

    expect(image(0), findsOneWidget);
    expect(
      tester.element(image(0)),
      isNot(same(before)),
      reason: 'a new Image resolves the rewritten file',
    );
    expect(find.text('Guardado'), findsNothing);
    expect(enabled(tester, 'photo-save'), isTrue);
  });
}
