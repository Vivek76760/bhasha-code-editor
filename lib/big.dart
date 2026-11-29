import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import 'theme.dart';

// Files over 1 MB. Only the lines on the screen are drawn, and one line is
// changed at a time, so an old laptop can manage them.

class BigFileView extends StatefulWidget {
  const BigFileView({
    super.key,
    required this.path,
    required this.focus,
    required this.onChanged,
  });

  static const int limit = 100 * 1024 * 1024;

  final String path;

  // Holds the keyboard, so that Ctrl+S reaches the editor.
  final FocusNode focus;

  // Tells the tab whether there are changes that are not saved.
  final void Function(bool changed) onChanged;

  @override
  State<BigFileView> createState() => BigFileViewState();
}

class BigFileViewState extends State<BigFileView> {
  static const double height = 20;
  static const int shownLetters = 1000;
  static const TextStyle style = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: ['Nirmala UI', 'Segoe UI'],
    fontSize: 14,
  );

  // A Windows line keeps its \r here, so saving changes nothing else.
  List<String>? lines;
  String? problem;
  bool bom = false;
  bool windows = false;
  bool changed = false;
  bool saving = false;
  int marked = -1;
  double width = 800;
  final ScrollController down = ScrollController();
  final ScrollController across = ScrollController();
  final TextEditingController wanted = TextEditingController();
  final TextEditingController number = TextEditingController();
  final FocusNode findBox = FocusNode();

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    findBox.dispose();
    down.dispose();
    across.dispose();
    wanted.dispose();
    number.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final bytes = await File(widget.path).readAsBytes();
      if (bytes.contains(0)) throw const FormatException();
      bom = bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF;
      final all = utf8.decode(bom ? bytes.sublist(3) : bytes).split('\n');
      var longest = 0;
      for (final line in all) {
        longest = max(longest, line.length);
      }
      if (!mounted) return;
      setState(() {
        lines = all;
        windows = all.first.endsWith('\r');
        width = min(longest, shownLetters) * 9.0 + 120;
      });
    } on FormatException {
      if (mounted) {
        setState(() => problem = 'This is not a UTF-8 text file.');
      }
    } on FileSystemException catch (e) {
      if (mounted) setState(() => problem = 'Could not open: ${e.message}');
    }
  }

  void message(String words) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(words)));
  }

  void touched() {
    setState(() => changed = true);
    widget.onChanged(true);
  }

  void focusFind() => findBox.requestFocus();

  // Reads the file again, when it was changed outside.
  Future<void> reload() async {
    if (!changed && !saving) await load();
  }

  // Shows a line, counting from 1.
  void showLine(int line) {
    final all = lines;
    if (all != null) show(line.clamp(1, all.length) - 1);
  }

  void show(int index) {
    setState(() => marked = index);
    if (!down.hasClients) return;
    down.jumpTo(
        (index * height - 100).clamp(0, down.position.maxScrollExtent));
    if (across.hasClients) across.jumpTo(0);
  }

  void findNext() {
    final all = lines;
    final word = wanted.text.toLowerCase();
    if (all == null || word.isEmpty) return;
    for (var step = 1; step <= all.length; step++) {
      final i = (marked + step) % all.length;
      if (all[i].toLowerCase().contains(word)) {
        show(i);
        return;
      }
    }
    message('Not found.');
  }

  void goToLine() {
    final all = lines;
    final asked = int.tryParse(number.text.trim());
    if (all == null || asked == null) return;
    show(asked.clamp(1, all.length) - 1);
  }

  Future<void> edit(int index) async {
    if (saving) return;
    final all = lines!;
    widget.focus.requestFocus();
    setState(() => marked = index);
    var line = all[index];
    final carriage = line.endsWith('\r');
    if (carriage) line = line.substring(0, line.length - 1);
    if (line.length > 20000) {
      message('This line is too long to change here.');
      return;
    }
    final box = TextEditingController(text: line);
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Line ${index + 1}'),
        content: SizedBox(
          width: 700,
          child: TextField(
              controller: box,
              autofocus: true,
              maxLines: 8,
              minLines: 1,
              style: style),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, 'delete'),
              child: const Text('Delete line')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, 'below'),
              child: const Text('Add line below')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, 'ok'),
              child: const Text('OK')),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    final end = carriage || windows ? '\r' : '';
    if (choice == 'delete') {
      if (all.length > 1) {
        all.removeAt(index);
      } else {
        all[0] = '';
      }
      touched();
      return;
    }
    final parts = box.text.replaceAll('\r', '').split('\n');
    final last = index == all.length - 1 && !carriage;
    final made = [
      for (var i = 0; i < parts.length; i++)
        last && i == parts.length - 1 ? parts[i] : '${parts[i]}$end',
    ];
    if (choice == 'ok' && box.text == line) return;
    all.replaceRange(index, index + 1, made);
    if (choice == 'below') {
      final at = index + made.length;
      if (last) all[at - 1] = '${all[at - 1]}$end';
      all.insert(at, last ? '' : end);
      touched();
      await edit(at);
      return;
    }
    touched();
  }

  // Returns false if the changes could not be saved.
  Future<bool> save() async {
    final all = lines;
    if (!changed) return true;
    if (all == null || saving) return false;
    setState(() => saving = true);
    // Written beside the file first, so a failure cannot damage it.
    final copy = File('${widget.path}.bhasha_tmp');
    try {
      final sink = copy.openWrite();
      if (bom) sink.add(const [0xEF, 0xBB, 0xBF]);
      for (var i = 0; i < all.length; i++) {
        sink.add(utf8.encode(i == 0 ? all[i] : '\n${all[i]}'));
        if (i % 20000 == 19999) await sink.flush();
      }
      await sink.close();
      await copy.rename(widget.path);
      changed = false;
      if (mounted) {
        widget.onChanged(false);
        message('Saved.');
      }
      return true;
    } on FileSystemException catch (e) {
      if (copy.existsSync()) copy.deleteSync();
      if (mounted) message('Could not save: ${e.message}');
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget box(TextEditingController controller, String hint, double size,
      VoidCallback enter, [FocusNode? focus]) {
    return SizedBox(
      width: size,
      child: TextField(
        controller: controller,
        focusNode: focus,
        // The cursor stays in the box: Enter again finds the next one.
        onEditingComplete: () {},
        onSubmitted: (_) => enter(),
        decoration: InputDecoration(isDense: true, hintText: hint),
      ),
    );
  }

  Widget row(int index) {
    var line = lines![index].replaceAll('\r', '').replaceAll('\t', '    ');
    if (line.length > shownLetters) {
      line = '${line.substring(0, shownLetters)} …';
    }
    return InkWell(
      onTap: () => edit(index),
      child: Container(
        color: index == marked ? const Color(0xFF4B4B18) : null,
        child: Row(
          children: [
            SizedBox(
              width: 80,
              child: Text('${index + 1}  ',
                  textAlign: TextAlign.right,
                  style: style.copyWith(color: Colors.white38)),
            ),
            Expanded(
              child: Text(line,
                  maxLines: 1, softWrap: false, style: style),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = lines;
    return Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      saving
                          ? 'Saving...'
                          : 'Big file: click a line to change it.',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: accent),
                    ),
                  ),
                  box(wanted, 'Find, then Enter', 180, findNext, findBox),
                  const SizedBox(width: 8),
                  box(number, 'Line number', 100, goToLine),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white24),
            Expanded(
              child: all == null
                  ? Center(child: Text(problem ?? 'Opening...'))
                  : LayoutBuilder(
                      builder: (_, room) => Scrollbar(
                        controller: down,
                        thumbVisibility: true,
                        notificationPredicate: (n) => n.depth == 1,
                        child: Scrollbar(
                        controller: across,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: across,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: max(width, room.maxWidth),
                            height: room.maxHeight,
                            child: ScrollConfiguration(
                              behavior: ScrollConfiguration.of(context)
                                  .copyWith(scrollbars: false),
                              child: ListView.builder(
                                controller: down,
                                itemExtent: height,
                                itemCount: all.length,
                                itemBuilder: (_, index) => row(index),
                              ),
                            ),
                          ),
                        ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
    );
  }
}
