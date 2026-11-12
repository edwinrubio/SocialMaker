import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:beauty_engine/beauty_engine.dart';
import 'package:bg_camera/bg_camera.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/beauty/beauty_editor_screen.dart';
import 'package:social_maker/features/photo/photo_revisions.dart';
import 'package:social_maker/l10n/app_localizations.dart';

/// Records every render and returns the source tinted red, so no shader
/// assets are needed.
class FakePipeline implements BeautyPipeline {
  FakePipeline({this.neural = const []});

  @override
  final List<FaceGanStage> neural;

  final List<BeautyParams> rendered = [];
  final List<ui.Image> inputs = [];
  final List<List<Face>> faces = [];
  final List<ui.Image> outputs = [];
  final List<Map<String, Color>> makeupColors = [];

  @override
  BeautyPipeline withMakeupColors(Map<String, Color> colors) {
    makeupColors.add(colors);
    return this;
  }

  @override
  Future<ui.Image> applyAsync(
    ui.Image src,
    List<Face> faces,
    BeautyParams params,
  ) async {
    rendered.add(params);
    inputs.add(src);
    this.faces.add(faces);
    final rec = ui.PictureRecorder();
    final size = Size(src.width.toDouble(), src.height.toDouble());
    Canvas(rec)
      ..drawImage(src, Offset.zero, Paint())
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0x80FF0000));
    final out = rec.endRecording().toImageSync(src.width, src.height);
    outputs.add(out);
    return out;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [count] synthetic 478-point faces inside a [width] x [height] image, in
/// the JSON shape the native landmarker returns.
String facesJson(int count, int width, int height) {
  final faces = [
    for (var f = 0; f < count; f++)
      {
        'points': [
          for (var i = 0; i < 478; i++)
            [width * (0.2 + 0.25 * f) + (i % 22), height * 0.3 + (i ~/ 22)],
        ],
      },
  ];
  return jsonEncode({'faces': faces});
}

