import 'package:bg_camera/bg_camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/features/teleprompter/speech_matcher.dart';

void main() {
  SpeechUpdate heard(String words, {bool reset = false}) => SpeechUpdate(
    words: words.isEmpty ? const [] : words.split(' '),
    reset: reset,
  );

  /// Feeds [words] as the recognizer's settled guess: the update, then the
  /// same again (which lets the held-back last word count). True when the
  /// pointer moved.
  bool say(SpeechMatcher m, String words, {bool reset = false}) {
    final moved = m.feed(heard(words, reset: reset));
    return m.feed(heard(words)) || moved;
  }

  test('tokenizes with offsets, lowercase, without accents or punctuation', () {
    final tokens = SpeechMatcher.tokenize('¡Hola, Está bien! Don’t—stop.');
    expect(
      [for (final t in tokens) t.word],
      ['hola', 'esta', 'bien', 'dont', 'stop'],
    );
    expect(tokens[1].start, 7);
    expect(tokens[1].end, 11);
    expect(SpeechMatcher.normalize('Canción'), 'cancion');
    expect(SpeechMatcher.normalize('AÑO'), 'ano');
  });

  test('follows an exact reading word by word', () {
    const text = 'One two three four.';
    final m = SpeechMatcher(text);
    expect(m.charIndex, 0);
    expect(m.progress, 0);

    expect(say(m, 'one'), isTrue);
    expect(m.charIndex, text.indexOf('two'));
    say(m, 'one two three');
    expect(m.charIndex, text.indexOf('four'));
    expect(m.progress, 0.75);
    say(m, 'one two three four');
    expect(m.charIndex, text.length, reason: 'all read');
    expect(m.progress, 1);
  });

  test('skips fillers and words it cannot place', () {
    const text = 'The quick brown fox jumps.';
    final m = SpeechMatcher(text);
    expect(say(m, 'um so'), isFalse);
    expect(m.charIndex, 0);
    say(m, 'um so the quick uh brawn fox');
    // "brawn" is misheard and skipped; "fox" still lines up.
    expect(m.charIndex, text.indexOf('jumps'));
  });

  test('accents and case do not matter either way', () {
    const text = 'Está aquí, ¿verdad?';
    final m = SpeechMatcher(text);
    say(m, 'esta AQUI');
    expect(m.charIndex, text.indexOf('verdad'));
    final n = SpeechMatcher('esta aqui verdad');
    say(n, 'está aquí');
    expect(n.charIndex, 'esta aqui '.length);
  });

  test('a heard phrase in one update is split into words', () {
    const text = 'Good morning everyone.';
    final m = SpeechMatcher(text);
    const update = SpeechUpdate(words: ['Good morning,']);
    m
      ..feed(update)
      ..feed(update);
    expect(m.charIndex, text.indexOf('everyone'));
  });

  test('rewrites of earlier words are ignored', () {
    const text = 'alpha beta gamma delta';
    final m = SpeechMatcher(text);
    say(m, 'alpha beta');
    expect(m.pointer, 2);
    // The recognizer changes its mind about the first two words.
    say(m, 'alfa veta gamma');
    expect(m.pointer, 3);
    // A shorter list carries on from its end.
    say(m, 'alpha');
    say(m, 'alpha delta');
    expect(m.pointer, 4);
  });

  test('the last word waits until the recognizer moves past it', () {
    const text = 'see you tomorrow to talk';
    final m = SpeechMatcher(text);
    expect(m.feed(heard('see you')), isTrue);
    expect(m.pointer, 1, reason: '"you" may still change');
    // A partial "to" must not match the later "to" of the script...
    expect(m.feed(heard('see you to')), isTrue);
    expect(m.pointer, 2);
    // ...and its revision is what counts, once.
    expect(m.feed(heard('see you tomorrow')), isFalse);
    expect(m.feed(heard('see you tomorrow to')), isTrue);
    expect(m.pointer, 3);
    expect(m.charIndex, text.indexOf('to talk'));
  });

  test('a last word repeated unchanged counts', () {
    final m = SpeechMatcher('hello world');
    m.feed(heard('hello'));
    expect(m.pointer, 0);
    m.feed(heard('hello'));
    expect(m.pointer, 1);
    m.feed(heard('hello'));
    expect(m.pointer, 1, reason: 'not twice');
  });

  test('a new session settles the last word of the previous one', () {
    final m = SpeechMatcher('one two three');
    m.feed(heard('one two'));
    expect(m.pointer, 1);
    m.feed(heard('three', reset: true));
    expect(m.pointer, 2, reason: '"two" was final');
    m.feed(heard('three four'));
    expect(m.pointer, 3);
  });

  test('a new session starts counting heard words again', () {
    const text = 'red green blue yellow purple';
    final m = SpeechMatcher(text);
    say(m, 'red green');
    expect(m.pointer, 2);
    say(m, 'blue', reset: true);
    expect(m.pointer, 3);
    say(m, 'blue yellow');
    expect(m.pointer, 4);
  });

  test('repeated words match the nearest one ahead', () {
    const text = 'go team go team go win';
    final m = SpeechMatcher(text);
    say(m, 'go');
    expect(m.pointer, 1);
    say(m, 'go team go');
    expect(m.pointer, 3);
    say(m, 'go team go win');
    expect(m.pointer, 6);
  });

  test('only looks a few words ahead', () {
    final text = List.generate(20, (i) => 'word$i').join(' ');
    final m = SpeechMatcher(text);
    say(m, 'word12');
    expect(m.pointer, 0, reason: 'beyond the window');
    say(m, 'word12 word5');
    expect(m.pointer, 6);
  });

  test('a short word far ahead is taken for a filler', () {
    const text = 'once upon a time there was a dragon';
    final m = SpeechMatcher(text);
    say(m, 'was');
    expect(m.pointer, 0, reason: 'short word, five words ahead');
    say(m, 'was dragon');
    expect(m.pointer, 8, reason: 'a longer word may skip ahead');
  });

  test('seek moves to the word at a char', () {
    const text = 'one two three four';
    final m = SpeechMatcher(text);
    m.seek(text.indexOf('three') + 2);
    expect(m.charIndex, text.indexOf('three'));
    m.seek(text.indexOf('three') - 1);
    expect(m.charIndex, text.indexOf('three'), reason: 'the space before');
    m.seek(0);
    expect(m.pointer, 0);
    m.seek(text.length);
    expect(m.charIndex, text.length);
  });

  test('heardWords skips what was already heard', () {
    final m = SpeechMatcher('hello world', heardWords: 2);
    say(m, 'hello world');
    expect(m.pointer, 0);
    say(m, 'hello world hello');
    expect(m.pointer, 1);
  });

  test('an empty script has no position', () {
    final m = SpeechMatcher('  ¡! ');
    expect(m.tokens, isEmpty);
    expect(m.charIndex, isNull);
    expect(m.progress, 0);
    expect(say(m, 'anything'), isFalse);
  });
}
