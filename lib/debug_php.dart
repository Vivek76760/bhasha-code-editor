import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug_link.dart';
import 'debugger.dart';

const String _phpFolder = r'D:\devtools\php';

// Finds PHP: D:\devtools first, then the PATH.
Future<String> findPhp() async {
  const usual = '$_phpFolder\\php.exe';
  return Platform.isWindows && File(usual).existsSync() ? usual : 'php';
}

// PHP, using Xdebug. Xdebug connects to us on a connection that stays
// inside this computer.
class PhpDebug extends SocketDebug {
  PhpDebug(super.debugger, super.script, {required this.pauseFirst}) {
    giveUp?.cancel();
  }

  // false runs the program without stopping.
  final bool pauseFirst;
  ServerSocket? server;
  Socket? socket;
  bool gone = false;
  final List<int> held = [];
  final Map<String, Completer<_Node>> waiting = {};
  int count = 0;
  final List<String> breakIds = [];

  // Opens the port Xdebug will connect to. Call before starting PHP.
  Future<void> prepare() async {
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    if (closed) {
      await listener.close();
      return;
    }
    server = listener;
    listener.listen((connected) {
      // Only the first connection is the program.
      if (socket != null || closed) {
        connected.destroy();
        return;
      }
      socket = connected;
      giveUp?.cancel();
      connected.listen(receive,
          onDone: lost, onError: (Object _) => lost(), cancelOnError: true);
    });
  }

  @override
  List<String> get arguments {
    const xdebug = '$_phpFolder\\ext\\php_xdebug.dll';
    return [
      if (Platform.isWindows && File(xdebug).existsSync()) ...[
        '-d',
        'zend_extension=$xdebug',
      ],
      for (final setting in [
        'xdebug.mode=debug',
        'xdebug.start_with_request=yes',
        'xdebug.client_host=127.0.0.1',
        'xdebug.client_port=${server?.port ?? 0}',
        'xdebug.log_level=0',
        'display_errors=1',
        'output_buffering=0',
      ]) ...['-d', setting],
      script,
    ];
  }

  // Not used: Xdebug connects to us.
  @override
  RegExp get address => RegExp(r'(?!)');

  @override
  RegExp get noise => RegExp(r'(?!)');

  @override
  String read(String words) => words;

  @override
  Future<void> begin(String url) async {}

  // Each message is: length, zero, XML, zero.
  void receive(List<int> bytes) {
    held.addAll(bytes);
    while (true) {
      final first = held.indexOf(0);
      if (first < 0) return;
      final length = int.tryParse(String.fromCharCodes(held, 0, first));
      if (length == null) {
        fail('Xdebug sent something unexpected');
        return;
      }
      final end = first + 1 + length;
      if (held.length <= end) return;
      final words = utf8.decode(held.sublist(first + 1, end),
          allowMalformed: true);
      held.removeRange(0, end + 1);
      final node = _parse(words);
      if (node == null) continue;
      if (node.name == 'init') {
        guard(start());
      } else if (node.name == 'response') {
        waiting.remove(node.attributes['transaction_id'])?.complete(node);
      }
    }
  }

