import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart' as picker;

import 'debug_c.dart';
import 'debug_dart.dart';
import 'debug_dotnet.dart';
import 'debug_flutter.dart';
import 'debug_go.dart';
import 'debug_java.dart';
import 'debug_link.dart';
import 'debug_lua.dart';
import 'debug_node.dart';
import 'debug_php.dart';
import 'debug_ruby.dart';
import 'debugger.dart';
import 'editor.dart';
import 'explorer.dart';
import 'extensions.dart';
import 'git_panel.dart';
import 'git_push.dart';
import 'output.dart';
import 'project.dart';
import 'remote.dart';
import 'rust_words.dart';
import 'search.dart';
import 'spoken.dart';
import 'terminal.dart';
import 'theme.dart';
import 'trust.dart';

void main() {
  loadAddOns();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bhasha Code Editor',
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final editor = GlobalKey<CodeEditorState>();
  final terminals = GlobalKey<TerminalPanelState>();
  // The folder used for new files, new terminals and GitHub push.
  String folder = Directory('D:\\').existsSync() ? 'D:\\' : 'C:\\';
  // The folder opened in the Explorer. null shows This PC.
  String? workspace;
  int refresh = 0;
  bool showSide = true;
  bool showTerminal = true;
  bool terminalMaximized = false;
  double sideWidth = 250;
  double terminalHeight = 240;
  // 0: Explorer, 1: Run and Debug, 2: Extensions, 3: Search, 4: Git.
  int sideView = 0;
  final Debugger debugger = Debugger();
  // A file being run by an add-on's command.
  ProgramRun? other;
  final ValueNotifier<int> otherChanges = ValueNotifier(0);
  late final Listenable runState = Listenable.merge([debugger, otherChanges]);
  // Run commands the person has said yes to, until the app is closed.
  final Set<String> allowedRuns = {};

  bool get otherRunning {
    final run = other;
    return run != null && run.running && !run.closed;
  }

  bool get anythingRunning =>
      debugger.status != DebugStatus.idle || otherRunning;

  void stopAll() {
    debugger.stop();
    other?.stop();
  }

  // Runs a file with the command from an installed add-on.
  // ask: false for the app's own commands.
  Future<void> runOther(String path, Runner runner, {bool ask = true}) async {
    if (anythingRunning) {
      notice('A program is already running. Press Stop first.');
      return;
    }
    final state = editor.currentState;
    if (state == null) return;
    if (state.changed && !await state.save(check: false)) return;
    if (!mounted) return;
    final cut = path.lastIndexOf('\\');
    var runFolder = path.substring(0, cut);
    if (runFolder.endsWith(':')) runFolder = '$runFolder\\';
    final name = path.substring(cut + 1);
    if (name.contains(RegExp(r'[&|<>^%!"]')) || name.startsWith('-')) {
      notice('Rename the file first. Its name has a sign that is not safe.');
      return;
    }
    if (ask && !allowedRuns.contains(runner.command)) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Run this command?'),
          content: Text(
              'An add-on wants to run:\n\n${runner.command}\n\n'
              'on $name. Say yes only if you trust the add-on and the file.'),
          actions: [
            TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Run')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      allowedRuns.add(runner.command);
    }
    String? copy;
    if (isSpokenCode(path)) {
      if (wordsFor(path).isEmpty) {
        notice('Install the Indian code words add-on first (puzzle icon).');
        return;
      }
      try {
        copy = writeCopy(path);
      } on FileSystemException catch (e) {
        notice('Could not read the file: ${e.message}');
        return;
      }
    }
    final parts = [
      for (final part in runner.command.split(' '))
        if (part.isNotEmpty) part == '{file}' ? copy ?? name : part,
    ];
    setState(() => showTerminal = true);
    final panel = terminals.currentState;
    if (panel == null) return;
    panel.closeNamed('Output');
    final run = ProgramRun(isCommand: true)
      ..onClose = () => otherChanges.value++;
    if (copy != null) run.rename = shownNames(path, copy);
    other = run;
    panel.openOutput(run);
    if (debugger.breakpoints[path]?.isNotEmpty ?? false) {
      run.add('Running to the end. Red dots are ignored.\n');
    }
    run.start(parts.first, parts.sublist(1), runFolder, const {},
        () => otherChanges.value++);
    otherChanges.value++;
  }
  final FocusNode searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    debugger.onNotice = notice;
    debugger.onPaused = (pause) => showLine(pause.file, pause.line);
  }

  @override
  void dispose() {
    debugger.stop();
    other?.stop();
    debugger.dispose();
    otherChanges.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  // Opens a file at a line.
  Future<void> showLine(String file, int line) async {
    setState(() => terminalMaximized = false);
    final state = editor.currentState;
    if (state == null) return;
    if (state.path?.toLowerCase() != file.toLowerCase()) {
      await state.openFile(file);
    }
    if (state.path?.toLowerCase() == file.toLowerCase()) {
      await state.goToLine(line);
    }
  }

  // How to run a file when no add-on says otherwise.
  Runner? ownRunner(String path) {
    switch (debugLanguage(path)) {
      case 'node':
        return const Runner('js', 'node {file}');
      case 'dart':
        return const Runner('dart', 'dart {file}');
      case 'java':
        // Indian letters show correctly with these.
        return const Runner(
            'java',
            'java -Dfile.encoding=UTF-8 -Dstdout.encoding=UTF-8 '
                '-Dstderr.encoding=UTF-8 {file}');
    }
    return null;
  }

  void toggleBreakpoint() {
    final path = editor.currentState?.path;
    if (path == null || debugLanguage(path) == null) {
      notice('Open a code file that can be debugged, and click on a line.');
      return;
    }
    debugger.toggle(path, editor.currentState!.currentLine);
  }

  // debug: false runs a Python program without stopping.
  Future<void> startDebug({bool debug = true}) async {
    if (anythingRunning || onServer()) return;
    final state = editor.currentState;
    final path = state?.path;
    final language = path == null ? null : debugLanguage(path);
    if (state == null || path == null || language == null) {
      notice('Open a code file that can be debugged first.');
      return;
    }
    if (language == 'python') {
      final words = pythonWords();
      if (path.toLowerCase().endsWith('.bpy') && words.isEmpty) {
        notice('Install the Hindi Python add-on first (puzzle icon).');
        return;
      }
    }
    if (isSpokenRust(path) && rustWords().isEmpty) {
      notice('Install the Rust words add-on first (puzzle icon).');
      return;
    }
    if (isSpokenCode(path) && wordsFor(path).isEmpty) {
      notice('Install the Indian code words add-on first (puzzle icon).');
      return;
    }
    if (state.changed && !await state.save(check: false)) return;
    if (!mounted) return;
    final project = findProject(path);
    if (project != null) {
      if (project.kind == 'flutter') {
        if (debug) {
          await debugFlutter(project, path);
        } else {
          await runProject(project);
        }
        return;
      }
      if (!await trustProject(project) || !mounted) return;
      if (!await state.saveUnder(project.folder) || !mounted) return;
      if (anythingRunning) return;
    }
    debugging = project;
    // A file in Indian words is run as a copy in the usual words.
    var program = path;
    if (isSpokenCode(path)) {
      try {
        program = writeCopy(path);
      } on FileSystemException catch (e) {
        notice('Could not read the file: ${e.message}');
        return;
      }
      debugger.useCopy(path, program);
    } else {
      debugger.useCopy(null, null);
    }
    showSideView(1);
    setState(() => showTerminal = true);
    terminals.currentState?.closeNamed('Output');
    var scriptFolder = path.substring(0, path.lastIndexOf('\\'));
    if (project != null) scriptFolder = project.runFolder;
    if (scriptFolder.endsWith(':')) scriptFolder = '$scriptFolder\\';
    if (const {'python', 'java', 'kotlin', 'c', 'rust', 'ruby'}
        .contains(language)) {
      await debugWithHelper(program, language, scriptFolder, debug);
    } else {
      await debugWithTool(program, language, scriptFolder, debug);
    }
  }

  // Python, Java, Kotlin, C, C++, Rust and Ruby: our small helper runs
  // the program.
  Future<void> debugWithHelper(String path, String language,
      String scriptFolder, bool pauseFirst) async {
    final kotlin = language == 'kotlin';
    // Kotlin runs on Java, so they share one helper.
    final java = language == 'java' || kotlin;
    final ruby = language == 'ruby';
    var rubyProgram = '';
    if (ruby) {
      rubyProgram = await findRuby();
      if (!mounted) return;
    }
    var kotlinHome = '';
    if (kotlin) {
      final found = await findKotlin();
      if (!mounted) return;
      if (found == null) {
        notice('Kotlin needs the Kotlin compiler, for example in D:\\devtools.');
        return;
      }
      kotlinHome = found;
    }
    // C, C++ and Rust are all debugged by GDB.
    final c = language == 'c' || language == 'rust';
    var gdb = '';
    if (c) {
      final found = await findGdb();
      if (!mounted) return;
      if (found == null) {
        notice(
            'C, C++ and Rust need GCC and GDB, for example in D:\\devtools.');
        return;
      }
      gdb = found;
    }
    // A .brs program is given to the helper already in Rust words.
    var rustSource = const <String, String>{};
    if (isSpokenRust(path)) {
      try {
        rustSource = {
          'rust_source':
              translateRust(File(path).readAsStringSync(), rustWords()),
        };
      } on FileSystemException catch (e) {
        notice('Could not read the file: ${e.message}');
        return;
      }
      if (!mounted) return;
    }
    await debugger.start(
      path,
      (helper, environment) {
        final panel = terminals.currentState;
        if (panel == null) return;
        final mine = debugger.round;
        // Ends this debug run only, not a newer one.
        void ended() {
          if (debugger.round == mine) debugger.stop();
        }

        final run = ProgramRun(killAll: java || c)..onClose = ended;
        final original = debugger.original;
        if (original != null) run.rename = shownNames(original, path);
        panel.openOutput(run);
        sayMode(run, language, pauseFirst);
        run.start(
            c
                ? gdb
                : (java ? 'java' : (ruby ? rubyProgram : 'python')),
            c
                ? ['-q', '--batch-silent', '-nx', '-x', helper]
                : (java ? ['--add-modules', 'jdk.jdi', helper] : [helper]),
            scriptFolder,
            {
              ...environment,
              if (c) ...gccEnvironment(gdb),
              // Files are still read from the person's own folder.
              if (debugger.original != null) 'BHASHA_CWD': scriptFolder,
              if (debugging?.kind == 'cargo') ...{
                'BHASHA_PROJECT': debugging!.folder,
                'BHASHA_CWD': debugging!.folder,
              },
              if (kotlin) 'BHASHA_KOTLIN': kotlinHome,
            }, () {
          // The helper ended before it ever connected.
          if (debugger.link == null) ended();
        });
      },
      pauseFirst: pauseFirst,
      words: language == 'python' ? pythonWords() : rustSource,
      name: language,
      helperName: c
          ? 'bhasha_gdb.py'
          : (java
              ? 'BhashaDebug.java'
              : (ruby ? 'bhasha_debug.rb' : 'helper.py')),
      helperSource:
          c ? cHelper : (java ? javaHelper : (ruby ? rubyHelper : debugHelper)),
    );
  }

  // JavaScript, TypeScript, Dart, Go, C#, Lua and PHP.
  Future<void> debugWithTool(String path, String language,
      String scriptFolder, bool pauseFirst) async {
    final go = language == 'go';
    var dlv = '';
    var environment = const <String, String>{};
    if (go) {
      final found = await findDlv();
      environment = await goEnvironment();
      if (!mounted) return;
      if (found == null) {
        notice('Go needs Go and Delve, for example in D:\\devtools.');
        return;
      }
      dlv = found;
    }
    final csharp = language == 'dotnet';
    var dotnet = '';
    var netcoredbg = '';
    if (csharp) {
      final found = await findNetcoredbg();
      dotnet = await findDotnet();
      // The waiting code stays quiet unless we are the ones running it.
      environment = {
        ...dotnetEnvironment(dotnet),
        'BHASHA_CS_WAIT': '1',
      };
      if (!mounted) return;
      if (found == null) {
        notice('C# needs the .NET SDK and netcoredbg, '
            'for example in D:\\devtools.');
        return;
      }
      netcoredbg = found;
    }
    final lua = language == 'lua';
    final php = language == 'php';
    final SocketDebug tool = language == 'node'
        ? NodeDebug(debugger, path)
        : lua
            ? LuaDebug(debugger, path, pauseFirst: pauseFirst)
            : php
                ? PhpDebug(debugger, path, pauseFirst: pauseFirst)
                : go
            ? GoDebug(debugger, path,
                pauseFirst: pauseFirst, project: debugging?.folder)
            : csharp
                ? DotnetDebug(debugger, path,
                    dotnet: dotnet,
                    netcoredbg: netcoredbg,
                    pauseFirst: pauseFirst,
                    projectFile: debugging?.file)
                : DartDebug(debugger, path);
    if (!debugger.attach(tool, language)) {
      tool.close();
      return;
    }
    final program = language == 'node'
        ? 'node'
        : go
            ? dlv
            : csharp
                ? dotnet
                : lua
                    ? await findLua()
                    : (php ? await findPhp() : await findDart());
    // PHP needs its port open before it starts.
    if (tool is PhpDebug) {
      try {
        await tool.prepare();
      } catch (e) {
        debugger.ended(tool, 'Could not start debugging: $e');
        return;
      }
    }
    final panel = terminals.currentState;
    if (!mounted || panel == null || debugger.backend != tool) return;
    final run = ProgramRun(sayFinished: true, killAll: go)
      ..filter = tool.read
      ..onClose = () {
        if (debugger.backend == tool) debugger.stop();
      };
    final original = debugger.original;
    if (original != null) run.rename = shownNames(original, path);
    tool.kill = run.stop;
    tool.markFailed = () => run.failed = true;
    if (tool is LuaDebug) {
      tool.tell = run.write;
      run.inputTaken = true;
    }
    panel.openOutput(run);
    sayMode(run, language, pauseFirst);
    if (tool is DotnetDebug) {
      // C# is built first, then started.
      run.add('Building...\n');
      String? problem;
      try {
        problem = await tool.build();
      } catch (e) {
        problem = 'Could not build: $e';
      }
      // Stop was pressed while building.
      if (debugger.backend != tool) {
        run.abandon('\n--- Stopped ---\n');
        return;
      }
      if (problem != null) {
        run.abandon('$problem\n');
        debugger.ended(tool, 'The program did not compile.');
        return;
      }
    }
    run.start(program, tool.arguments, scriptFolder, environment, () {
      final silent = tool is PhpDebug && tool.socket == null;
      debugger.ended(
          tool,
          silent
              ? 'Xdebug did not connect. See the Output tab.'
              : 'Program finished.');
    });
  }

  // Which device to run on. Asks only when there is more than one.
  Future<FlutterDevice?> pickDevice(List<FlutterDevice> devices) async {
    if (devices.length < 2) return devices.isEmpty ? null : devices.first;
    return showDialog<FlutterDevice>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Run the app on'),
        children: [
          for (final device in devices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, device),
              child: Text(device.name),
            ),
        ],
      ),
    );
  }

  bool findingDevice = false;

  Future<void> debugFlutter(Project project, String path) async {
    final state = editor.currentState;
    if (state == null || findingDevice) return;
    if (!await trustProject(project) || !mounted) return;
    if (!await state.saveUnder(project.folder) || !mounted) return;
    findingDevice = true;
    notice('Looking for devices...');
    FlutterDevice? device;
    try {
      final devices = await flutterDevices(project.folder);
      if (!mounted) return;
      if (devices.isEmpty) {
        notice('No device for this app. Connect a phone, or check '
            'with: flutter devices');
        return;
      }
      device = await pickDevice(devices);
    } catch (e) {
      if (mounted) notice('Could not look for devices: $e');
      return;
    } finally {
      findingDevice = false;
    }
    if (device == null || !mounted || anythingRunning) return;
    showSideView(1);
    setState(() => showTerminal = true);
    final panel = terminals.currentState;
    if (panel == null) return;
    // The same app must not be built twice at once.
    panel.closeNamed(flutterShell.title);
    panel.closeNamed('Output');
    debugger.useCopy(null, null);
    final separator = Platform.pathSeparator;
    final main = '${project.folder}${separator}lib${separator}main.dart';
    final run = ProgramRun()..inputTaken = true;
    final tool = FlutterDebug(
        debugger,
        project.folder,
        File(main).existsSync() ? 'lib${separator}main.dart' : path,
        device.id,
        run);
    if (!debugger.attach(tool, 'dart')) return;
    run
      ..onClose = () {
        if (debugger.backend == tool) debugger.stop();
      }
      ..reload = (restart) async {
        if (!await state.saveUnder(project.folder)) return;
        tool.reload(restart);
      };
    panel.openOutput(run);
    run.add('Debugging ${project.name} on ${device.name}.\n'
        'The first build can take a few minutes.\n');
    await tool.start();
  }

  // The project being debugged now.
  Project? debugging;

  // Building a project runs its own scripts, so ask first.
  Future<bool> trustProject(Project project) async {
    if (isTrustedFolder(project.folder)) return true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Do you trust this project?'),
        content: Text('${project.folder}\n\n'
            'Building a project can run scripts that are inside it. '
            'Say yes only if you know where it came from.'),
        actions: [
          TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('No')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Yes, I trust it')),
        ],
      ),
    );
    if (yes != true || !mounted) return false;
    trustFolder(project.folder);
    return true;
  }

  bool dotsInProject(Project project) =>
      debugger.breakpoints.entries.any((one) =>
          one.value.isNotEmpty && insideFolder(one.key, project.folder));

  // Runs a whole project without stopping.
  Future<void> runProject(Project project) async {
    if (anythingRunning) {
      notice('A program is already running. Press Stop first.');
      return;
    }
    final state = editor.currentState;
    if (state == null || !await trustProject(project) || !mounted) return;
    if (!await state.saveUnder(project.folder) || !mounted) return;
    setState(() => showTerminal = true);
    final panel = terminals.currentState;
    if (panel == null) return;
    if (project.kind == 'flutter') {
      // Pressing play again restarts the running app.
      if (panel.restartFlutter(project.folder)) return;
      panel.closeNamed(flutterShell.title);
      panel.openShell(flutterShell, project.folder);
      return;
    }
    var program = 'cargo';
    var arguments = const ['run'];
    var environment = const <String, String>{};
    if (project.kind == 'go') {
      environment = await goEnvironment();
      program = 'go';
      arguments = const ['run', '.'];
    }
    if (project.kind == 'csharp') {
      program = await findDotnet();
      environment = dotnetEnvironment(program);
      final name =
          project.file.substring(project.file.lastIndexOf('\\') + 1);
      if (name.contains(RegExp(r'[&|<>^%!"]')) || name.startsWith('-')) {
        notice('Rename the project file. Its name has a sign that is '
            'not safe.');
        return;
      }
      arguments = ['run', '--project', name];
    }
    if (!mounted || anythingRunning) return;
    panel.closeNamed('Output');
    final run = ProgramRun(isCommand: true)
      ..onClose = () => otherChanges.value++;
    other = run;
    panel.openOutput(run);
    run.add('Project: ${project.name}\n');
    if (dotsInProject(project)) {
      run.add('Running to the end. Red dots are ignored.\n');
    }
    run.start(program, arguments, project.runFolder, environment,
        () => otherChanges.value++);
    otherChanges.value++;
  }

  // First line of the Output: will this run stop or not?
  void sayMode(ProgramRun run, String language, bool stopping) {
    final file = debugger.original ?? editor.currentState?.path;
    final dots = debugger.breakpoints[file]?.isNotEmpty ?? false;
    if (stopping) {
      run.add(debugger.breaksFor(language).isNotEmpty
          ? 'Stopping at your red dots.\n'
          : 'Debug mode.\n');
    } else if (dots) {
      run.add('Running to the end. Red dots are ignored.\n');
    }
  }

  // Run without stopping.
  void runOnly() {
    if (onServer()) return;
    final path = editor.currentState?.path;
    final project = path == null ? null : findProject(path);
    if (project != null) {
      runProject(project);
      return;
    }
    if (path != null) {
      final added = runnerFor(path);
      if (added != null) {
        runOther(path, added);
        return;
      }
      final own = ownRunner(path);
      if (own != null) {
        runOther(path, own, ask: false);
        return;
      }
    }
    if (debugger.status != DebugStatus.idle) {
      notice('A program is already running. Press Stop first.');
      return;
    }
    startDebug(debug: false);
  }

  // The play button: stops at red dots if the open file has any,
  // and continues when paused.
  void playKey() {
    if (debugger.status == DebugStatus.paused) {
      debugger.command('continue');
      return;
    }
    if (anythingRunning) return;
    final path = editor.currentState?.path;
    final project = path == null ? null : findProject(path);
    // In a project, a red dot in any of its files counts.
    final dots = project == null
        ? (debugger.breakpoints[path]?.isNotEmpty ?? false)
        : dotsInProject(project);
    if (path != null && debugLanguage(path) != null && dots) {
      startDebug();
    } else {
      runOnly();
    }
  }

  // F5 starts, or continues when paused.
  void runKey() {
    if (debugger.status == DebugStatus.paused) {
      debugger.command('continue');
    } else {
      startDebug();
    }
  }

  void showSideView(int view) => setState(() {
        sideView = view;
        showSide = true;
      });

  void clickSideIcon(int view) {
    if (showSide && sideView == view) {
      setState(() => showSide = false);
    } else {
      showSideView(view);
    }
  }

  // Shows the Search panel and puts the cursor in its box.
  void showSearch() {
    showSideView(3);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => searchFocus.requestFocus());
  }

  void notice(String words) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(words)));
  }

  void reload() => setState(() => refresh++);

  void openFolder(String value) {
    final path = cleanPath(value);
    if (path.isEmpty || !Directory(path).existsSync()) {
      notice('Folder not found');
      return;
    }
    setState(() {
      folder = path;
      workspace = path;
      showSide = true;
    });
    // The terminal follows the opened folder.
    terminals.currentState?.openInFolder(path);
  }

  void showThisPc() => setState(() {
        workspace = null;
        showSide = true;
      });

  // File menu > Open Folder: the normal Windows window.
  Future<void> askFolder() async {
    try {
      final path = await picker.getDirectoryPath(initialDirectory: folder);
      if (mounted && path != null) openFolder(path);
    } on PlatformException catch (e) {
      notice('Could not open the window: ${e.message}');
    }
  }

  // File menu > Open File: the normal Windows window.
  Future<void> askFile() async {
    try {
      final file = await picker.openFile(initialDirectory: folder);
      if (mounted && file != null) openFile(file.path);
    } on PlatformException catch (e) {
      notice('Could not open the window: ${e.message}');
    }
  }

  void showPush() {
    if (editor.currentState?.anyChanged ?? false) {
      notice('Save your open files first (Ctrl+S), then push.');
      return;
    }
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PushDialog(folder: folder),
    );
  }

  // Asks for a file or folder name. Returns the full path, or null.
  Future<String?> askName(String title) async {
    var typed = '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(helperText: 'Created in $folder'),
          onChanged: (value) => typed = value,
          onSubmitted: (value) => Navigator.pop(dialog, value),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(dialog, typed),
              child: const Text('OK')),
        ],
      ),
    );
    if (!mounted || name == null || name.trim().isEmpty) return null;
    if (name.contains(RegExp(r'[\\/:*?"<>|]'))) {
      notice('A name cannot contain \\ / : * ? " < > |');
      return null;
    }
    final separator = folder.endsWith('\\') ? '' : '\\';
    return '$folder$separator${name.trim()}';
  }

  void openFile(String path) {
    setState(() => terminalMaximized = false);
    editor.currentState?.openFile(path);
  }

  Future<void> newItem({required bool isFolder}) async {
    final path = await askName(isFolder ? 'New folder' : 'New file');
    if (path == null) return;
    try {
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
        notice('This name already exists.');
        return;
      }
      if (isFolder) {
        Directory(path).createSync();
      } else {
        File(path).createSync();
      }
    } on FileSystemException catch (e) {
      notice('Could not create: ${e.message}');
      return;
    }
    reload();
    if (!isFolder) openFile(path);
  }

  Future<void> saveAs() async {
    if (editor.currentState?.path == null) {
      notice('Open a file first.');
      return;
    }
    final path = await askName('Save as');
    if (path == null) return;
    if (await editor.currentState?.saveAs(path) ?? false) reload();
  }

  // Files on a server, and a terminal logged in to it.
  Future<void> openRemote() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RemoteDialog(
        onOpen: openFile,
        onTerminal: (server) {
          // The terminal does not add quotes, and a path may have spaces.
          final key = server.keyFile;
          newTerminal(ShellKind('SSH', 'ssh.exe', [
            if (server.port.isNotEmpty) ...['-p', server.port],
            if (key.isNotEmpty) ...['-i', '"$key"'],
            server.host,
          ]));
        },
      ),
    );
  }

  bool onServer() {
    final path = editor.currentState?.path;
    if (path == null || !isRemote(path)) return false;
    notice('This file is on a server. Run it in the SSH terminal.');
    return true;
  }

  void newTerminal(ShellKind shell) {
    setState(() => showTerminal = true);
    terminals.currentState?.openShell(shell);
  }

  MenuItemButton item(String label, VoidCallback action, [String? keys]) {
    return MenuItemButton(
      onPressed: action,
      trailingIcon: keys == null
          ? null
          : Text(keys, style: const TextStyle(color: Colors.white54)),
      child: Text(label),
    );
  }

  SubmenuButton menu(String title, List<Widget> children) {
    return SubmenuButton(menuChildren: children, child: Text(title));
  }

  void toggleSide() => setState(() => showSide = !showSide);

  void toggleTerminal() => setState(() => showTerminal = !showTerminal);

  void toggleMaximized() => setState(() {
        showTerminal = true;
        terminalMaximized = !terminalMaximized;
      });

  static const List<LogicalKeyboardKey> shellKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
  ];

  // The keys shown in the menus that are not handled anywhere else.
  Map<ShortcutActivator, VoidCallback> menuKeys() {
    SingleActivator ctrl(LogicalKeyboardKey key, [bool shift = false]) =>
        SingleActivator(key, control: true, shift: shift);
    return {
      ctrl(LogicalKeyboardKey.keyN): () => newItem(isFolder: false),
      ctrl(LogicalKeyboardKey.keyN, true): () => newItem(isFolder: true),
      ctrl(LogicalKeyboardKey.keyO): askFile,
      ctrl(LogicalKeyboardKey.keyO, true): askFolder,
      ctrl(LogicalKeyboardKey.keyR, true): openRemote,
      ctrl(LogicalKeyboardKey.keyW, true): showThisPc,
      ctrl(LogicalKeyboardKey.keyS, true): saveAs,
      ctrl(LogicalKeyboardKey.keyG, true): showPush,
      ctrl(LogicalKeyboardKey.keyQ): () => ServicesBinding.instance
          .exitApplication(AppExitType.cancelable),
      ctrl(LogicalKeyboardKey.keyB): toggleSide,
      ctrl(LogicalKeyboardKey.keyJ): toggleTerminal,
      ctrl(LogicalKeyboardKey.keyJ, true): toggleMaximized,
      for (var i = 0; i < shells.length && i < shellKeys.length; i++)
        ctrl(shellKeys[i]): () => newTerminal(shells[i]),
    };
  }

  Widget menus() {
    return MenuBar(
      style: const MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Colors.black),
        elevation: WidgetStatePropertyAll(0),
        side: WidgetStatePropertyAll(BorderSide.none),
      ),
      children: [
        menu('File', [
          item('New File', () => newItem(isFolder: false), 'Ctrl+N'),
          item('New Folder', () => newItem(isFolder: true), 'Ctrl+Shift+N'),
          item('Open File', askFile, 'Ctrl+O'),
          item('Open from Server (SSH)', openRemote, 'Ctrl+Shift+R'),
          item('Open Folder', askFolder, 'Ctrl+Shift+O'),
          item('Close Folder (This PC)', showThisPc, 'Ctrl+Shift+W'),
          item('Save', () => editor.currentState?.save(), 'Ctrl+S'),
          item('Save As', saveAs, 'Ctrl+Shift+S'),
          item('Close File', () => editor.currentState?.closeFile(), 'Ctrl+W'),
          item('Push to GitHub', showPush, 'Ctrl+Shift+G'),
          item(
              'Exit',
              () => ServicesBinding.instance
                  .exitApplication(AppExitType.cancelable),
              'Ctrl+Q'),
        ]),
        menu('Edit', [
          item('Undo', () => editor.currentState?.undo(), 'Ctrl+Z'),
          item('Redo', () => editor.currentState?.redo(), 'Ctrl+Y'),
          item('Cut', () => editor.currentState?.copy(cut: true), 'Ctrl+X'),
          item('Copy', () => editor.currentState?.copy(), 'Ctrl+C'),
          item('Paste', () => editor.currentState?.paste(), 'Ctrl+V'),
          item('Rename everywhere',
              () => editor.currentState?.renameEverywhere(), 'F2'),
          item('Format code', () => editor.currentState?.format(),
              'Shift+Alt+F'),
          item('Find and Replace', () => editor.currentState?.openFind(),
              'Ctrl+F'),
          item('Search in all files', showSearch, 'Ctrl+Shift+F'),
          item(
              'Select All', () => editor.currentState?.selectAll(), 'Ctrl+A'),
        ]),
        menu('View', [
          item('Show or hide Explorer', toggleSide, 'Ctrl+B'),
          item('Show or hide Terminal', toggleTerminal, 'Ctrl+J'),
          item('Maximize or restore Terminal', toggleMaximized,
              'Ctrl+Shift+J'),
        ]),
        menu('Run', [
          item('Run without stopping', runOnly, 'Ctrl+F5'),
          item('Start or continue debugging', runKey, 'F5'),
          item('Stop', stopAll, 'Shift+F5'),
          item('Step over', () => debugger.command('next'), 'F10'),
          item('Step into', () => debugger.command('step'), 'F11'),
          item('Step out', () => debugger.command('out'), 'Shift+F11'),
          item('Toggle breakpoint', toggleBreakpoint, 'F9'),
        ]),
        menu('Terminal', [
          for (var i = 0; i < shells.length; i++)
            item('New ${shells[i].title}', () => newTerminal(shells[i]),
                i < shellKeys.length ? 'Ctrl+${i + 1}' : null),
        ]),
      ],
    );
  }

  // Menus on the left, the folder name in the middle.
  Widget topBar() {
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          menus(),
          const SizedBox(width: 12),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: InkWell(
                  onTap: askFolder,
                  child: Container(
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(color: accent.withAlpha(150)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      workspace == null ? 'This PC' : baseName(workspace!),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: goodColor,
              side: const BorderSide(color: goodColor),
            ),
            onPressed: showPush,
            icon: const Icon(Icons.cloud_upload, size: 16),
            label: const Text('Push to GitHub'),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget activityIcon(IconData icon, Color color, String tip, bool active,
      VoidCallback onPressed) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: active ? accent : Colors.transparent),
        borderRadius: BorderRadius.circular(6),
      ),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: IconButton(
        icon: Icon(icon, size: 24, color: color),
        tooltip: tip,
        onPressed: onPressed,
      ),
    );
  }

  // The narrow icon bar on the far left.
  Widget activityBar() {
    return SizedBox(
      width: 46,
      child: PanelBox(
        child: Column(
          children: [
            activityIcon(Icons.file_copy_outlined, accent, 'Explorer',
                showSide && sideView == 0, () => clickSideIcon(0)),
            activityIcon(Icons.search, folderColor, 'Search in all files',
                showSide && sideView == 3, () {
              if (showSide && sideView == 3) {
                setState(() => showSide = false);
              } else {
                showSearch();
              }
            }),
            activityIcon(
                Icons.account_tree_outlined,
                goodColor,
                'Source Control (Git)',
                showSide && sideView == 4,
                () => clickSideIcon(4)),
            activityIcon(
                Icons.bug_report_outlined, badColor, 'Run and Debug',
                showSide && sideView == 1, () => clickSideIcon(1)),
            activityIcon(Icons.extension_outlined, addColor, 'Extensions',
                showSide && sideView == 2, () => clickSideIcon(2)),
          ],
        ),
      ),
    );
  }

  Widget sideBar() {
    // Both stay alive, so open folders are remembered.
    return IndexedStack(
      index: sideView,
      sizing: StackFit.expand,
      children: [
        explorerView(),
        PanelBox(
          child: DebugView(
            debugger: debugger,
            onStart: startDebug,
            onRun: runOnly,
            onToggleBreakpoint: toggleBreakpoint,
            onShowLine: showLine,
          ),
        ),
        PanelBox(
          child: ExtensionsView(
            onInsert: (words) =>
                editor.currentState?.insert(words) ?? false,
            onNotice: notice,
          ),
        ),
        PanelBox(
          child: SearchView(
            folder: workspace ?? folder,
            focus: searchFocus,
            onOpen: showLine,
            editor: editor,
          ),
        ),
        PanelBox(
          child: GitView(
            folder: workspace ?? folder,
            active: showSide && sideView == 4,
            editor: editor,
            onOpen: openFile,
          ),
        ),
      ],
    );
  }

  Widget explorerView() {
    return PanelBox(
      child: Column(
        children: [
          SizedBox(
            height: 34,
            child: Row(
              children: [
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('EXPLORER',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12)),
                ),
                smallButton(Icons.note_add_outlined, 'New file',
                    () => newItem(isFolder: false)),
                smallButton(Icons.create_new_folder_outlined, 'New folder',
                    () => newItem(isFolder: true)),
                smallButton(Icons.refresh, 'Refresh', reload),
                smallButton(Icons.computer, 'This PC', showThisPc),
              ],
            ),
          ),
          Expanded(
            child: ExplorerTree(
              key: ValueKey(workspace ?? 'This PC'),
              workspace: workspace,
              selected: folder,
              refresh: refresh,
              onSelectFolder: (path) => setState(() => folder = path),
              onOpenFile: openFile,
            ),
          ),
        ],
      ),
    );
  }

  // The editor, with a yellow bar while the program is paused.
  Widget editorArea() {
    return Column(
      children: [
        AnimatedBuilder(
          animation: debugger,
          builder: (context, _) {
            final pause = debugger.pause;
            if (pause == null) return const SizedBox.shrink();
            final open = editor.currentState?.path?.toLowerCase() ==
                pause.file.toLowerCase();
            final code =
                open ? editor.currentState!.lineText(pause.line) : '';
            return Container(
              width: double.infinity,
              color: Colors.amber,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                '▶ Paused before line ${pause.line} of '
                '${baseName(pause.file)}:  $code',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.black),
              ),
            );
          },
        ),
        Expanded(
          child: CodeEditor(
            key: editor,
            runState: runState,
            isRunning: () => anythingRunning,
            isPaused: () => debugger.status == DebugStatus.paused,
            onRun: playKey,
            onNewFile: () => newItem(isFolder: false),
            onDebug: runKey,
            onStop: stopAll,
            canRunOther: (path) => runnerFor(path) != null,
            breakpointsOf: (path) =>
                debugger.breakpoints[path] ?? const <int>{},
            pausedLineOf: (path) {
              final pause = debugger.pause;
              return pause != null &&
                      pause.file.toLowerCase() == path.toLowerCase()
                  ? pause.line
                  : null;
            },
            onToggleBreakpoint: debugger.toggle,
          ),
        ),
      ],
    );
  }

  // Editor on top, terminal below.
  Widget rightArea() {
    return LayoutBuilder(
      builder: (context, size) {
        final most = size.maxHeight > 160 ? size.maxHeight - 80 : 80.0;
        final height = terminalHeight.clamp(80.0, most);
        final editorBottom = showTerminal ? height + 5 : 0.0;
        final full = terminalMaximized && showTerminal;
        // The editor and terminals stay alive when covered or hidden,
        // so unsaved text and running commands are not lost.
        return Stack(
          children: [
            Positioned(
              key: const ValueKey('editor'),
              top: 0,
              left: 0,
              right: 0,
              bottom: editorBottom,
              child: ExcludeFocus(
                excluding: full,
                child: PanelBox(child: editorArea()),
              ),
            ),
            Positioned(
              key: const ValueKey('splitter'),
              left: 0,
              right: 0,
              bottom: height,
              height: 5,
              child: Visibility(
                visible: showTerminal && !full,
                child: Splitter(
                  vertical: false,
                  onDrag: (delta) =>
                      setState(() => terminalHeight = height - delta),
                ),
              ),
            ),
            Positioned(
              key: const ValueKey('terminal'),
              top: full ? 0 : null,
              height: full ? null : height,
              left: 0,
              right: 0,
              bottom: 0,
              child: Visibility(
                visible: showTerminal,
                maintainState: true,
                child: ExcludeFocus(
                  excluding: !showTerminal,
                  child: PanelBox(
                    child: TerminalPanel(
                      key: terminals,
                      beforeReload: (folder) async {
                        await editor.currentState?.saveUnder(folder);
                      },
                      folder: folder,
                      maximized: terminalMaximized,
                      onToggleMaximize: () => setState(
                          () => terminalMaximized = !terminalMaximized),
                      onHide: () => setState(() {
                        showTerminal = false;
                        terminalMaximized = false;
                      }),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF,
            shift: true,
            alt: true): () => editor.currentState?.format(),
        ...menuKeys(),
        const SingleActivator(LogicalKeyboardKey.f5): runKey,
        const SingleActivator(LogicalKeyboardKey.f5, control: true): runOnly,
        const SingleActivator(LogicalKeyboardKey.f5, shift: true): stopAll,
        const SingleActivator(LogicalKeyboardKey.f9): toggleBreakpoint,
        const SingleActivator(LogicalKeyboardKey.keyF,
            control: true, shift: true): showSearch,
        const SingleActivator(LogicalKeyboardKey.f10): () =>
            debugger.command('next'),
        const SingleActivator(LogicalKeyboardKey.f11): () =>
            debugger.command('step'),
        const SingleActivator(LogicalKeyboardKey.f11, shift: true): () =>
            debugger.command('out'),
      },
      child: Scaffold(
      body: Column(
        children: [
          topBar(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  activityBar(),
                  const SizedBox(width: 2),
                  // Kept alive when hidden, so open folders stay open.
                  Visibility(
                    visible: showSide,
                    maintainState: true,
                    child: SizedBox(width: sideWidth, child: sideBar()),
                  ),
                  Visibility(
                    visible: showSide,
                    child: Splitter(
                      vertical: true,
                      onDrag: (delta) => setState(() => sideWidth =
                          (sideWidth + delta).clamp(180.0, 500.0)),
                    ),
                  ),
                  Expanded(child: rightArea()),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}
