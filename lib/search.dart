import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'editor.dart';
import 'theme.dart';

class _Hit {
  const _Hit(this.line, this.text);

  final int line;
  final String text;
}

// Folders made by tools, which are not worth searching.
const Set<String> _skipFolders = {
  '.git', '.dart_tool', '.gradle', '.idea', '.vs', '__pycache__', 'build',
  'node_modules', 'venv', '.venv', 'system volume information',
};

// The Search side panel: looks for words in all files of a folder.
class SearchView extends StatefulWidget {
  const SearchView({
    super.key,
    required this.folder,
    required this.focus,
    required this.onOpen,
    required this.editor,
  });

  // Used to change files that are open.
  final GlobalKey<CodeEditorState> editor;

  final String folder;
  final FocusNode focus;
  final void Function(String file, int line) onOpen;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  // Limits keep an old laptop quick.
  static const int mostHits = 500;
  static const int mostFiles = 5000;
  static const int biggest = 1024 * 1024;

  final TextEditingController box = TextEditingController();
  final TextEditingController replacement = TextEditingController();
  // What the results on screen were found with.
  RegExp? used;
  String usedWords = '';
  // The results were cut short by a limit or Stop.
  bool partial = false;
  // The result that was clicked, which "Replace" changes.
  int? chosen;
  // The files as they were before the last "Replace all":
  // path, old bytes and new bytes. Kept until the app is closed.
  List<(String, List<int>, List<int>)> backup = [];
  // Rows to show: a file name, or a file name with one found line.
  final List<(String, _Hit?)> rows = [];
  String status = '';
  bool busy = false;
  // Changes when a new search starts or Stop is pressed.
  int round = 0;

  @override
  void dispose() {
    round++;
    box.dispose();
    replacement.dispose();
    super.dispose();
  }

  Future<void> search() async {
    final words = box.text.trim();
    if (words.isEmpty) {
      setState(() => status = 'Type something to find first.');
      return;
    }
    final mine = ++round;
    final folder = widget.folder;
    final pattern = RegExp(RegExp.escape(words), caseSensitive: false);
    used = pattern;
    usedWords = words;
    setState(() {
      rows.clear();
      chosen = null;
      partial = false;
      busy = true;
      status = 'Searching...';
    });
    var files = 0;
    var hits = 0;
    var withHits = 0;
    var stopped = '';
    final waiting = [folder];
    while (waiting.isNotEmpty && stopped.isEmpty) {
      List<FileSystemEntity> items;
      try {
        items = await Directory(waiting.removeLast())
            .list(followLinks: false)
            .toList();
      } on FileSystemException {
        continue;
      }
      if (!mounted || mine != round) return;
      for (final item in items) {
        final name = baseName(item.path);
        if (item is Directory) {
          if (!name.startsWith(r'$') &&
              !_skipFolders.contains(name.toLowerCase())) {
            waiting.add(item.path);
          }
          continue;
        }
        if (item is! File) continue;
        if (files >= mostFiles) {
          stopped = 'Stopped after $mostFiles files.';
          break;
        }
        String text;
        try {
          if (await item.length() > biggest) continue;
          final bytes = await item.readAsBytes();
          if (bytes.contains(0)) continue; // not a text file
          text = utf8.decode(bytes);
        } on FormatException {
          continue;
        } on FileSystemException {
          continue;
        }
        if (!mounted || mine != round) return;
        files++;
        if (!pattern.hasMatch(text)) continue;
        withHits++;
        rows.add((item.path, null));
        final lines = text.split('\n');
        for (var i = 0; i < lines.length; i++) {
          if (!pattern.hasMatch(lines[i])) continue;
          var shown = lines[i].trim();
          if (shown.length > 120) shown = '${shown.substring(0, 120)}...';
          rows.add((item.path, _Hit(i + 1, shown)));
          if (++hits >= mostHits) {
            stopped = 'Stopped after $mostHits results.';
            break;
          }
        }
        setState(() => status = 'Searching... $hits found');
        if (hits >= mostHits) break;
      }
    }
    if (!mounted || mine != round) return;
    setState(() {
      busy = false;
      partial = stopped.isNotEmpty;
      status = hits == 0
          ? 'Nothing found in $files files. $stopped'
          : '$hits results in $withHits files. $stopped';
    });
  }

  void stop() => setState(() {
        round++;
        busy = false;
        partial = true;
        status = 'Search stopped.';
      });

