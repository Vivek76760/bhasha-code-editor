// Commands typed in the person's own language.
// The words come from add-on files. Nothing runs without a Run button press.
import 'package:flutter/material.dart';

import 'extensions.dart';
import 'theme.dart';

// One command: the ways to say it, and the real PowerShell command.
class SpokenCommand {
  const SpokenCommand(this.say, this.run, this.meaning);

  final List<String> say; // like: folder banao {a}
  final String run; // like: New-Item -ItemType Directory -Path {a}
  final String meaning;
}

class CommandMatch {
  const CommandMatch(this.command, this.line);

  final SpokenCommand command;
  final String line; // the real command to run
}

final RegExp _space = RegExp(r'\s+');
final RegExp _control = RegExp(r'[\x00-\x1F\x7F  ]');
final RegExp _slot = RegExp(r'\{([a-z])\}');

bool isOneLine(String text) => !_control.hasMatch(text);

// Makes small typing differences not matter.
String plain(String word) {
  var result = word.toLowerCase();
  // Hindi dotted letters can be typed in two ways, or without the dot.
  const dotted = {
    'क़': 'क',
    'ख़': 'ख',
    'ग़': 'ग',
    'ज़': 'ज',
    'ड़': 'ड',
    'ढ़': 'ढ',
    'फ़': 'फ',
    'य़': 'य',
  };
  dotted.forEach((from, to) => result = result.replaceAll(from, to));
  return result.replaceAll('़', '').replaceAll('ँ', 'ं');
}

// Splits into words. "my folder" in quotes stays one word.
List<String> splitWords(String text) => [
      for (final found in RegExp(r'"([^"]*)"|(\S+)').allMatches(text))
        found.group(1) ?? found.group(2)!,
    ];

// Puts a name inside PowerShell quotes, so it is only ever a name.
String quoted(String value) {
  final safe = value.replaceAllMapped(
      RegExp("['‘’‚‛]"), (m) => '${m[0]}${m[0]}');
  return "'$safe'";
}

// Returns the command for the typed words, or null if not known.
CommandMatch? translate(String typed, List<SpokenCommand> commands) {
  if (!isOneLine(typed)) return null;
  final words = splitWords(typed.trim());
  if (words.isEmpty) return null;
  for (final command in commands) {
    for (final phrase in command.say) {
      final pattern = phrase.trim().split(_space);
      if (pattern.length != words.length) continue;
      final values = <String, String>{};
      var fits = true;
      for (var i = 0; i < pattern.length; i++) {
        final slot = _slot.matchAsPrefix(pattern[i]);
        if (slot != null && slot.end == pattern[i].length) {
          values[slot.group(1)!] = words[i];
        } else if (plain(pattern[i]) != plain(words[i])) {
          fits = false;
          break;
        }
      }
      if (!fits) continue;
      // Every gap in the real command must have a value.
      if (_slot
          .allMatches(command.run)
          .any((m) => (values[m.group(1)] ?? '').isEmpty)) {
        continue;
      }
      final line = command.run
          .replaceAllMapped(_slot, (m) => quoted(values[m.group(1)]!));
      return CommandMatch(command, line);
    }
  }
  return null;
}

// A warning for commands that can lose data, or null.
String? warningFor(String line) {
  final deletes = RegExp(
      r'(remove-|clear-content|format-volume|\b(rm|del|erase|rmdir|rd|ri|format)\b|git\s+(reset|clean))',
      caseSensitive: false);
  if (deletes.hasMatch(line)) {
    return 'सावधान! This DELETES. It does not go to the Recycle Bin.';
  }
  final replaces = RegExp(
      r'(copy-item|move-item|set-content|out-file|>|\b(cp|mv|copy|move)\b)',
      caseSensitive: false);
  if (replaces.hasMatch(line)) {
    return 'ध्यान दें: this may replace a file that has the same name.';
  }
  return null;
}

List<SpokenCommand> installedCommands(List<AddOn> addOns) =>
    [for (final addOn in addOns) ...addOn.commands];

// The typing box under the terminal. Shown when a language add-on is installed.
class CommandBar extends StatefulWidget {
  const CommandBar({super.key, required this.onRun});

  // Sends the line to PowerShell. Returns false if that is not possible.
  final bool Function(String line) onRun;

  @override
  State<CommandBar> createState() => _CommandBarState();
}

class _CommandBarState extends State<CommandBar> {
  final TextEditingController box = TextEditingController();

  @override
  void dispose() {
    box.dispose();
    super.dispose();
  }

  void message(String words) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(words)));
  }

  void showList(List<SpokenCommand> commands) {
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Commands you can type'),
        content: SizedBox(
          width: 480,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final command in commands)
                ListTile(
                  dense: true,
                  title: Text(command.say.join('   /   ').replaceAllMapped(
                      _slot, (m) => m[1] == 'a' ? 'NAME' : 'NAME2')),
                  subtitle: Text(command.meaning),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> submit(List<SpokenCommand> commands) async {
    if (box.text.trim().isEmpty) return;
    final match = translate(box.text, commands);
    if (match == null) {
      message('समझ नहीं आया (not understood). Press ? to see the list.');
      return;
    }
    final warning = warningFor(match.line);
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(match.command.meaning),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('The real command:'),
            const SizedBox(height: 6),
            SelectableText(match.line,
                style: const TextStyle(fontFamily: 'Consolas', color: accent)),
            const SizedBox(height: 10),
            const Text('It runs in the folder shown in the PowerShell tab.'),
            if (warning != null) ...[
              const SizedBox(height: 10),
              Text(warning, style: const TextStyle(color: Colors.redAccent)),
            ],
          ],
        ),
        actions: [
          // Cancel has the focus, so a second Enter does not run anything.
          TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Run')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    if (widget.onRun(match.line)) {
      box.clear();
    } else {
      message('Click a PowerShell tab first, then try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<AddOn>>(
      valueListenable: installedAddOns,
      builder: (context, addOns, _) {
        final commands = installedCommands(addOns);
        if (commands.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: box,
                  style: const TextStyle(fontSize: 14),
                  onSubmitted: (_) => submit(commands),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'अपनी भाषा में लिखें, जैसे: folder banao test',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              smallButton(Icons.keyboard_return, 'Show the real command',
                  () => submit(commands)),
              smallButton(Icons.help_outline, 'List of commands',
                  () => showList(commands)),
            ],
          ),
        );
      },
    );
  }
}
