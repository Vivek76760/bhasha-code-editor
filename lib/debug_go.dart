import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug_link.dart';
import 'debugger.dart';
import 'project.dart';

// Finds Delve, the Go debugger: on the PATH, or in D:\devtools.
Future<String?> findDlv() async {
  if (!Platform.isWindows) return 'dlv';
  final found = await _where('dlv');
  if (found != null) return found;
  const usual = r'D:\devtools\gopath\bin\dlv.exe';
  return File(usual).existsSync() ? usual : null;
}

// Delve needs the go command. Adds D:\devtools when it is not on the PATH.
Future<Map<String, String>> goEnvironment() async {
  if (!Platform.isWindows || await _where('go') != null) return const {};
  const folder = r'D:\devtools\go\bin';
  final name = Platform.environment.keys.firstWhere(
      (key) => key.toLowerCase() == 'path',
      orElse: () => 'PATH');
  return {name: '$folder;${Platform.environment[name] ?? ''}'};
}

Future<String?> _where(String program) async {
  try {
    final result = await Process.run('where', [program]);
    for (final line in '${result.stdout}'.split('\n')) {
      final path = line.trim();
      if (path.toLowerCase().endsWith('.exe')) return path;
    }
  } on ProcessException {
    // Not found.
  }
  return null;
}

// What to build for a _test.go file: the module's package, or without
// go.mod every .go file in the same folder.
List<String> goTestPackage(String script) {
  final folder = File(script).parent;
  var up = folder;
  while (true) {
    if (File('${up.path}${Platform.pathSeparator}go.mod').existsSync()) {
      return const ['.'];
    }
    if (up.parent.path == up.path) break;
    up = up.parent;
  }
  return [
    for (final item in folder.listSync())
      if (item is File && item.path.toLowerCase().endsWith('.go'))
        item.uri.pathSegments.last,
  ];
}

// Go, using Delve. Delve builds the file, then waits for us on a
// connection that stays inside this computer.
class GoDebug extends SocketDebug {
  GoDebug(super.debugger, super.script,
      {required this.pauseFirst, this.project}) {
    // The first build can be slow on an old laptop.
    giveUp?.cancel();
    giveUp = Timer(const Duration(minutes: 5), () {
      if (!closed && socket == null) fail('the debugger did not start');
    });
  }

  // false runs the program without stopping.
  final bool pauseFirst;
  // The module's top folder, when the file belongs to one.
  final String? project;
  final Directory folder = Directory.systemTemp.createTempSync('bhasha_go_');
  Socket? socket;
  bool gone = false;
  final Map<int, Completer<Map<String, dynamic>>> waiting = {};
  int count = 0;
  final List<int> breakIds = [];
  // Stops added only to pause at the start.
  final List<int> entries = [];
  late final bool test = script.toLowerCase().endsWith('_test.go');

  @override
  List<String> get arguments => [
        test ? 'test' : 'debug',
        if (test)
          ...goTestPackage(script)
        else if (project != null)
          '.'
        else
          script,
        '--headless',
        '--api-version=2',
        '--listen=127.0.0.1:0',
        '--output=${folder.path}${Platform.pathSeparator}program.exe',
        if (test) ...['--', '-test.v'],
      ];

  @override
  RegExp get address => RegExp(r'API server listening at: (\S+)\s');

  @override
  RegExp get noise => RegExp(
      r'^(API server listening at: \S+|'
      r'Process \d+ has exited with status \d+)\r?\n',
      multiLine: true);

  @override
  Future<void> begin(String found) async {
    final colon = found.lastIndexOf(':');
    final connected = await Socket.connect(
        found.substring(0, colon), int.parse(found.substring(colon + 1)));
    if (closed) {
      connected.destroy();
      return;
    }
    socket = connected;
    giveUp?.cancel();
    connected
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(receive,
            onDone: lost, onError: (Object _) => lost(), cancelOnError: true);

    final breaks = pauseFirst
        ? debugger.breaksFor('go')
        : const <String, List<int>>{};
    await setBreaks(breaks);
    // Without breakpoints, stop where main begins.
    // A test file has no main of its own: stop at its tests.
    if (pauseFirst && breaks.isEmpty) {
      for (final name in test ? await testNames() : const ['main.main']) {
        final made = await ask('CreateBreakpoint', {
          'Breakpoint': {'functionName': name}
        });
        entries.add((made['Breakpoint'] as Map)['id'] as int);
      }
    }
    await move('continue');
  }