  void message(String words) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(words)));
  }

  // Changes the clicked line. The file stays unsaved, so it can be undone.
  Future<void> replaceOne() async {
    final index = chosen;
    final pattern = used;
    if (busy || pattern == null || index == null || index >= rows.length) {
      message('Click a result first, then press Replace.');
      return;
    }
    final (file, hit) = rows[index];
    final editor = widget.editor.currentState;
    if (hit == null || editor == null) return;
    final done = await editor.replaceInLine(
        file, hit.line, pattern, replacement.text);
    if (!mounted) return;
    if (!done) {
      message('That line has changed. Search again.');
      return;
    }
    setState(() {
      rows.remove((file, hit));
      // A file name with no lines left under it is removed too.
      if (!rows.any((row) => row.$1 == file && row.$2 != null)) {
        rows.removeWhere((row) => row.$1 == file);
      }
      chosen = null;
    });
    message('Replaced. Ctrl+S saves it, Ctrl+Z undoes it.');
  }

  // Changes every match in every listed file, after asking.
  Future<void> replaceAll() async {
    final pattern = used;
    final editor = widget.editor.currentState;
    if (busy || pattern == null || editor == null || rows.isEmpty) {
      message('Search first.');
      return;
    }
    if (partial) {
      message('The list is not complete. Search a smaller folder first.');
      return;
    }
    final files = [
      for (final (file, hit) in rows)
        if (hit == null) file,
    ];
    for (final file in files) {
      if (editor.hasUnsaved(file)) {
        message('Save ${baseName(file)} first (Ctrl+S).');
        return;
      }
    }
    final words = replacement.text;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Replace in ${files.length} files?'),
        content: Text(
          '"$usedWords" will become "$words" in every listed file, and the '
          'files are saved at once.\n\n'
          'Ctrl+Z does not undo this. Use the "Undo Replace all" button, '
          'which works until you close the app.',
        ),
        actions: [
          TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Replace all')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    var changed = 0;
    final failed = <String>[];
    final before = <(String, List<int>, List<int>)>[];
    for (final path in files) {
      try {
        final file = File(path);
        final bytes = await file.readAsBytes();
        final mark = bytes.length >= 3 &&
            bytes[0] == 0xEF &&
            bytes[1] == 0xBB &&
            bytes[2] == 0xBF;
        final text = utf8.decode(mark ? bytes.sublist(3) : bytes);
        final result = text.replaceAll(pattern, words);
        if (result == text) continue;
        // It may have been typed into while the question was open.
        if (editor.hasUnsaved(path)) {
          failed.add(baseName(path));
          continue;
        }
        final output = [
          if (mark) ...[0xEF, 0xBB, 0xBF],
          ...utf8.encode(result),
        ];
        // Remembered first, so even a half written file can be put back.
        before.add((path, bytes, output));
        await file.writeAsBytes(output, flush: true);
        editor.reloaded(path, result);
        changed++;
      } on FormatException {
        failed.add(baseName(path));
      } on FileSystemException {
        failed.add(baseName(path));
      }
    }
    if (!mounted) return;
    setState(() {
      rows.clear();
      chosen = null;
      used = null;
      if (before.isNotEmpty) backup = before;
      status = 'Changed $changed files.'
          '${failed.isEmpty ? '' : ' Not changed: ${failed.join(', ')}'}';
    });
  }

  // Puts back the files changed by the last "Replace all".
  Future<void> undoAll() async {
    final editor = widget.editor.currentState;
    if (busy || editor == null) return;
    setState(() => busy = true);
    var restored = 0;
    final left = <(String, List<int>, List<int>)>[];
    final failed = <String>[];
    for (final item in backup) {
      final (path, old, written) = item;
      try {
        final file = File(path);
        // A file edited since then is left alone, so no work is lost.
        if (editor.hasUnsaved(path) ||
            !listEquals(await file.readAsBytes(), written)) {
          left.add(item);
          failed.add(baseName(path));
          continue;
        }
        await file.writeAsBytes(old, flush: true);
        editor.reloaded(path, utf8.decode(old));
        restored++;
      } on FileSystemException {
        left.add(item);
        failed.add(baseName(path));
      }
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      backup = left;
      status = 'Put back $restored files.'
          '${failed.isEmpty ? '' : ' Changed since, so left alone: ${failed.join(', ')}'}';
    });
  }

  Widget row(int index) {
    final (file, hit) = rows[index];
    if (hit == null) {
      return Tooltip(
        message: file,
        waitDuration: const Duration(milliseconds: 700),
        child: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(baseName(file),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: folderColor)),
          ),
        ),
      );
    }
    return InkWell(
      onTap: () {
        setState(() => chosen = index);
        widget.onOpen(file, hit.line);
      },
      child: Container(
        color: chosen == index ? Colors.white12 : null,
        padding: const EdgeInsets.only(left: 18, right: 6),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('${hit.line}:  ${hit.text}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12)),
        ),
      ),
    );
  }

  InputDecoration look(String hint) {
    return InputDecoration(
      isDense: true,
      hintText: hint,
      enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: accent.withAlpha(150))),
      focusedBorder:
          const OutlineInputBorder(borderSide: BorderSide(color: accent)),
    );
  }

  Widget action(String words, VoidCallback onPressed) {
    return OutlinedButton(
      onPressed: busy ? null : onPressed,
      style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4)),
      child: Text(words,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 10, 10, 6),
          child:
              Text('SEARCH', style: TextStyle(fontSize: 12, color: accent)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: TextField(
            controller: box,
            focusNode: widget.focus,
            textInputAction: TextInputAction.search,
            // Enter starts the search and keeps the cursor here.
            onEditingComplete: search,
            style: const TextStyle(fontSize: 13),
            decoration: look('Search').copyWith(
              suffixIcon: smallButton(
                busy ? Icons.stop : Icons.search,
                busy ? 'Stop searching' : 'Search',
                busy ? stop : search,
              ),
              suffixIconConstraints:
                  const BoxConstraints(minWidth: 30, minHeight: 28),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: TextField(
            controller: replacement,
            style: const TextStyle(fontSize: 13),
            decoration: look('Replace with'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: Row(
            children: [
              Expanded(child: action('Replace', replaceOne)),
              const SizedBox(width: 6),
              Expanded(child: action('Replace all', replaceAll)),
            ],
          ),
        ),
        if (backup.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: SizedBox(
              width: double.infinity,
              child: action('Undo Replace all', undoAll),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
          child: Text('In: ${widget.folder}\n$status',
              style: const TextStyle(fontSize: 12, color: Colors.white70)),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemExtent: 22,
            itemBuilder: (context, index) => row(index),
          ),
        ),
      ],
    );
  }
}
