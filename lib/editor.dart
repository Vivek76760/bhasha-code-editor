import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'checker.dart';
import 'debugger.dart' show debugLanguage;
import 'extensions.dart';
import 'find.dart';
import 'gutter.dart';
import 'highlight.dart';
import 'suggest.dart';
import 'theme.dart';

// Returns the last part of a Windows path.
String baseName(String path) =>
    path.split(RegExp(r'[\\/]')).lastWhere((part) => part.isNotEmpty,
        orElse: () => path);

// One open file. Each has its own text, undo history and cursor.
class OpenFile {
  OpenFile(this.path, this.savedText, this.windowsLines, this.hasBom)
      : text = CodeController(savedText, path);

  String path;
  String savedText;
  final bool windowsLines;
  final bool hasBom;
  final CodeController text;
  final UndoHistoryController history = UndoHistoryController();
  final FocusNode focus = FocusNode();
  final ScrollController scroll = ScrollController();
  // Looking for errors now.
  bool checking = false;
  // Why the last check could not be done.
  String? checkNote;

  bool get changed => text.text != savedText;

  void dispose() {
    text.dispose();
    history.dispose();
    focus.dispose();
    scroll.dispose();
  }
}

class CodeEditor extends StatefulWidget {
  const CodeEditor({
    super.key,
    required this.runState,
    required this.isRunning,
    required this.onRun,
    required this.onDebug,
    required this.onStop,
    required this.canRunOther,
    required this.breakpointsOf,
    required this.pausedLineOf,
    required this.onToggleBreakpoint,
  });

  // true if an add-on knows how to run this file.
  final bool Function(String path) canRunOther;

  // Red dots and the paused line shown beside the line numbers.
  final Set<int> Function(String path) breakpointsOf;
  final int? Function(String path) pausedLineOf;
  final void Function(String path, int line) onToggleBreakpoint;

  // Tells the buttons when a program starts or stops.
  final Listenable runState;
  final bool Function() isRunning;

  // The play, debug and stop buttons above the file.
  final VoidCallback onRun;
  final VoidCallback onDebug;
  final VoidCallback onStop;

  @override
  State<CodeEditor> createState() => CodeEditorState();
}

class CodeEditorState extends State<CodeEditor> {
  // Bigger files make a simple text box slow.
  static const int maxBytes = 300 * 1024;

  final List<OpenFile> files = [];
  int current = 0;
  late final AppLifecycleListener lifecycle;
  bool finding = false;
  final FocusNode findFocus = FocusNode();

  // The file on screen, or null when no file is open.
  OpenFile? get file => files.isEmpty ? null : files[current];
  String? get path => file?.path;
  bool get changed => file?.changed ?? false;
  bool get anyChanged => files.any((one) => one.changed);

  int indexOfPath(String wanted) => files.indexWhere(
      (one) => one.path.toLowerCase() == wanted.toLowerCase());

  // The line number where the cursor is, starting at 1.
  int get currentLine {
    final doc = file;
    if (doc == null) return 1;
    final offset = doc.text.selection.baseOffset;
    if (offset < 0) return 1;
    return '\n'.allMatches(doc.text.text.substring(0, offset)).length + 1;
  }

  String lineText(int line) {
    final lines = (file?.text.text ?? '').split('\n');
    return line >= 1 && line <= lines.length ? lines[line - 1].trim() : '';
  }

