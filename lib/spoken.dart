import 'dart:io';

import 'commands.dart' show plain;
import 'extensions.dart';

// Code written with words of Indian languages: .bjs, .bc, .bgo and so on.
// A copy with the usual words is made, and that copy is run or checked.
// Python (.bpy) and Rust (.brs) have their own ways.

const Map<String, String> spokenEndings = {
  'bjs': 'js',
  'bts': 'ts',
  'bdart': 'dart',
  'bjava': 'java',
  'bkt': 'kt',
  'bc': 'c',
  'bcpp': 'cpp',
  'bgo': 'go',
  'bcs': 'cs',
  'brb': 'rb',
  'bphp': 'php',
  'blua': 'lua',
};

// "meaning" or "meaning=word". A + stands for a space.
const String _cFamily = 'if elif=else+if else for while do switch case default '
    'break continue return True=true False=false and=&& or=|| not=!';
const String _classes = 'class new self=this super try except=catch finally '
    'raise=throw';

const Map<String, String> _meanings = {
  'js': '$_cFamily $_classes in def=function var let const None=null import '
      'export from as async await extends static yield typeof delete '
      'is=instanceof',
  'ts': '$_cFamily $_classes in def=function var let const None=null import '
      'export from as async await extends static yield typeof delete '
      'is=instanceof interface type enum implements abstract final=readonly '
      'override pub=public private protected mod=namespace void bool=boolean '
      'str=string int=number float=number double=number',
  'dart': '$_cFamily $_classes in var final const None=null static import '
      'export as async await yield extends implements abstract enum is void '
      'bool int float=double double str=String list=List map=Map print',
  'java': '$_cFamily $_classes in=: var final None=null static import '
      'crate=package interface extends implements pub=public private '
      'protected abstract enum void bool=boolean char int long float double '
      'str=String is=instanceof yield list=List map=Map',
  'kt': 'if elif=else+if else for in while do match=when break continue '
      'return True=true False=false and=&& or=|| not=! $_classes def=fun '
      'let=val var const None=null import crate=package as is interface '
      'abstract final override pub=public private protected enum type=typealias '
      'int=Int long=Long float=Float double=Double str=String bool=Boolean '
      'char=Char void=Unit list=List map=Map print=println',
  'c': '$_cFamily struct enum static const extern void int char long float '
      'double bool None=NULL import=include type=typedef sizeof print=printf',
  'cpp': '$_cFamily $_classes struct enum static const extern void int char '
      'long float double bool None=nullptr import=include type=typedef sizeof '
      'delete var=auto pub=public private protected mod=namespace '
      'str=string in=:',
  'go': 'if elif=else+if else for switch case default break continue return '
      'True=true False=false and=&& or=|| not=! def=func struct interface type '
      'const var import crate=package None=nil go defer chan select map range '
      'int float=float64 double=float64 str=string bool char=rune long=int64',
  'cs': '$_cFamily $_classes super=base foreach in struct interface enum var '
      'const static None=null import=using mod=namespace pub=public private '
      'protected abstract override final=sealed void bool char int long float '
      'double str=string is as async await yield list=List map=Dictionary',
  'rb': 'if elif=elsif else unless while until for in do def end class '
      'mod=module return break continue=next match=case case=when then '
      'True=true False=false None=nil self super try=begin except=rescue '
      'finally=ensure raise import=require and or not yield print=puts',
  'php': 'if elif=elseif else for foreach while do switch case default break '
      'continue return def=function class interface extends implements trait '
      'new True=true False=false None=null self super=parent try except=catch '
      'finally raise=throw import=require mod=namespace as pub=public private '
      'protected static const abstract final yield and=&& or=|| not=! '
      'print=echo',
  'lua': 'if elif=elseif else then end for in while do repeat until break '
      'return def=function local let=local True=true False=false None=nil and '
      'or not print',
};

Map<String, String> _table(String ending) => {
      for (final part in _meanings[ending]!.split(' '))
        part.split('=').first: part.split('=').last.replaceAll('+', ' '),
    };

// Every meaning an add-on may give words for.
final Set<String> allowedMeanings = {
  for (final ending in _meanings.keys) ..._table(ending).keys,
  // Not used by any language above yet.
  'with', 'pass', 'assert', 'input', 'len', 'sum', 'max', 'min', 'round',
  'mut', 'loop', 'impl', 'where', 'crate', 'Self', 'Some', 'Ok', 'Err', 'ref',
  'move', 'unsafe', 'dyn',
};

