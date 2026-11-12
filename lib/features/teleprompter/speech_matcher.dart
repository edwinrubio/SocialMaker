import 'dart:math' as math;

import 'package:bg_camera/bg_camera.dart';

/// One word of the script: its comparable form and where it sits in the
/// original text.
class ScriptToken {
  const ScriptToken(this.word, this.start, this.end);

  /// Lowercase, without accents or punctuation.
  final String word;

  /// Char offsets of the word in the original text.
  final int start;
  final int end;
}

/// Follows a reader through a script from what the speech recognizer hears.
///
/// The pointer only moves forward (unless [seek] moves it): each newly heard
/// word is looked up among the next [window] script words and, when found,
/// the pointer jumps past it. Words that are not found (fillers, ad libs,
/// misrecognitions) are skipped. Words the recognizer rewrites after the fact
/// are ignored, which keeps the position stable.
class SpeechMatcher {
  /// [heardWords] of the current recognition session are taken as already
  /// looked at, e.g. when the script changes mid-session.
  SpeechMatcher(this.text, {this.window = 8, int heardWords = 0})
    : tokens = tokenize(text),
      _heard = heardWords;

  final String text;
  final List<ScriptToken> tokens;

  /// How many script words ahead a heard word may match.
  final int window;

  int _pointer = 0;

  /// Words of the current recognition session already looked at.
  int _heard;

  /// Index of the next script word to be read.
  int get pointer => _pointer;

  /// Char offset of the next word to read (what belongs at the reading
  /// line); the end of the text once everything was read, null for a script
  /// without words.
  int? get charIndex {
    if (tokens.isEmpty) return null;
    return _pointer < tokens.length ? tokens[_pointer].start : text.length;
  }

  /// Share of the script's words already read, 0 to 1.
  double get progress => tokens.isEmpty ? 0 : _pointer / tokens.length;

  /// Takes in what the recognizer heard so far; true when the pointer moved.
  ///
  /// The last word of an update is still being recognized ("to" may become
  /// "tomorrow"), so it is held back until a later update moves past it or
  /// repeats it unchanged, or a new session starts.
  bool feed(SpeechUpdate update) {
    final before = _pointer;
    if (update.reset) {
      _settleTail();
      _heard = 0;
    }
    final words = update.words;
    // A shorter list is a rewrite; carry on from its end.
    if (words.length < _heard) _heard = words.length;
    final last = words.length - 1;
    final settled = last >= 0 && last == _tailIndex && words[last] == _tail;
    final end = settled ? words.length : math.max(_heard, last);
    _consume(words, end);
    if (last >= 0) {
      _tail = words[last];
      _tailIndex = last;
    } else {
      _tail = null;
    }
    return _pointer != before;
  }

  /// The held-back last word of the previous update, and where it was.
  String? _tail;
  int _tailIndex = -1;

  /// Matches the words from the first not yet looked at up to [end].
  void _consume(List<String> words, int end) {
    for (var i = _heard; i < end; i++) {
      for (final word in _split(words[i])) {
        _match(word);
      }
    }
    if (end > _heard) _heard = end;
  }

  /// The session ended: its held-back last word is final.
  void _settleTail() {
    final tail = _tail;
    if (tail != null && _tailIndex >= _heard) {
      for (final word in _split(tail)) {
        _match(word);
      }
    }
    _tail = null;
  }

  /// Puts the pointer on the word at or after [charIndex], e.g. after the
  /// reader scrolled by hand. Words heard so far stay consumed.
  void seek(int charIndex) {
    var i = 0;
    while (i < tokens.length && tokens[i].end <= charIndex) {
      i++;
    }
    _pointer = i;
  }

  void _match(String word) {
    final end = math.min(_pointer + window, tokens.length);
    for (var j = _pointer; j < end; j++) {
      if (tokens[j].word != word) continue;
      // A short common word ("a", "the", "de") further ahead is more
      // likely a filler than a skipped stretch of the script.
      if (word.length <= 3 && j - _pointer > 2) return;
      _pointer = j + 1;
      return;
    }
  }

  static final _wordPattern = RegExp(r"[\p{L}\p{N}'’]+", unicode: true);

  /// The words of [text] with their offsets.
  static List<ScriptToken> tokenize(String text) => [
    for (final m in _wordPattern.allMatches(text))
      if (normalize(m[0]!) case final word when word.isNotEmpty)
        ScriptToken(word, m.start, m.end),
  ];

  static Iterable<String> _split(String heard) => _wordPattern
      .allMatches(heard)
      .map((m) => normalize(m[0]!))
      .where((w) => w.isNotEmpty);

  /// Lowercase, without diacritics, apostrophes or other punctuation.
  static String normalize(String word) {
    final out = StringBuffer();
    for (final rune in word.toLowerCase().runes) {
      final char = String.fromCharCode(rune);
      final plain = _diacritics[char] ?? char;
      if (plain == "'" || plain == '’') continue;
      out.write(plain);
    }
    return out.toString();
  }

  static const _diacritics = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', //
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', //
    'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', //
    'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', //
    'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', //
    'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y',
  };
}