  // Sends one command to Xdebug and waits for its answer.
  Future<_Node> ask(String command, [String options = '']) {
    final target = socket;
    if (target == null || gone) {
      return Future.error(StateError('Connection closed'));
    }
    final number = '${++count}';
    final answer = Completer<_Node>();
    waiting[number] = answer;
    // Xdebug rejects a command that ends with a space.
    final extra = options.isEmpty ? '' : ' $options';
    target.add(utf8.encode('$command -i $number$extra\u0000'));
    return answer.future;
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

  Future<void> start() async {
    for (final setting in const [
      '-n max_depth -v 2',
      '-n max_children -v 20',
      '-n max_data -v 120',
    ]) {
      await ask('feature_set', setting);
    }
    final breaks = pauseFirst
        ? debugger.breaksFor('php')
        : const <String, List<int>>{};
    await setBreaks(breaks);
    // Without breakpoints, stop at the first line.
    await move(pauseFirst && breaks.isEmpty ? 'step_into' : 'run');
  }

  Future<void> setBreaks(Map<String, List<int>> breaks) async {
    for (final id in breakIds) {
      await ask('breakpoint_remove', '-d $id');
    }
    breakIds.clear();
    for (final item in breaks.entries) {
      for (final line in item.value) {
        final made = await ask(
            'breakpoint_set', '-t line -f ${Uri.file(item.key)} -n $line');
        final id = made.attributes['id'];
        if (id != null) breakIds.add(id);
      }
    }
  }

  String local(String address) {
    try {
      return Uri.parse(address).toFilePath();
    } catch (_) {
      return address;
    }
  }

  // Runs or steps, then shows where the program stopped.
  Future<void> move(String action) async {
    var next = action;
    for (var tries = 0; tries < 30 && !closed; tries++) {
      final answer = await ask(next);
      // A refused command has no status.
      if (answer.attributes['status'] == null) {
        fail('Xdebug did not accept "$next"');
        return;
      }
      if (answer.attributes['status'] != 'break') {
        // The program is done: let PHP close.
        if (!gone) socket?.add(utf8.encode('run -i ${++count}\u0000'));
        return;
      }
      if (await show()) return;
      // A step went into a file outside the project: come back.
      next = 'step_out';
    }
    if (!closed) fail('the program did not stop in this file');
  }

  // false when the program is not stopped in the person's own file.
  Future<bool> show() async {
    final answer = await ask('stack_get');
    final frames = [
      for (final node in answer.children)
        if (node.name == 'stack') node,
    ];
    if (frames.isEmpty) return false;
    final top = local(frames.first.attributes['filename'] ?? '');
    if (!own(top)) return false;
    final stack = <Map<String, dynamic>>[];
    for (final frame in frames) {
      final file = local(frame.attributes['filename'] ?? '');
      if (!own(file) || stack.length == 30) continue;
      final name = frame.attributes['where'] ?? '';
      stack.add(<String, dynamic>{
        'name': name == '{main}' ? 'main' : name,
        'file': file,
        'line': int.tryParse(frame.attributes['lineno'] ?? '') ?? 1,
      });
    }
    final context = await ask('context_get', '-d 0 -c 0');
    final variables = <List<String>>[];
    for (final item in context.children) {
      if (item.name != 'property') continue;
      final name = item.attributes['name'] ?? '';
      // PHP's own names, and ones not given a value yet.
      if (name.startsWith(r'$_') ||
          name == r'$argv' ||
          name == r'$argc' ||
          name == r'$GLOBALS' ||
          item.attributes['type'] == 'uninitialized') {
        continue;
      }
      variables.add([name, cut(describe(item, 0))]);
      if (variables.length == 100) break;
    }
    debugger.paused(
        this,
        PauseInfo(<String, dynamic>{
          'file': top,
          'line': stack.first['line'],
          'variables': variables,
          'stack': stack,
        }));
    return true;
  }

  // Turns Xdebug's description of a value into words.
  String describe(_Node value, int depth) {
    final type = value.attributes['type'] ?? '';
    var words = value.text;
    var received = 0;
    if (value.attributes['encoding'] == 'base64') {
      final bytes = base64.decode(words.replaceAll(RegExp(r'\s'), ''));
      received = bytes.length;
      words = utf8.decode(bytes, allowMalformed: true);
    }
    if (type == 'null') return 'null';
    if (type == 'bool') return words == '1' ? 'true' : 'false';
    if (type == 'string') {
      final size = int.tryParse(value.attributes['size'] ?? '') ?? 0;
      return '"$words${size > received && received > 0 ? '...' : ''}"';
    }
    if (type == 'array' || type == 'object') {
      final inside = [
        for (final node in value.children)
          if (node.name == 'property') node,
      ];
      final total =
          int.tryParse(value.attributes['numchildren'] ?? '') ?? inside.length;
      var list = type == 'array';
      for (var i = 0; i < inside.length; i++) {
        if (inside[i].attributes['name'] != '$i') list = false;
      }
      final parts = <String>[
        for (final node in inside)
          list
              ? describe(node, depth + 1)
              : '${node.attributes['name']}: ${describe(node, depth + 1)}',
        if (total > inside.length) '...',
      ];
      if (list) return '[${parts.join(', ')}]';
      final kind = value.attributes['classname'] ?? '';
      return '${kind.isEmpty ? '' : '$kind '}{${parts.join(', ')}}';
    }
    return words.isEmpty ? type : words;
  }

  String cut(String words) =>
      words.length > 120 ? '${words.substring(0, 117)}...' : words;

  @override
  Future<void> act(String action, Map<String, List<int>> breaks) async {
    await setBreaks(breaks);
    await move(const {
          'next': 'step_over',
          'step': 'step_into',
          'out': 'step_out',
        }[action] ??
        'run');
  }

  @override
  void close() {
    if (closed) return;
    super.close();
    lost();
    server?.close();
    socket?.destroy();
  }
}

// One XML element.
class _Node {
  _Node(this.name, this.attributes);
  final String name;
  final Map<String, String> attributes;
  final List<_Node> children = [];
  String text = '';
}

final RegExp _token = RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>|'
    r'<\?[\s\S]*?\?>|'
    r'<(/?)([\w:.-]+)((?:\s+[\w:.-]+="[^"]*")*)\s*(/?)>|'
    r'([^<]+)');
final RegExp _attribute = RegExp(r'([\w:.-]+)="([^"]*)"');
final RegExp _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|\w+);');

String _plain(String words) => words.replaceAllMapped(_entity, (found) {
      final name = found.group(1)!;
      if (name.startsWith('#')) {
        final code = name.startsWith('#x')
            ? int.parse(name.substring(2), radix: 16)
            : int.parse(name.substring(1));
        return String.fromCharCode(code);
      }
      return const {
            'amp': '&',
            'lt': '<',
            'gt': '>',
            'quot': '"',
            'apos': "'",
          }[name] ??
          found.group(0)!;
    });

// Reads the small, simple XML that Xdebug sends.
_Node? _parse(String words) {
  _Node? root;
  final open = <_Node>[];
  for (final found in _token.allMatches(words)) {
    final data = found.group(1);
    final name = found.group(3);
    final between = found.group(6);
    if (data != null) {
      if (open.isNotEmpty) open.last.text += data;
    } else if (between != null) {
      if (open.isNotEmpty && between.trim().isNotEmpty) {
        open.last.text += _plain(between);
      }
    } else if (name != null) {
      if (found.group(2) == '/') {
        if (open.isNotEmpty) open.removeLast();
        continue;
      }
      final node = _Node(name, {
        for (final pair in _attribute.allMatches(found.group(4)!))
          pair.group(1)!: _plain(pair.group(2)!),
      });
      if (open.isEmpty) {
        root = node;
      } else {
        open.last.children.add(node);
      }
      if (found.group(5) != '/') open.add(node);
    }
  }
  return root;
}
