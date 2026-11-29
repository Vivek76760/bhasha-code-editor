import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug_c.dart';
import 'debug_dart.dart';
import 'debug_dotnet.dart';
import 'debug_go.dart';
import 'debug_java.dart';
import 'debug_lua.dart';
import 'debug_php.dart';
import 'debug_ruby.dart';
import 'debugger.dart' show debugLanguage;
import 'extensions.dart' show pythonWords, rustWords;
import 'project.dart';
import 'rust_words.dart';
import 'spoken.dart';

// Finds errors with each language's own tool. The tool runs only for a
// moment and then closes, so nothing heavy stays in memory. The file is
// checked, never run.

class Problem {
  const Problem(this.line, this.message);
  final int line;
  final String message;
}

class CheckResult {
  const CheckResult(this.problems, [this.note]);
  final List<Problem> problems;
  // Why the file could not be checked, or null.
  final String? note;
}

bool canCheck(String path) => debugLanguage(path) != null;

// These take long on an old laptop, so they are checked only on save.
bool slowCheck(String path) =>
    const {'dart', 'dotnet', 'kotlin'}.contains(debugLanguage(path));

// These only look at the one file and are quick, so text that is not yet
// saved can be checked while it is being typed.
bool liveCheck(String path) => const {'python', 'node', 'ruby', 'php', 'lua'}
    .contains(debugLanguage(path));

// With "text", a temporary copy holding it is checked instead of the file.
Future<CheckResult> checkFile(String path, {String? text}) async {
  Directory? folder;
  try {
    folder = Directory.systemTemp.createTempSync('bhasha_check_');
    final ending = realEnding(path);
    if (text == null && ending == null) {
      return await _check(path, folder.path);
    }
    var name = path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
    var words = text ?? await File(path).readAsString();
    if (ending != null) {
      // Indian words are changed first; the copy is what gets checked.
      final table = wordsFor(path);
      if (table.isEmpty) {
        return const CheckResult([],
            'Not checked: install the Indian code words add-on (puzzle icon).');
      }
      words = translateCode(words, ending, table);
      name = realName(name);
    }
    final typed = Directory('${folder.path}${Platform.pathSeparator}typed')
      ..createSync();
    final copy = File('${typed.path}${Platform.pathSeparator}$name')
      ..writeAsStringSync(words);
    final done = await _check(copy.path, folder.path);
    if (ending == null) return done;
    return CheckResult([
      for (final problem in done.problems)
        Problem(problem.line, ownNames(problem.message)),
    ], done.note);
  } on ProcessException catch (e) {
    return CheckResult(const [], 'Not checked: ${e.executable} was not found.');
  } on TimeoutException {
    return const CheckResult([], 'Not checked: it took too long.');
  } catch (e) {
    return CheckResult(const [], 'Not checked: $e');
  } finally {
    try {
      folder?.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows will clear it with other temporary files.
    }
  }
}

class _Done {
  const _Done(this.code, this.words);
  final int code;
  final String words;
}

Future<_Done> _run(
  String program,
  List<String> arguments,
  String folder, {
  Map<String, String> environment = const {},
  String? input,
}) async {
  final process = await Process.start(program, arguments,
      workingDirectory: folder,
      environment: {...environment, 'PYTHONUTF8': '1'});
  process.stdin.done.catchError((Object _) {});
  if (input != null) process.stdin.add(utf8.encode(input));
  process.stdin.close().catchError((Object _) {});
  Future<String> read(Stream<List<int>> stream) =>
      stream.transform(const Utf8Decoder(allowMalformed: true)).join();
  final output = read(process.stdout);
  final errors = read(process.stderr);
  final int code;
  try {
    code = await process.exitCode.timeout(const Duration(minutes: 2));
  } on TimeoutException {
    if (Platform.isWindows) {
      await Process.run('taskkill', ['/T', '/F', '/PID', '${process.pid}']);
    } else {
      process.kill();
    }
    rethrow;
  }
  final words = await Future.wait([output, errors])
      .timeout(const Duration(seconds: 2));
  return _Done(code, words.join('\n').replaceAll('\r', ''));
}

