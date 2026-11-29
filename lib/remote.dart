import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'theme.dart';

// Files on another computer, through the ssh program that comes with
// Windows. The login is by SSH key: this app never asks for a password
// and never stores one.

class Server {
  const Server(this.host, this.port, this.keyFile);

  // name@address, or a name from the person's ssh settings.
  final String host;
  final String port;
  final String keyFile;

  // Only plain names, so nothing can pass itself off as an ssh setting.
  static bool plainHost(String host) =>
      RegExp(r'^(?!-)[\w.-]+(@[\w.:-]+)?$').hasMatch(host) &&
      !host.contains('@-');

  List<String> get options => [
        if (port.isNotEmpty) ...['-p', port],
        if (keyFile.isNotEmpty) ...['-i', keyFile],
      ];
}

class RemoteFile {
  RemoteFile(this.server, this.path, this.bytes);
  final Server server;
  final String path;
  // What the server had when last read or saved.
  List<int> bytes;
}

// Copy on this computer -> the file on the server.
final Map<String, RemoteFile> _open = {};
Directory? _copies;
int _made = 0;

bool isRemote(String path) => _open.containsKey(path.toLowerCase());

// Where the file really is, for the tab's name.
String? remoteName(String path) {
  final file = _open[path.toLowerCase()];
  return file == null ? null : '${file.server.host}:${file.path}';
}

// Removes the copy of a closed file.
void forgetRemote(String path) {
  if (_open.remove(path.toLowerCase()) == null) return;
  try {
    File(path).parent.deleteSync(recursive: true);
  } on FileSystemException {
    // Removed when the app closes.
  }
}

void removeRemoteCopies() {
  _open.clear();
  try {
    _copies?.deleteSync(recursive: true);
  } on FileSystemException {
    // Windows will clear it with other temporary files.
  }
  _copies = null;
}

// Puts a word in quotes for the server's shell.
String _quote(String words) => "'${words.replaceAll("'", "'\\''")}'";

class _Answer {
  const _Answer(this.code, this.out, this.errors);
  final int code;
  final List<int> out;
  final String errors;
}

Future<_Answer> _ssh(Server server, String command,
    [List<int> input = const []]) async {
  final Process started;
  try {
    started = await Process.start('ssh', [
      '-o',
      'BatchMode=yes',
      '-o',
      'ConnectTimeout=15',
      ...server.options,
      server.host,
      command,
    ]);
  } on ProcessException {
    return const _Answer(-1, [], 'Windows OpenSSH (ssh) was not found.');
  }
  final out = started.stdout.fold<List<int>>([], (all, more) => all..addAll(more));
  final errors =
      started.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
  started.stdin.done.catchError((Object _) {});
  started.stdin.add(input);
  unawaited(started.stdin.close().catchError((Object _) {}));
  try {
    final code = await started.exitCode.timeout(const Duration(seconds: 90));
    return _Answer(code, await out, await errors);
  } on TimeoutException {
    started.kill();
    return const _Answer(-1, [], 'The server took too long.');
  }
}

String _why(_Answer answer) {
  final words = answer.errors.trim();
  if (words.contains('IDENTIFICATION HAS CHANGED')) {
    return 'Warning: this server\'s identity has changed. Check its address '
        'before connecting.';
  }
  if (words.contains('Host key verification failed')) {
    return 'This server is new to this computer. Press "SSH terminal" '
        'once, answer yes, then try again.';
  }
  if (words.contains('UNPROTECTED PRIVATE KEY')) {
    return 'Windows lets other users read this key file, so ssh refuses it.';
  }
  if (words.contains('Permission denied (')) {
    return 'The server did not accept the login. Choose your key file.';
  }
  return words.isEmpty ? 'The server said no (code ${answer.code}).'
      : words.split('\n').last;
}

const int _limit = 1024 * 1024;

