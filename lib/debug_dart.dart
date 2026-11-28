import 'dart:io';

import 'debug_link.dart';
import 'debugger.dart';

// Windows has dart.bat; the debugger needs the real program behind it.
Future<String> findDart() async {
  if (!Platform.isWindows) return 'dart';
  try {
    final result = await Process.run('where', ['dart']);
    for (final line in '${result.stdout}'.split('\n')) {
      final path = line.trim();
      final lower = path.toLowerCase();
      if (lower.endsWith('.exe')) return path;
      if (lower.endsWith('.bat')) {
        final real = '${path.substring(0, path.lastIndexOf('\\'))}'
            '\\cache\\dart-sdk\\bin\\dart.exe';
        if (File(real).existsSync()) return real;
      }
    }
  } on ProcessException {
    // Fall back to the plain name.
  }
  return 'dart';
}

// Dart, using the debugging service built into Dart itself.
class DartDebug extends SocketDebug {
  DartDebug(super.debugger, super.script);

  String isolate = '';
  String? entry;
  bool atAwait = false;
  final List<String> breakIds = [];

  @override
  List<String> get arguments => [
        '--enable-vm-service=0',
        '--pause-isolates-on-start',
        '--enable-asserts',
        script,
      ];

  @override
  RegExp get address =>
      RegExp(r'service is listening on (http://\S+)\s');

  @override
  RegExp get noise => RegExp(
      r'^(The Dart VM service is listening on \S+|'
      r'The Dart DevTools debugger and profiler is available at: ?\S+)'
      r'\r?\n',
      multiLine: true);

