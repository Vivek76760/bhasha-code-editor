import 'dart:io';

import 'package:flutter/material.dart';

import 'editor.dart';
import 'git_push.dart';
import 'theme.dart';

// One changed file: its status letters and path inside the project.
class _Change {
  const _Change(this.code, this.path);

  final String code;
  final String path;

  bool get isNew => code == '??' || code.startsWith('A');
  bool get isGone => code.contains('D');
  String get label => isGone
      ? 'D'
      : isNew
          ? 'N'
          : 'M';
  Color get color => isGone
      ? badColor
      : isNew
          ? goodColor
          : folderColor;
}

// The Source Control side panel: changes, commit, pull, push and history.
class GitView extends StatefulWidget {
  const GitView({
    super.key,
    required this.folder,
    required this.active,
    required this.editor,
    required this.onOpen,
  });

  final String folder;
  // true while the panel is on screen.
  final bool active;
  final GlobalKey<CodeEditorState> editor;
  final void Function(String file) onOpen;

  @override
  State<GitView> createState() => _GitViewState();
}

class _GitViewState extends State<GitView> {
  final TextEditingController message = TextEditingController();
  String root = '';
  String branch = '';
  String waiting = '';
  String output = '';
  List<_Change> changes = [];
  List<String> history = [];
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) refresh();
  }

  @override
  void didUpdateWidget(GitView old) {
    super.didUpdateWidget(old);
    final opened = widget.active && !old.active;
    if (widget.folder != old.folder) {
      output = '';
      root = '';
      changes = [];
      history = [];
    }
    if (widget.active && (opened || widget.folder != old.folder)) {
      // After this frame, so the screen is not changed while drawing.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) refresh();
      });
    }
  }

  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  Future<String?> ask(List<String> args, [String? folder]) async {
    final result = await git(folder ?? widget.folder, args);
    return result.exitCode == 0 ? '${result.stdout}' : null;
  }

  // Reads the project's state again.
  Future<void> refresh() async {
    final folder = widget.folder;
    try {
      final top = await ask(['rev-parse', '--show-toplevel'], folder);
      if (top == null) {
        if (!mounted || folder != widget.folder) return;
        setState(() {
          root = '';
          changes = [];
          history = [];
          output = 'This folder is not a Git project.\n'
              'Use File > Open Folder to open your project.';
        });
        return;
      }
      final name = await ask(['rev-parse', '--abbrev-ref', 'HEAD'], folder);
      final status = await ask(
          ['status', '--porcelain', '-z', '--untracked-files=all'], folder);
      final log = await ask(
          ['log', '-30', '--date=short', '--pretty=format:%h  %ad  %s'],
          folder);
      final ahead = await ask(['rev-list', '--count', '@{u}..HEAD'], folder);
      if (!mounted || folder != widget.folder) return;
      final found = <_Change>[];
      final parts = (status ?? '').split('\u0000');
      for (var i = 0; i < parts.length; i++) {
        final part = parts[i];
        if (part.length < 4) continue;
        final code = part.substring(0, 2);
        found.add(_Change(code, part.substring(3)));
        // A renamed file is followed by its old name.
        if (code.contains('R') || code.contains('C')) i++;
      }
      final count = int.tryParse((ahead ?? '').trim()) ?? 0;
      setState(() {
        if (root.isEmpty) output = '';
        root = top.trim().replaceAll('/', '\\');
        branch = (name ?? 'new project').trim();
        changes = found;
        history = (log ?? '')
            .split('\n')
            .where((line) => line.isNotEmpty)
            .toList();
        waiting = count == 0 ? '' : '$count commits not pushed yet';
      });
    } on ProcessException catch (e) {
      if (mounted) {
        setState(() => output = 'Could not run git: ${e.message}');
      }
    }
  }

  void say(String words) => setState(() => output = words);

  bool unsaved() {
    if (widget.editor.currentState?.anyChanged ?? false) {
      say('Save your open files first (Ctrl+S).');
      return true;
    }
    return false;
  }

  // Runs one or more git commands and shows what they said.
  Future<bool> run(List<List<String>> commands) async {
    final folder = widget.folder;
    setState(() {
      busy = true;
      output = 'Working...';
    });
    var words = '';
    var ok = true;
    try {
      for (final args in commands) {
        final result = await git(folder, args);
        words += '> git ${args.first}\n${result.stdout}${result.stderr}\n';
        ok = result.exitCode == 0;
        if (!ok) break;
      }
    } on ProcessException catch (e) {
      words += 'Could not run git: ${e.message}';
      ok = false;
    }
    if (!mounted) return ok;
    setState(() {
      busy = false;
      output = '${ok ? 'DONE' : 'FAILED'}\n$words';
    });
    await refresh();
    return ok;
  }

  Future<void> commit() async {
    if (unsaved()) return;
    if (changes.isEmpty) return say('No changed files to commit.');
    final words = message.text.trim();
    if (words.isEmpty) return say('Type a short message first.');
    final risky =
        changes.map((one) => one.path).where(riskyName.hasMatch).toList();
    if (risky.isNotEmpty) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('These may hold private data'),
          content: SingleChildScrollView(child: Text(risky.join('\n'))),
          actions: [
            TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Commit them too')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    final ok = await run([
      ['add', '-A'],
      ['commit', '-m', words],
    ]);
    if (ok && mounted) message.clear();
  }

  Future<void> pull() async {
    if (unsaved()) return;
    // Only a simple update. It never mixes two sets of changes by itself.
    await run([
      ['pull', '--ff-only'],
    ]);
    if (mounted) await widget.editor.currentState?.reloadFromDisk();
  }

  Future<void> push() async {
    await run([
      ['push'],
    ]);
  }

  Future<void> showChange(_Change change) async {
    final full = '$root\\${change.path.replaceAll('/', '\\')}';
    String text;
    try {
      if (change.code == '??') {
        text = 'This is a new file. Git has no old copy to compare.';
      } else {
        text = await ask(['diff', 'HEAD', '--', change.path], root) ??
            'Could not compare this file.';
      }
    } on ProcessException catch (e) {
      text = 'Could not run git: ${e.message}';
    }
    if (!mounted) return;
    final lines = text.split('\n');
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(change.path),
        content: SizedBox(
          width: 700,
          height: 400,
          child: ListView.builder(
            itemCount: lines.length,
            itemBuilder: (_, i) => Text(
              lines[i],
              style: TextStyle(
                fontFamily: 'Consolas',
                fontSize: 13,
                color: lines[i].startsWith('+')
                    ? goodColor
                    : lines[i].startsWith('-')
                        ? badColor
                        : Colors.white70,
              ),
            ),
          ),
        ),
        actions: [
          if (!change.isGone)
            TextButton(
              onPressed: () {
                Navigator.pop(dialog);
                widget.onOpen(full);
              },
              child: const Text('Open file'),
            ),
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close')),
        ],
      ),
    );
  }

  Widget title(String words) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Text(words, style: const TextStyle(fontSize: 12, color: accent)),
    );
  }

  Widget small(String words) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Text(words,
          style: const TextStyle(fontSize: 12, color: Colors.white70)),
    );
  }

  Widget action(String words, VoidCallback onPressed) {
    return OutlinedButton(
      onPressed: busy || root.isEmpty ? null : onPressed,
      style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4)),
      child: Text(words,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12)),
    );
  }

  Widget changeRow(_Change change) {
    return InkWell(
      onTap: () => showChange(change),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              child: Text(change.label,
                  style: TextStyle(fontSize: 12, color: change.color)),
            ),
            Expanded(
              child: Text(change.path,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        Row(
          children: [
            const SizedBox(width: 10),
            const Expanded(
              child: Text('SOURCE CONTROL',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: accent)),
            ),
            smallButton(Icons.refresh, 'Refresh', refresh),
          ],
        ),
        small(root.isEmpty ? widget.folder : '$root\nBranch: $branch'),
        if (waiting.isNotEmpty) small(waiting),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: TextField(
            controller: message,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'What did you change?',
              enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: accent.withAlpha(150))),
              focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: accent)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(child: action('Commit', commit)),
              const SizedBox(width: 4),
              Expanded(child: action('Pull', pull)),
              const SizedBox(width: 4),
              Expanded(child: action('Push', push)),
            ],
          ),
        ),
        if (output.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: SelectableText(output.trim(),
                style: const TextStyle(fontSize: 12)),
          ),
        title('CHANGES (${changes.length})'),
        for (final change in changes.take(200)) changeRow(change),
        if (changes.length > 200) small('and ${changes.length - 200} more'),
        title('HISTORY'),
        for (final line in history)
          Tooltip(
            message: line,
            waitDuration: const Duration(milliseconds: 500),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              child: Text(line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12)),
            ),
          ),
      ],
    );
  }
}
