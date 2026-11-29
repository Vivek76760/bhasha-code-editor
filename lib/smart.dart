import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'debug_dart.dart';
import 'project.dart';
import 'spoken.dart';

// Smart help: the language's own server (Language Server Protocol) finds
// better suggestions and renames a name in every file. It is off until the
// person switches it on, because such servers can take much memory.
// Only one server runs at a time.

class SmartProblem implements Exception {
  const SmartProblem(this.words);
  final String words;
}

// One change to a file: from line and place, to line and place.
class Edit {
  Edit(Map<String, dynamic> data)
      : startLine = data['range']['start']['line'] as int,
        startAt = data['range']['start']['character'] as int,
        endLine = data['range']['end']['line'] as int,
        endAt = data['range']['end']['character'] as int,
        words = data['newText'] as String;

  final int startLine, startAt, endLine, endAt;
  final String words;
}

// Places in the text where each line begins.
List<int> _lineStarts(String text) {
  final starts = [0];
  var at = text.indexOf('\n');
  while (at >= 0) {
    starts.add(at + 1);
    at = text.indexOf('\n', at + 1);
  }
  return starts;
}

String applyEdits(String text, List<Edit> edits) {
  final starts = _lineStarts(text);
  int place(int line, int character) => line >= starts.length
      ? text.length
      : (starts[line] + character).clamp(0, text.length);
  // From the end, so earlier places do not move.
  final sorted = [...edits]..sort((a, b) =>
      place(b.startLine, b.startAt) - place(a.startLine, a.startAt));
  var result = text;
  for (final edit in sorted) {
    result = result.replaceRange(place(edit.startLine, edit.startAt),
        place(edit.endLine, edit.endAt), edit.words);
  }
  return result;
}

Map<String, int> _position(String text, int offset) {
  final before = text.substring(0, offset);
  final line = '\n'.allMatches(before).length;
  return {'line': line, 'character': offset - before.lastIndexOf('\n') - 1};
}

// Which server a file needs, or null when there is none.
String? smartLanguage(String path) {
  if (isSpokenCode(path)) return null;
  switch (path.toLowerCase().split('.').last) {
    case 'dart':
      return 'dart';
    case 'go':
      return 'go';
    case 'rs':
      return 'rust';
    case 'c' || 'h' || 'cpp' || 'cc' || 'cxx' || 'hpp':
      return 'c';
    case 'py':
      return 'python';
  }
  return null;
}

const Map<String, String> _install = {
  'dart': 'The Dart server comes with Flutter. Flutter was not found.',
  'go': 'Install it with: go install golang.org/x/tools/gopls@latest',
  'rust': 'Install it with: rustup component add rust-analyzer',
  'c': 'Install clangd.',
  'python': 'Install it with: pip install python-lsp-server',
};

// The folder the server looks at.
String smartRoot(String path) =>
    findProject(path)?.folder ?? File(path).parent.path;

class _Server {
  _Server(this.language, this.root);

  final String language;
  final String root;
  Process? process;
  final List<int> incoming = [];
  final Map<int, Completer<dynamic>> waiting = {};
  int count = 0;
  bool gone = false;
  // Open files -> the text and version the server has.
  final Map<String, (String, int)> sent = {};

  Future<void> start() async {
    var program = 'gopls';
    var arguments = const <String>[];
    switch (language) {
      case 'dart':
        program = await findDart();
        arguments = const ['language-server', '--protocol=lsp'];
      case 'go':
        const usual = r'D:\devtools\gopath\bin\gopls.exe';
        if (Platform.isWindows && File(usual).existsSync()) program = usual;
      case 'rust':
        program = 'rust-analyzer';
      case 'c':
        program = 'clangd';
      case 'python':
        program = 'pylsp';
    }
    final started = await Process.start(program, arguments,
        workingDirectory: root);
    if (gone) {
      started.kill();
      return;
    }
    process = started;
    started.stdin.done.catchError((Object _) {});
    started.stdout.listen(receive,
        onDone: lost, onError: (Object _) => lost(), cancelOnError: true);
    started.stderr.listen((_) {});
    final uri = Uri.directory(root).toString();
    await ask('initialize', {
      'processId': pid,
      'rootUri': uri,
      'workspaceFolders': [
        {'uri': uri, 'name': 'project'}
      ],
      'capabilities': {
        'textDocument': {
          'completion': {
            'completionItem': {'snippetSupport': false},
          },
          'rename': <String, dynamic>{},
        },
        'workspace': {
          'workspaceEdit': {'documentChanges': true},
        },
      },
    }).timeout(const Duration(seconds: 60));
    tell('initialized', <String, dynamic>{});
  }