  // Moves the cursor to a line and scrolls it into view.
  Future<void> goToLine(int line) async {
    await WidgetsBinding.instance.endOfFrame;
    final doc = file;
    if (!mounted || doc == null) return;
    final lines = doc.text.text.split('\n');
    var offset = 0;
    for (var i = 0; i < line - 1 && i < lines.length - 1; i++) {
      offset += lines[i].length + 1;
    }
    doc.focus.requestFocus();
    doc.text.selection = TextSelection.collapsed(offset: offset);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !files.contains(doc)) return;
    doc.focus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.bringIntoView(TextPosition(offset: offset));
  }

  @override
  void initState() {
    super.initState();
    // Ask before closing the app with unsaved changes.
    lifecycle = AppLifecycleListener(
      onExitRequested: () async => await confirmLeaveAll()
          ? AppExitResponse.exit
          : AppExitResponse.cancel,
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    findFocus.dispose();
    for (final one in files) {
      one.dispose();
    }
    super.dispose();
  }

  // Puts the cursor in the file on screen, after it has been drawn.
  void focusCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) file?.focus.requestFocus();
    });
  }

  bool hasUnsaved(String wanted) {
    final index = indexOfPath(wanted);
    return index >= 0 && files[index].changed;
  }

  // A file was changed on disk: show the new text in its tab.
  void reloaded(String wanted, String raw) {
    final index = indexOfPath(wanted);
    if (index < 0 || !mounted) return;
    final doc = files[index];
    final words = raw.replaceAll('\r\n', '\n');
    setState(() {
      doc.savedText = words;
      doc.text.value = TextEditingValue(
        text: words,
        selection: const TextSelection.collapsed(offset: 0),
      );
    });
    queueCheck(doc);
  }

  // Files waiting to be checked for errors. One is checked at a time.
  final List<OpenFile> waiting = [];
  bool checkBusy = false;

  void queueCheck(OpenFile doc) {
    if (!canCheck(doc.path)) return;
    waiting.remove(doc);
    waiting.add(doc);
    runChecks();
  }

  Future<void> runChecks() async {
    if (checkBusy) return;
    checkBusy = true;
    while (mounted && waiting.isNotEmpty) {
      final doc = waiting.removeLast();
      if (!files.contains(doc)) continue;
      final words = doc.savedText;
      final path = doc.path;
      setState(() => doc.checking = true);
      final result = await checkFile(path);
      if (!mounted || !files.contains(doc)) continue;
      setState(() {
        doc.checking = false;
        // Saved again meanwhile: the next check will answer.
        if (doc.savedText == words && doc.path == path) {
          doc.checkNote = result.note;
          doc.text.setProblems(result.problems, words);
        }
      });
    }
    checkBusy = false;
  }

  Widget checkLine(String words, Color color, [VoidCallback? onTap]) {
    return InkWell(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Text(
          words,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: color),
        ),
      ),
    );
  }

  // The errors of the file on screen, under its text.
  Widget problemBar(OpenFile doc) {
    return ValueListenableBuilder<TextEditingValue>(
      key: ObjectKey(doc),
      valueListenable: doc.text,
      builder: (context, _, __) {
        if (!canCheck(doc.path)) return const SizedBox.shrink();
        if (doc.checking) {
          return checkLine('Checking for errors...', Colors.white54);
        }
        if (!doc.text.isChecked) {
          return checkLine('Press Ctrl+S to check for errors', Colors.white38);
        }
        final note = doc.checkNote;
        if (note != null) return checkLine(note, Colors.amber);
        final found = doc.text.problems;
        if (found.isEmpty) {
          return checkLine('No errors found', Colors.greenAccent);
        }
        return Column(
          children: [
            for (final one in found.take(3))
              checkLine('✖ Line ${one.line}: ${one.message}', Colors.redAccent,
                  () => goToLine(one.line)),
            if (found.length > 3)
              checkLine('and ${found.length - 3} more', Colors.redAccent),
          ],
        );
      },
    );
  }

  // After a pull: shows the new text of open files that have no changes.
  Future<void> reloadFromDisk() async {
    for (final doc in [...files]) {
      if (doc.changed) continue;
      try {
        final raw = utf8.decode(await File(doc.path).readAsBytes());
        if (!mounted || !files.contains(doc) || doc.changed) continue;
        if (raw.replaceAll('\r\n', '\n') != doc.savedText) {
          reloaded(doc.path, raw);
        }
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
  }

  // Replaces the matches on one line. Returns false if there are none.
  Future<bool> replaceInLine(
      String wanted, int line, RegExp pattern, String words) async {
    await openFile(wanted);
    // Give a newly opened file a frame, so undo knows its first text.
    await WidgetsBinding.instance.endOfFrame;
    final index = indexOfPath(wanted);
    if (!mounted || index < 0) return false;
    final doc = files[index];
    final lines = doc.text.text.split('\n');
    if (line < 1 || line > lines.length) return false;
    final before = lines[line - 1];
    if (!pattern.hasMatch(before)) return false;
    lines[line - 1] = before.replaceAll(pattern, words);
    var offset = 0;
    for (var i = 0; i < line - 1; i++) {
      offset += lines[i].length + 1;
    }
    setState(() {
      doc.text.value = TextEditingValue(
        text: lines.join('\n'),
        selection: TextSelection.collapsed(offset: offset),
      );
    });
    return true;
  }

  // Opens the find and replace bar, or goes back to its find box.
  void openFind() {
    if (file == null) return;
    if (finding) {
      findFocus.requestFocus();
    } else {
      setState(() => finding = true);
    }
  }

  void closeFind() {
    setState(() => finding = false);
    focusCurrent();
  }

  // Scrolls a file to a place in its text.
  void reveal(OpenFile doc, int offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !files.contains(doc)) return;
      doc.focus.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.bringIntoView(TextPosition(offset: offset));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void selectTab(int index) {
    setState(() => current = index);
    focusCurrent();
  }

  void message(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(words)));
  }

  // Returns true if it is safe to close this file.
  Future<bool> confirmLeave(OpenFile doc) async {
    if (!doc.changed) return true;
    // Show the file the question is about.
    setState(() => current = files.indexOf(doc));
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Save changes to ${baseName(doc.path)}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, 'discard'),
              child: const Text("Don't save")),
          TextButton(
              onPressed: () => Navigator.pop(dialog, 'save'),
              child: const Text('Save')),
        ],
      ),
    );
    if (choice == 'save') return write(doc);
    return choice == 'discard';
  }

  Future<bool> confirmLeaveAll() async {
    for (final doc in [...files]) {
      if (!await confirmLeave(doc)) return false;
    }
    return true;
  }

  // Opens a file in its own tab, or shows the tab it already has.
  Future<void> openFile(String newPath) async {
    var index = indexOfPath(newPath);
    if (index >= 0) {
      selectTab(index);
      return;
    }
    try {
      final source = File(newPath);
      if (await source.length() > maxBytes) {
        message('This file is too big for this version (over 300 KB).');
        return;
      }
      final bytes = await source.readAsBytes();
      if (bytes.contains(0)) {
        message('This is not a text file.');
        return;
      }
      // utf8.decode fails on other encodings, so they are never damaged.
      final raw = utf8.decode(bytes);
      if (!mounted) return;
      // It may have been opened while this one was being read.
      index = indexOfPath(newPath);
      if (index < 0) {
        files.add(OpenFile(
          newPath,
          raw.replaceAll('\r\n', '\n'),
          raw.contains('\r\n'),
          bytes.length >= 3 &&
              bytes[0] == 0xEF &&
              bytes[1] == 0xBB &&
              bytes[2] == 0xBF,
        ));
        index = files.length - 1;
      }
      selectTab(index);
      final doc = files[index];
      if (!slowCheck(doc.path) && !doc.text.isChecked && !doc.changed) {
        queueCheck(doc);
      }
    } on FormatException {
      message('This file is not UTF-8 text, so it was not opened.');
    } on FileSystemException catch (e) {
      message('Could not open: ${e.message}');
    }
  }

  Future<bool> write(OpenFile doc, {bool check = true}) async {
    final words = doc.text.text;
    final output =
        doc.windowsLines ? words.replaceAll('\n', '\r\n') : words;
    try {
      await File(doc.path).writeAsBytes(
        [if (doc.hasBom) ...[0xEF, 0xBB, 0xBF], ...utf8.encode(output)],
        flush: true,
      );
      if (mounted) {
        setState(() => doc.savedText = words);
        if (check) queueCheck(doc);
      }
      return true;
    } on FileSystemException catch (e) {
      message('Could not save: ${e.message}');
      return false;
    }
  }

  // Saves the file on screen. Running a program saves without a check,
  // so the old laptop does one heavy thing at a time.
  Future<bool> save({bool check = true}) async {
    final doc = file;
    return doc == null ? true : write(doc, check: check);
  }

  // ---- Actions used by the File and Edit menus ----

  // Closes one tab. Without a file given, closes the one on screen.
  Future<void> closeFile([OpenFile? which]) async {
    final doc = which ?? file;
    if (doc == null || !await confirmLeave(doc)) return;
    if (!mounted || !files.contains(doc)) return;
    final shown = file;
    setState(() {
      final index = files.indexOf(doc);
      files.removeAt(index);
      if (files.isEmpty) finding = false;
      if (shown != doc && shown != null) {
        current = files.indexOf(shown);
      } else if (current >= files.length) {
        current = files.isEmpty ? 0 : files.length - 1;
      }
    });
    // Free it after it has left the screen.
    WidgetsBinding.instance.addPostFrameCallback((_) => doc.dispose());
    focusCurrent();
  }

  // Writes the current text to a new file. Never replaces an existing one.
  Future<bool> saveAs(String newPath) async {
    final doc = file;
    if (doc == null) return false;
    try {
      if (await File(newPath).exists()) {
        message('A file with this name already exists.');
        return false;
      }
    } on FileSystemException catch (e) {
      message('Could not save: ${e.message}');
      return false;
    }
    final oldPath = doc.path;
    doc.path = newPath;
    final ok = await write(doc, check: false);
    if (!ok) doc.path = oldPath;
    // The colours follow the new file ending.
    doc.text.path = doc.path;
    if (ok) queueCheck(doc);
    if (mounted) setState(() {});
    return ok;
  }

  // Puts the cursor back in the editor without changing the selection.
  void keepSelection(OpenFile doc, TextSelection selection) {
    doc.focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          files.contains(doc) &&
          selection.isValid &&
          selection.end <= doc.text.text.length) {
        doc.text.selection = selection;
      }
    });
  }

  void undo() {
    final doc = file;
    if (doc == null) return;
    doc.history.undo();
    setState(() {});
    doc.focus.requestFocus();
  }

  void redo() {
    final doc = file;
    if (doc == null) return;
    doc.history.redo();
    setState(() {});
    doc.focus.requestFocus();
  }

  Future<void> copy({bool cut = false}) async {
    final doc = file;
    if (doc == null) return;
    final selection = doc.text.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    await Clipboard.setData(
        ClipboardData(text: selection.textInside(doc.text.text)));
    if (!mounted || !files.contains(doc)) return;
    if (cut) {
      replaceSelection(doc, '', selection);
    } else {
      keepSelection(doc, selection);
    }
  }

  Future<void> paste() async {
    final doc = file;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final words = data?.text;
    if (!mounted || doc == null || !files.contains(doc) || words == null) {
      return;
    }
    if (!doc.text.selection.isValid) return;
    replaceSelection(
        doc, words.replaceAll('\r\n', '\n'), doc.text.selection);
  }

  void replaceSelection(
      OpenFile doc, String words, TextSelection selection) {
    final cursor = TextSelection.collapsed(
        offset: selection.start + words.length);
    doc.text.value = TextEditingValue(
      text: doc.text.text
          .replaceRange(selection.start, selection.end, words),
      selection: cursor,
    );
    setState(() {});
    keepSelection(doc, cursor);
  }

  // Puts text at the cursor. Returns false if no file is open.
  bool insert(String words) {
    final doc = file;
    if (doc == null) return false;
    final end = TextSelection.collapsed(offset: doc.text.text.length);
    replaceSelection(doc, words,
        doc.text.selection.isValid ? doc.text.selection : end);
    return true;
  }

  void selectAll() {
    final doc = file;
    if (doc == null) return;
    keepSelection(doc,
        TextSelection(baseOffset: 0, extentOffset: doc.text.text.length));
  }

  // Finishes the word being typed with a suggested one.
  void accept(OpenFile doc, String word) {
    final found = suggest(doc.text);
    if (found.words.isEmpty) return;
    replaceSelection(
        doc,
        word,
        TextSelection(
            baseOffset: found.start,
            extentOffset: doc.text.selection.start));
  }

  // Tab takes the first suggestion; with none, it adds spaces.
  void tabKey() {
    final doc = file;
    if (doc == null) return;
    final found = suggest(doc.text);
    if (found.words.isEmpty) {
      insertSpaces();
    } else {
      accept(doc, found.words.first);
    }
  }

  // The Tab key adds spaces instead of jumping away.
  void insertSpaces() {
    final doc = file;
    if (doc == null || !doc.text.selection.isValid) return;
    final selection = doc.text.selection;
    doc.text.value = TextEditingValue(
      text: doc.text.text.replaceRange(selection.start, selection.end, '  '),
      selection: TextSelection.collapsed(offset: selection.start + 2),
    );
    setState(() {});
  }

  Widget runButton(
      IconData icon, Color color, String tip, VoidCallback? onPressed) {
    return IconButton(
      icon: Icon(icon, size: 22),
      color: color,
      disabledColor: Colors.white24,
      tooltip: tip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    );
  }

  Widget runButtons() {
    final lower = path?.toLowerCase() ?? '';
    // Some languages can run and debug. Add-ons can run other files.
    final debuggable = debugLanguage(lower) != null;
    final canRun = debuggable || widget.canRunOther(lower);
    final running = widget.isRunning();
    if (!canRun && !running) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        runButton(Icons.play_arrow, Colors.greenAccent, 'Run (Ctrl+F5)',
            running ? null : widget.onRun),
        if (debuggable)
          runButton(Icons.bug_report_outlined, Colors.white, 'Debug (F5)',
              widget.onDebug),
        runButton(Icons.stop, Colors.redAccent, 'Stop (Shift+F5)',
            running ? widget.onStop : null),
        const SizedBox(width: 12),
      ],
    );
  }

  Widget fileTab(int index) {
    final doc = files[index];
    final active = index == current;
    return Tooltip(
      message: doc.path,
      waitDuration: const Duration(milliseconds: 700),
      child: InkWell(
        onTap: () => selectTab(index),
        child: Container(
          padding: const EdgeInsets.only(left: 12, right: 2),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                  color: active ? accent : Colors.transparent, width: 2),
              right: const BorderSide(color: Colors.white12),
            ),
          ),
          child: Row(
            children: [
              Text(
                '${baseName(doc.path)}${doc.changed ? '  ●' : ''}',
                style: TextStyle(
                    fontSize: 13,
                    color: active ? Colors.white : Colors.white54),
              ),
              const SizedBox(width: 4),
              smallButton(Icons.close, 'Close (Ctrl+W)', () {
                closeFile(doc);
              }),
            ],
          ),
        ),
      ),
    );
  }

  // One file: line numbers and text. Hidden ones keep their undo history.
  Widget textBox(int index) {
    final doc = files[index];
    final hidden = index != current;
    final debuggable = debugLanguage(doc.path) != null;
    return Offstage(
      key: ObjectKey(doc),
      offstage: hidden,
      child: ExcludeFocus(
        excluding: hidden,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LineGutter(
              text: doc.text,
              scroll: doc.scroll,
              focus: doc.focus,
              changes: widget.runState,
              breakpoints: () => widget.breakpointsOf(doc.path),
              pausedLine: () => widget.pausedLineOf(doc.path),
              onToggle: debuggable
                  ? (line) => widget.onToggleBreakpoint(doc.path, line)
                  : null,
            ),
            Expanded(
              child: TextField(
                controller: doc.text,
                undoController: doc.history,
                focusNode: doc.focus,
                scrollController: doc.scroll,
                expands: true,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                style:
                    const TextStyle(fontFamily: 'Consolas', fontSize: 14),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.fromLTRB(8, 12, 12, 12),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final doc = file;
    if (doc == null) {
      return const Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Bha षा',
                  style: TextStyle(fontSize: 64, color: Colors.white24)),
              Text('Click a file on the left to open it',
                  style: TextStyle(color: Colors.white54)),
            ],
          ),
        ),
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          save();
        },
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () {
          closeFile();
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            openFind,
        const SingleActivator(LogicalKeyboardKey.keyH, control: true):
            openFind,
        // Tab adds spaces only while typing in the file.
        if (!finding)
          const SingleActivator(LogicalKeyboardKey.tab): tabKey,
      },
      child: Column(
        children: [
          SizedBox(
            height: 34,
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (var i = 0; i < files.length; i++) fileTab(i),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                // Rebuilt when a program starts or stops.
                AnimatedBuilder(
                  animation:
                      Listenable.merge([widget.runState, installedAddOns]),
                  builder: (_, __) => runButtons(),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  key: ObjectKey(doc),
                  valueListenable: doc.text,
                  builder: (_, __, ___) => Text('Ln $currentLine',
                      style: const TextStyle(color: Colors.white54)),
                ),
                const SizedBox(width: 8),
                smallButton(Icons.save_outlined, 'Save (Ctrl+S)', () {
                  save();
                }),
                const SizedBox(width: 6),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white24),
          if (finding)
            FindBar(
              key: ObjectKey(doc),
              text: doc.text,
              focus: findFocus,
              onShow: (offset) => reveal(doc, offset),
              onClose: closeFind,
            ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (var i = 0; i < files.length; i++) textBox(i),
              ],
            ),
          ),
          problemBar(doc),
          SuggestBar(
            code: doc.text,
            onPick: (word) => accept(doc, word),
          ),
        ],
      ),
    );
  }
}
