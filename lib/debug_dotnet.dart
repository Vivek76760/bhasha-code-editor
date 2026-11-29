import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug_link.dart';
import 'debugger.dart';
import 'project.dart';

// Finds the dotnet command that has the SDK: D:\devtools first.
Future<String> findDotnet() async {
  const usual = r'D:\devtools\dotnet\dotnet.exe';
  return Platform.isWindows && File(usual).existsSync() ? usual : 'dotnet';
}

// Finds netcoredbg: on the PATH, or in D:\devtools.
Future<String?> findNetcoredbg() async {
  if (!Platform.isWindows) return 'netcoredbg';
  try {
    final result = await Process.run('where', ['netcoredbg']);
    for (final line in '${result.stdout}'.split('\n')) {
      final path = line.trim();
      if (path.toLowerCase().endsWith('.exe')) return path;
    }
  } on ProcessException {
    // Look in the usual folder.
  }
  const usual = r'D:\devtools\netcoredbg\netcoredbg.exe';
  return File(usual).existsSync() ? usual : null;
}

// Settings for building and running C#.
Map<String, String> dotnetEnvironment(String dotnet) => {
      'DOTNET_NOLOGO': '1',
      'DOTNET_CLI_TELEMETRY_OPTOUT': '1',
      if (dotnet.startsWith(r'D:\devtools')) ...{
        'DOTNET_ROOT': r'D:\devtools\dotnet',
        'NUGET_PACKAGES': r'D:\devtools\nuget',
      },
    };

// Built together with the person's file: waits for the debugger to join,
// and reads and writes all languages.
const String _waiter = r'''
using System;

internal static class BhashaDebugWait
{
    [System.Runtime.CompilerServices.ModuleInitializer]
    internal static void Wait()
    {
        if (Environment.GetEnvironmentVariable("BHASHA_CS_WAIT") != "1")
        {
            return;
        }
        try
        {
            var utf8 = new System.Text.UTF8Encoding(false);
            Console.InputEncoding = utf8;
            Console.OutputEncoding = utf8;
        }
        catch (System.IO.IOException)
        {
        }
        Console.Error.WriteLine("BHASHA_PID " + Environment.ProcessId);
        while (!System.Diagnostics.Debugger.IsAttached)
        {
            System.Threading.Thread.Sleep(50);
        }
    }
}
''';

// C#. The program is built and started by us, so typed input reaches it.
// netcoredbg then joins the running program.
class DotnetDebug extends SocketDebug {
  DotnetDebug(super.debugger, super.script,
      {required this.dotnet,
      required this.netcoredbg,
      required this.pauseFirst,
      this.projectFile}) {
    // Building can be slow; the timer starts when the program does.
    giveUp?.cancel();
  }

  final String dotnet;
  final String netcoredbg;
  // false runs the program without stopping.
  final bool pauseFirst;
  // The .csproj, when the file belongs to a project.
  final String? projectFile;
  // Files that have breakpoints set now.
  final Set<String> lit = {};
  late String _program = '${folder.path}${Platform.pathSeparator}out'
      '${Platform.pathSeparator}program.dll';
  final Directory folder = Directory.systemTemp.createTempSync('bhasha_cs_');
  Process? adapter;
  bool gone = false;
  bool attached = false;
  // true while we are looking for the first line of the program.
  bool finding = false;
  int thread = 0;
  int count = 0;
  final Map<int, Completer<Map<String, dynamic>>> waiting = {};
  final List<int> incoming = [];

  @override
  List<String> get arguments => [_program];

  // The program tells its number; it is not a network address.
  @override
  RegExp get address => RegExp(r'BHASHA_PID (\d+)\s');

  @override
  RegExp get noise => RegExp(r'^BHASHA_PID \d+\r?\n', multiLine: true);