// Brings a file here. Returns the path of the copy, or throws the reason.
Future<String> _fetch(Server server, String path) async {
  for (final item in _open.entries) {
    if (item.value.path == path &&
        item.value.server.host == server.host &&
        item.value.server.port == server.port) {
      return item.key;
    }
  }
  final file = _quote(path);
  final answer = await _ssh(
      server, '[ \$(wc -c < $file) -le $_limit ] && cat < $file');
  if (answer.code != 0) {
    throw answer.errors.trim().isEmpty
        ? 'This file is over 1 MB or cannot be read.'
        : _why(answer);
  }
  if (answer.out.contains(0)) throw 'This is not a text file.';
  final copies =
      _copies ??= Directory.systemTemp.createTempSync('bhasha_remote_');
  final name = path
      .substring(path.lastIndexOf('/') + 1)
      .replaceAll(RegExp(r'[<>:"\\|?*]'), '_');
  final folder = Directory('${copies.path}${Platform.pathSeparator}${++_made}')
    ..createSync();
  final copy = '${folder.path}${Platform.pathSeparator}$name';
  File(copy).writeAsBytesSync(answer.out);
  _open[copy.toLowerCase()] = RemoteFile(server, path, answer.out);
  return copy;
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// Sends a saved file back. Returns null, or why it was not sent.
Future<String?> sendBack(String copy, List<int> bytes) async {
  if (!_sending.add(copy)) return 'Still saving the last change. Try again.';
  try {
    return await _send(copy, bytes);
  } finally {
    _sending.remove(copy);
  }
}

final Set<String> _sending = {};

Future<String?> _send(String copy, List<int> bytes) async {
  final remote = _open[copy.toLowerCase()];
  if (remote == null) return null;
  final file = _quote(remote.path);
  // Do not wipe out a change someone else made on the server.
  final now = await _ssh(remote.server, 'cat < $file');
  if (now.code != 0) return 'Not saved to the server: ${_why(now)}';
  if (!_same(now.out, remote.bytes) && !_same(now.out, bytes)) {
    return 'Not saved: the file changed on the server. Copy your changes, '
        'close it and open it again.';
  }
  // Written beside the file first and counted, so a lost connection
  // cannot leave half a file. If the last step fails, that copy is kept.
  final extra = _quote('${remote.path}.bhasha_tmp');
  final answer = await _ssh(
      remote.server,
      'cat > $extra && [ \$(wc -c < $extra) -eq ${bytes.length} ] '
      '|| { rm -f $extra; exit 1; }; '
      'cat < $extra > $file && rm -f $extra',
      bytes);
  if (answer.code != 0) return 'Not saved to the server: ${_why(answer)}';
  remote.bytes = [...bytes];
  return null;
}

// The server typed last, kept only while the app is open.
String _lastHost = '';
String _lastPort = '';
String _lastKey = '';
String _lastFolder = '';

// A window to look through a server's folders and open files.
class RemoteDialog extends StatefulWidget {
  const RemoteDialog({
    super.key,
    required this.onOpen,
    required this.onTerminal,
  });

  final void Function(String copy) onOpen;
  final void Function(Server server) onTerminal;

  @override
  State<RemoteDialog> createState() => _RemoteDialogState();
}

class _RemoteDialogState extends State<RemoteDialog> {
  final host = TextEditingController(text: _lastHost);
  final port = TextEditingController(text: _lastPort);
  final keyFile = TextEditingController(text: _lastKey);
  final folder = TextEditingController(text: _lastFolder);
  List<String> items = const [];
  String note = '';
  bool busy = false;

  @override
  void dispose() {
    for (final one in [host, port, keyFile, folder]) {
      one.dispose();
    }
    super.dispose();
  }

  Server? server() {
    final name = host.text.trim();
    final number = port.text.trim();
    if (!Server.plainHost(name)) {
      setState(() => note = 'Write the server as name@address.');
      return null;
    }
    if (number.isNotEmpty && int.tryParse(number) == null) {
      setState(() => note = 'The port must be a number.');
      return null;
    }
    var key = keyFile.text.trim();
    // "Copy as path" in Windows adds quotes.
    if (key.length > 1 && key.startsWith('"') && key.endsWith('"')) {
      key = key.substring(1, key.length - 1);
    }
    _lastHost = name;
    _lastPort = number;
    _lastKey = key;
    return Server(name, number, key);
  }

  Future<void> list([String? wanted]) async {
    final target = server();
    if (target == null || busy) return;
    if (wanted != null) folder.text = wanted;
    final asked = folder.text.trim().isEmpty ? '.' : folder.text.trim();
    setState(() {
      busy = true;
      note = 'Connecting...';
    });
    final answer = await _ssh(
        target, 'cd ${_quote(asked)} && pwd && ls -1Ap');
    if (!mounted) return;
    setState(() {
      busy = false;
      if (answer.code != 0) {
        note = _why(answer);
        return;
      }
      final lines = const LineSplitter()
          .convert(utf8.decode(answer.out, allowMalformed: true));
      folder.text = lines.isEmpty ? asked : lines.first;
      _lastFolder = folder.text;
      items = lines.skip(1).toList()
        ..sort((a, b) {
          final folders = (b.endsWith('/') ? 1 : 0) - (a.endsWith('/') ? 1 : 0);
          return folders != 0 ? folders : a.compareTo(b);
        });
      note = items.isEmpty ? 'This folder is empty.' : '';
    });
  }

  Future<void> choose(String item) async {
    final base = folder.text.endsWith('/') ? folder.text : '${folder.text}/';
    if (item.endsWith('/')) {
      await list('$base${item.substring(0, item.length - 1)}');
      return;
    }
    final target = server();
    if (target == null || busy) return;
    setState(() {
      busy = true;
      note = 'Opening $item...';
    });
    try {
      final copy = await _fetch(target, '$base$item');
      if (!mounted) return;
      Navigator.pop(context);
      widget.onOpen(copy);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          note = '$e';
        });
      }
    }
  }

  void up() {
    final now = folder.text;
    final cut = now.lastIndexOf('/');
    if (cut >= 0 && now != '/') list(cut == 0 ? '/' : now.substring(0, cut));
  }

  Widget field(TextEditingController controller, String label) => TextField(
        controller: controller,
        onSubmitted: (_) => list(),
        decoration: InputDecoration(labelText: label, isDense: true),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Files on a server (SSH)'),
      content: SizedBox(
        width: 560,
        height: 460,
        child: Column(
          children: [
            field(host, 'Server: name@address'),
            field(keyFile, 'Key file (if you use one)'),
            field(port, 'Port (only if not 22)'),
            Row(
              children: [
                Expanded(child: field(folder, 'Folder (empty = home)')),
                smallButton(Icons.arrow_upward, 'Folder above', up),
                smallButton(Icons.refresh, 'Show the folder', () => list()),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text(note, style: const TextStyle(color: Colors.white70)),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: items.length,
                itemBuilder: (_, i) => ListTile(
                  dense: true,
                  leading: Icon(
                      items[i].endsWith('/')
                          ? Icons.folder
                          : Icons.description_outlined,
                      color: items[i].endsWith('/') ? folderColor : accent,
                      size: 18),
                  title: Text(items[i]),
                  onTap: () => choose(items[i]),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: busy ? null : () {
              final target = server();
              if (target == null) return;
              Navigator.pop(context);
              widget.onTerminal(target);
            },
            child: const Text('SSH terminal')),
        TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('Close')),
        TextButton(onPressed: () => list(), child: const Text('Connect')),
      ],
    );
  }
}
