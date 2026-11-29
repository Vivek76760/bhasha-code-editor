import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'dap.dart';
import 'debugger.dart';
import 'output.dart';
import 'project.dart';

class FlutterDevice {
  const FlutterDevice(this.id, this.name);
  final String id;
  final String name;
}

// The devices this app can run on: Windows, a phone or the browser,
// depending on the folders the project has.
Future<List<FlutterDevice>> flutterDevices(String folder) async {
  final done = await Process.run('flutter', ['devices', '--machine'],
      workingDirectory: folder,
      runInShell: true,
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true));
  final words = '${done.stdout}';
  final start = words.indexOf(RegExp(r'^\[', multiLine: true));
  final end = words.lastIndexOf(']');
  if (start < 0 || end < start) return const [];
  bool has(String name) =>
      Directory('$folder${Platform.pathSeparator}$name').existsSync();
  final found = <FlutterDevice>[];
  for (final item in jsonDecode(words.substring(start, end + 1)) as List) {
    final device = item as Map<String, dynamic>;
    final platform = '${device['targetPlatform']}';
    final kind = platform.startsWith('windows')
        ? 'windows'
        : platform.startsWith('android')
            ? 'android'
            : platform.startsWith('web')
                ? 'web'
                : '';
    if (kind.isEmpty || device['isSupported'] == false || !has(kind)) {
      continue;
    }
    found.add(FlutterDevice('${device['id']}', '${device['name']}'));
  }
  return found;
}

// Flutter apps, through the debug adapter that comes with Flutter.
class FlutterDebug implements DebugBackend {
  FlutterDebug(this.debugger, this.folder, this.program, this.device,
      this.run);

  final Debugger debugger;
  // The project's folder.
  final String folder;
  // The file with main(), from the project's folder.
  final String program;
  final String device;
  // The Output tab.
  final ProgramRun run;

  Process? adapter;
  DapLink? link;
  final Completer<void> ready = Completer<void>();
  // Files that have breakpoints set now.
  final Set<String> lit = {};
  String asked = '';
  bool configured = false;
  bool closed = false;
  int thread = 0;

  Future<void> start() async {
    try {
      final started = await Process.start('flutter', ['debug_adapter'],
          workingDirectory: folder, runInShell: true);
      if (closed) {
        _end(started);
        return;
      }
      adapter = started;
      started.stdin.done.catchError((Object _) {});
      started.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(run.add);
      final dap = DapLink(started.stdout, started.stdin,
          onEvent: event,
          onGone: () => debugger.ended(this, 'The app closed.'));
      link = dap;
      await dap.ask('initialize', {
        'adapterID': 'flutter',
        'pathFormat': 'path',
        'linesStartAt1': true,
        'columnsStartAt1': true,
        'supportsRunInTerminalRequest': false,
      }).timeout(const Duration(seconds: 90));
      // The answer to this comes only after the setting up below.
      guard(dap.ask('launch', {
        'name': 'Bhasha',
        'type': 'dart',
        'request': 'launch',
        'cwd': folder,
        'program': program,
        'toolArgs': ['-d', device],
        'debugSdkLibraries': false,
        'debugExternalPackageLibraries': false,
      }));
      await ready.future.timeout(const Duration(seconds: 90));
      await useBreaks();
      await dap.ask('setExceptionBreakpoints', {
        'filters': ['Unhandled'],
      });
      await dap.ask('configurationDone');
      configured = true;
      // Red dots added while the app is running count too.
      debugger.addListener(changed);
      changed();
    } catch (e) {
      if (!closed) {
        debugger.ended(this, 'Could not start Flutter debugging: $e');
      }
    }
  }

  void event(String name, Map<String, dynamic> body) {
    if (closed) return;
    switch (name) {
      case 'initialized':
        if (!ready.isCompleted) ready.complete();
      case 'output':
        if (body['category'] != 'telemetry') {
          run.add('${body['output'] ?? ''}');
        }
      case 'flutter.appStarted':
        run.add('\nThe app is running. Use the lightning button to see '
            'your changes.\n');
      case 'stopped':
        guard(stopped(body));
      case 'terminated':
        debugger.ended(this, 'The app closed.');
    }
  }

  Future<void> guard(Future<void> work) async {
    try {
      await work;
    } catch (e) {
      if (!closed && link?.gone != true) {
        debugger.ended(this, 'Debugger problem: $e');
      }
    }
  }

  Future<Map<String, dynamic>> ask(String command,
      [Map<String, dynamic> arguments = const {}]) {
    final target = link;
    if (target == null) return Future.error(StateError('Not connected'));
    return target.ask(command, arguments);
  }

  // The breakpoints in this project's files.
  Map<String, List<int>> mine() => {
        for (final item in debugger.breaksFor('dart').entries)
          if (insideFolder(item.key, folder)) item.key: item.value,
      };

  void changed() {
    if (closed || !configured) return;
    if (jsonEncode(mine()) != asked) guard(useBreaks());
  }