  // The full names of the Test functions written in this file.
  Future<List<String>> testNames() async {
    final own = [
      for (final found
          in RegExp(r'^func\s+(Test\w*)\s*\(', multiLine: true, unicode: true)
              .allMatches(await File(script).readAsString()))
        if (found.group(1) != 'TestMain') found.group(1)!,
    ];
    if (own.isEmpty) return const [];
    final answer =
        await ask('ListFunctions', {'Filter': '\\.(${own.join('|')})\$'});
    return [for (final name in (answer['Funcs'] as List?) ?? const []) name as String];
  }

  // Sends one request to Delve and waits for its answer.
  Future<Map<String, dynamic>> ask(String method,
      [Map<String, dynamic> params = const {}]) {
    final target = socket;
    if (target == null || gone) {
      return Future.error(StateError('Connection closed'));
    }
    final number = ++count;
    final answer = Completer<Map<String, dynamic>>();
    waiting[number] = answer;
    target.add(utf8.encode('${jsonEncode({
          'method': 'RPCServer.$method',
          'params': [params],
          'id': number,
        })}\n'));
    return answer.future;
  }

  void receive(String line) {
    final message = jsonDecode(line) as Map<String, dynamic>;
    final answer = waiting.remove(message['id']);
    if (answer == null) return;
    final error = message['error'];
    if (error == null) {
      answer.complete(
          (message['result'] as Map<String, dynamic>?) ?? const {});
    } else {
      answer.completeError(StateError('$error'));
    }
  }

  void lost() {
    if (gone) return;
    gone = true;
    for (final answer in waiting.values) {
      answer.completeError(StateError('Connection closed'));
    }
    waiting.clear();
  }

  @override
  Future<void> guard(Future<void> work) async {
    try {
      await work;
    } catch (e) {
      // After the program ends, unanswered requests do not matter.
      if (!closed && !gone) fail('$e');
    }
  }

  Future<void> setBreaks(Map<String, List<int>> breaks) async {
    for (final id in breakIds) {
      await ask('ClearBreakpoint', {'Id': id});
    }
    breakIds.clear();
    for (final item in breaks.entries) {
      for (final line in item.value) {
        try {
          final made = await ask('CreateBreakpoint', {
            'Breakpoint': {
              'file': item.key.replaceAll('\\', '/'),
              'line': line,
            }
          });
          breakIds.add((made['Breakpoint'] as Map)['id'] as int);
        } on StateError catch (e) {
          // Another file, or a line with no code.
          if (item.key.toLowerCase() == script.toLowerCase()) {
            debugger.onNotice?.call('Breakpoint skipped at line $line: $e');
          }
        }
      }
    }
  }

  String local(String file) => file.replaceAll('/', Platform.pathSeparator);

  // The person's own files: the opened file, or the whole project.
  bool isScript(String file) {
    final own = project;
    if (own != null && !test) return insideFolder(local(file), own);
    return local(file).toLowerCase() == script.toLowerCase();
  }

  // The path as the editor knows it.
  String shown(String file) =>
      local(file).toLowerCase() == script.toLowerCase()
          ? script
          : local(file);

  // Runs or steps, then shows where the program stopped.
  Future<void> move(String action) async {
    var next = action;
    for (var tries = 0; tries < 30 && !closed; tries++) {
      final answer = await ask('Command', {'name': next});
      final state = answer['State'] as Map<String, dynamic>;
      if (state['exited'] == true) {
        if ((state['exitStatus'] ?? 0) != 0) markFailed?.call();
        await finish();
        return;
      }
      for (final id in entries) {
        await ask('ClearBreakpoint', {'Id': id});
      }
      entries.clear();
      final thread = state['currentThread'] as Map<String, dynamic>?;
      if (thread == null) {
        next = 'continue';
        continue;
      }
      final name =
          ((thread['breakPoint'] as Map?)?['name'] as String?) ?? '';
      final crashed = name == 'unrecovered-panic' ||
          name == 'runtime-fatal-throw';
      if (!crashed && !isScript(thread['file'] as String)) {
        // A step went outside this file: come back out.
        final running = (thread['function'] as Map?)?['name'];
        next = running == 'runtime.main' || running == 'runtime.goexit'
            ? 'continue'
            : 'stepOut';
        continue;
      }
      if (await show()) return;
      next = 'continue';
    }
    if (!closed) fail('the program did not stop in this file');
  }

  // The program is done: let Delve close.
  Future<void> finish() async {
    try {
      await ask('Detach', {'Kill': true});
    } on StateError {
      // Delve has already closed.
    }
    lost();
    socket?.destroy();
  }

  static const Map<String, dynamic> loading = {
    'FollowPointers': true,
    'MaxVariableRecurse': 2,
    'MaxStringLen': 120,
    'MaxArrayValues': 20,
    'MaxStructFields': -1,
  };

  // false when no part of this file is in the call stack.
  Future<bool> show() async {
    final answer = await ask('Stacktrace', {'Id': -1, 'Depth': 50});
    final frames =
        (answer['Locations'] as List).cast<Map<String, dynamic>>();
    final stack = <Map<String, dynamic>>[];
    int? top;
    for (var i = 0; i < frames.length; i++) {
      final file = frames[i]['file'] as String;
      if (!isScript(file) || stack.length == 30) continue;
      top ??= i;
      stack.add(<String, dynamic>{
        'name': ((frames[i]['function'] as Map?)?['name'] as String? ??
                '(code)')
            .replaceFirst('main.', ''),
        'file': shown(file),
        'line': frames[i]['line'] as int,
      });
    }
    if (top == null) return false;
    final scope = {'GoroutineID': -1, 'Frame': top};
    final given =
        await ask('ListFunctionArgs', {'Scope': scope, 'Cfg': loading});
    final made =
        await ask('ListLocalVars', {'Scope': scope, 'Cfg': loading});
    final variables = <List<String>>[];
    final seen = <String>{};
    for (final item in [
      ...(given['Args'] as List?) ?? const [],
      ...(made['Variables'] as List?) ?? const [],
    ]) {
      final value = item as Map<String, dynamic>;
      final name = value['name'] as String;
      // Names starting with ~ are Go's own.
      if (name.startsWith('~') || !seen.add(name)) continue;
      variables.add([name, cut(describe(value, 0))]);
      if (variables.length == 100) break;
    }
    debugger.paused(
        this,
        PauseInfo(<String, dynamic>{
          'file': stack.first['file'],
          'line': stack.first['line'],
          'variables': variables,
          'stack': stack,
        }));
    return true;
  }

  // Turns Delve's description of a value into words.
  String describe(Map<String, dynamic> value, int depth) {
    final unreadable = value['unreadable'] as String? ?? '';
    if (unreadable.isNotEmpty) return '(cannot read)';
    // Go's own numbers for the kinds of values.
    final kind = value['kind'] as int? ?? 0;
    final words = value['value'] as String? ?? '';
    final inside = [
      for (final item in (value['children'] as List?) ?? const [])
        item as Map<String, dynamic>,
    ];
    final length = value['len'] as int? ?? 0;
    final type = (value['type'] as String? ?? '').replaceFirst('main.', '');
    if (depth > 2) return '...';
    switch (kind) {
      case 24: // string
        // Delve sends only the start of a long string.
        final more = length > utf8.encode(words).length ? '...' : '';
        return '"$words$more"';
      case 17 || 23: // array, slice
        final parts = [for (final item in inside) describe(item, depth + 1)];
        if (length > inside.length) parts.add('...');
        return '[${parts.join(', ')}]';
      case 21: // map: keys and values take turns
        final parts = [
          for (var i = 0; i + 1 < inside.length; i += 2)
            '${describe(inside[i], depth + 1)}: '
                '${describe(inside[i + 1], depth + 1)}',
        ];
        if (length > parts.length) parts.add('...');
        return '{${parts.join(', ')}}';
      case 25: // struct
        final parts = [
          for (final item in inside)
            '${item['name']}: ${describe(item, depth + 1)}',
        ];
        return '$type {${parts.join(', ')}}';
      case 22: // pointer
        if (inside.isEmpty || (inside.first['addr'] ?? 0) == 0) return 'nil';
        if (inside.first['onlyAddr'] == true) return 'pointer';
        return '&${describe(inside.first, depth + 1)}';
      case 20: // interface
        if (inside.isEmpty || (inside.first['kind'] ?? 0) == 0) return 'nil';
        return describe(inside.first, depth + 1);
    }
    return words.isNotEmpty ? words : type;
  }

  String cut(String words) =>
      words.length > 120 ? '${words.substring(0, 117)}...' : words;

  @override
  Future<void> act(String action, Map<String, List<int>> breaks) async {
    await setBreaks(breaks);
    await move(const {
          'next': 'next',
          'step': 'step',
          'out': 'stepOut',
        }[action] ??
        'continue');
  }

  @override
  void close() {
    if (closed) return;
    super.close();
    lost();
    socket?.destroy();
    try {
      // Delve removes the built program itself; this removes the folder.
      folder.deleteSync();
    } on FileSystemException {
      // Still in use; Windows will clear it with other temporary files.
    }
  }
}