// Turns what a tool wrote into a result.
CheckResult _result(_Done done, List<Problem> found) {
  if (done.code == 0) return const CheckResult([]);
  if (found.isEmpty) {
    final first = done.words
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => 'no details');
    return CheckResult(const [],
        'Not checked: ${first.length > 150 ? first.substring(0, 150) : first}');
  }
  final lines = <int>{};
  final problems = [
    // One message for each line is enough.
    for (final one in found)
      if (lines.add(one.line)) one,
  ]..sort((a, b) => a.line.compareTo(b.line));
  return CheckResult(problems.take(50).toList());
}

// Lines such as "file.c:3:5: error: words".
List<Problem> _colonErrors(String words, String name,
    {bool mustSayError = true}) {
  final pattern = RegExp(
      '(?:^|[\\\\/ ])${RegExp.escape(name)}:(\\d+):(?:\\d+:)? *(.*)\$',
      multiLine: true,
      caseSensitive: false);
  final kind = RegExp(r'^(?:fatal )?error(?:\[\w+\])?: *');
  return [
    for (final found in pattern.allMatches(words))
      if (!mustSayError || kind.hasMatch(found.group(2)!))
        Problem(int.parse(found.group(1)!),
            found.group(2)!.replaceFirst(kind, '')),
  ];
}

// Reads Python without running it. Words of other languages are changed
// first, the same way as when the program runs.
const String _pythonCheck = r'''
import io, json, sys, tokenize, unicodedata

def plain(word):
    word = unicodedata.normalize('NFD', word)
    for mark in ('\u093c', '\u200c', '\u200d'):
        word = word.replace(mark, '')
    return unicodedata.normalize('NFC', word)

def translate(source, words):
    table = {plain(key): value for key, value in words.items()}
    lines = io.StringIO(source).readline
    changes = []
    for token in tokenize.generate_tokens(lines):
        if token.type == tokenize.NAME:
            real = table.get(plain(token.string))
            if real:
                changes.append((token.start, token.end, real))
    text = source.split('\n')
    for (row, start), (_, end), real in reversed(changes):
        line = text[row - 1]
        text[row - 1] = line[:start] + real + line[end:]
    return '\n'.join(text)

script = sys.argv[1]
words = json.loads(sys.stdin.buffer.read().decode('utf-8') or '{}')
try:
    with open(script, encoding='utf-8-sig') as file:
        source = file.read()
    if script.lower().endswith('.bpy'):
        source = translate(source, words)
    compile(source, script, 'exec', dont_inherit=True)
except SyntaxError as problem:
    print('%d:%s' % (problem.lineno or 1, problem.msg))
    sys.exit(1)
except tokenize.TokenError as problem:
    print('%d:%s' % (problem.args[1][0], problem.args[0]))
    sys.exit(1)
''';

// Reads TypeScript without running it.
const String _typeScriptCheck = r'''
const fs = require('fs');
const { stripTypeScriptTypes } = require('node:module');
try {
  stripTypeScriptTypes(fs.readFileSync(process.argv[2], 'utf8'));
} catch (e) {
  // Features that cannot be debugged are not mistakes in the code.
  if (e.code === 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX') process.exit(0);
  const line = /^[^\n]*:(\d+)/.exec(String(e.stack));
  console.log((line ? line[1] : 1) + ':' + e.message.split('\n')[0]);
  process.exit(1);
}
''';

// "line:words", as written by the two checks above.
List<Problem> _numbered(String words) => [
      for (final found
          in RegExp(r'^(\d+):(.*)$', multiLine: true).allMatches(words))
        Problem(int.parse(found.group(1)!), found.group(2)!),
    ];

// A file of a project is checked with the whole project, because it may
// use things written in the other files.
Future<CheckResult?> _checkProject(
    Project project, String path, String out) async {
  final name = path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
  if (project.kind == 'cargo') {
    final done = await _run(
        'cargo', ['check', '--message-format=short'], project.folder);
    return _result(done, _colonErrors(done.words, name));
  }
  if (project.kind == 'go') {
    const usual = r'D:\devtools\go\bin\go.exe';
    final done = await _run(
        Platform.isWindows && File(usual).existsSync() ? usual : 'go',
        ['build', '-o', '$out.exe', '.'],
        File(path).parent.path,
        environment: await goEnvironment());
    return _result(done, _colonErrors(done.words, name, mustSayError: false));
  }
  if (project.kind == 'csharp') {
    final dotnet = await findDotnet();
    final done = await _run(
        dotnet,
        ['build', project.file, '-o', out, '--disable-build-servers'],
        project.folder,
        environment: dotnetEnvironment(dotnet));
    final pattern = RegExp(
        '${RegExp.escape(name)}\\((\\d+),\\d+\\): error ([^\\[\\n]*)',
        caseSensitive: false);
    return _result(done, [
      for (final found in pattern.allMatches(done.words))
        Problem(int.parse(found.group(1)!), found.group(2)!.trim()),
    ]);
  }
  return null;
}

