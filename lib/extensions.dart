import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' as picker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'commands.dart';
import 'spoken.dart';
import 'theme.dart';

// A piece of ready-made code.
class Snippet {
  const Snippet(this.title, this.text);

  final String title;
  final String text;
}

const Set<String> allowedPython = {
  'False', 'None', 'True', 'and', 'as', 'assert', 'break', 'class',
  'continue', 'def', 'del', 'elif', 'else', 'except', 'finally', 'for',
  'from', 'global', 'if', 'import', 'in', 'is', 'lambda', 'nonlocal', 'not',
  'or', 'pass', 'raise', 'return', 'try', 'while', 'with', 'yield',
  'print', 'input', 'range', 'len', 'int', 'float', 'str', 'bool', 'list',
  'dict', 'set', 'tuple', 'sum', 'max', 'min', 'round', 'abs', 'sorted',
  'enumerate', 'zip', 'type',
};

// Hindi (or other) word -> meaning, for the other computer languages.
Map<String, String> codeWords() =>
    {for (final addOn in installedAddOns.value) ...addOn.code};

// The Rust words an add-on may give names to.
const Set<String> allowedRust = {
  'as', 'async', 'await', 'break', 'const', 'continue', 'crate', 'dyn',
  'else', 'enum', 'extern', 'false', 'fn', 'for', 'if', 'impl', 'in', 'let',
  'loop', 'match', 'mod', 'move', 'mut', 'pub', 'ref', 'return', 'self',
  'Self', 'static', 'struct', 'super', 'trait', 'true', 'type', 'unsafe',
  'use', 'where', 'while', 'Some', 'None', 'Ok', 'Err', 'String', 'Vec',
};

// All Rust words from the installed add-ons.
Map<String, String> rustWords() =>
    {for (final addOn in installedAddOns.value) ...addOn.rust};

// All Hindi Python words from the installed add-ons.
Map<String, String> pythonWords() =>
    {for (final addOn in installedAddOns.value) ...addOn.words};

// How to run one kind of file, like: node {file}
class Runner {
  const Runner(this.extension, this.command);

  final String extension; // like: js
  final String command;
}

// Signs that would let a command start something else as well.
final RegExp _unsafeCommand = RegExp(r'[&|<>^;%!`\x00-\x1F]');

// The way to run this file from the installed add-ons, or null.
Runner? runnerFor(String path) {
  final lower = path.toLowerCase();
  for (final addOn in installedAddOns.value) {
    for (final runner in addOn.runners) {
      if (lower.endsWith('.${runner.extension}')) return runner;
    }
  }
  return null;
}

// One installed add-on: a small text file with snippets or commands.
class AddOn {
  AddOn(this.file, this.name, this.description, this.snippets, this.commands,
      this.words, this.languages, this.runners,
      {this.rust = const {},
      this.rustLanguages = const [],
      this.code = const {}});

  // Indian word -> meaning, such as "if" or "def".
  final Map<String, String> code;

  // Hindi (or other) word -> Rust word.
  final Map<String, String> rust;
  final List<String> rustLanguages;

  final List<Runner> runners;

  // The language names of a table add-on.
  final List<String> languages;

  // Hindi (or other) word -> Python word.
  final Map<String, String> words;

  final List<SpokenCommand> commands;

  final File file;
  final String name;
  final String description;
  final List<Snippet> snippets;