void main() {
  late int width, height;
  late Directory dir;
  late CapturedPhoto photo;
  late FakePipeline pipeline;
  late List<(String, Uint8List)> updates;
  late List<bool?> popped;
  late Future<void> Function(String path, Uint8List png) updatePhoto;

  setUp(() {
    width = 64;
    height = 48;
    dir = Directory.systemTemp.createTempSync('beauty_editor_test');
    photo = CapturedPhoto(
      path: '${dir.path}/photo.png',
      thumbnailPath: '${dir.path}/photo_thumb.jpg',
    );
    pipeline = FakePipeline();
    updates = [];
    popped = [];
    updatePhoto = (path, png) async => updates.add((path, png));
  });

  tearDown(() {
    // The editor (unmounted by now) frees what it owns; free the rest.
    for (final image in {...pipeline.inputs, ...pipeline.outputs}) {
      if (!image.debugDisposed) image.dispose();
    }
    dir.deleteSync(recursive: true);
  });

  Future<void> writePhoto(WidgetTester tester) => tester.runAsync(() async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = const Color(0xFF808080),
    );
    final image = await rec.endRecording().toImage(width, height);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File(photo.path).writeAsBytesSync(png!.buffer.asUint8List());
  });

  /// Pumps until [done] holds, letting real I/O and image decoding run.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    // Up to 5 s of real time: decoding is slow on loaded CI machines.
    final clock = Stopwatch()..start();
    while (!done() && clock.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'timed out');
  }

  final slider = find.byKey(const Key('beauty-slider'));

  /// Opens the editor over a home page, like the photo preview does.
  Future<void> open(WidgetTester tester, {int faces = 1, String? json}) async {
    await writePhoto(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => popped.add(
              await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => BeautyEditorScreen(
                    photo: photo,
                    detectFaces: (_) async =>
                        json ?? facesJson(faces, width, height),
                    updatePhoto: (path, png) => updatePhoto(path, png),
                    loadPipeline: () async => pipeline,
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
    await pumpUntil(tester, () => slider.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
  }

  ui.Image? shown(WidgetTester tester) =>
      tester.widget<RawImage>(find.byKey(const Key('beauty-image'))).image;

  Future<void> moveSlider(WidgetTester tester) async {
    await tester.drag(slider, const Offset(120, 0));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
  }

  testWidgets('every tab shows its sliders with localized labels', (
    tester,
  ) async {
    await open(tester);
    final firsts = {
      'retouch': 'Suavizar',
      'face': 'Delgado',
      'features': 'Ojos: tamaño',
      'makeup': 'Labial',
    };
    for (final group in kCatalog) {
      await tester.tap(find.byKey(Key('beauty-tab-${group.key}')));
      await tester.pumpAndSettle();
      expect(slider, findsOneWidget, reason: group.key);
      expect(
        find.byKey(Key('beauty-chip-${group.items.first.key}')),
        findsOneWidget,
      );
      expect(find.text(firsts[group.key]!), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('beauty-tab-looks')));
    await tester.pumpAndSettle();
    expect(slider, findsNothing);
    expect(find.text('Soft Glam'), findsOneWidget);
    expect(find.text('Ojos de zorro'), findsOneWidget);
  });

  testWidgets('moving a slider re-renders the preview with the value', (
    tester,
  ) async {
    await open(tester);
    final original = shown(tester);
    expect(pipeline.rendered, isEmpty);

    await moveSlider(tester);
    expect(pipeline.rendered, hasLength(1));
    expect(
      pipeline.rendered.single.value(Fx.smooth, BeautyParams.allFaces),
      greaterThan(0),
    );
    expect(pipeline.inputs.single, same(original));
    expect(shown(tester), same(pipeline.outputs.single));
  });

  testWidgets('a look sets several sliders and its makeup colors', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('beauty-tab-looks')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ojos de zorro'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();

    final params = pipeline.rendered.single;
    const all = BeautyParams.allFaces;
    expect(params.value(Mk.eyeliner, all), 0.8);
    expect(params.value(Rs.eyeSlant, all), 0.6);
    expect(params.value(Fx.smooth, all), 0.5);
    expect(pipeline.makeupColors.single, kPresets[3].colors);
  });

  testWidgets('holding the photo shows the original', (tester) async {
    await open(tester);
    await moveSlider(tester);
    final edited = pipeline.outputs.single;
    final original = pipeline.inputs.single;

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('beauty-canvas'))),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    expect(shown(tester), same(original));

    await gesture.up();
    await tester.pump();
    expect(shown(tester), same(edited));
  });

  testWidgets('saving writes a PNG over the photo and pops true', (
    tester,
  ) async {
    await open(tester);
    await moveSlider(tester);
    await tester.tap(find.byKey(const Key('beauty-save')));
    await pumpUntil(tester, () => popped.isNotEmpty);
    await tester.pumpAndSettle();

    expect(popped, [true]);
    final (path, png) = updates.single;
    expect(path, photo.path);
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    // The full-resolution render saw the same settings as the preview.
    expect(
      pipeline.rendered.last.value(Fx.smooth, BeautyParams.allFaces),
      pipeline.rendered.first.value(Fx.smooth, BeautyParams.allFaces),
    );
    expect(find.byType(BeautyEditorScreen), findsNothing);
  });

  testWidgets('closing with edits asks before discarding them', (tester) async {
    await open(tester);
    await moveSlider(tester);

    await tester.tap(find.byKey(const Key('beauty-close')));
    await tester.pumpAndSettle();
    expect(find.text('¿Descartar los cambios?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('beauty-keep-editing')));
    await tester.pumpAndSettle();
    expect(find.byType(BeautyEditorScreen), findsOneWidget);
    expect(popped, isEmpty);

    await tester.tap(find.byKey(const Key('beauty-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('beauty-discard')));
    await tester.pumpAndSettle();
    expect(find.byType(BeautyEditorScreen), findsNothing);
    expect(popped, [false]);
    expect(updates, isEmpty);
  });

  testWidgets('closing without edits pops right away', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('beauty-close')));
    await tester.pumpAndSettle();
    expect(find.byType(BeautyEditorScreen), findsNothing);
    expect(popped, [null]);
  });

  testWidgets('several faces can be edited one by one', (tester) async {
    await open(tester, faces: 2);
    expect(find.text('Todas'), findsOneWidget);
    await tester.tap(find.text('Cara 2'));
    await tester.pump();
    await moveSlider(tester);

    final params = pipeline.rendered.single;
    expect(params.value(Fx.smooth, 1), greaterThan(0));
    expect(params.value(Fx.smooth, 0), 0);
  });

  testWidgets('without faces only the global effects can be moved', (
    tester,
  ) async {
    await open(tester, json: '{"faces":[]}');
    expect(
      find.text('No se detectaron caras: solo aplica Claridad.'),
      findsOneWidget,
    );
    expect(tester.widget<Slider>(slider).onChanged, isNull);

    await tester.tap(find.byKey(Key('beauty-chip-${Fx.clarity}')));
    await tester.pump();
    expect(tester.widget<Slider>(slider).onChanged, isNotNull);
  });

  testWidgets('the AI slider is inert when the model is unavailable', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(Key('beauty-chip-${Fx.blemishes}')));
    await tester.pump();
    expect(tester.widget<Slider>(slider).onChanged, isNull);
    expect(
      find.text('El retoque con IA no está disponible en este dispositivo.'),
      findsOneWidget,
    );
  });

  testWidgets('a failed write keeps the editor open with the edits', (
    tester,
  ) async {
    updatePhoto = (_, _) async =>
        throw PlatformException(code: 'update_failed');
    await open(tester);
    await moveSlider(tester);
    final revision = PhotoRevisions.instance.of(photo.path);

    await tester.tap(find.byKey(const Key('beauty-save')));
    await pumpUntil(
      tester,
      () => find
          .text('No se pudo guardar la foto editada.')
          .evaluate()
          .isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();

    expect(find.byType(BeautyEditorScreen), findsOneWidget);
    expect(popped, isEmpty);
    expect(find.text('Guardando…'), findsNothing);
    final save = tester.widget<IconButton>(
      find.byKey(const Key('beauty-save')),
    );
    expect(save.onPressed, isNotNull, reason: 'not busy any more');
    expect(tester.widget<Slider>(slider).onChanged, isNotNull);
    expect(PhotoRevisions.instance.of(photo.path), revision);
    expect(
      pipeline.rendered.last.value(Fx.smooth, BeautyParams.allFaces),
      greaterThan(0),
    );
  });

  testWidgets('a large photo is previewed at 1280 and saved at 2160, with '
      'the faces scaled to each', (tester) async {
    width = 3000;
    height = 1500;
    await open(tester);
    await moveSlider(tester);
    await tester.tap(find.byKey(const Key('beauty-save')));
    await pumpUntil(tester, () => popped.isNotEmpty);
    await tester.pumpAndSettle();

    final (preview, saved) = (pipeline.inputs.first, pipeline.inputs.last);
    expect((preview.width, preview.height), (1280, 640));
    expect((saved.width, saved.height), (2160, 1080));

    final detected = parseFaces(facesJson(1, width, height)).single.points;
    final inPreview = pipeline.faces.first.single.points;
    final inSaved = pipeline.faces.last.single.points;
    for (final i in [0, 468, 477]) {
      expect(inPreview[i].dx, closeTo(detected[i].dx * 1280 / 3000, 1e-6));
      expect(inPreview[i].dy, closeTo(detected[i].dy * 1280 / 3000, 1e-6));
      expect(inSaved[i].dx, closeTo(detected[i].dx * 2160 / 3000, 1e-6));
      expect(inSaved[i].dy, closeTo(detected[i].dy * 2160 / 3000, 1e-6));
    }
  });

  testWidgets('a look selects all faces, which it applies to', (tester) async {
    await open(tester, faces: 2);
    await tester.tap(find.text('Cara 2'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('beauty-tab-looks')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Natural'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();

    bool selected(String text) => tester
        .widget<ChoiceChip>(
          find.ancestor(of: find.text(text), matching: find.byType(ChoiceChip)),
        )
        .selected;
    expect(selected('Todas'), isTrue);
    expect(selected('Cara 2'), isFalse);

    await tester.tap(find.byKey(const Key('beauty-tab-retouch')));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 0.45, reason: 'look smooth');
  });
}
