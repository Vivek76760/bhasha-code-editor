import 'package:flutter/material.dart';

import 'checker.dart' show Problem;
import 'commands.dart' show plain;
import 'extensions.dart';

// Colours code. Whole words only, so Indian letters stay joined.

const Color _keyword = Color(0xFFC586C0);
const Color _call = Color(0xFFDCDCAA);
const Color _string = Color(0xFFCE9178);
const Color _comment = Color(0xFF6A9955);
const Color _number = Color(0xFFB5CEA8);
const Color _constant = Color(0xFF569CD6);
const Color _name = Color(0xFF9CDCFE);

Set<String> _words(String list) => list.split(' ').toSet();

final Set<String> _pythonKeywords = _words(
    'and as assert async await break class continue def del elif else except '
    'finally for from global if import in is lambda nonlocal not or pass '
    'raise return try while with yield match case');
final Set<String> _pythonBuiltins = _words(
    'print input range len int float str bool list dict set tuple sum max min '
    'round abs sorted enumerate zip type open');
final Set<String> _codeKeywords = _words(
    'abstract as async await break case catch class const continue default do '
    'else enum export extends final finally for function if implements import '
    'in interface late let mixin new of override package private protected '
    'public required return static super switch this throw try typedef var '
    'void while with yield get set int double bool char float long');
final Set<String> _constants = _words('True False None true false null');

const String _word = r'(?<word>[\p{L}_$][\p{L}\p{M}\p{N}_$]*)';
const String _digits = r'(?<number>\d[\d_]*(?:\.\d+)?)';
const String _quotes = r'''"(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?''';

RegExp _build(String comment, String strings) => RegExp(
    '(?<comment>$comment)|(?<string>$strings)|$_word|$_digits',
    unicode: true);

final RegExp _python = _build(
    r'#[^\n]*',
    r'''"{3}[\s\S]*?(?:"{3}|$)|'{3}[\s\S]*?(?:'{3}|$)|''' + _quotes);
final RegExp _cLike = _build(r'//[^\n]*|/\*[\s\S]*?(?:\*/|$)',
    r'`(?:\\[\s\S]|[^`\\])*`?|' + _quotes);
final RegExp _css = _build(r'/\*[\s\S]*?(?:\*/|$)', _quotes);
final RegExp _data = _build(r'(?!)', _quotes);
final RegExp _markup =
    RegExp(r'(?<comment><!--[\s\S]*?(?:-->|$))|(?<tag><[^<>]*>?)');
final RegExp _inTag = RegExp(
    r'''(?<string>"[^"]*"?|'[^']*'?)|(?<open></?[A-Za-z!][\w-]*|/?>)|(?<attribute>[A-Za-z_:][\w:.-]*)''');

// The words of a file's language, for suggestions. null if it is not code.
Set<String>? languageWords(String path) {
  final end = path.toLowerCase().split('.').last;
  switch (end) {
    case 'py':
      return {..._pythonKeywords, ..._pythonBuiltins, ..._constants};
    case 'bpy':
      // The words of the installed language add-ons.
      return pythonWords().keys.toSet();
    case 'dart' || 'js' || 'ts' || 'java' || 'c' || 'h' || 'cpp' || 'cs' ||
          'kt' || 'go' || 'rs':
      return {..._codeKeywords, ..._constants};
    case 'html' || 'htm' || 'css' || 'json' || 'yaml' || 'yml' || 'ps1':
      return const {};
    default:
      return null;
  }
}

class CodeController extends TextEditingController {
  CodeController(String words, this.path)
      : super.fromValue(TextEditingValue(
          text: words,
          selection: const TextSelection.collapsed(offset: 0),
        ));

  // Bigger files stay white, to stay quick on old laptops.
  static const int most = 100 * 1024;

  String path;

  // Places found by the find bar, and the one it is on.
  List<TextRange> _marks = const [];
  int _at = 0;

  void setMarks(List<TextRange> marks, int at) {
    _marks = marks;
    _at = at;
    notifyListeners();
  }

  void clearMarks() => _marks = const [];

  // Errors found by the last check, and the text that was checked.
  List<Problem> _problems = const [];
  String? _checked;

  // Hidden while the text differs from what was checked.
  List<Problem> get problems => _checked == text ? _problems : const [];
  bool get isChecked => _checked == text;

  void setProblems(List<Problem> found, String words) {
    _problems = found;
    _checked = words;
    notifyListeners();
  }