  @override
  Future<void> begin(String url) async {
    final web = Uri.parse(url);
    final slash = web.path.endsWith('/') ? '' : '/';
    link = await JsonLink.open(
        web.replace(scheme: 'ws', path: '${web.path}${slash}ws').toString(),
        dartStyle: true,
        onEvent: event);
    await call('streamListen', {'streamId': 'Debug'});
    // The program may take a moment to be ready.
    for (var tries = 0; tries < 200 && !closed; tries++) {
      final machine = await call('getVM');
      final all = machine['isolates'] as List;
      if (all.isNotEmpty) {
        final id = (all.first as Map)['id'] as String;
        final info = await call('getIsolate', {'isolateId': id});
        final waiting = (info['pauseEvent'] as Map?)?['kind'] == 'PauseStart';
        if (waiting && info['rootLib'] != null) {
          isolate = id;
          await start((info['rootLib'] as Map)['id'] as String);
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!closed) fail('Dart did not get ready');
  }

  Future<void> start(String library) async {
    final breaks = debugger.breaksFor('dart');
    await setBreaks(breaks);
    // Without breakpoints, stop where main begins.
    if (breaks.isEmpty) {
      final root = await call(
          'getObject', {'isolateId': isolate, 'objectId': library});
      for (final function in root['functions'] as List) {
        if ((function as Map)['name'] != 'main') continue;
        final made = await call('addBreakpointAtEntry',
            {'isolateId': isolate, 'functionId': function['id']});
        entry = made['id'] as String;
        break;
      }
    }
    await call('resume', {'isolateId': isolate});
  }

  Future<void> setBreaks(Map<String, List<int>> breaks) async {
    for (final id in breakIds) {
      await call(
          'removeBreakpoint', {'isolateId': isolate, 'breakpointId': id});
    }
    breakIds.clear();
    for (final item in breaks.entries) {
      for (final line in item.value) {
        try {
          final made = await call('addBreakpointWithScriptUri', {
            'isolateId': isolate,
            'scriptUri': Uri.file(item.key).toString(),
            'line': line,
          });
          breakIds.add(made['id'] as String);
        } on StateError catch (e) {
          debugger.onNotice?.call('Breakpoint skipped at line $line: $e');
        }
      }
    }
  }

  void event(String method, Map<String, dynamic> data) {
    if (method != 'streamNotify' || data['streamId'] != 'Debug') return;
    final what = data['event'] as Map<String, dynamic>;
    final kind = what['kind'];
    final id = (what['isolate'] as Map?)?['id'] as String?;
    if (id == null) return;
    if (id != isolate) {
      // Extra isolates the program makes must not stay waiting.
      if (kind == 'PauseStart' && isolate.isNotEmpty) {
        guard(call('resume', {'isolateId': id}));
      }
      return;
    }
    if (kind == 'PauseBreakpoint' ||
        kind == 'PauseException' ||
        kind == 'PauseInterrupted') {
      atAwait = what['atAsyncSuspension'] == true;
      guard(paused());
    }
  }

  Future<void> paused() async {
    final first = entry;
    if (first != null) {
      entry = null;
      await call(
          'removeBreakpoint', {'isolateId': isolate, 'breakpointId': first});
    }
    final answer = await call('getStack', {'isolateId': isolate});
    final stack = <Map<String, dynamic>>[];
    Map<String, dynamic>? top;
    var mine = false;
    var newest = true;
    for (final item in answer['frames'] as List) {
      final frame = item as Map<String, dynamic>;
      final place = frame['location'] as Map<String, dynamic>?;
      if (place == null) continue;
      final source = place['script'] as Map<String, dynamic>;
      final uri = Uri.parse(source['uri'] as String);
      final path = uri.scheme == 'file' ? uri.toFilePath() : null;
      final ownFile = path != null && own(path);
      if (newest) {
        newest = false;
        mine = ownFile;
        top = frame;
      }
      if (!ownFile || stack.length == 30) continue;
      stack.add(<String, dynamic>{
        'name': (frame['function'] as Map?)?['name'] ?? '(code)',
        'file': path,
        'line': (place['line'] as int?) ??
            await lineOf(source['id'] as String, place['tokenPos'] as int),
      });
    }
    // A step went inside Dart's own code: come back out.
    if (!mine || top == null || stack.isEmpty) {
      await call('resume', {'isolateId': isolate, 'step': 'Out'});
      return;
    }
    final variables = <List<String>>[];
    for (final item in (top['vars'] as List?) ?? const []) {
      final name = (item as Map)['name'] as String;
      final value = item['value'] as Map<String, dynamic>;
      if (name.startsWith(':') || value['type'] == 'Sentinel') continue;
      variables.add([name, await describe(value, 0)]);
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
  }

  Future<int> lineOf(String scriptId, int position) async {
    final source = await call(
        'getObject', {'isolateId': isolate, 'objectId': scriptId});
    for (final row in source['tokenPosTable'] as List) {
      final numbers = (row as List).cast<int>();
      for (var i = 1; i + 1 < numbers.length; i += 2) {
        if (numbers[i] == position) return numbers.first;
      }
    }
    return 1;
  }

  Future<String> describe(Map<String, dynamic> value, int depth) async {
    final kind = value['kind'] as String?;
    final words = value['valueAsString'] as String?;
    if (kind == 'String') return cut('"$words"');
    if (words != null) return cut(words);
    final isList = kind != null && kind.endsWith('List');
    if (isList || kind == 'Map' || kind == 'Set') {
      if (depth > 1) return '...';
      final whole = await call('getObject', {
        'isolateId': isolate,
        'objectId': value['id'],
        'offset': 0,
        'count': 20,
      });
      final parts = <String>[];
      if (kind == 'Map') {
        for (final pair in (whole['associations'] as List?) ?? const []) {
          parts.add('${await part((pair as Map)['key'], depth)}: '
              '${await part(pair['value'], depth)}');
        }
      } else {
        for (final item in (whole['elements'] as List?) ?? const []) {
          parts.add(await part(item, depth));
        }
      }
      if (((value['length'] as int?) ?? 0) > 20) parts.add('...');
      final inside = parts.join(', ');
      return cut(isList ? '[$inside]' : '{$inside}');
    }
    return '${(value['class'] as Map?)?['name'] ?? kind} object';
  }

  Future<String> part(dynamic value, int depth) async {
    if (value is! Map<String, dynamic>) return '$value';
    return describe(value, depth + 1);
  }

  String cut(String words) =>
      words.length > 120 ? '${words.substring(0, 117)}...' : words;

  @override
  Future<void> act(String action, Map<String, List<int>> breaks) async {
    await setBreaks(breaks);
    final step = action == 'next'
        ? (atAwait ? 'OverAsyncSuspension' : 'Over')
        : const {'step': 'Into', 'out': 'Out'}[action];
    await call('resume', {
      'isolateId': isolate,
      if (step != null) 'step': step,
    });
  }
}