// The usual ending behind a spoken one, such as js for .bjs.
String? realEnding(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  return spokenEndings[path.substring(dot + 1).toLowerCase()];
}

bool isSpokenCode(String path) => realEnding(path) != null;

// Indian word -> the word of the file's own computer language.
Map<String, String> wordsFor(String path) {
  final ending = realEnding(path);
  if (ending == null) return const {};
  final table = _table(ending);
  return {
    for (final entry in codeWords().entries)
      if (table[entry.value] != null) entry.key: table[entry.value]!,
  };
}

String _key(String word) =>
    plain(word.replaceAll('‌', '').replaceAll('‍', ''));

// Comments and quotes of each language, so nothing inside them changes.
String _skipped(String ending) {
  const two = r'"(?:\\[\s\S]|[^"\\\n])*"?';
  const one = r"'(?:\\[\s\S]|[^'\\\n])*'?";
  const longTwo = r'"(?:\\[\s\S]|[^"\\])*"?';
  const longOne = r"'(?:\\[\s\S]|[^'\\])*'?";
  const line = r'//[^\n]*';
  const block = r'/\*[\s\S]*?(?:\*/|$)';
  const three = r'"""[\s\S]*?(?:"""|$)';
  const back = r'`(?:\\[\s\S]|[^`\\])*`?';
  // A pattern between slashes in JavaScript.
  const slashes = r'(?<=[=(,:;!&|?{}\[]\s*)/(?![/*])'
      r'(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n])+/';
  final parts = switch (ending) {
    'js' || 'ts' => [line, block, slashes, back, two, one],
    'dart' => [
        line,
        block,
        r'r"[^"\n]*"?',
        r"r'[^'\n]*'?",
        three,
        r"'''[\s\S]*?(?:'''|$)",
        two,
        one,
      ],
    'java' || 'kt' => [line, block, three, two, one],
    'cs' => [line, block, three, r'\$?@\$?"(?:""|[^"])*"?', two, one],
    'cpp' => [
        line,
        block,
        r'R"(?<end>[^\s()\\]{0,16})\([\s\S]*?(?:\)\k<end>"|$)',
        two,
        one,
      ],
    'go' => [line, block, r'`[^`]*`?', two, one],
    'rb' => [
        r'#[^\n]*',
        r'(?<![^\n])=begin[\s\S]*?(?:\n=end[^\n]*|$)',
        r'''<<[-~]?["']?(?<tag>[A-Z_]+)["']?[\s\S]*?\n[ \t]*\k<tag>''',
        longTwo,
        longOne,
      ],
    'php' => [
        // Text outside <?php ... ?> is a web page.
        r'\?>[\s\S]*?(?:<\?(?:php|=)?|$)',
        line,
        r'#[^\n]*',
        block,
        r'''<<<["']?(?<tag>\w+)["']?[\s\S]*?\n[ \t]*\k<tag>''',
        longTwo,
        longOne,
      ],
    'lua' => [
        r'--\[(?<a>=*)\[[\s\S]*?(?:\]\k<a>\]|$)',
        r'--[^\n]*',
        r'\[(?<b>=*)\[[\s\S]*?(?:\]\k<b>\]|$)',
        two,
        one,
      ],
    _ => [line, block, two, one],
  };
  return parts.join('|');
}

// These do not allow Indian letters in names, so names are rewritten.
const Set<String> _englishNames = {'go', 'dart', 'kt', 'lua'};
final RegExp _notEnglish = RegExp(r'[^\x00-\x7F]');
final RegExp _made = RegExp(r'bh_((?:[0-9a-f]{4})+)_z');
final RegExp _inText = RegExp(
    r'(?<!\\)\$(?:\{([^{}]*)\}|([\p{L}_][\p{L}\p{M}\p{N}_]*))',
    unicode: true);

String _safeName(String word) => 'bh_'
    '${word.codeUnits.map((u) => u.toRadixString(16).padLeft(4, '0')).join()}'
    '_z';

// Puts the person's own names back into what the tools write.
String ownNames(String text) => text.replaceAllMapped(_made, (found) {
      final hex = found[1]!;
      return String.fromCharCodes([
        for (var i = 0; i < hex.length; i += 4)
          int.parse(hex.substring(i, i + 4), radix: 16),
      ]);
    });