Future<CheckResult> _check(String path, String folder) async {
  final name = path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
  final lower = path.toLowerCase();
  final separator = Platform.pathSeparator;
  final out = '$folder${separator}out';

  final whole = findProject(path);
  if (whole != null) {
    final done = await _checkProject(whole, path, out);
    if (done != null) return done;
  }

  String temporary(String file, String words) {
    final made = File('$folder$separator$file')..writeAsStringSync(words);
    return made.path;
  }

  switch (debugLanguage(path)) {
    case 'python':
      final done = await _run(
          'python', ['-I', temporary('check.py', _pythonCheck), path], folder,
          input: jsonEncode(pythonWords()));
      return _result(done, _numbered(done.words));

    case 'node':
      if (lower.endsWith('ts')) {
        final done = await _run(
            'node',
            [
              '--no-warnings',
              temporary('check.js', _typeScriptCheck),
              path,
            ],
            folder);
        return _result(done, _numbered(done.words));
      }
      final done = await _run('node', ['--check', path], folder);
      final line = RegExp('${RegExp.escape(name)}:(\\d+)',
              caseSensitive: false)
          .firstMatch(done.words);
      final words =
          RegExp(r'^\w*Error: .*$', multiLine: true).firstMatch(done.words);
      return _result(done, [
        if (line != null && words != null)
          Problem(int.parse(line.group(1)!), words.group(0)!),
      ]);

    case 'dart':
      final done = await _run(
          await findDart(), ['analyze', '--format=machine', path], folder);
      // KIND|TYPE|CODE|FILE|LINE|COLUMN|LENGTH|WORDS
      final found = <Problem>[];
      for (final line in done.words.split('\n')) {
        final parts = line.split('|');
        if (parts.length < 8 || parts[0] != 'ERROR') continue;
        if (!parts[3].toLowerCase().endsWith(name.toLowerCase())) continue;
        final number = int.tryParse(parts[4]);
        if (number != null) {
          found.add(Problem(number, parts.sublist(7).join('|')));
        }
      }
      // 1, 2 and 3 mean it only found advice or warnings.
      if (found.isEmpty && done.code >= 0 && done.code <= 3) {
        return const CheckResult([]);
      }
      return _result(done, found);

    case 'java':
      final done = await _run(
          'javac',
          [
            '-proc:none',
            '-encoding',
            'utf-8',
            '-d',
            out,
            '-sourcepath',
            File(path).parent.path,
            path,
          ],
          folder);
      return _result(done, _colonErrors(done.words, name));

    case 'kotlin':
      final home = await findKotlin();
      if (home == null) {
        return const CheckResult([], 'Not checked: Kotlin was not found.');
      }
      final lib = '$home${separator}lib$separator';
      final done = await _run(
          'java',
          [
            '-cp',
            '${lib}kotlin-preloader.jar',
            'org.jetbrains.kotlin.preloading.Preloader',
            '-cp',
            '${lib}kotlin-compiler.jar',
            'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler',
            '-kotlin-home',
            home,
            '-d',
            out,
            path,
          ],
          folder);
      return _result(done, _colonErrors(done.words, name));

    case 'c':
      final cpp = !lower.endsWith('.c');
      final gdb = await findGdb();
      final environment =
          gdb == null ? const <String, String>{} : gccEnvironment(gdb);
      final compiler = environment[cpp ? 'BHASHA_CXX' : 'BHASHA_CC'] ??
          (cpp ? 'g++' : 'gcc');
      final done = await _run(compiler, ['-fsyntax-only', path], folder,
          environment: environment);
      return _result(done, _colonErrors(done.words, name));

    case 'rust':
      var source = await File(path).readAsString();
      var checked = path;
      if (isSpokenRust(path)) {
        final words = rustWords();
        if (words.isEmpty) {
          return const CheckResult(
              [], 'Not checked: install the Rust words add-on (puzzle icon).');
        }
        // The same file name, so the errors can be found again.
        source = translateRust(source, words);
        checked = temporary(name, source);
      }
      // A file without main is part of something bigger.
      final main = RegExp(r'\bfn\s+main\b').hasMatch(source);
      final done = await _run(
          'rustc',
          [
            '--edition',
            '2024',
            '--crate-name',
            'program',
            if (!main) ...['--crate-type', 'lib'],
            '--emit=metadata',
            '--error-format=short',
            '-o',
            out,
            checked,
          ],
          folder);
      return _result(done, _colonErrors(done.words, name));

    case 'go':
      const usual = r'D:\devtools\go\bin\go.exe';
      final done = await _run(
          Platform.isWindows && File(usual).existsSync() ? usual : 'go',
          lower.endsWith('_test.go')
              ? ['test', '-c', '-o', '$out.exe', ...goTestPackage(path)]
              : ['build', '-o', '$out.exe', path],
          File(path).parent.path,
          environment: await goEnvironment());
      return _result(
          done, _colonErrors(done.words, name, mustSayError: false));

    case 'dotnet':
      final dotnet = await findDotnet();
      final environment = dotnetEnvironment(dotnet);
      final version = await _run(dotnet, ['--version'], folder,
          environment: environment);
      final major = version.words.trim().split('.').first;
      if (int.tryParse(major) == null) {
        return const CheckResult(
            [], 'Not checked: the .NET SDK was not found.');
      }
      // MSBuild gives these signs a meaning of their own.
      var source = path.replaceAll('%', '%25');
      for (final sign
          in const {';': '%3B', r'$': '%24', '@': '%40'}.entries) {
        source = source.replaceAll(sign.key, sign.value);
      }
      source = const HtmlEscape(HtmlEscapeMode.attribute).convert(source);
      final project = temporary('program.csproj', '''
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net$major.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
    <UseAppHost>false</UseAppHost>
  </PropertyGroup>
  <ItemGroup>
    <Compile Include="$source" />
  </ItemGroup>
</Project>
''');
      final done = await _run(
          dotnet, ['build', project, '--disable-build-servers'], folder,
          environment: environment);
      final pattern = RegExp(
          '${RegExp.escape(name)}\\((\\d+),\\d+\\): error ([^\\[\\n]*)',
          caseSensitive: false);
      return _result(done, [
        for (final found in pattern.allMatches(done.words))
          Problem(int.parse(found.group(1)!), found.group(2)!.trim()),
      ]);

    case 'ruby':
      final done =
          await _run(await findRuby(), ['-W0', '-c', path], folder);
      final line = RegExp('${RegExp.escape(name)}:(\\d+):\\s*(.*)',
              caseSensitive: false)
          .firstMatch(done.words);
      // Newer Ruby points at the mistake with ^ and says why.
      final why = RegExp(r'\^~*[ \t]+(\S.*)$', multiLine: true)
          .firstMatch(done.words);
      return _result(done, [
        if (line != null)
          Problem(
              int.parse(line.group(1)!),
              (why?.group(1) ?? line.group(2)!)
                  .replaceFirst('(SyntaxError)', '')
                  .trim()),
      ]);

    case 'php':
      final done = await _run(
          await findPhp(),
          ['-d', 'display_errors=1', '-d', 'log_errors=0', '-l', path],
          folder);
      final pattern = RegExp(r'^(?:PHP )?(.*error:.*) in .* on line (\d+)',
          multiLine: true);
      return _result(done, [
        for (final found in pattern.allMatches(done.words))
          Problem(int.parse(found.group(2)!), found.group(1)!),
      ]);

    case 'lua':
      final script = temporary(
          'check.lua',
          'local ok, problem = loadfile(arg[1])\n'
              'if not ok then io.write(problem) os.exit(1) end\n');
      final done = await _run(await findLua(), [script, path], folder);
      final found = RegExp(r':(\d+): (.*)').firstMatch(done.words);
      return _result(done, [
        if (found != null)
          Problem(int.parse(found.group(1)!), found.group(2)!),
      ]);
  }
  return const CheckResult([]);
}