  // Reads an add-on file. Throws FormatException if it is not a good one.
  static AddOn read(File file) {
    if (file.lengthSync() > 100 * 1024) {
      throw const FormatException('the file is too big');
    }
    // A mark some editors put at the start of a file is removed.
    var content = utf8.decode(file.readAsBytesSync());
    if (content.startsWith('\uFEFF')) content = content.substring(1);
    final data = jsonDecode(content);
    if (data is! Map || data['name'] is! String) {
      throw const FormatException('this is not an add-on file');
    }
    final snippetList = data['snippets'] ?? const [];
    final commandList = data['commands'] ?? const [];
    final wordList = data['python_words'] ?? const {};
    // The table form: each row is a Python word, then one word per language.
    final rowList = data['rows'] ?? const [];
    final runnerList = data['runners'] ?? const [];
    final rustList = data['rust_rows'] ?? const [];
    final codeList = data['code_rows'] ?? const [];
    if (codeList is! List ||
        rustList is! List ||
        runnerList is! List ||
        snippetList is! List ||
        commandList is! List ||
        wordList is! Map ||
        rowList is! List ||
        (snippetList.isEmpty &&
            commandList.isEmpty &&
            wordList.isEmpty &&
            rowList.isEmpty &&
            rustList.isEmpty &&
            codeList.isEmpty &&
            runnerList.isEmpty)) {
      throw const FormatException('this is not an add-on file');
    }
    final snippets = <Snippet>[];
    for (final item in snippetList) {
      if (item is! Map || item['title'] is! String || item['text'] is! String) {
        throw const FormatException('a snippet is not complete');
      }
      snippets.add(Snippet(item['title'] as String,
          (item['text'] as String).replaceAll('\r\n', '\n')));
    }
    final commands = <SpokenCommand>[];
    for (final item in commandList) {
      if (item is! Map ||
          item['say'] is! List ||
          item['run'] is! String ||
          item['meaning'] is! String) {
        throw const FormatException('a command is not complete');
      }
      final run = item['run'] as String;
      // One line only, so nothing can hide below what is shown.
      if (!isOneLine(run) || run.length > 300) {
        throw const FormatException('a command is too long or not one line');
      }
      commands.add(SpokenCommand(
          [for (final phrase in item['say'] as List) '$phrase'],
          run,
          item['meaning'] as String));
    }
    final words = <String, String>{};
    // Only the allowed Python words, so an add-on cannot slip in something
    // that runs other programs.
    void addWord(String spoken, Object? python) {
      if (python is! String || !allowedPython.contains(python)) {
        throw FormatException('the word "$python" is not allowed');
      }
      final before = words[spoken];
      if (before != null && before != python) {
        throw FormatException('"$spoken" has two meanings');
      }
      words[spoken] = python;
    }

    for (final entry in wordList.entries) {
      addWord('${entry.key}', entry.value);
    }
    for (final row in rowList) {
      if (row is! List || row.isEmpty) {
        throw const FormatException('a row of the table is not complete');
      }
      for (final cell in row.skip(1)) {
        // An empty cell means that language has no word yet.
        if ('$cell'.isNotEmpty) addWord('$cell', row.first);
      }
    }
    final rust = <String, String>{};
    for (final row in rustList) {
      if (row is! List || row.isEmpty || !allowedRust.contains(row.first)) {
        throw const FormatException('a Rust row is not correct');
      }
      for (final cell in row.skip(1)) {
        final spoken = '$cell';
        if (spoken.isEmpty) continue;
        final before = rust[spoken];
        if (before != null && before != row.first) {
          throw FormatException('"$spoken" has two meanings');
        }
        rust[spoken] = row.first as String;
      }
    }
    final code = <String, String>{};
    for (final row in codeList) {
      if (row is! List || row.isEmpty) {
        throw const FormatException('a row of the table is not complete');
      }
      // A meaning this version does not know is left out.
      if (!allowedMeanings.contains(row.first)) continue;
      for (final cell in row.skip(1)) {
        final spoken = '$cell';
        if (spoken.isEmpty) continue;
        final before = code[spoken];
        if (before != null && before != row.first) {
          throw FormatException('"$spoken" has two meanings');
        }
        code[spoken] = row.first as String;
      }
    }
    final runners = <Runner>[];
    for (final item in runnerList) {
      if (item is! Map ||
          item['extension'] is! String ||
          item['run'] is! String) {
        throw const FormatException('a runner is not complete');
      }
      final kind = (item['extension'] as String).toLowerCase();
      final run = (item['run'] as String).trim();
      if (!RegExp(r'^[a-z0-9]{1,10}$').hasMatch(kind) ||
          kind == 'py' ||
          kind == 'bpy' ||
          kind == 'brs' ||
          spokenEndings.containsKey(kind)) {
        throw const FormatException('this file ending is not allowed');
      }
      if (run.length > 200 ||
          _unsafeCommand.hasMatch(run) ||
          !run.split(' ').contains('{file}')) {
        throw const FormatException('this run command is not allowed');
      }
      runners.add(Runner(kind, run));
    }
    final columns = data['columns'];
    final languages = columns is List
        ? [for (final name in columns.skip(1)) '$name']
        : const <String>[];
    return AddOn(file, data['name'] as String,
        '${data['description'] ?? ''}', snippets, commands, words, languages,
        runners,
        rust: rust,
        code: code,
        rustLanguages: [
          if (data['rust_columns'] is List)
            for (final name in (data['rust_columns'] as List).skip(1)) '$name',
        ]);
  }
}

// Add-ons are kept in an "extensions" folder next to the app.
Directory addOnFolder() => Directory(
    '${File(Platform.resolvedExecutable).parent.path}\\extensions');

// The add-ons installed now. Parts of the app watch this.
final ValueNotifier<List<AddOn>> installedAddOns = ValueNotifier([]);

// Reads the add-on folder again.
void loadAddOns() {
  final found = <AddOn>[];
  try {
    final folder = addOnFolder();
    if (folder.existsSync()) {
      for (final item in folder.listSync()) {
        if (item is! File || !item.path.toLowerCase().endsWith('.json')) {
          continue;
        }
        try {
          found.add(AddOn.read(item));
        } on FormatException {
          // A damaged add-on is left out.
        } on FileSystemException {
          // So is one that cannot be read.
        }
      }
    }
  } on FileSystemException {
    // No add-ons can be listed.
  }
  found.sort((a, b) => a.name.compareTo(b.name));
  installedAddOns.value = found;
}

