import 'dart:convert';

import 'debug_link.dart';
import 'debugger.dart';

// JavaScript and TypeScript, using the debugger built into Node.js.
// Node 24 removes TypeScript's types itself and keeps the line numbers.
class NodeDebug extends SocketDebug {
  NodeDebug(super.debugger, super.script);

  final List<String> breakIds = [];
  // Node's number for each script -> its address.
  final Map<String, String> sources = {};
  bool first = true;

  @override
  List<String> get arguments => ['--inspect-brk=127.0.0.1:0', script];

  @override
  RegExp get address => RegExp(r'Debugger listening on (ws://\S+)\s');

  @override
  RegExp get noise => RegExp(
      r'^(Debugger listening on ws:\S+|For help, see: \S+|'
      r'Debugger attached\.|Waiting for the debugger to disconnect\.\.\.)'
      r'\r?\n',
      multiLine: true);

  @override
  Future<void> begin(String url) async {
    link = await JsonLink.open(url, dartStyle: false, onEvent: event);
    await call('Runtime.enable');
    await call('Debugger.enable');
    await call('NodeRuntime.notifyWhenWaitingForDisconnect',
        {'enabled': true});
    await call('Runtime.runIfWaitingForDebugger');
  }

  void event(String method, Map<String, dynamic> data) {
    if (method == 'Debugger.scriptParsed') {
      sources[data['scriptId'] as String] = data['url'] as String;
    } else if (method == 'Debugger.paused') {
      guard(paused(data));
    } else if (method == 'NodeRuntime.waitingForDisconnect') {
      // The program is done; let Node close.
      link?.close();
    }
  }

  String? pathOf(String url) {
    if (url.startsWith('file:')) return Uri.parse(url).toFilePath();
    if (url.isEmpty || url.startsWith('node:')) return null;
    return url.contains('\\') || url.startsWith('/') ? url : null;
  }

  // At a stop, Node gives only the script's number, not its address.
  String? fileOf(Map<String, dynamic> frame) {
    final id = (frame['location'] as Map)['scriptId'];
    return pathOf(sources[id] ?? frame['url'] as String);
  }

  Future<void> setBreaks(Map<String, List<int>> breaks) async {
    for (final id in breakIds) {
      await call('Debugger.removeBreakpoint', {'breakpointId': id});
    }
    breakIds.clear();
    for (final entry in breaks.entries) {
      // Node itself says how it writes this file's address.
      final answer = await call('Runtime.evaluate', {
        'expression': 'require("url").pathToFileURL('
            '${jsonEncode(entry.key)}).href',
        'includeCommandLineAPI': true,
        'returnByValue': true,
      });
      final url = (answer['result'] as Map)['value'] as String;
      for (final line in entry.value) {
        try {
          final made = await call('Debugger.setBreakpointByUrl',
              {'url': url, 'lineNumber': line - 1, 'columnNumber': 0});
          breakIds.add(made['breakpointId'] as String);
        } on StateError {
          // Two breakpoints on one place, or a line with no code.
        }
      }
    }
  }

  Future<void> paused(Map<String, dynamic> data) async {
    final frames = (data['callFrames'] as List).cast<Map<String, dynamic>>();
    final top = frames.first;
    final path = fileOf(top);
    final line = ((top['location'] as Map)['lineNumber'] as int) + 1;
    if (first) {
      first = false;
      final breaks = debugger.breaksFor('node');
      await setBreaks(breaks);
      // With breakpoints, run on to the first one.
      final here = breaks.entries.any((entry) =>
          entry.key.toLowerCase() == path?.toLowerCase() &&
          entry.value.contains(line));
      if (breaks.isNotEmpty && !here) {
        await call('Debugger.resume');
        return;
      }
    }
    if (path == null || !own(path)) {
      await call('Debugger.stepOut');
      return;
    }
    final variables = await variablesOf(top);
    final stack = <Map<String, dynamic>>[];
    for (final frame in frames) {
      final file = fileOf(frame);
      if (file == null || !own(file) || stack.length == 30) continue;
      final name = frame['functionName'] as String;
      stack.add(<String, dynamic>{
        'name': name.isEmpty ? '(main)' : name,
        'file': file,
        'line': ((frame['location'] as Map)['lineNumber'] as int) + 1,
      });
    }
    debugger.paused(
        this,
        PauseInfo(<String, dynamic>{
          'file': path,
          'line': line,
          'variables': variables,
          'stack': stack,
        }));
  }

  Future<List<List<String>>> variablesOf(Map<String, dynamic> frame) async {
    // Names Node adds to every file.
    const hidden = {
      'exports',
      'require',
      'module',
      '__filename',
      '__dirname'
    };
    final seen = <String>{};
    final result = <List<String>>[];
    for (final scope in frame['scopeChain'] as List) {
      if ((scope as Map)['type'] == 'global') continue;
      final answer = await call('Runtime.getProperties', {
        'objectId': (scope['object'] as Map)['objectId'],
        'ownProperties': true,
        'generatePreview': true,
      });
      for (final item in answer['result'] as List) {
        final name = (item as Map)['name'] as String;
        final value = item['value'] as Map<String, dynamic>?;
        if (value == null ||
            value['type'] == 'function' ||
            hidden.contains(name) ||
            !seen.add(name)) {
          continue;
        }
        result.add([name, describe(value)]);
        if (result.length == 100) return result;
      }
    }
    return result;
  }

  String describe(Map<String, dynamic> value) {
    final type = value['type'];
    if (type == 'string') return cut('"${value['value']}"');
    if (type == 'undefined') return 'undefined';
    if (value['subtype'] == 'null') return 'null';
    final preview = value['preview'] as Map<String, dynamic>?;
    if (preview != null) {
      final list = value['subtype'] == 'array';
      final parts = [
        for (final item in preview['properties'] as List)
          '${list ? '' : '${(item as Map)['name']}: '}'
              '${shown(item as Map<String, dynamic>)}',
        if (preview['overflow'] == true) '...',
      ].join(', ');
      return cut(list ? '[$parts]' : '{$parts}');
    }
    return cut('${value['description'] ?? value['value']}');
  }

  // One item inside a list or object.
  String shown(Map<String, dynamic> item) {
    // Node sends no value for functions.
    if (item['type'] == 'function') return 'function';
    if (item['type'] == 'string') return '"${item['value']}"';
    return '${item['value'] ?? item['type']}';
  }

  String cut(String words) =>
      words.length > 120 ? '${words.substring(0, 117)}...' : words;

  @override
  Future<void> act(String action, Map<String, List<int>> breaks) async {
    await setBreaks(breaks);
    await call(const {
          'next': 'Debugger.stepOver',
          'step': 'Debugger.stepInto',
          'out': 'Debugger.stepOut',
        }[action] ??
        'Debugger.resume');
  }
}
