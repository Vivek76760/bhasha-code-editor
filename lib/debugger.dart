import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import 'editor.dart' show baseName;
import 'theme.dart';

enum DebugStatus { idle, running, paused }

// Where the program stopped, and what it holds there.
class PauseInfo {
  PauseInfo(Map<String, dynamic> data)
      : file = data['file'] as String,
        line = data['line'] as int,
        variables = [
          for (final item in data['variables'] as List)
            [(item as List)[0] as String, item[1] as String],
        ],
        stack = [
          for (final item in data['stack'] as List)
            item as Map<String, dynamic>,
        ];

  final String file;
  final int line;
  final List<List<String>> variables;
  final List<Map<String, dynamic>> stack;
}

// Which debugger a file uses, or null when it cannot be debugged.
String? debugLanguage(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.py') || lower.endsWith('.bpy')) return 'python';
  // Node.js runs TypeScript too, so they share one debugger.
  if (lower.endsWith('.js') ||
      lower.endsWith('.mjs') ||
      lower.endsWith('.cjs') ||
      lower.endsWith('.ts') ||
      lower.endsWith('.mts') ||
      lower.endsWith('.cts')) {
    return 'node';
  }
  if (lower.endsWith('.dart')) return 'dart';
  if (lower.endsWith('.java')) return 'java';
  if (lower.endsWith('.go')) return 'go';
  if (lower.endsWith('.rs')) return 'rust';
  if (lower.endsWith('.cs')) return 'dotnet';
  if (lower.endsWith('.rb')) return 'ruby';
  if (lower.endsWith('.lua')) return 'lua';
  if (lower.endsWith('.php')) return 'php';
  if (lower.endsWith('.kt')) return 'kotlin';
  // C and C++ share one debugger.
  if (lower.endsWith('.c') ||
      lower.endsWith('.cpp') ||
      lower.endsWith('.cc') ||
      lower.endsWith('.cxx')) {
    return 'c';
  }
  return null;
}

// A debugger that does not use a helper program of ours.
abstract class DebugBackend {
  void command(String action, Map<String, List<int>> breaks);
  void close();
}

// Runs one debug session at a time. Python and Java use a small helper
// over a connection inside this computer; others plug in as a backend.
class Debugger extends ChangeNotifier {
  // File path -> line numbers with a breakpoint.
  final Map<String, Set<int>> breakpoints = {};
  DebugStatus status = DebugStatus.idle;
  PauseInfo? pause;

  void Function(PauseInfo pause)? onPaused;
  void Function(String words)? onNotice;

  ServerSocket? server;
  Socket? link;
  Timer? giveUp;
  int round = 0;
  DebugBackend? backend;
  // The language being debugged now.
  String language = 'python';

  // Starts a session handled by a backend.
  bool attach(DebugBackend use, String name) {
    if (status != DebugStatus.idle) return false;
    round++;
    backend = use;
    language = name;
    status = DebugStatus.running;
    notifyListeners();
    return true;
  }

  void paused(DebugBackend from, PauseInfo info) {
    if (from != backend) return;
    pause = info;
    status = DebugStatus.paused;
    notifyListeners();
    onPaused?.call(info);
  }

  void ended(DebugBackend from, String words) {
    if (from != backend) return;
    onNotice?.call(words);
    finish();
  }

  void toggle(String path, int line) {
    final lines = breakpoints.putIfAbsent(path, () => <int>{});
    if (!lines.remove(line)) lines.add(line);
    if (lines.isEmpty) breakpoints.remove(path);
    notifyListeners();
  }

  // Only the breakpoints in files of one language.
  Map<String, List<int>> breaksFor(String name) => {
        for (final entry in breakpoints.entries)
          if (debugLanguage(entry.key) == name)
            entry.key: entry.value.toList(),
      };

  void send(Map<String, dynamic> message) {
    link?.add(utf8.encode('${jsonEncode(message)}\n'));
  }