// The Extensions side panel.
class ExtensionsView extends StatefulWidget {
  const ExtensionsView({
    super.key,
    required this.onInsert,
    required this.onNotice,
  });

  // Returns false if there is no open file.
  final bool Function(String text) onInsert;
  final void Function(String words) onNotice;

  @override
  State<ExtensionsView> createState() => _ExtensionsViewState();
}

class _ExtensionsViewState extends State<ExtensionsView> {
  final ScrollController scrolling = ScrollController();

  @override
  void dispose() {
    scrolling.dispose();
    super.dispose();
  }

  Future<void> install() async {
    try {
      final chosen = await picker.openFile(acceptedTypeGroups: const [
        picker.XTypeGroup(label: 'Add-on', extensions: ['json']),
      ]);
      if (chosen == null) return;
      final source = File(chosen.path);
      final addOn = AddOn.read(source); // checked before it is copied
      final folder = addOnFolder()..createSync(recursive: true);
      final fileName = chosen.path.split(RegExp(r'[\\/]')).last;
      final target = File('${folder.path}\\$fileName');
      if (target.existsSync()) {
        widget.onNotice('Already installed. Delete it first to replace it.');
        return;
      }
      source.copySync(target.path);
      if (!mounted) return;
      loadAddOns();
      widget.onNotice('Installed ${addOn.name}');
    } on FormatException catch (e) {
      widget.onNotice('Not installed: ${e.message}');
    } on FileSystemException catch (e) {
      widget.onNotice('Not installed: ${e.message}');
    } on PlatformException catch (e) {
      widget.onNotice('Could not open the window: ${e.message}');
    }
  }

  Future<void> delete(AddOn addOn) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Delete ${addOn.name}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      addOn.file.deleteSync();
    } on FileSystemException catch (e) {
      widget.onNotice('Could not delete: ${e.message}');
    }
    loadAddOns();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<AddOn>>(
      valueListenable: installedAddOns,
      builder: (context, installed, _) => list(installed),
    );
  }

  Widget list(List<AddOn> installed) {
    return Scrollbar(
        controller: scrolling,
        thumbVisibility: true,
        child: ListView(
      controller: scrolling,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 12, 10, 8),
          child: Text('EXTENSIONS',
              style: TextStyle(fontSize: 12, color: accent)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: OutlinedButton.icon(
            onPressed: install,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Install from file'),
          ),
        ),
        if (installed.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('No add-ons installed.'),
          ),
        for (final addOn in installed)
          ExpansionTile(
            key: ValueKey(addOn.file.path),
            initiallyExpanded: true,
            controlAffinity: ListTileControlAffinity.leading,
            tilePadding: const EdgeInsets.symmetric(horizontal: 8),
            title: Text(addOn.name, style: const TextStyle(fontSize: 14)),
            subtitle: Text(addOn.description,
                style: const TextStyle(fontSize: 12, color: Colors.white54)),
            trailing: smallButton(
                Icons.delete_outline, 'Delete', () => delete(addOn)),
            children: [
              if (addOn.commands.isNotEmpty)
                const ListTile(
                  dense: true,
                  title: Text('Type commands in the box under the terminal.'),
                ),
              for (final runner in addOn.runners)
                ListTile(
                  dense: true,
                  title: Text('Runs .${runner.extension} files'),
                  subtitle: Text(runner.command),
                ),
              // A big table is only summed up, to save memory.
              if (addOn.languages.isNotEmpty)
                ListTile(
                  dense: true,
                  title: Text('${addOn.words.length} words for .bpy files'),
                  subtitle: Text(addOn.languages.join(', ')),
                ),
              if (addOn.rust.isNotEmpty)
                ListTile(
                  dense: true,
                  title: Text('${addOn.rust.length} words for .brs files'),
                  subtitle: Text(addOn.rustLanguages.join(', ')),
                ),
              if (addOn.code.isNotEmpty)
                ListTile(
                  dense: true,
                  title: Text('${addOn.code.length} words for other languages'),
                  subtitle: Text(
                      [for (final end in spokenEndings.keys) '.$end'].join(' ')),
                ),
              for (final entry
                  in addOn.words.entries.take(addOn.languages.isEmpty ? 100 : 0))
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 2),
                  child: Text('${entry.key}  =  ${entry.value}',
                      style: const TextStyle(fontSize: 13)),
                ),
              for (final snippet in addOn.snippets)
                ListTile(
                  dense: true,
                  title: Text(snippet.title),
                  onTap: () {
                    if (!widget.onInsert(snippet.text)) {
                      widget.onNotice('Open a file first.');
                    }
                  },
                ),
            ],
          ),
      ],
    ));
  }
}
