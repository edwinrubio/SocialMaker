import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/teleprompter/script.dart';

void main() {
  test('scripts survive a round trip', () {
    const scripts = [
      Script(id: '1', name: 'Intro', text: 'Hi!\nWelcome "back".'),
      Script(id: '2', name: '', text: 'ñ — 🎬'),
    ];
    expect(decodeScripts(encodeScripts(scripts)), scripts);
  });

  test('nothing saved, or garbage, gives no scripts', () {
    expect(decodeScripts(null), isEmpty);
    expect(decodeScripts(''), isEmpty);
    expect(decodeScripts('not json'), isEmpty);
    expect(decodeScripts('{"id":"1"}'), isEmpty);
    expect(decodeScripts('42'), isEmpty);
  });

  test('entries that are not scripts are skipped, the rest kept', () {
    final scripts = decodeScripts(
      '[{"id":"1","name":"A","text":"a"},'
      '{"id":"2","name":"B"},'
      '{"id":"","name":"C","text":"c"},'
      '{"id":3,"name":"D","text":"d"},'
      '"text",null,'
      '{"id":"1","name":"dup","text":"x"},'
      '{"id":"4","name":"E","text":"e","extra":true}]',
    );
    expect(scripts, const [
      Script(id: '1', name: 'A', text: 'a'),
      Script(id: '4', name: 'E', text: 'e'),
    ]);
  });
}
