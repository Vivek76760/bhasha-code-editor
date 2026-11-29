import 'dart:async';
import 'dart:convert';

// Talks to a debug adapter (Debug Adapter Protocol) through its input and
// output. Each message is a length, then JSON.
class DapLink {
  DapLink(Stream<List<int>> from, this.to,
      {required this.onEvent, required this.onGone}) {
    from.listen(_receive,
        onDone: _lost, onError: (Object _) => _lost(), cancelOnError: true);
  }

  final Sink<List<int>> to;
  final void Function(String event, Map<String, dynamic> body) onEvent;
  final void Function() onGone;
  final List<int> _incoming = [];
  final Map<int, Completer<Map<String, dynamic>>> _waiting = {};
  int _count = 0;
  bool gone = false;

  Future<Map<String, dynamic>> ask(String command,
      [Map<String, dynamic> arguments = const {}]) {
    if (gone) return Future.error(StateError('Connection closed'));
    final number = ++_count;
    final answer = Completer<Map<String, dynamic>>();
    _waiting[number] = answer;
    final body = utf8.encode(jsonEncode({
      'seq': number,
      'type': 'request',
      'command': command,
      'arguments': arguments,
    }));
    to.add(ascii.encode('Content-Length: ${body.length}\r\n\r\n'));
    to.add(body);
    return answer.future;
  }

  void _receive(List<int> data) {
    _incoming.addAll(data);
    while (true) {
      var start = -1;
      for (var i = 0; i + 3 < _incoming.length; i++) {
        if (_incoming[i] == 13 &&
            _incoming[i + 1] == 10 &&
            _incoming[i + 2] == 13 &&
            _incoming[i + 3] == 10) {
          start = i + 4;
          break;
        }
      }
      if (start < 0) return;
      // Anything else printed before the length is passed over.
      final head =
          ascii.decode(_incoming.sublist(0, start), allowInvalid: true);
      final found = RegExp(r'Content-Length: (\d+)').firstMatch(head);
      if (found == null) {
        _incoming.removeRange(0, start);
        continue;
      }
      final end = start + int.parse(found.group(1)!);
      if (_incoming.length < end) return;
      final words = utf8.decode(_incoming.sublist(start, end),
          allowMalformed: true);
      _incoming.removeRange(0, end);
      _handle(jsonDecode(words) as Map<String, dynamic>);
    }
  }

  void _handle(Map<String, dynamic> message) {
    if (message['type'] == 'response') {
      final answer = _waiting.remove(message['request_seq']);
      if (answer == null) return;
      if (message['success'] == true) {
        answer.complete(
            (message['body'] as Map<String, dynamic>?) ?? const {});
      } else {
        answer.completeError(StateError('${message['message']}'));
      }
    } else if (message['type'] == 'event') {
      onEvent(message['event'] as String,
          (message['body'] as Map<String, dynamic>?) ?? const {});
    }
  }

  void _lost() {
    if (gone) return;
    close();
    onGone();
  }

  void close() {
    gone = true;
    for (final answer in _waiting.values) {
      answer.completeError(StateError('Connection closed'));
    }
    _waiting.clear();
  }
}