  void write(Map<String, dynamic> message) {
    final target = process;
    if (target == null || gone) return;
    final body = utf8.encode(jsonEncode({'jsonrpc': '2.0', ...message}));
    target.stdin
        .add(ascii.encode('Content-Length: ${body.length}\r\n\r\n'));
    target.stdin.add(body);
  }

  void tell(String method, Map<String, dynamic> params) =>
      write({'method': method, 'params': params});

  Future<dynamic> ask(String method, Map<String, dynamic> params) {
    if (gone) return Future.error(StateError('The server stopped'));
    final number = ++count;
    final answer = Completer<dynamic>();
    waiting[number] = answer;
    write({'id': number, 'method': method, 'params': params});
    return answer.future;
  }

  void receive(List<int> data) {
    incoming.addAll(data);
    while (true) {
      var start = -1;
      for (var i = 0; i + 3 < incoming.length; i++) {
        if (incoming[i] == 13 &&
            incoming[i + 1] == 10 &&
            incoming[i + 2] == 13 &&
            incoming[i + 3] == 10) {
          start = i + 4;
          break;
        }
      }
      if (start < 0) return;
      final head =
          ascii.decode(incoming.sublist(0, start), allowInvalid: true);
      final found = RegExp(r'Content-Length: (\d+)').firstMatch(head);
      if (found == null) {
        incoming.removeRange(0, start);
        continue;
      }
      final end = start + int.parse(found.group(1)!);
      if (incoming.length < end) return;
      final words = utf8.decode(incoming.sublist(start, end),
          allowMalformed: true);
      incoming.removeRange(0, end);
      handle(jsonDecode(words) as Map<String, dynamic>);
    }
  }

  void handle(Map<String, dynamic> message) {
    final id = message['id'];
    final method = message['method'];
    if (method != null) {
      // The server asks for something: give an empty answer.
      if (id != null) {
        final items = (message['params'] as Map?)?['items'];
        write({
          'id': id,
          'result': method == 'workspace/configuration' && items is List
              ? List<Object?>.filled(items.length, null)
              : null,
        });
      }
      return;
    }
    final answer = waiting.remove(id);
    if (answer == null) return;
    final error = message['error'];
    if (error == null) {
      answer.complete(message['result']);
    } else {
      answer.completeError(StateError('${(error as Map)['message']}'));
    }
  }

  // Gives the server the text as it is in the editor now.
  void sync(String path, String text) {
    final uri = Uri.file(path).toString();
    final had = sent[path];
    if (had == null) {
      sent[path] = (text, 1);
      tell('textDocument/didOpen', {
        'textDocument': {
          'uri': uri,
          'languageId': language == 'c' ? 'cpp' : language,
          'version': 1,
          'text': text,
        },
      });
    } else if (had.$1 != text) {
      sent[path] = (text, had.$2 + 1);
      tell('textDocument/didChange', {
        'textDocument': {'uri': uri, 'version': had.$2 + 1},
        'contentChanges': [
          {'text': text}
        ],
      });
    }
  }

  void lost() {
    if (gone) return;
    gone = true;
    for (final answer in waiting.values) {
      answer.completeError(StateError('The server stopped'));
    }
    waiting.clear();
  }

  void stop() {
    lost();
    process?.kill();
  }
}

class SmartHelp extends ChangeNotifier {
  bool on = false;
  _Server? _server;
  Future<void>? _starting;
  Timer? _waitToAsk;

  // The server's words for one text and cursor place.
  String? forText;
  int forCursor = -1;
  int start = 0;
  List<String> words = const [];

  void switchOff() {
    on = false;
    _waitToAsk?.cancel();
    _server?.stop();
    _server = null;
    forText = null;
    words = const [];
    notifyListeners();
  }

  void switchOn() {
    on = true;
    notifyListeners();
  }

  // The running server for this file; starts it if needed.
  Future<_Server> _for(String path) async {
    final language = smartLanguage(path);
    if (language == null) {
      throw const FormatException('no server');
    }
    final root = smartRoot(path);
    var server = _server;
    if (server == null ||
        server.gone ||
        server.language != language ||
        server.root != root) {
      server?.stop();
      server = _Server(language, root);
      _server = server;
      _starting = server.start();
    }
    try {
      await _starting;
    } catch (_) {
      server.stop();
      throw SmartProblem('Smart help could not start. ${_install[language]}');
    }
    return server;
  }

