import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart' as picker;

import 'debug_c.dart';
import 'debug_dart.dart';
import 'debug_dotnet.dart';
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
import 'search.dart';
import 'terminal.dart';
import 'theme.dart';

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
    final parts = [
      for (final part in runner.command.split(' '))
        if (part.isNotEmpty) part == '{file}' ? name : part,
    ];
    setState(() => showTerminal = true);
    final panel = terminals.currentState;
    if (panel == null) return;
    panel.closeNamed('Output');
    final run = ProgramRun(isCommand: true)
      ..onClose = () => otherChanges.value++;
    other = run;
    panel.openOutput(run);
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
        return const Runner('java', 'java {file}');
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
    if (anythingRunning) return;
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
    if (state.changed && !await state.save(check: false)) return;
    if (!mounted) return;
    showSideView(1);
    setState(() => showTerminal = true);
    terminals.currentState?.closeNamed('Output');
    var scriptFolder = path.substring(0, path.lastIndexOf('\\'));
    if (scriptFolder.endsWith(':')) scriptFolder = '$scriptFolder\\';
    if (const {'python', 'java', 'kotlin', 'c', 'rust', 'ruby'}
        .contains(language)) {
      await debugWithHelper(path, language, scriptFolder, debug);
    } else {
      await debugWithTool(path, language, scriptFolder, debug);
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
        panel.openOutput(run);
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
              if (kotlin) 'BHASHA_KOTLIN': kotlinHome,
            }, () {
          // The helper ended before it ever connected.
          if (debugger.link == null) ended();
        });
      },
      pauseFirst: pauseFirst,
      words: language == 'python' ? pythonWords() : const {},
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
      environment = dotnetEnvironment(dotnet);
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
            ? GoDebug(debugger, path, pauseFirst: pauseFirst)
            : csharp
                ? DotnetDebug(debugger, path,
                    dotnet: dotnet,
                    netcoredbg: netcoredbg,
                    pauseFirst: pauseFirst)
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
    tool.kill = run.stop;
    tool.markFailed = () => run.failed = true;
    if (tool is LuaDebug) tool.tell = run.write;
    panel.openOutput(run);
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

  // Run without stopping.
  void runOnly() {
    final path = editor.currentState?.path;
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

  Widget menus() {
    return MenuBar(
      style: const MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Colors.black),
        elevation: WidgetStatePropertyAll(0),
        side: WidgetStatePropertyAll(BorderSide.none),
      ),
      children: [
        menu('File', [
          item('New File', () => newItem(isFolder: false)),
          item('New Folder', () => newItem(isFolder: true)),
          item('Open File', askFile),
          item('Open Folder', askFolder),
          item('Close Folder (This PC)', showThisPc),
          item('Save', () => editor.currentState?.save(), 'Ctrl+S'),
          item('Save As', saveAs),
          item('Close File', () => editor.currentState?.closeFile()),
          item('Push to GitHub', showPush),
          item(
              'Exit',
              () => ServicesBinding.instance
                  .exitApplication(AppExitType.cancelable)),
        ]),
        menu('Edit', [
          item('Undo', () => editor.currentState?.undo(), 'Ctrl+Z'),
          item('Redo', () => editor.currentState?.redo(), 'Ctrl+Y'),
          item('Cut', () => editor.currentState?.copy(cut: true), 'Ctrl+X'),
          item('Copy', () => editor.currentState?.copy(), 'Ctrl+C'),
          item('Paste', () => editor.currentState?.paste(), 'Ctrl+V'),
          item('Find and Replace', () => editor.currentState?.openFind(),
              'Ctrl+F'),
          item('Search in all files', showSearch, 'Ctrl+Shift+F'),
          item(
              'Select All', () => editor.currentState?.selectAll(), 'Ctrl+A'),
        ]),
        menu('View', [
          item('Show or hide Explorer',
              () => setState(() => showSide = !showSide)),
          item('Show or hide Terminal',
              () => setState(() => showTerminal = !showTerminal)),
          item(
              'Maximize or restore Terminal',
              () => setState(() {
                    showTerminal = true;
                    terminalMaximized = !terminalMaximized;
                  })),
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
          for (final shell in shells)
            item('New ${shell.title}', () => newTerminal(shell)),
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
            onRun: runOnly,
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
