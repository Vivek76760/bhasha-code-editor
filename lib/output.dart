import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'spoken.dart';
import 'theme.dart';

// A running program and the text it has shown.
// Flutter draws this text, so Indian letters join correctly.
class ProgramRun extends ChangeNotifier {
  ProgramRun(
      {this.isCommand = false,
      this.sayFinished = false,
      this.killAll = false});

  // true for a plain run command, not a debug run.
  final bool isCommand;
  // For debuggers that do not write "Finished" themselves.
  final bool sayFinished;
  // Also end anything the program started.
  final bool killAll;
  // Sees what the program writes, and returns what to show.
  String Function(String words)? filter;
  // Names to change in what is shown, such as a copy back to its file.
  Map<String, String> rename = const {};
  bool stopped = false;
  // Set by a debugger whose own exit code does not tell of a failure.
  bool failed = false;
  // Set when the debugger itself types into the program.
  bool inputTaken = false;
  bool inputEnded = false;

  static const int most = 30000; // letters kept on screen

  String text = '';
  bool running = true;
  // Called when the Output tab is closed.
  VoidCallback? onClose;
  // Set while a Flutter app is being debugged: hot reload or restart.
  void Function(bool restart)? reload;

  Process? process;
  Timer? refresh;
  bool closed = false;

  Future<void> start(
    String program,
    List<String> arguments,
    String folder,
    Map<String, String> environment,
    VoidCallback onExit,
  ) async {
    try {
      final started = await Process.start(
        program,
        arguments,
        workingDirectory: folder,
        // Lets Windows find programs such as dart.bat.
        runInShell: isCommand,
        environment: {
          ...environment,
          // Read and write all languages, and show text at once.
          'PYTHONUTF8': '1',
          'PYTHONIOENCODING': 'utf-8',
          'PYTHONUNBUFFERED': '1',
        },
      );
      if (closed) {
        started.kill();
        return;
      }
      process = started;
      // Stop was pressed while it was still starting.
      if (stopped) stop();
      // A program that has ended cannot be typed into.
      started.stdin.done.catchError((Object _) {});
      Future<void> read(Stream<List<int>> stream) => stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .forEach((words) => add(filter?.call(words) ?? words));
      final output = read(started.stdout);
      final errors = read(started.stderr);
      final code = await started.exitCode;
      // Do not wait forever if something else keeps the pipes open.
      await Future.wait([output, errors])
          .timeout(const Duration(seconds: 2), onTimeout: () => []);
      if ((isCommand || sayFinished) && !stopped) {
        final wrong = code != 0 || failed;
        add(wrong
            ? '\n--- Finished with errors (code $code) ---\n'
            : '\n--- Finished ---\n');
      } else if (!text.contains('--- Finished')) {
        add('\n--- Stopped ---\n');
      }
    } catch (e) {
      add('Could not start $program: $e\n');
    }
    running = false;
    process = null;
    if (!closed) {
      notifyListeners();
      onExit();
    }
  }

  void add(String words) {
    if (closed) return;
    var shown = words;
    rename.forEach((from, to) => shown = shown.replaceAll(from, to));
    if (rename.isNotEmpty) shown = ownNames(shown);
    text += shown.replaceAll('\r', '');
    if (text.length > most) text = text.substring(text.length - most);
    // Many lines are drawn together, to stay light on old laptops.
    refresh ??= Timer(const Duration(milliseconds: 80), () {
      refresh = null;
      notifyListeners();
    });
  }

  // Ends a run whose program was never started.
  void abandon(String words) {
    if (closed) return;
    add(words);
    running = false;
    notifyListeners();
  }

  // Sends one typed line to the program.
  void send(String line) {
    final target = process;
    if (target == null || inputEnded) return;
    add('$line\n');
    target.stdin.add(utf8.encode('$line\n'));
  }

  // Writes a line to the program without showing it.
  void write(String line) {
    if (!inputEnded) process?.stdin.add(utf8.encode('$line\n'));
  }

  // Like Ctrl+Z in a terminal: nothing more will be typed. A program
  // that is waiting for more input can then finish.
  void endInput() {
    final target = process;
    if (target == null || inputEnded || inputTaken) return;
    add('--- End of input ---\n');
    inputEnded = true;
    target.stdin.close().catchError((Object _) {});
    notifyListeners();
  }

  // Ends the program, and anything it started.
  void stop() {
    if (!running) return;
    stopped = true;
    final target = process;
    if (target == null) return;
    if (isCommand || killAll) {
      Process.run('taskkill', ['/T', '/F', '/PID', '${target.pid}']);
    } else {
      target.kill();
    }
  }

  void close() {
    if (closed) return;
    stop();
    closed = true;
    refresh?.cancel();
    onClose?.call();
  }
}

// The Output tab: program results, and a box to type answers.
class OutputView extends StatefulWidget {
  const OutputView({super.key, required this.run, required this.focusNode});

  final ProgramRun run;
  final FocusNode focusNode;

  @override
  State<OutputView> createState() => _OutputViewState();
}

class _OutputViewState extends State<OutputView> {
  final TextEditingController input = TextEditingController();
  final ScrollController scroll = ScrollController();

  static const TextStyle style = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: ['Nirmala UI', 'Segoe UI'],
    fontSize: 15,
    height: 1.5,
    color: Colors.white,
  );

  @override
  void initState() {
    super.initState();
    widget.run.addListener(toEnd);
  }

  // Keeps the newest line on the screen.
  void toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    widget.run.removeListener(toEnd);
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void enter(String line) {
    widget.run.send(line);
    input.clear();
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.run,
      builder: (context, _) => Column(
        children: [
          Expanded(
            child: Scrollbar(
              controller: scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: scroll,
                padding: const EdgeInsets.all(8),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SelectableText(widget.run.text, style: style),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    focusNode: widget.focusNode,
                    autofocus: true,
                    readOnly:
                        !widget.run.running || widget.run.inputEnded,
                    onSubmitted: enter,
                    style: style,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: !widget.run.running
                          ? 'Program ended'
                          : widget.run.inputEnded
                              ? 'Input ended'
                              : 'If the program asks, type here and press Enter',
                      enabledBorder: OutlineInputBorder(
                          borderSide:
                              BorderSide(color: accent.withAlpha(150))),
                      focusedBorder: const OutlineInputBorder(
                          borderSide: BorderSide(color: accent)),
                    ),
                  ),
                ),
                if (!widget.run.inputTaken)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Tooltip(
                      message: 'Tell the program there is no more typing',
                      child: TextButton(
                        onPressed:
                            widget.run.running && !widget.run.inputEnded
                                ? widget.run.endInput
                                : null,
                        child: const Text('End input'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
