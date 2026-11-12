import 'dart:convert';

/// A named text the teleprompter scrolls while the user records.
class Script {
  const Script({required this.id, required this.name, required this.text});

  final String id;
  final String name;
  final String text;

  Script copyWith({String? name, String? text}) =>
      Script(id: id, name: name ?? this.name, text: text ?? this.text);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'text': text};

  /// Null when [json] is not a script (wrong shape or missing fields).
  static Script? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final text = json['text'];
    if (id is! String || id.isEmpty || name is! String || text is! String) {
      return null;
    }
    return Script(id: id, name: name, text: text);
  }

  @override
  bool operator ==(Object other) =>
      other is Script &&
      other.id == id &&
      other.name == name &&
      other.text == text;

  @override
  int get hashCode => Object.hash(id, name, text);
}

/// A JSON array of [Script.toJson].
String encodeScripts(List<Script> scripts) =>
    jsonEncode([for (final script in scripts) script.toJson()]);

/// Reads [encodeScripts]; entries that are not scripts are skipped, and a
/// value that is not a JSON array gives an empty list, so a corrupt file
/// never blocks the app.
List<Script> decodeScripts(String? saved) {
  if (saved == null || saved.isEmpty) return const [];
  Object? json;
  try {
    json = jsonDecode(saved);
  } on FormatException {
    return const [];
  }
  if (json is! List) return const [];
  final seen = <String>{};
  return [
    for (final entry in json)
      if (Script.fromJson(entry) case final script?)
        if (seen.add(script.id)) script,
  ];
}