  // Builds the program. Returns what went wrong, or null.
  Future<String?> build() async {
    final version = await Process.run(dotnet, ['--version'],
        environment: dotnetEnvironment(dotnet));
    final major = '${version.stdout}'.trim().split('.').first;
    if (int.tryParse(major) == null) {
      return 'The .NET SDK was not found.\n${version.stderr}';
    }
    final own = projectFile;
    if (own != null) return _buildProject(own);
    final source = _safe(script);
    final separator = Platform.pathSeparator;
    File('${folder.path}${separator}BhashaDebugWait.cs')
        .writeAsStringSync(_waiter);
    final project = '${folder.path}${separator}program.csproj';
    File(project).writeAsStringSync('''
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
    <Compile Include="BhashaDebugWait.cs" />
  </ItemGroup>
</Project>
''');
    final done = await Process.run(
      dotnet,
      [
        'build',
        project,
        '-c',
        'Debug',
        '-o',
        '${folder.path}${separator}out',
        '--nologo',
        '-v',
        'quiet',
        // Leave nothing running afterwards, to save memory.
        '--disable-build-servers',
      ],
      workingDirectory: folder.path,
      environment: dotnetEnvironment(dotnet),
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (done.exitCode == 0) return null;
    // Without the temporary project's name at the end of each line.
    return '${done.stdout}${done.stderr}'
        .replaceAll(RegExp(r' \[[^\]]*program\.csproj\]'), '');
  }

  // MSBuild gives these signs a meaning of their own.
  String _safe(String path) {
    var words = path.replaceAll('%', '%25');
    for (final sign in const {';': '%3B', r'$': '%24', '@': '%40'}.entries) {
      words = words.replaceAll(sign.key, sign.value);
    }
    return const HtmlEscape(HtmlEscapeMode.attribute).convert(words);
  }

  // Builds the person's own project, adding the waiting code to the
  // program without changing any of their files.
  Future<String?> _buildProject(String file) async {
    final separator = Platform.pathSeparator;
    final waiter = File('${folder.path}${separator}BhashaDebugWait.cs')
      ..writeAsStringSync(_waiter);
    const program = r"'$(OutputType)' == 'Exe' Or "
        r"'$(OutputType)' == 'WinExe'";
    final targets = File('${folder.path}${separator}bhasha.targets')
      ..writeAsStringSync('<Project>\n'
          '  <ItemGroup Condition="$program">\n'
          '    <Compile Include="${_safe(waiter.path)}" />\n'
          '  </ItemGroup>\n'
          '</Project>\n');
    final out = '${folder.path}${separator}out';
    final done = await Process.run(
      dotnet,
      [
        'build',
        file,
        '-c',
        'Debug',
        '-o',
        out,
        '-p:CustomAfterMicrosoftCommonTargets=${targets.path}',
        '-p:UseAppHost=false',
        '--nologo',
        '-v',
        'quiet',
        '--disable-build-servers',
      ],
      workingDirectory: File(file).parent.path,
      environment: dotnetEnvironment(dotnet),
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (done.exitCode != 0) return '${done.stdout}${done.stderr}';
    // The program is the one that has run settings beside it.
    const ending = '.runtimeconfig.json';
    for (final item in Directory(out).listSync()) {
      if (item.path.endsWith(ending)) {
        _program =
            '${item.path.substring(0, item.path.length - ending.length)}.dll';
        return null;
      }
    }
    return 'This project does not make a program that can be run.';
  }

  // The person's own files: the opened file, or the whole project.
  bool own(String path) {
    final file = projectFile;
    if (file != null) return insideFolder(path, File(file).parent.path);
    return path.toLowerCase() == script.toLowerCase();
  }

  // The files to stop in when there is no breakpoint to wait for.
  List<String> _startFiles() {
    final file = projectFile;
    if (file == null) return [script];
    final found = <String>{script};
    for (final item in File(file).parent.listSync()) {
      if (found.length >= 20) break;
      if (item is File && item.path.toLowerCase().endsWith('.cs')) {
        found.add(item.path);
      }
    }
    return found.toList();
  }

  @override
  Future<void> begin(String id) async {
    giveUp = Timer(const Duration(seconds: 60), () {
      if (!closed && !attached) fail('the debugger did not start');
    });
    final started =
        await Process.start(netcoredbg, ['--interpreter=vscode']);
    if (closed) {
      started.kill();
      return;
    }
    adapter = started;
    started.stdin.done.catchError((Object _) {});
    started.stdout.listen(receive,
        onDone: lost, onError: (Object _) => lost(), cancelOnError: true);
    started.stderr.listen((_) {});

    await ask('initialize', {'adapterID': 'coreclr'});
    await ask('attach', {'processId': int.parse(id)});
    if (pauseFirst) {
      final breaks = debugger.breaksFor('dotnet');
      if (_mine(breaks).isEmpty) {
        // Ask to stop at any line, then take those stops away.
        finding = true;
        for (final path in _startFiles()) {
          final lines = File(path).readAsLinesSync().length;
          await setLines(
              path, [for (var i = 1; i <= lines && i <= 3000; i++) i]);
        }
      } else {
        await useBreaks(breaks);
      }
    }
    await ask('configurationDone');
    attached = true;
    giveUp?.cancel();
  }

  // The breakpoints that are in the person's own files.
  Map<String, List<int>> _mine(Map<String, List<int>> breaks) => {
        for (final item in breaks.entries)
          if (own(item.key) && item.value.isNotEmpty) item.key: item.value,
      };

  Future<void> useBreaks(Map<String, List<int>> breaks) async {
    final wanted = _mine(breaks);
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

  Future<Map<String, dynamic>> ask(String command,
      [Map<String, dynamic> arguments = const {}]) {
    final target = adapter;
    if (target == null || gone) {
      return Future.error(StateError('Connection closed'));
    }
    final number = ++count;
    final answer = Completer<Map<String, dynamic>>();
    waiting[number] = answer;
    final body = utf8.encode(jsonEncode({
      'seq': number,
      'type': 'request',
      'command': command,
      'arguments': arguments,
    }));
    target.stdin
        .add(ascii.encode('Content-Length: ${body.length}\r\n\r\n'));
    target.stdin.add(body);
    return answer.future;
  }

  // Cuts what netcoredbg writes into messages: a length, then JSON.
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
    if (message['type'] == 'response') {
      final answer = waiting.remove(message['request_seq']);
      if (answer == null) return;
      if (message['success'] == true) {
        answer.complete(
            (message['body'] as Map<String, dynamic>?) ?? const {});
      } else {
        answer.completeError(StateError('${message['message']}'));
      }
    } else if (message['type'] == 'event' && message['event'] == 'stopped') {
      guard(stopped(message['body'] as Map<String, dynamic>));
    }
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

  Future<void> stopped(Map<String, dynamic> body) async {
    thread = body['threadId'] as int;
    final crashed = body['reason'] == 'exception';
    if (finding) {
      finding = false;
      for (final path in lit.toList()) {
        await setLines(path, const []);
      }
    }
    if (crashed) {
      debugger.onNotice
          ?.call('The program has an error: ${body['text'] ?? ''}');
    }
    final answer =
        await ask('stackTrace', {'threadId': thread, 'levels': 50});
    final stack = <Map<String, dynamic>>[];
    int? top;
    var newest = true;
    var mine = false;
    for (final item in answer['stackFrames'] as List) {
      final frame = item as Map<String, dynamic>;
      final path = (frame['source'] as Map?)?['path'] as String?;
      final ours = path != null && own(path);
      if (newest) {
        newest = false;
        mine = ours;
      }
      if (path == null || !ours || stack.length == 30) continue;
      top ??= frame['id'] as int;
      stack.add(<String, dynamic>{
        'name': shortName(frame['name'] as String),
        'file': path.toLowerCase() == script.toLowerCase() ? script : path,
        'line': frame['line'] as int,
      });
    }
    if (!pauseFirst) {
      await ask('continue', {'threadId': thread});
      return;
    }
    // A step went outside this file: come back out.
    if (top == null || (!mine && !crashed)) {
      await ask(crashed ? 'continue' : 'stepOut', {'threadId': thread});
      return;
    }
    final variables = <List<String>>[];
    final scopes = await ask('scopes', {'frameId': top});
    for (final scope in scopes['scopes'] as List) {
      for (final item
          in await children((scope as Map)['variablesReference'] as int)) {
        final name = item['name'] as String;
        // Names with these signs are the compiler's own.
        if (name.startsWith('<') || name.startsWith(r'$')) continue;
        if (variables.length == 100) break;
        variables.add([name, cut(await describe(item))]);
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

  // Arrays are shown with what is inside them.
  Future<String> describe(Map<String, dynamic> item) async {
    final value = item['value'] as String? ?? '';
    final type = item['type'] as String? ?? '';
    final reference = item['variablesReference'] as int? ?? 0;
    if (!type.endsWith('[]') || reference == 0) return value;
    final parts = [
      for (final child in await children(reference))
        if ((child['name'] as String).startsWith('['))
          child['value'] as String? ?? '',
    ];
    return '[${parts.take(20).join(', ')}${parts.length > 20 ? ', ...' : ''}]';
  }

  // "program.dll!Program.<Main>$()" is shown as "main".
  String shortName(String name) {
    final local = RegExp(r'g__(\w+)\|').firstMatch(name);
    if (local != null) return local.group(1)!;
    if (name.contains(r'<Main>$')) return 'main';
    return name
        .substring(name.indexOf('!') + 1)
        .replaceFirst(RegExp(r'\(.*$'), '');
  }

  String cut(String words) =>
      words.length > 120 ? '${words.substring(0, 117)}...' : words;

  @override
  Future<void> act(String action, Map<String, List<int>> breaks) async {
    await useBreaks(breaks);
    await ask(
        const {
              'next': 'next',
              'step': 'stepIn',
              'out': 'stepOut',
            }[action] ??
            'continue',
        {'threadId': thread});
  }

  @override
  void close() {
    if (closed) return;
    super.close();
    lost();
    adapter?.kill();
    // The program may hold its files for a moment.
    Timer(const Duration(seconds: 3), () {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows will clear it with other temporary files.
      }
    });
  }
}
