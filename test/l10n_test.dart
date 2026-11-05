import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/l10n/app_localizations.dart';

Map<String, dynamic> _arb(String locale) =>
    jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync())
        as Map<String, dynamic>;

/// Message keys, without metadata.
Set<String> _keys(Map<String, dynamic> arb) =>
    arb.keys.where((k) => !k.startsWith('@')).toSet();

/// `{name}` and `{name, plural, ...}` placeholders used by a message.
Set<String> _placeholders(String message) =>
    RegExp(r'\{(\w+)[,}]').allMatches(message).map((m) => m[1]!).toSet();

void main() {
  final english = _arb('en');

  for (final locale in ['es', 'pt']) {
    test('$locale has every message, with the same placeholders', () {
      final other = _arb(locale);
      expect(_keys(other), _keys(english));
      for (final key in _keys(english)) {
        expect(
          _placeholders(other[key] as String),
          _placeholders(english[key] as String),
          reason: key,
        );
      }
    });
  }

  Future<AppLocalizations> lookup(WidgetTester tester, Locale locale) async {
    late AppLocalizations l;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            l = AppLocalizations.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    return l;
  }

  testWidgets('follows the phone, English otherwise', (tester) async {
    expect((await lookup(tester, const Locale('es', 'CO'))).cancel, 'Cancelar');
    expect(
      (await lookup(tester, const Locale('pt', 'BR'))).retry,
      'Tentar de novo',
    );
    expect((await lookup(tester, const Locale('en', 'US'))).cancel, 'Cancel');
    expect((await lookup(tester, const Locale('fr'))).cancel, 'Cancel');
  });

  testWidgets('plurals pick the right form', (tester) async {
    final es = await lookup(tester, const Locale('es'));
    expect(es.deleteAllBody(1), startsWith('Se borrará el fragmento'));
    expect(es.deleteAllBody(3), startsWith('Se borrarán los 3 fragmentos'));
    final pt = await lookup(tester, const Locale('pt'));
    expect(pt.changeSettingsBody(2), contains('2 trechos serão apagados'));
  });
}