  // Starts a debug run with a helper. launch() must run the helper in the
  // Output tab.
  Future<void> start(
    String script,
    void Function(String helper, Map<String, String> environment) launch, {
    bool pauseFirst = true,
    Map<String, String> words = const {},
    String name = 'python',
    String helperName = 'helper.py',
    String helperSource = debugHelper,
  }) async {
    if (status != DebugStatus.idle) return;
    final mine = ++round;
    language = name;
    status = DebugStatus.running;
    notifyListeners();
    try {
      final random = Random.secure();
      final token = List.generate(
          16, (_) => random.nextInt(256).toRadixString(16)).join('-');
      final folder = Directory.systemTemp.createTempSync('bhasha_debug_');
      final helper = File('${folder.path}\\$helperName')
        ..writeAsStringSync(helperSource);
      // Only programs on this computer can reach this address.
      final listener =
          await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server = listener;
      // Sent to the helper once it has shown the secret.
      final first = <String, dynamic>{
        'script': script,
        'words': words,
        'pause_first': pauseFirst,
        'run_only': !pauseFirst,
      };
      listener.listen((socket) => greet(socket, token, first, mine));
      giveUp = Timer(const Duration(seconds: 30), () {
        if (mine == round && link == null) {
          onNotice?.call('The debugger did not start. See the Output tab.');
          finish();
        }
      });
      launch(helper.path, {
        'BHASHA_DEBUG_PORT': '${listener.port}',
        'BHASHA_DEBUG_TOKEN': token,
      });
    } catch (e) {
      onNotice?.call('Could not start debugging: $e');
      finish();
    }
  }

  void greet(
      Socket socket, String token, Map<String, dynamic> first, int mine) {
    var trusted = false;
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) {
        if (mine != round) return;
        final message = jsonDecode(line) as Map<String, dynamic>;
        if (!trusted) {
          // The helper must show the secret given to it.
          if (message['hello'] != token || link != null) {
            socket.destroy();
            return;
          }
          trusted = true;
          link = socket;
          giveUp?.cancel();
          server?.close();
          // "Run" ignores breakpoints.
          send({
            ...first,
            'breaks': first['run_only'] == true ? {} : breaksFor(language),
          });
        } else if (message['event'] == 'paused') {
          final info = PauseInfo(message);
          pause = info;
          status = DebugStatus.paused;
          notifyListeners();
          onPaused?.call(info);
        } else if (message['event'] == 'finished') {
          final error = message['error'];
          onNotice?.call(error == null
              ? 'Program finished.'
              : 'Program error: $error');
          finish();
        }
      },
      onDone: () {
        if (trusted && mine == round) finish();
      },
      onError: (Object _) {
        if (trusted && mine == round) finish();
      },
    );
  }

  // action: continue, next, step or out.
  void command(String action) {
    if (status != DebugStatus.paused) return;
    status = DebugStatus.running;
    pause = null;
    notifyListeners();
    final other = backend;
    if (other != null) {
      other.command(action, breaksFor(language));
    } else {
      send({'cmd': action, 'breaks': breaksFor(language)});
    }
  }

  void stop() {
    if (status == DebugStatus.idle) return;
    send({'cmd': 'stop'});
    finish();
  }

  void finish() {
    round++;
    giveUp?.cancel();
    server?.close();
    link?.close();
    server = null;
    link = null;
    pause = null;
    status = DebugStatus.idle;
    final other = backend;
    backend = null;
    other?.close();
    notifyListeners();
  }
}

// The Run and Debug side panel.
class DebugView extends StatelessWidget {
  const DebugView({
    super.key,
    required this.debugger,
    required this.onStart,
    required this.onRun,
    required this.onToggleBreakpoint,
    required this.onShowLine,
  });

  final Debugger debugger;
  final VoidCallback onStart;
  final VoidCallback onRun;
  final VoidCallback onToggleBreakpoint;
  final void Function(String file, int line) onShowLine;

