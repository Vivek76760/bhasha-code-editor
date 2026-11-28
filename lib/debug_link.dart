import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debugger.dart';

// Sends requests and receives events as JSON over a connection that
// stays inside this computer.
class JsonLink {
  JsonLink(this.socket, this.dartStyle, this.onEvent) {
    socket.listen(receive,
        onDone: gone, onError: (Object _) => gone(), cancelOnError: true);
  }

  static Future<JsonLink> open(
    String address, {
    required bool dartStyle,
    required void Function(String method, Map<String, dynamic> data) onEvent,
  }) async {
    final socket = await WebSocket.connect(address,
        compression: CompressionOptions.compressionOff);
    return JsonLink(socket, dartStyle, onEvent);
  }

  final WebSocket socket;
  // Dart and Node number their requests in slightly different ways.
  final bool dartStyle;
  final void Function(String method, Map<String, dynamic> data) onEvent;
  final Map<String, Completer<Map<String, dynamic>>> waiting = {};
  int count = 0;
  bool closed = false;

  Future<Map<String, dynamic>> call(String method,
      [Map<String, dynamic> params = const {}]) {
    if (closed) return Future.error(StateError('Connection closed'));
    final number = ++count;
    final answer = Completer<Map<String, dynamic>>();
    waiting['$number'] = answer;
    socket.add(jsonEncode({
      if (dartStyle) 'jsonrpc': '2.0',
      'id': dartStyle ? '$number' : number,
      'method': method,
      'params': params,
    }));
    return answer.future;
  }

  void receive(dynamic data) {
    if (data is! String) return;
    final message = jsonDecode(data) as Map<String, dynamic>;
    final id = message['id'];
    if (id == null) {
      onEvent(message['method'] as String,
          (message['params'] as Map<String, dynamic>?) ?? const {});
      return;
    }
    final answer = waiting.remove('$id');
    if (answer == null) return;
    final error = message['error'];
    if (error == null) {
      answer.complete(
          (message['result'] as Map<String, dynamic>?) ?? const {});
    } else {
      answer.completeError(StateError('${(error as Map)['message']}'));
    }
  }

  void gone() {
    if (closed) return;
    closed = true;
    for (final answer in waiting.values) {
      answer.completeError(StateError('Connection closed'));
    }
    waiting.clear();
  }

  void close() {
    gone();
    socket.close();
  }
}

// A debugger built into a language's own tools. The program runs in the
// Output tab, and tells where to connect.
abstract class SocketDebug implements DebugBackend {
  SocketDebug(this.debugger, this.script) {
    giveUp = Timer(const Duration(seconds: 60), () {
      if (!closed && link == null) fail('the debugger did not start');
    });
  }

  final Debugger debugger;
  final String script;
  JsonLink? link;
  Timer? giveUp;
  // Ends the program.
  void Function()? kill;
  // Tells the Output tab that the program failed.
  void Function()? markFailed;
  bool closed = false;
  bool connecting = false;
  String seen = '';

  // The words that run the program with its debugger switched on.
  List<String> get arguments;
  // Finds the address to connect to, in what the program writes.
  RegExp get address;
  // Debugger messages that are not shown to the person.
  RegExp get noise;

  Future<void> begin(String url);
  Future<void> act(String action, Map<String, List<int>> breaks);

  // Gets everything the program writes; returns what to show.
  String read(String words) {
    if (!connecting) {
      seen += words;
      final found = address.firstMatch(seen);
      if (found != null) {
        connecting = true;
        seen = '';
        guard(begin(found.group(1)!));
      } else if (seen.length > 4000) {
        seen = seen.substring(seen.length - 2000);
      }
    }
    return words.replaceAll(noise, '');
  }

  Future<void> guard(Future<void> work) async {
    try {
      await work;
    } catch (e) {
      // After the program ends, unanswered requests do not matter.
      if (!closed && link?.closed != true) fail('$e');
    }
  }

  void fail(String words) {
    debugger.ended(this, 'Debugger problem: $words');
  }

  Future<Map<String, dynamic>> call(String method,
      [Map<String, dynamic> params = const {}]) {
    final target = link;
    if (target == null) return Future.error(StateError('Not connected'));
    return target.call(method, params);
  }

  // Is this file the person's own, not part of the language?
  bool own(String path) {
    final folder =
        script.substring(0, script.lastIndexOf(Platform.pathSeparator) + 1);
    final lower = path.toLowerCase();
    return lower.startsWith(folder.toLowerCase()) &&
        !lower.contains('node_modules');
  }

  @override
  void command(String action, Map<String, List<int>> breaks) {
    guard(act(action, breaks));
  }

  @override
  void close() {
    if (closed) return;
    closed = true;
    giveUp?.cancel();
    link?.close();
    kill?.call();
  }
}