  String? _doneText;
  String? _donePath;
  Object? _doneAddOns;
  List<TextSpan> _spans = const [];

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing = withComposing &&
        value.isComposingRangeValid &&
        !value.composing.isCollapsed;
    // While a letter is still being typed, keep Flutter's own underline.
    if (composing) {
      return super.buildTextSpan(
          context: context, style: style, withComposing: withComposing);
    }
    if (text.length > most) {
      return TextSpan(
          style: style,
          children: _marked(_underlined([TextSpan(text: text)])));
    }
    final addOns = installedAddOns.value;
    if (!identical(text, _doneText) ||
        path != _donePath ||
        !identical(addOns, _doneAddOns)) {
      _doneText = text;
      _donePath = path;
      _doneAddOns = addOns;
      _spans = colour(text, path);
    }
    return TextSpan(style: style, children: _marked(_underlined(_spans)));
  }

  // A red wavy line under each line that has an error.
  List<TextSpan> _underlined(List<TextSpan> spans) {
    final found = problems;
    if (found.isEmpty) return spans;
    final starts = [0];
    var at = text.indexOf('\n');
    while (at >= 0) {
      starts.add(at + 1);
      at = text.indexOf('\n', at + 1);
    }
    final ranges = <TextRange>[];
    var done = 0;
    for (final one in found) {
      var line = (one.line < starts.length ? one.line : starts.length) - 1;
      // An empty line has nothing to underline: use the one above.
      for (; line >= 0; line--) {
        final end = line + 1 < starts.length
            ? starts[line + 1] - 1
            : text.length;
        var start = starts[line];
        while (start < end && (text[start] == ' ' || text[start] == '\t')) {
          start++;
        }
        if (start >= end) continue;
        if (start >= done) {
          ranges.add(TextRange(start: start, end: end));
          done = end;
        }
        break;
      }
    }
    return _restyle(
        spans,
        ranges,
        (style, _) => style.copyWith(
              decoration: TextDecoration.underline,
              decorationStyle: TextDecorationStyle.wavy,
              decorationColor: Colors.redAccent,
              decorationThickness: 1.5,
            ));
  }

  // Puts a background behind the found places.
  List<TextSpan> _marked(List<TextSpan> spans) {
    if (_marks.isEmpty || _marks.last.end > text.length) return spans;
    return _restyle(
        spans,
        _marks,
        (style, index) => style.copyWith(
            backgroundColor: index == _at
                ? const Color(0xFF9E6A03)
                : const Color(0xFF4B4B18)));
  }

  // Changes the look of some places. The ranges are in order.
  List<TextSpan> _restyle(List<TextSpan> spans, List<TextRange> ranges,
      TextStyle Function(TextStyle style, int index) change) {
    if (ranges.isEmpty) return spans;
    final result = <TextSpan>[];
    var start = 0;
    var next = 0;
    for (final span in spans) {
      final words = span.text!;
      final end = start + words.length;
      var done = start;
      void add(int to, [int? index]) {
        if (to <= done) return;
        result.add(TextSpan(
          text: words.substring(done - start, to - start),
          style: index == null
              ? span.style
              : change(span.style ?? const TextStyle(), index),
        ));
        done = to;
      }

      while (next < ranges.length && ranges[next].start < end) {
        final range = ranges[next];
        add(range.start > done ? range.start : done);
        add(range.end < end ? range.end : end, next);
        if (range.end > end) break; // it goes on into the next piece
        next++;
      }
      add(end);
      start = end;
    }
    return result;
  }
}

TextSpan _paint(String words, [Color? color]) => TextSpan(
    text: words, style: color == null ? null : TextStyle(color: color));

List<TextSpan> colour(String text, String path) {
  final end = path.toLowerCase().split('.').last;
  if (end == 'html' || end == 'htm' || end == 'xml' || end == 'svg') {
    return _colourMarkup(text);
  }
  final RegExp pattern;
  var keywords = const <String>{};
  var builtins = const <String>{};
  var spoken = const <String, String>{};
  var yamlLike = false;
  switch (end) {
    case 'py' || 'bpy':
      pattern = _python;
      keywords = _pythonKeywords;
      builtins = _pythonBuiltins;
      if (end == 'bpy') {
        spoken = {
          for (final entry in pythonWords().entries)
            plain(entry.key): entry.value,
        };
      }
    case 'dart' || 'js' || 'ts' || 'java' || 'c' || 'h' || 'cpp' || 'cs' ||
          'kt' || 'go' || 'rs':
      pattern = _cLike;
      keywords = _codeKeywords;
    case 'css':
      pattern = _css;
    case 'json':
      pattern = _data;
    case 'yaml' || 'yml' || 'toml' || 'ps1' || 'sh':
      pattern = _python;
      yamlLike = true;
    default:
      return [_paint(text)];
  }

  final spans = <TextSpan>[];
  var done = 0;
  for (final found in pattern.allMatches(text)) {
    final piece = found[0]!;
    Color? color;
    if (found.namedGroup('comment') != null) {
      color = _comment;
    } else if (found.namedGroup('string') != null) {
      // In JSON, the name before a colon gets its own colour.
      var after = found.end;
      while (after < text.length && text[after] == ' ') {
        after++;
      }
      final key = end == 'json' && after < text.length && text[after] == ':';
      color = key ? _name : _string;
    } else if (found.namedGroup('number') != null) {
      color = _number;
    } else {
      // A Hindi or other word is coloured like the Python word it means.
      final real =
          spoken.isEmpty ? piece : spoken[plain(piece)] ?? piece;
      if (_constants.contains(real)) {
        color = _constant;
      } else if (!yamlLike && keywords.contains(real)) {
        color = _keyword;
      } else if (builtins.contains(real) ||
          (found.end < text.length && text[found.end] == '(')) {
        color = _call;
      }
    }
    if (color == null) continue;
    if (found.start > done) {
      spans.add(_paint(text.substring(done, found.start)));
    }
    spans.add(_paint(piece, color));
    done = found.end;
  }
  if (done < text.length) spans.add(_paint(text.substring(done)));
  return spans;
}

List<TextSpan> _colourMarkup(String text) {
  final spans = <TextSpan>[];
  var done = 0;
  for (final found in _markup.allMatches(text)) {
    if (found.start > done) {
      spans.add(_paint(text.substring(done, found.start)));
    }
    final piece = found[0]!;
    done = found.end;
    if (found.namedGroup('comment') != null) {
      spans.add(_paint(piece, _comment));
      continue;
    }
    var inside = 0;
    for (final part in _inTag.allMatches(piece)) {
      if (part.start > inside) {
        spans.add(_paint(piece.substring(inside, part.start)));
      }
      final color = part.namedGroup('string') != null
          ? _string
          : part.namedGroup('open') != null
              ? _constant
              : _name;
      spans.add(_paint(part[0]!, color));
      inside = part.end;
    }
    if (inside < piece.length) spans.add(_paint(piece.substring(inside)));
  }
  if (done < text.length) spans.add(_paint(text.substring(done)));
  return spans;
}