  Widget title(String words) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Text(words, style: const TextStyle(fontSize: 12, color: accent)),
    );
  }

  Widget line(String words, [VoidCallback? onTap]) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
        child: Text(words, style: const TextStyle(fontSize: 13)),
      ),
    );
  }

  Widget step(IconData icon, String tip, bool on, VoidCallback action) {
    return IconButton(
      icon: Icon(icon, size: 20),
      color: Colors.white,
      tooltip: tip,
      onPressed: on ? action : null,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: debugger,
      builder: (context, _) {
        final idle = debugger.status == DebugStatus.idle;
        final paused = debugger.status == DebugStatus.paused;
        final pause = debugger.pause;
        return ListView(
          children: [
            title('RUN AND DEBUG'),
            line('Python, JavaScript, TypeScript, Dart, Java, Kotlin, C, C++, '
                'Go, Rust, C#, Ruby, PHP, Lua'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: OutlinedButton.icon(
                onPressed: idle ? onStart : null,
                icon: const Icon(Icons.play_arrow, size: 18),
                label: const Text('Debug (F5)'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              child: OutlinedButton.icon(
                onPressed: idle ? onRun : null,
                icon: const Icon(Icons.fast_forward, size: 18),
                label: const Text('Run (Ctrl+F5)'),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                step(Icons.play_arrow, 'Continue (F5)', paused,
                    () => debugger.command('continue')),
                step(Icons.redo, 'Step over (F10)', paused,
                    () => debugger.command('next')),
                step(Icons.south, 'Step into (F11)', paused,
                    () => debugger.command('step')),
                step(Icons.north, 'Step out (Shift+F11)', paused,
                    () => debugger.command('out')),
                step(Icons.stop, 'Stop (Shift+F5)', !idle, debugger.stop),
              ],
            ),
            line(idle
                ? 'Not running'
                : paused
                    ? 'Paused'
                    : 'Running... (type in the Output tab if asked)'),
            title('VARIABLES'),
            if (pause != null)
              for (final item in pause.variables)
                line('${item[0]} = ${item[1]}'),
            title('CALL STACK'),
            if (pause != null)
              for (final frame in pause.stack)
                line(
                  '${frame['name']}  (${baseName(frame['file'] as String)}'
                  ':${frame['line']})',
                  () => onShowLine(
                      frame['file'] as String, frame['line'] as int),
                ),
            title('BREAKPOINTS'),
            line('+ Add or remove at cursor line (F9)', onToggleBreakpoint),
            for (final entry in debugger.breakpoints.entries)
              for (final number in entry.value.toList()..sort())
                Row(
                  children: [
                    const SizedBox(width: 10),
                    const Icon(Icons.circle, size: 10, color: Colors.red),
                    Expanded(
                      child: line('${baseName(entry.key)}:$number',
                          () => onShowLine(entry.key, number)),
                    ),
                    smallButton(Icons.close, 'Remove',
                        () => debugger.toggle(entry.key, number)),
                  ],
                ),
          ],
        );
      },
    );
  }
}

// Written to a temporary file and run by Python.
const String debugHelper = r'''
# Bhasha Code Editor debug helper. Uses only Python's own bdb module.
import bdb
import io
import json
import linecache
import os
import queue
import reprlib
import socket
import sys
import threading
import tokenize
import traceback
import types
import unicodedata

link = socket.create_connection(
    ('127.0.0.1', int(os.environ.pop('BHASHA_DEBUG_PORT'))), timeout=20)
link.settimeout(None)
incoming = link.makefile('r', encoding='utf-8')
commands = queue.Queue()
short = reprlib.Repr()
short.maxstring = 120
short.maxother = 120


def send(message):
    try:
        link.sendall((json.dumps(message) + '\n').encode('utf-8'))
    except OSError:
        pass


def leave():
    try:
        sys.stdout.flush()
        sys.stderr.flush()
    finally:
        os._exit(1)


def listen():
    # Runs beside the program, so Stop works while it is busy.
    try:
        for line in incoming:
            message = json.loads(line)
            if message.get('cmd') == 'stop':
                break
            commands.put(message)
    except (OSError, ValueError):
        pass
    leave()


def plain(word):
    # Hindi dots and chandrabindu may be typed in different ways.
    word = unicodedata.normalize('NFD', word)
    return word.replace('\u093c', '').replace('\u0901', '\u0902')


def translate(source, words):
    # Changes only whole words. Text in quotes and comments stays.
    table = {plain(key): value for key, value in words.items()}
    lines = source.split('\n')
    changes = []
    after_dot = False
    for token in tokenize.generate_tokens(io.StringIO(source).readline):
        if token.type == tokenize.NAME and not after_dot:
            new = table.get(plain(token.string))
            if new:
                changes.append((token.start, token.end, new))
        after_dot = token.type == tokenize.OP and token.string == '.'
    for (row, start), (_, end), new in reversed(changes):
        line = lines[row - 1]
        lines[row - 1] = line[:start] + new + line[end:]
    return '\n'.join(lines)


def report(error, script, hindi):
    # Leave out the helper's own lines from the error report.
    place = error.__traceback__
    while place and place.tb_frame.f_code.co_filename != script:
        place = place.tb_next
    if not hindi:
        traceback.print_exception(type(error), error, place)
        return
    # For Hindi files, show your own line without the ^^^ marks,
    # which would point to the wrong letters.
    if isinstance(error, SyntaxError):
        print('गलती (error) line', error.lineno)
        print('   ', linecache.getline(script, error.lineno or 0).strip())
        print(type(error).__name__ + ':', error.msg)
        return
    for step in traceback.extract_tb(place):
        print('गलती (error) line', step.lineno, 'in', step.filename)
        print('   ', linecache.getline(step.filename, step.lineno).strip())
    print(''.join(traceback.format_exception_only(error)).strip())


def describe(value):
    try:
        return short.repr(value)
    except BaseException:
        return '<cannot show>'


class Debugger(bdb.Bdb):
    def __init__(self, script):
        super().__init__()
        self.home = self.canonic(os.path.dirname(script))
        self.first = True
        self.wanted = False
        self.pause_first = True

    def own(self, frame):
        # Only stop in the person's files, not inside Python itself.
        name = frame.f_code.co_filename
        if name.startswith('<'):
            return False
        path = self.canonic(name)
        return (path.startswith(os.path.join(self.home, ''))
                and 'site-packages' not in path)

    def use_breaks(self, breaks):
        self.clear_all_breaks()
        for path, lines in breaks.items():
            for line in lines:
                problem = self.set_break(path, line)
                if problem:
                    print('Breakpoint skipped:', problem)
        self.wanted = any(breaks.values())

    def user_line(self, frame):
        if not self.own(frame):
            self.set_return(frame)
            return
        if self.first:
            self.first = False
            # With breakpoints, run to the first one. "Run" never stops.
            go = self.wanted or not self.pause_first
            if go and not self.break_here(frame):
                self.set_continue()
                return
        self.pause(frame)

    def pause(self, frame):
        stack = []
        step = frame
        while step is not None:
            if self.own(step):
                stack.append({
                    'name': step.f_code.co_name,
                    'file': step.f_code.co_filename,
                    'line': step.f_lineno,
                })
            step = step.f_back
        variables = []
        for name, value in list(frame.f_locals.items()):
            if name.startswith('__') or isinstance(value, types.ModuleType):
                continue
            variables.append([name, describe(value)])
            if len(variables) == 100:
                break
        sys.stdout.flush()
        send({'event': 'paused', 'file': frame.f_code.co_filename,
              'line': frame.f_lineno, 'variables': variables,
              'stack': stack[:30]})
        message = commands.get()
        self.use_breaks(message.get('breaks', {}))
        action = message.get('cmd')
        if action == 'next':
            self.set_next(frame)
        elif action == 'step':
            self.set_step()
        elif action == 'out':
            self.set_return(frame)
        else:
            self.set_continue()


def main():
    send({'hello': os.environ.pop('BHASHA_DEBUG_TOKEN')})
    start = json.loads(incoming.readline())
    script = os.path.abspath(start['script'])
    os.chdir(os.path.dirname(script))
    sys.argv = [script]
    sys.path[0] = os.path.dirname(script)
    threading.Thread(target=listen, daemon=True).start()

    helper = sys.modules['__main__']  # kept so it is not thrown away
    program = types.ModuleType('__main__')
    program.__file__ = script
    program.__builtins__ = __builtins__
    sys.modules['__main__'] = program
    # One pipe for everything, so the end line stays at the end.
    sys.stderr = sys.stdout

    words = start.get('words') or {}
    hindi = script.lower().endswith('.bpy')

    debugger = Debugger(script)
    debugger.pause_first = start.get('pause_first', True)
    debugger.use_breaks(start.get('breaks', {}))
    problem = None
    try:
        with tokenize.open(script) as source:
            text = source.read()
        if hindi:
            text = translate(text, words)
        code = compile(text, script, 'exec')
        debugger.run(code, program.__dict__)
    except SystemExit as stop:
        if stop.code not in (None, 0):
            if isinstance(stop.code, str):
                print(stop.code)
            problem = 'the program ended with code %s' % stop.code
    except BaseException as error:
        report(error, script, hindi)
        problem = traceback.format_exception_only(error)[-1].strip()
    finally:
        sys.modules['__main__'] = helper
    print('\n--- Finished with errors ---' if problem
          else '\n--- Finished ---')
    sys.stdout.flush()
    send({'event': 'finished', 'error': problem})


main()
''';