  // Asks for suggestions a moment after the typing stops.
  void typed(String path, String text, int cursor,
      void Function(String words) problem) {
    _waitToAsk?.cancel();
    if (!on || smartLanguage(path) == null) return;
    if (cursor <= 0 || cursor > text.length || text.length > 200000) return;
    final from = cursor > 80 ? cursor - 80 : 0;
    final typed = RegExp(r'[\p{L}_][\p{L}\p{M}\p{N}_]*$', unicode: true)
        .firstMatch(text.substring(from, cursor));
    // After a dot, or after two letters of a name.
    if (text[cursor - 1] != '.' && (typed == null || typed[0]!.length < 2)) {
      return;
    }
    _waitToAsk = Timer(const Duration(milliseconds: 300), () async {
      try {
        final server = await _for(path);
        server.sync(path, text);
        final answer = await server.ask('textDocument/completion', {
          'textDocument': {'uri': Uri.file(path).toString()},
          'position': _position(text, cursor),
        }).timeout(const Duration(seconds: 20));
        if (!on) return;
        final begin = (typed?[0] ?? '').toLowerCase();
        final items = (answer is Map ? answer['items'] : answer) as List?;
        final sorted = [...(items ?? const []).cast<Map<String, dynamic>>()]
          ..sort((a, b) => '${a['sortText'] ?? a['label']}'
              .compareTo('${b['sortText'] ?? b['label']}'));
        final found = <String>{};
        final name = RegExp(r'^[\p{L}_$][\p{L}\p{M}\p{N}_$]*!?', unicode: true);
        for (final item in sorted) {
          final raw = '${item['filterText'] ?? item['insertText'] ?? item['label']}';
          final word = name.stringMatch(raw.trimLeft());
          if (word == null || !word.toLowerCase().startsWith(begin)) continue;
          if (word == typed?[0]) continue;
          found.add(word);
          if (found.length == 8) break;
        }
        forText = text;
        forCursor = cursor;
        start = cursor - (typed?[0]?.length ?? 0);
        words = found.toList();
        notifyListeners();
      } on SmartProblem catch (e) {
        switchOff();
        problem(e.words);
      } catch (_) {
        // The words from the file are still shown.
      }
    });
  }

  // Every change needed to rename the name at the cursor.
  Future<Map<String, List<Edit>>> rename(String path,
      Map<String, String> openTexts, int cursor, String newName) async {
    try {
      final server = await _for(path);
      for (final item in openTexts.entries) {
        if (smartLanguage(item.key) == server.language &&
            insideFolder(item.key, server.root)) {
          server.sync(item.key, item.value);
        }
      }
      final answer = await server.ask('textDocument/rename', {
        'textDocument': {'uri': Uri.file(path).toString()},
        'position': _position(openTexts[path]!, cursor),
        'newName': newName,
      }).timeout(const Duration(seconds: 90));
      final result = <String, List<Edit>>{};
      void add(String uri, List edits) {
        var file = Uri.parse(uri).toFilePath();
        // Use the editor's own spelling of an open file's path.
        for (final open in openTexts.keys) {
          if (open.toLowerCase() == file.toLowerCase()) file = open;
        }
        // Never change anything outside the project.
        if (!insideFolder(file, server.root)) {
          throw const SmartProblem(
              'The change reaches outside this project, so it was not done.');
        }
        (result[file] ??= []).addAll(
            [for (final one in edits) Edit(one as Map<String, dynamic>)]);
      }

      if (answer is Map && answer['documentChanges'] is List) {
        for (final change in answer['documentChanges'] as List) {
          final document = (change as Map)['textDocument'];
          if (document == null) {
            throw const SmartProblem(
                'This rename also renames files. That is not ready yet.');
          }
          add(document['uri'] as String, change['edits'] as List);
        }
      } else if (answer is Map && answer['changes'] is Map) {
        for (final item in (answer['changes'] as Map).entries) {
          add(item.key as String, item.value as List);
        }
      }
      return result;
    } on SmartProblem {
      rethrow;
    } on TimeoutException {
      throw const SmartProblem('Smart help took too long. Try again.');
    } on StateError catch (e) {
      throw SmartProblem('Cannot rename: ${e.message}');
    }
  }
}

final SmartHelp smartHelp = SmartHelp();
