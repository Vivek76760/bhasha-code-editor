import 'package:flutter/services.dart';

// When Enter is pressed, the new line starts as far in as the one above,
// and one step further after an opening bracket.
class IndentFormatter extends TextInputFormatter {
  IndentFormatter(this.path);

  final String Function() path;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final old = oldValue.selection;
    final now = newValue.selection;
    if (!old.isValid || !now.isValid || !now.isCollapsed) return newValue;
    final cursor = now.baseOffset;
    final text = newValue.text;
    // Only a single Enter, not pasted text.
    if (cursor != old.start + 1 ||
        text.length != oldValue.text.length - (old.end - old.start) + 1 ||
        text[cursor - 1] != '\n') {
      return newValue;
    }
    final begin = cursor < 2 ? 0 : text.lastIndexOf('\n', cursor - 2) + 1;
    final above = text.substring(begin, cursor - 1);
    final indent = RegExp(r'^[ \t]*').stringMatch(above)!;
    final end = path().toLowerCase().split('.').last;
    final trimmed = above.trimRight();
    final last = trimmed.isEmpty ? '' : trimmed[trimmed.length - 1];
    final opens = '{(['.contains(last) && last.isNotEmpty ||
        (last == ':' && const {'py', 'bpy', 'yaml', 'yml'}.contains(end));
    // The same step the file already uses.
    final step = RegExp(r'^\t', multiLine: true).hasMatch(text)
        ? '\t'
        : RegExp(r'^  [^ \s]', multiLine: true).hasMatch(text)
            ? '  '
            : RegExp(r'^    \S', multiLine: true).hasMatch(text) ||
                    const {'py', 'bpy', 'rs', 'brs', 'cs', 'java', 'kt'}
                        .contains(end)
                ? '    '
                : '  ';
    final inside = opens ? '$indent$step' : indent;
    // Enter between { and } puts the closing one on its own line.
    final closes = cursor < text.length && '})]'.contains(text[cursor]);
    final added = opens && closes ? '$inside\n$indent' : inside;
    if (added.isEmpty) return newValue;
    return TextEditingValue(
      text: text.replaceRange(cursor, cursor, added),
      selection: TextSelection.collapsed(offset: cursor + inside.length),
    );
  }
}
