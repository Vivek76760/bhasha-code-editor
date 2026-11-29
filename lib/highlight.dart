import 'package:flutter/material.dart';

import 'checker.dart' show Problem;
import 'commands.dart' show plain;
import 'extensions.dart';
import 'spoken.dart';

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
final RegExp _lua = _build(r'--[^\n]*', _quotes);
final RegExp _css = _build(r'/\*[\s\S]*?(?:\*/|$)', _quotes);
final RegExp _data = _build(r'(?!)', _quotes);
final RegExp _markup =
    RegExp(r'(?<comment><!--[\s\S]*?(?:-->|$))|(?<tag><[^<>]*>?)');
final RegExp _inTag = RegExp(
    r'''(?<string>"[^"]*"?|'[^']*'?)|(?<open></?[A-Za-z!][\w-]*|/?>)|(?<attribute>[A-Za-z_:][\w:.-]*)''');

// Keywords and common names of each language, for suggestions.
const Map<String, String> _suggested = {
  'js':
      'async await break case catch class const continue default delete else export extends finally for from function if import instanceof let new return static super switch this throw try typeof var while yield console log require module exports length push',
  'ts':
      'async await break case catch class const continue default else enum export extends finally for from function if implements import interface let new private protected public readonly return static switch this throw try type typeof var while console log string number boolean unknown never length push',
  'dart':
      'abstract async await break case catch class const continue default else enum extends final finally for if implements import late mixin new required return static super switch this throw try var void while with yield String int double bool List Map Set Future print override',
  'java':
      'abstract boolean break byte case catch char class continue default double else enum extends final finally float for if implements import instanceof int interface long new package private protected public return short static super switch this throw throws try var void while String System out println length',
  'c':
      'auto break case char const continue default do double else enum extern float for goto if include define int long return short signed sizeof static struct switch typedef union unsigned void volatile while printf scanf strlen malloc free NULL',
  'cpp':
      'auto bool break case catch char class const continue default delete double else enum float for if include int long namespace new private protected public return short sizeof static struct switch template this throw try typename using virtual void while std cout cin endl string vector nullptr',
  'cs':
      'abstract async await bool break case catch char class const continue default double else enum finally float for foreach if in int interface internal long namespace new override private protected public readonly return static string struct switch this throw try using var virtual void while Console WriteLine ReadLine Length',
  'kt':
      'as break catch class continue data do else finally for fun if import in interface is object override package private return super this throw try typealias val var when while println String Int listOf',
  'go':
      'break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var string int bool error nil fmt Println Printf len append make',
  'rs':
      'as async await break const continue crate else enum extern fn for if impl in let loop match mod move mut pub ref return self static struct super trait type unsafe use where while String Vec Option Result Some None println format',
  'rb':
      'alias and begin break case class def defined do else elsif end ensure for if in module next nil not or redo rescue retry return self super then undef unless until when while yield puts require attr_accessor each length',
  'php':
      'abstract array as break case catch class const continue default echo else elseif extends final finally fn for foreach function global if implements include interface namespace new private protected public require return static switch this throw trait try use while strlen count',
  'lua':
      'and break do else elseif end for function goto if in local nil not or repeat return then until while print ipairs pairs require table string insert',
};

// The words of a file's language, for suggestions. null if it is not code.
Set<String>? languageWords(String path) {
  if (isSpokenCode(path)) return wordsFor(path).keys.toSet();
  final end = path.toLowerCase().split('.').last;
  switch (end) {
    case 'py':
      return {..._pythonKeywords, ..._pythonBuiltins, ..._constants};
    case 'bpy':
      // The words of the installed language add-ons.
      return pythonWords().keys.toSet();
    case 'brs':
      return rustWords().keys.toSet();
    case 'js' || 'mjs' || 'cjs':
      return {..._words(_suggested['js']!), ..._constants};
    case 'ts' || 'mts' || 'cts':
      return {..._words(_suggested['ts']!), ..._constants};
    case 'h':
      return {..._words(_suggested['c']!), ..._constants};
    case 'cc' || 'cxx':
      return {..._words(_suggested['cpp']!), ..._constants};
    case 'dart' || 'java' || 'c' || 'cpp' || 'cs' || 'kt' || 'go' || 'rs' ||
          'rb' || 'php' || 'lua':
      return {..._words(_suggested[end]!), ..._constants};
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
          children: _tabbed(_marked(_underlined([TextSpan(text: text)]))));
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
    return TextSpan(
        style: style, children: _tabbed(_marked(_underlined(_spans))));
  }

  // A Tab is drawn only as wide as one space, so make it as wide as four.
  // The text itself is not changed.
  List<TextSpan> _tabbed(List<TextSpan> spans) {
    if (!text.contains('\t')) return spans;
    // Three more spaces of Consolas at size 14.
    const extra = 3 * 7.7;
    return _restyle(
        spans,
        [
          for (var at = text.indexOf('\t');
              at >= 0;
              at = text.indexOf('\t', at + 1))
            TextRange(start: at, end: at + 1),
        ],
        (style, _) => style.copyWith(letterSpacing: extra));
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
  final real = realEnding(path);
  final end = real ?? path.toLowerCase().split('.').last;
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
          'kt' || 'go':
      pattern = _cLike;
      keywords = _codeKeywords;
    case 'rs' || 'brs':
      pattern = _cLike;
      keywords = _words(_suggested['rs']!);
      if (end == 'brs') {
        spoken = {
          for (final entry in rustWords().entries)
            plain(entry.key): entry.value,
        };
      }
    case 'php' || 'rb' || 'lua':
      pattern = end == 'rb' ? _python : (end == 'lua' ? _lua : _cLike);
      keywords = _words(_suggested[end]!);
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

  if (real != null) {
    spoken = {
      for (final entry in wordsFor(path).entries) plain(entry.key): entry.value,
    };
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
      final meaning =
          spoken.isEmpty ? piece : spoken[plain(piece)] ?? piece;
      if (_constants.contains(meaning) || meaning == 'nil' ||
          meaning == 'nullptr' || meaning == 'NULL') {
        color = _constant;
      } else if (!yamlLike &&
          (keywords.contains(meaning) ||
              (real != null && meaning != piece))) {
        color = _keyword;
      } else if (builtins.contains(meaning) ||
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