// Changes only whole words, so every line keeps its number.
String translateCode(
    String source, String ending, Map<String, String> words) {
  final table = {
    for (final entry in words.entries) _key(entry.key): entry.value,
  };
  final dollar =
      const {'js', 'ts', 'dart', 'java'}.contains(ending) ? r'$' : '';
  final pattern = RegExp(
      '${_skipped(ending)}|'
      '(?<word>[\\p{L}\\p{N}_$dollar]'
      '[\\p{L}\\p{M}\\p{N}_\\u200c\\u200d$dollar]*)',
      unicode: true);
  final result = StringBuffer();
  var copied = 0;
  var at = 0;
  if (ending == 'php') {
    final start = source.indexOf('<?');
    if (start > 0) at = start;
  }
  while (at < source.length) {
    final next = pattern.allMatches(source, at).iterator;
    if (!next.moveNext()) break;
    final found = next.current;
    at = found.end;
    final word = found.namedGroup('word');
    if (word == null) {
      // Dart and Kotlin read $name and ${...} inside their text.
      final piece = found[0]!;
      if ((ending == 'dart' || ending == 'kt') &&
          (piece.startsWith('"') || piece.startsWith("'"))) {
        final changed = piece.replaceAllMapped(_inText, (m) {
          final inside = m[1];
          if (inside != null) {
            return '\${${translateCode(inside, ending, words)}}';
          }
          final name = m[2]!;
          return _notEnglish.hasMatch(name) ? '\$${_safeName(name)}' : m[0]!;
        });
        result
          ..write(source.substring(copied, found.start))
          ..write(changed);
        copied = found.end;
      }
      continue;
    }
    var real = table[_key(word)];
    final own = _englishNames.contains(ending) && _notEnglish.hasMatch(word)
        ? _safeName(word)
        : null;
    if (real == null && own == null) continue;
    String charAt(int i) =>
        i >= 0 && i < source.length ? source[i] : '';
    var before = found.start - 1;
    while (before >= 0 && ' \t\r\n'.contains(source[before])) {
      before--;
    }
    // After a dot or an arrow it is a name. In PHP a dot only joins text.
    if (ending != 'php' &&
        charAt(before) == '.' &&
        charAt(before - 1) != '.') {
      real = null;
    }
    if (const {'c', 'cpp', 'php'}.contains(ending) &&
        charAt(before) == '>' &&
        charAt(before - 1) == '-') {
      real = null;
    }
    if (ending == 'php' && charAt(found.start - 1) == r'$') {
      // A variable keeps its name; only $this has a meaning.
      real = real == 'self' ? 'this' : null;
    }
    if (ending == 'rb') {
      final sign = charAt(found.start - 1);
      final after = charAt(found.end);
      final symbol = sign == ':' && charAt(found.start - 2) != ':';
      if (symbol || sign == '@' || sign == r'$') real = null;
      if (after == '?' || (after == '!' && charAt(found.end + 1) != '=')) {
        real = null;
      }
      if (after == ':' && charAt(found.end + 1) != ':') real = null;
    }
    // "import" is #include in C, and "using" elsewhere in C++.
    if (real == 'include' && charAt(before) != '#') {
      real = ending == 'cpp' ? 'using' : null;
    }
    final written = real ?? own;
    if (written == null) continue;
    result
      ..write(source.substring(copied, found.start))
      ..write(written);
    copied = found.end;
  }
  result.write(source.substring(copied));
  return result.toString();
}

// The name of the copy: calc.bjs becomes calc.js.
String realName(String name) =>
    '${name.substring(0, name.lastIndexOf('.') + 1)}${realEnding(name)}';

// Writes the copy to a temporary folder of its own and returns its path.
String writeCopy(String path) {
  final name = path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
  final slash = Platform.pathSeparator;
  final folder = Directory('${Directory.systemTemp.path}${slash}bhasha_words'
      '$slash${path.toLowerCase().hashCode.toRadixString(16)}')
    ..createSync(recursive: true);
  final copy = File('${folder.path}$slash${realName(name)}')
    ..writeAsStringSync(translateCode(
        File(path).readAsStringSync(), realEnding(path)!, wordsFor(path)));
  return copy.path;
}

// Shows the person's own file name in what the tools write.
Map<String, String> shownNames(String original, String copy) {
  String last(String path) =>
      path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
  return {
    copy: original,
    copy.replaceAll('\\', '/'): original,
    last(copy): last(original),
  };
}
