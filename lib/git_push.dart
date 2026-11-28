import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

// Runs git directly (no shell), so the message cannot run other commands.
Future<ProcessResult> git(String folder, List<String> args) {
  return Process.run(
    'git',
    ['-c', 'core.quotepath=false', ...args],
    workingDirectory: folder,
    environment: {'GIT_TERMINAL_PROMPT': '0'},
    stdoutEncoding: const Utf8Codec(allowMalformed: true),
    stderrEncoding: const Utf8Codec(allowMalformed: true),
  );
}

// File names that often hold passwords or keys.
final RegExp riskyName = RegExp(
  r'(\.env|\.pem|\.key|\.jks|\.keystore|\.p12|\.pfx|id_rsa|secret|password|token|credential|aadhaar|pan\.)',
  caseSensitive: false,
);

class PushDialog extends StatefulWidget {
  const PushDialog({super.key, required this.folder});

  final String folder;

  @override
  State<PushDialog> createState() => _PushDialogState();
}

class _PushDialogState extends State<PushDialog> {
  final TextEditingController message = TextEditingController();
  List<String> changes = [];
  String target = '';
  String output = '';
  bool busy = true;
  bool ready = false;

  @override
  void initState() {
    super.initState();
    check();
  }

  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  // Finds where the push will go and which files have changed.
  Future<void> check() async {
    try {
      final root = await git(widget.folder, ['rev-parse', '--show-toplevel']);
      final remote = await git(widget.folder, ['remote', 'get-url', 'origin']);
      final status = await git(
          widget.folder, ['status', '--porcelain', '--untracked-files=all']);
      if (!mounted) return;
      setState(() {
        busy = false;
        if (root.exitCode != 0 || status.exitCode != 0) {
          output = 'This folder is not a Git project.\n${root.stderr}';
          return;
        }
        if (remote.exitCode != 0) {
          output = 'No GitHub address is set for this project.';
          return;
        }
        ready = true;
        target = 'Project: ${'${root.stdout}'.trim()}\n'
            'Goes to: ${'${remote.stdout}'.trim()}';
        changes = '${status.stdout}'
            .split('\n')
            .where((line) => line.trim().isNotEmpty)
            .toList();
      });
    } on ProcessException catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        output = 'Could not run git: ${e.message}';
      });
    }
  }

  Future<bool> step(List<String> args) async {
    final result = await git(widget.folder, args);
    if (!mounted) return false;
    setState(() {
      output += '> git ${args.first}\n${result.stdout}${result.stderr}\n';
    });
    return result.exitCode == 0;
  }

  Future<void> push() async {
    if (changes.isNotEmpty && message.text.trim().isEmpty) {
      setState(() => output = 'Type a short message first.');
      return;
    }
    setState(() {
      busy = true;
      output = '';
    });
    var ok = true;
    if (changes.isNotEmpty) {
      ok = await step(['add', '-A']);
      if (ok) ok = await step(['commit', '-m', message.text.trim()]);
    }
    if (ok) ok = await step(['push']);
    if (!mounted) return;
    setState(() {
      busy = false;
      ready = !ok;
      if (ok) {
        changes = [];
        output += '\nDONE: pushed successfully.';
      } else {
        output += '\nFAILED: read the message above.';
      }
    });
    // After a failure, show what is still left to do.
    if (!ok) await check();
  }

  @override
  Widget build(BuildContext context) {
    final risky = changes.where(riskyName.hasMatch).toList();
    return AlertDialog(
      title: const Text('Push to GitHub'),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (target.isNotEmpty) Text(target),
              const SizedBox(height: 12),
              if (ready)
                Text(changes.isEmpty
                    ? 'No changed files.'
                    : 'Changed files (${changes.length}):'),
              if (changes.isNotEmpty)
                Container(
                  height: 140,
                  width: double.infinity,
                  color: Colors.black26,
                  padding: const EdgeInsets.all(8),
                  child: SingleChildScrollView(
                    child: Text(changes.join('\n'),
                        style: const TextStyle(fontFamily: 'Consolas')),
                  ),
                ),
              if (risky.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'WARNING - these may hold private data:\n'
                    '${risky.join('\n')}',
                    style: const TextStyle(color: Colors.orange),
                  ),
                ),
              if (changes.isNotEmpty)
                TextField(
                  controller: message,
                  autofocus: true,
                  decoration: const InputDecoration(
                      labelText: 'Message: what did you change?'),
                ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (output.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(output),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: ready && !busy ? push : null,
          child: const Text('Push'),
        ),
      ],
    );
  }
}
