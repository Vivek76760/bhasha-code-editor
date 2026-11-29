import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug_dart.dart';
import 'spoken.dart';

// Tidies code with the formatter of its own language. Nothing runs until
// the person asks, so it costs no memory the rest of the time.
class FormatProblem implements Exception {
  const FormatProblem(this.words);
  final String words;
}

String _ending(String path) => path.toLowerCase().split('.').last;

Future<String> formatCode(String path, String text) async {
  final end = _ending(path);
  if (isSpokenCode(path) || end == 'bpy' || end == 'brs') {
    throw const FormatProblem(
        'Code written in Indian words cannot be formatted yet.');
  }
  final folder = File(path).parent.path;
  switch (end) {
    case 'dart':
      return _dart(folder, text);
    case 'go':
      const usual = r'D:\devtools\go\bin\gofmt.exe';
      return _pipe('gofmt',
          Platform.isWindows && File(usual).existsSync() ? usual : 'gofmt',
          const [], folder, text);
    case 'rs':
      return _pipe('rustfmt', 'rustfmt',
          const ['--edition', '2021', '--emit', 'stdout'], folder, text);
    case 'c' || 'h' || 'cpp' || 'cc' || 'cxx' || 'hpp':
      return _pipe('clang-format', 'clang-format',
          ['--assume-filename=$path'], folder, text);
    case 'py':
      return _pipe('black', 'black',
          ['-q', '--stdin-filename', path, '-'], folder, text);
    default:
      throw FormatProblem('Formatting .$end files is not ready yet.');
  }
}

// The Dart formatter works on a file, so it gets a copy beside the real
// one, where it finds the project's settings. The copy is removed after.
Future<String> _dart(String folder, String text) async {
  final copy = File('$folder${Platform.pathSeparator}'
      'bhasha_format_${DateTime.now().microsecondsSinceEpoch}.dart');
  try {
    await copy.writeAsString(text);
    await _pipe('dart format', await findDart(), ['format', copy.path],
        folder, '');
    return (await copy.readAsString()).replaceAll('\r\n', '\n');
  } on FileSystemException catch (e) {
    throw FormatProblem('Could not format: ${e.message}');
  } finally {
    if (copy.existsSync()) copy.deleteSync();
  }
}

// Gives the text to a program and returns what it writes back.
Future<String> _pipe(String name, String program, List<String> arguments,
    String folder, String text) async {
  final Process started;
  try {
    started = await Process.start(program, arguments,
        workingDirectory: folder);
  } on ProcessException {
    throw FormatProblem('$name is not installed on this computer.');
  }
  const words = Utf8Decoder(allowMalformed: true);
  final out = started.stdout.transform(words).join();
  final errors = started.stderr.transform(words).join();
  started.stdin.done.catchError((Object _) {});
  started.stdin.add(utf8.encode(text));
  unawaited(started.stdin.close().catchError((Object _) {}));
  final int code;
  try {
    code = await started.exitCode.timeout(const Duration(seconds: 30));
  } on TimeoutException {
    started.kill();
    throw FormatProblem('$name took too long.');
  }
  if (code != 0) {
    final first = (await errors)
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => 'no details');
    throw FormatProblem('Fix this first: $first');
  }
  return (await out).replaceAll('\r\n', '\n');
}
