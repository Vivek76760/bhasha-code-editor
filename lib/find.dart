import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'highlight.dart';
import 'theme.dart';

// The find and replace bar above the text.
class FindBar extends StatefulWidget {
  const FindBar({
    super.key,
    required this.text,
    required this.focus,
    required this.onShow,
    required this.onClose,
  });

  final CodeController text;
  // The focus of the "find" box.
  final FocusNode focus;
  // Scrolls the text to this place.
  final void Function(int offset) onShow;
  final VoidCallback onClose;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  final TextEditingController find = TextEditingController();
  final TextEditingController replacement = TextEditingController();
  List<TextRange> found = [];
  int at = 0;
  String searched = '';

  @override
  void initState() {
    super.initState();
    // Selected words are searched for straight away.
    final selection = widget.text.selection;
    if (selection.isValid && !selection.isCollapsed) {
      final words = selection.textInside(widget.text.text);
      if (!words.contains('\n')) find.text = words;
    }
    widget.text.addListener(textChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.focus.requestFocus();
      find.selection =
          TextSelection(baseOffset: 0, extentOffset: find.text.length);
      search();
    });
  }

  @override
  void dispose() {
    widget.text.removeListener(textChanged);
    widget.text.clearMarks();
    find.dispose();
    replacement.dispose();
    super.dispose();
  }

  void textChanged() {
    if (!identical(widget.text.text, searched)) search(move: false);
  }

  // Finds every match. Capital and small letters are treated the same.
  void search({bool move = true, int? from}) {
    searched = widget.text.text;
    final words = find.text;
    final start = from ?? widget.text.selection.start;
    found = words.isEmpty
        ? []
        : [
            for (final match
                in RegExp(RegExp.escape(words), caseSensitive: false)
                    .allMatches(searched))
              TextRange(start: match.start, end: match.end),
          ];
    // Begin with the first match after the cursor.
    final next = found.indexWhere((range) => range.start >= start);
    at = next < 0 ? 0 : next;
    show(move: move);
  }

  void show({bool move = true}) {
    if (!mounted) return;
    widget.text.setMarks(found, at);
    if (move && found.isNotEmpty) {
      widget.text.selection = TextSelection(
          baseOffset: found[at].start, extentOffset: found[at].end);
      widget.onShow(found[at].start);
    }
    setState(() {});
  }

  void step(int by) {
    if (found.isEmpty) return;
    at = (at + by) % found.length;
    show();
  }

  void replaceOne() {
    if (found.isEmpty) return;
    final range = found[at];
    final words = replacement.text;
    final end = range.start + words.length;
    widget.text.value = TextEditingValue(
      text: widget.text.text.replaceRange(range.start, range.end, words),
      selection: TextSelection.collapsed(offset: end),
    );
    search(from: end);
  }

  void replaceAll() {
    if (found.isEmpty) return;
    final count = found.length;
    final words = replacement.text;
    final result = StringBuffer();
    var done = 0;
    for (final range in found) {
      result
        ..write(widget.text.text.substring(done, range.start))
        ..write(words);
      done = range.end;
    }
    result.write(widget.text.text.substring(done));
    widget.text.value = TextEditingValue(
      text: result.toString(),
      selection: const TextSelection.collapsed(offset: 0),
    );
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Replaced $count. Ctrl+Z undoes it.')));
  }

  void close() {
    widget.text.removeListener(textChanged);
    widget.text.clearMarks();
    widget.onClose();
  }

  Widget box(TextEditingController controller, String hint,
      {FocusNode? focus,
      ValueChanged<String>? onChanged,
      required VoidCallback onEnter}) {
    return SizedBox(
      height: 30,
      child: TextField(
        controller: controller,
        focusNode: focus,
        onChanged: onChanged,
        // Keeps the cursor in this box after Enter.
        onEditingComplete: onEnter,
        style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          enabledBorder: OutlineInputBorder(
              borderSide: BorderSide(color: accent.withAlpha(150))),
          focusedBorder: const OutlineInputBorder(
              borderSide: BorderSide(color: accent)),
        ),
      ),
    );
  }

  Widget button(String words, VoidCallback onPressed) {
    return TextButton(
      onPressed: found.isEmpty ? null : onPressed,
      child: Text(words, style: const TextStyle(fontSize: 12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = find.text.isEmpty
        ? ''
        : found.isEmpty
            ? 'Not found'
            : '${at + 1} of ${found.length}';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): close,
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: box(find, 'Find',
                      focus: widget.focus,
                      onChanged: (_) => search(),
                      onEnter: () => step(1)),
                ),
                SizedBox(
                  width: 90,
                  child: Center(
                    child: Text(count, style: const TextStyle(fontSize: 12)),
                  ),
                ),
                smallButton(
                    Icons.keyboard_arrow_up, 'Previous', () => step(-1)),
                smallButton(
                    Icons.keyboard_arrow_down, 'Next (Enter)', () => step(1)),
                smallButton(Icons.close, 'Close (Esc)', close),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: box(replacement, 'Replace with',
                      onEnter: replaceOne),
                ),
                button('Replace', replaceOne),
                button('Replace all', replaceAll),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
