import 'commands.dart' show plain;

// Rust written with words of Indian languages (.brs files).

bool isSpokenRust(String path) => path.toLowerCase().endsWith('.brs');

// Comments and quotes are found first, so nothing inside them changes.
final RegExp _piece = RegExp(
    r'(?<line>//[^\n]*)'
    r'|(?<block>/\*)'
    r'|(?<raw>[bc]?r(?<hash>#*)"[\s\S]*?(?:"\k<hash>|$))'
    r'|(?<text>"(?:\\[\s\S]|[^"\\])*(?:"|$))'
    r"|(?<letter>'(?:\\[^\n][^'\n]*|[^'\\\n])')"
    r'|(?<keep>r#[\p{L}\p{M}\p{N}_]+)'
    r'|(?<word>[\p{L}\p{N}_][\p{L}\p{M}\p{N}_‌‍]*)',
    unicode: true);

final RegExp _blockSign = RegExp(r'/\*|\*/');

// Joiners typed inside a word do not change its meaning.
String _key(String word) =>
    plain(word.replaceAll('\u200c', '').replaceAll('\u200d', ''));

// Changes only whole words, so every line keeps its number.
String translateRust(String source, Map<String, String> words) {
  final table = {
    for (final entry in words.entries) _key(entry.key): entry.value,
  };
  final result = StringBuffer();
  var copied = 0;
  var at = 0;
  while (at < source.length) {
    final next = _piece.allMatches(source, at).iterator;
    if (!next.moveNext()) break;
    final found = next.current;
    at = found.end;
    if (found.namedGroup('block') != null) {
      // Rust comments may be inside one another.
      var depth = 1;
      for (final sign in _blockSign.allMatches(source, found.end)) {
        depth += sign[0] == '/*' ? 1 : -1;
        at = sign.end;
        if (depth == 0) break;
      }
      if (depth != 0) at = source.length;
      continue;
    }
    final word = found.namedGroup('word');
    if (word == null) continue;
    var real = table[_key(word)];
    if (real == null) continue;
    // After a dot it is a name, except for await.
    var before = found.start - 1;
    while (before >= 0 && ' \t\r\n'.contains(source[before])) {
      before--;
    }
    final afterDot = before >= 0 &&
        source[before] == '.' &&
        (before == 0 || source[before - 1] != '.');
    if (afterDot && real != 'await') continue;
    // The list macro is vec!, with a small v.
    if (real == 'Vec' &&
        source.startsWith('!', found.end) &&
        !source.startsWith('!=', found.end)) {
      real = 'vec';
    }
    result
      ..write(source.substring(copied, found.start))
      ..write(real);
    copied = found.end;
  }
  result.write(source.substring(copied));
  return result.toString();
}