  Future<void> useBreaks() async {
    final wanted = mine();
    asked = jsonEncode(wanted);
    for (final path in lit.difference(wanted.keys.toSet()).toList()) {
      await setLines(path, const []);
    }
    for (final item in wanted.entries) {
      await setLines(item.key, item.value);
    }
  }

  Future<void> setLines(String path, List<int> lines) async {
    if (lines.isEmpty) {
      lit.remove(path);
    } else {
      lit.add(path);
    }
    await ask('setBreakpoints', {
      'source': {'path': path},
      'breakpoints': [
        for (final line in lines) {'line': line}
      ],
    });
  }

  Future<void> stopped(Map<String, dynamic> body) async {
    thread = (body['threadId'] as int?) ?? thread;
    final crashed = body['reason'] == 'exception';
    if (crashed) {
      debugger.onNotice
          ?.call('The app has an error: ${body['text'] ?? ''}');
    }
    final answer =
        await ask('stackTrace', {'threadId': thread, 'levels': 50});
    final stack = <Map<String, dynamic>>[];
    int? top;
    var newest = true;
    var own = false;
    for (final item in answer['stackFrames'] as List) {
      final frame = item as Map<String, dynamic>;
      final path = (frame['source'] as Map?)?['path'] as String?;
      final ours = path != null && insideFolder(path, folder);
      if (newest) {
        newest = false;
        own = ours;
      }
      if (path == null || !ours || stack.length == 30) continue;
      top ??= frame['id'] as int;
      stack.add(<String, dynamic>{
        'name': frame['name'] as String,
        'file': path,
        'line': frame['line'] as int,
      });
    }
    // A step went inside Flutter's own code: come back out.
    if (top == null || (!own && !crashed)) {
      await ask(crashed ? 'continue' : 'stepOut', {'threadId': thread});
      return;
    }
    final variables = <List<String>>[];
    final scopes = await ask('scopes', {'frameId': top});
    for (final item in scopes['scopes'] as List) {
      final scope = item as Map<String, dynamic>;
      if (scope['name'] == 'Globals' || scope['expensive'] == true) continue;
      for (final one
          in await children(scope['variablesReference'] as int)) {
        if (variables.length == 100) break;
        variables.add(['${one['name']}', cut(await describe(one))]);
        // Inside a class, show what the object holds too.
        if (one['name'] == 'this') {
          final reference = one['variablesReference'] as int? ?? 0;
          for (final field in await children(reference)) {
            if (variables.length == 100) break;
            variables.add(['${field['name']}', cut(await describe(field))]);
          }
        }
      }
    }
    debugger.paused(
        this,
        PauseInfo(<String, dynamic>{
          'file': stack.first['file'],
          'line': stack.first['line'],
          'variables': variables,
          'stack': stack,
        }));
  }

  Future<List<Map<String, dynamic>>> children(int reference) async {
    if (reference == 0) return const [];
    final answer =
        await ask('variables', {'variablesReference': reference});
    return (answer['variables'] as List).cast<Map<String, dynamic>>();
  }

  // Lists and maps are shown with what is inside them.
  Future<String> describe(Map<String, dynamic> item) async {
    final value = '${item['value'] ?? ''}';
    final reference = item['variablesReference'] as int? ?? 0;
    final many = RegExp(r'^_?\w*(List|Map|Set)\b').hasMatch(value);
    if (!many || reference == 0) return value;
    final parts = [
      for (final child in await children(reference))
        if ('${child['name']}'.startsWith('['))
          '${child['value'] ?? ''}',
    ];
    if (parts.isEmpty) return value;
    return '[${parts.take(20).join(', ')}${parts.length > 20 ? ', ...' : ''}]';
  }

  String cut(String words) =>
      words.length > 120 ? '${words.substring(0, 117)}...' : words;

  // Hot reload, or hot restart which begins the app again.
  void reload(bool restart) {
    if (closed || !configured) return;
    guard(() async {
      try {
        await ask(restart ? 'hotRestart' : 'hotReload', {'reason': 'manual'});
      } on StateError catch (e) {
        run.add('\nCould not reload: ${e.message}\n');
      }
    }());
  }

  @override
  void command(String action, Map<String, List<int>> breaks) {
    guard(() async {
      await useBreaks();
      await ask(
          const {
                'next': 'next',
                'step': 'stepIn',
                'out': 'stepOut',
              }[action] ??
              'continue',
          {'threadId': thread});
    }());
  }

  // Asks Flutter to close the app, then makes sure nothing is left.
  void _end(Process process) {
    final dap = link;
    if (dap != null && !dap.gone) {
      dap.ask('terminate').then((_) {}, onError: (Object _) {});
    }
    var over = false;
    process.exitCode.then((_) => over = true);
    Timer(const Duration(seconds: 6), () {
      dap?.close();
      if (over) return;
      if (Platform.isWindows) {
        Process.run('taskkill', ['/T', '/F', '/PID', '${process.pid}']);
      } else {
        process.kill();
      }
    });
  }

  @override
  void close() {
    if (closed) return;
    closed = true;
    debugger.removeListener(changed);
    run.reload = null;
    run.abandon('\n--- Stopped ---\n');
    final process = adapter;
    if (process != null) _end(process);
  }
}
