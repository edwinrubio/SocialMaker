import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/recorder/recorder_controller.dart';
import 'package:social_maker/features/teleprompter/teleprompter_sheet.dart';
import 'package:social_maker/l10n/app_localizations.dart';

import 'recorder_controller_test.dart';

void main() {
  late RecorderController controller;
  late Directory scriptsDir;

  setUp(() async {
    scriptsDir = Directory.systemTemp.createTempSync('teleprompter_sheet');
    controller = RecorderController(
      camera: FakeBgCamera(),
      settings: MemorySettingsStore(),
      photosDirProvider: () async => scriptsDir,
      scriptsDirProvider: () async => scriptsDir,
    );
    await controller.initialize();
  });

  tearDown(() {
    controller.dispose();
    if (scriptsDir.existsSync()) scriptsDir.deleteSync(recursive: true);
  });

  Future<void> openSheet(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTeleprompterSheet(context, controller),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Makes the platform clipboard hold [text] (null: nothing copied).
  void mockClipboard(WidgetTester tester, String? text) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? (text == null ? null : {'text': text})
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  String fieldText(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const Key('script-text')))
      .controller!
      .text;

  /// Taps save once the button has caught up with the text entered.
  Future<void> save(WidgetTester tester) async {
    await tester.pump();
    await tester.tap(find.byKey(const Key('script-save')));
    await tester.pumpAndSettle();
  }

  testWidgets('quick paste is marked temporary and has no name', (
    tester,
  ) async {
    mockClipboard(tester, null);
    await openSheet(tester);
    final quick = find.byKey(const Key('teleprompter-quick'));
    expect(
      find.descendant(of: quick, matching: find.byIcon(Icons.hourglass_empty)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: quick,
        matching: find.text('Temporary — erased when the app closes'),
      ),
      findsOneWidget,
    );

    await tester.tap(quick);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('script-name')), findsNothing);
    expect(find.text('Temporary — erased when the app closes'), findsWidgets);
    await tester.enterText(find.byKey(const Key('script-text')), 'Say hi');
    await save(tester);

    expect(controller.quickScriptText, 'Say hi');
    expect(controller.selectedScriptId, '');
    expect(controller.scripts, isEmpty);
    expect(controller.teleprompterEnabled, isTrue, reason: 'turned on');
    expect(controller.teleprompterVisible, isTrue);
  });

  testWidgets('a script cannot be saved empty; cancel changes nothing', (
    tester,
  ) async {
    await openSheet(tester);
    await tester.tap(find.byKey(const Key('teleprompter-new')));
    await tester.pumpAndSettle();
    final saveButton = find.byKey(const Key('script-save'));
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('script-text')), '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('script-text')), 'Text');
    await tester.pump();
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('script-cancel')));
    await tester.pumpAndSettle();
    expect(controller.scripts, isEmpty);
    expect(controller.teleprompterEnabled, isFalse);
  });

  testWidgets('creates, edits, selects and deletes scripts', (tester) async {
    await openSheet(tester);

    // Create two.
    await tester.tap(find.byKey(const Key('teleprompter-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('script-name')), 'Intro');
    await tester.enterText(find.byKey(const Key('script-text')), 'Hello all');
    await save(tester);
    await tester.tap(find.byKey(const Key('teleprompter-new')));
    await tester.pumpAndSettle();
    // No name: called by its first line.
    await tester.enterText(
      find.byKey(const Key('script-text')),
      'Second take\nmore',
    );
    await save(tester);

    expect(
      [for (final s in controller.scripts) s.name],
      ['Intro', 'Second take'],
    );
    final [intro, second] = controller.scripts;
    expect(controller.selectedScriptId, second.id);
    expect(find.text('Intro'), findsOneWidget);
    expect(find.text('Second take'), findsOneWidget);

    // Select the first.
    await tester.tap(find.byKey(Key('script-${intro.id}')));
    await tester.pumpAndSettle();
    expect(controller.selectedScriptId, intro.id);
    expect(controller.activeScriptText, 'Hello all');

    // Edit it.
    await tester.tap(find.byKey(Key('edit-script-${intro.id}')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Hello all'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('script-name')), 'Opening');
    await save(tester);
    expect(controller.scripts.first.name, 'Opening');
    expect(controller.scripts.first.id, intro.id);
    expect(find.text('Opening'), findsOneWidget);

    // Delete asks first; cancel keeps it.
    await tester.tap(find.byKey(Key('delete-script-${intro.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Delete "Opening"?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.scripts, hasLength(2));

    await tester.tap(find.byKey(Key('delete-script-${intro.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-delete-script')));
    await tester.pumpAndSettle();
    expect(controller.scripts.single.id, second.id);
    expect(controller.selectedScriptId, isNull);
    expect(find.text('Opening'), findsNothing);
    expect(
      find.text('No script chosen yet. Paste one or create a new one.'),
      findsOneWidget,
    );
  });

  testWidgets('the switch turns the teleprompter on and off', (tester) async {
    await openSheet(tester);
    final toggle = find.byKey(const Key('teleprompter-enabled'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.teleprompterEnabled, isTrue);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.teleprompterEnabled, isFalse);
  });

  testWidgets('quick paste opens with what is on the clipboard', (
    tester,
  ) async {
    mockClipboard(tester, 'Copied script');
    await openSheet(tester);
    await tester.tap(find.byKey(const Key('teleprompter-quick')));
    await tester.pumpAndSettle();
    expect(fieldText(tester), 'Copied script');

    await save(tester);
    expect(controller.quickScriptText, 'Copied script');
    expect(controller.selectedScriptId, '');
  });

  testWidgets('quick paste keeps the last text when the clipboard is empty', (
    tester,
  ) async {
    await controller.setQuickScript('Earlier');
    mockClipboard(tester, '  ');
    await openSheet(tester);
    await tester.tap(find.byKey(const Key('teleprompter-quick')));
    await tester.pumpAndSettle();
    expect(fieldText(tester), 'Earlier');
  });

  testWidgets('clear all empties the text without saving', (tester) async {
    mockClipboard(tester, 'Copied script');
    await openSheet(tester);
    await tester.tap(find.byKey(const Key('teleprompter-quick')));
    await tester.pumpAndSettle();

    final clear = find.byKey(const Key('script-clear'));
    expect(tester.widget<IconButton>(clear).onPressed, isNotNull);
    await tester.tap(clear);
    await tester.pump();
    expect(fieldText(tester), isEmpty);
    expect(tester.widget<IconButton>(clear).onPressed, isNull);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('script-save')))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('script-cancel')));
    await tester.pumpAndSettle();
    expect(controller.quickScriptText, isNull);
  });

  testWidgets('clear all also works on a saved script', (tester) async {
    final script = await controller.saveScript(name: 'Intro', text: 'Hello');
    await openSheet(tester);
    await tester.tap(find.byKey(Key('edit-script-${script.id}')));
    await tester.pumpAndSettle();
    expect(fieldText(tester), 'Hello');

    await tester.tap(find.byKey(const Key('script-clear')));
    await tester.pump();
    expect(fieldText(tester), isEmpty);
  });

  testWidgets('landscape with the keyboard up fits the editor', (tester) async {
    mockClipboard(tester, 'Line one\nLine two\nLine three');
    await openSheet(tester);
    // An iPhone turned sideways with the keyboard showing.
    tester.view.physicalSize = const Size(2556, 1179);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('teleprompter-quick')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no overflow');

    final screen = tester.getSize(find.byType(MaterialApp));
    final keyboardTop = screen.height - 200;
    final field = tester.getRect(find.byKey(const Key('script-text')));
    expect(field.bottom, lessThanOrEqualTo(keyboardTop));
    expect(field.height, greaterThan(80), reason: 'fills the strip left');
    expect(field.width, greaterThan(screen.width * 0.8), reason: 'full width');
    for (final key in ['script-save', 'script-cancel', 'script-clear']) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.bottom, lessThanOrEqualTo(keyboardTop), reason: key);
    }

    await save(tester);
    expect(controller.quickScriptText, 'Line one\nLine two\nLine three');
  });

  bool fieldFocused(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('script-text')),
          matching: find.byType(EditableText),
        ),
      )
      .focusNode
      .hasFocus;

  testWidgets('the keyboard coming up keeps the layout and the focus', (
    tester,
  ) async {
    final script = await controller.saveScript(name: 'Intro', text: 'Hello');
    await openSheet(tester);
    // iPhone 16 Pro Max sideways: 956 x 440 pt.
    tester.view.physicalSize = const Size(2868, 1320);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('edit-script-${script.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('script-text')));
    await tester.pump();
    expect(fieldFocused(tester), isTrue);
    final saveTop = tester.getRect(find.byKey(const Key('script-save'))).top;

    // The keyboard slides up over a few frames.
    for (final inset in [150.0, 400.0, 630.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pump(const Duration(milliseconds: 16));
      expect(fieldFocused(tester), isTrue, reason: 'inset $inset');
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(fieldFocused(tester), isTrue);
    expect(
      tester.getRect(find.byKey(const Key('script-save'))).top,
      saveTop,
      reason: 'same layout with and without the keyboard',
    );
  });

  testWidgets('rotating with the keyboard up keeps the focus and the text', (
    tester,
  ) async {
    final script = await controller.saveScript(name: 'Intro', text: 'Hello');
    await openSheet(tester);
    await tester.tap(find.byKey(Key('edit-script-${script.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('script-text')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 1140);
    await tester.pumpAndSettle();
    expect(fieldFocused(tester), isTrue);

    tester.view.physicalSize = const Size(2868, 1320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 630);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(fieldFocused(tester), isTrue);
    expect(fieldText(tester), 'Hello');
    // Compact layout: the actions moved up beside the title.
    expect(
      tester.getRect(find.byKey(const Key('script-save'))).bottom,
      lessThan(tester.getRect(find.byKey(const Key('script-text'))).top),
    );
  });
}
