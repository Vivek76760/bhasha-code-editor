import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:xterm/xterm.dart';

import 'commands.dart';
import 'output.dart';
import 'theme.dart';

// Terminal colours. Programs that send their own colours use these.
const TerminalTheme _colors = TerminalTheme(
  cursor: Color(0xFFFFD166),
  selection: Color(0x806FC3DF),
  foreground: Color(0xFFA8E6A3),
  background: Color(0xFF000000),
  black: Color(0xFF000000),
  red: Color(0xFFFF6B6B),
  green: Color(0xFF6BCB77),
  yellow: Color(0xFFFFD166),
  blue: Color(0xFF4F8EF7),
  magenta: Color(0xFFC586C0),
  cyan: Color(0xFF6FC3DF),
  white: Color(0xFFE5E5E5),
  brightBlack: Color(0xFF808080),
  brightRed: Color(0xFFFF8787),
  brightGreen: Color(0xFF8CE99A),
  brightYellow: Color(0xFFFFE066),
  brightBlue: Color(0xFF74A9FF),
  brightMagenta: Color(0xFFE0A0DC),
  brightCyan: Color(0xFF99E9F2),
  brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFFFFD166),
  searchHitBackgroundCurrent: Color(0xFF6BCB77),
  searchHitForeground: Color(0xFF000000),
);

// A kind of terminal that can be opened.
class ShellKind {
  const ShellKind(this.title, this.program, [this.arguments = const []]);

  final String title;
  final String program;
  final List<String> arguments;
}

const List<ShellKind> shells = [
  ShellKind('PowerShell', 'powershell.exe'),
  ShellKind('CMD', 'cmd.exe'),
  ShellKind('WSL', 'wsl.exe'),
  // Started through cmd.exe because the path has a space.
  ShellKind('Git Bash', 'cmd.exe', [
    '/c',
    r'"C:\Program Files\Git\bin\bash.exe"',
    '--login',
    '-i',
  ]),
];

// Runs a Flutter app. It reads single keys, so it needs a real terminal.
const ShellKind flutterShell =
    ShellKind('Flutter', 'cmd.exe', ['/c', 'flutter', 'run']);

// One open tab: its name and the program it runs.
class Session {
  Session(this.title, this.program, this.folder, this.arguments,
      [this.environment = const {}, this.run]);

  // Set for the Output tab, which is not a shell.
  final ProgramRun? run;

  // Extra values handed to the program.
  final Map<String, String> environment;

  final String title;
  final String program;
  final String folder;
  final List<String> arguments;
  final FocusNode focusNode = FocusNode();
  final Key key = UniqueKey();
  // true once the person has typed or pasted into this tab.
  bool used = false;
  // Sends text to the running program. null until it has started.
  void Function(String text)? send;
}

class TerminalPanel extends StatefulWidget {
  const TerminalPanel({
    super.key,
    required this.folder,
    required this.maximized,
    required this.onToggleMaximize,
    required this.onHide,
    this.beforeReload,
  });

  // Saves changed files before a Flutter app is reloaded.
  final Future<void> Function(String folder)? beforeReload;

  final bool maximized;
  final VoidCallback onToggleMaximize;
  final VoidCallback onHide;

  // New tabs start in this folder.
  final String folder;

  @override
  State<TerminalPanel> createState() => TerminalPanelState();
}

class TerminalPanelState extends State<TerminalPanel> {
  final List<Session> sessions = [];
  int current = 0;

  @override
  void initState() {
    super.initState();
    openShell(shells.first);
  }

  // Puts the keyboard on the visible terminal.
  void focusCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && sessions.isNotEmpty) {
        sessions[current].focusNode.requestFocus();
      }
    });
  }

  // Opens a tab in the given folder, or in the selected folder.
  void openShell(ShellKind shell,
      [String? folder, Map<String, String> environment = const {}]) {
    setState(() {
      sessions.add(Session(shell.title, shell.program,
          folder ?? widget.folder, shell.arguments, environment));
      current = sessions.length - 1;
    });
    focusCurrent();
  }

  // If the app is already running, restarts it. false if it is not.
  bool restartFlutter(String folder) {
    final index = sessions.indexWhere((one) =>
        one.title == flutterShell.title &&
        one.folder == folder &&
        one.send != null);
    if (index < 0) return false;
    selectTab(index);
    sessions[index].send!('R');
    return true;
  }

  // Sends one key to the running Flutter app.
  Future<void> flutterKey(String key) async {
    final session = sessions[current];
    // Changed files are saved first, so the app gets the new code.
    if (key != 'q') await widget.beforeReload?.call(session.folder);
    session.send?.call(key);
    focusCurrent();
  }

  // Opens the Output tab for a program.
  void openOutput(ProgramRun run) {
    setState(() {
      sessions.add(
          Session('Output', '', widget.folder, const [], const {}, run)
            ..used = true);
      current = sessions.length - 1;
    });
    focusCurrent();
  }

  // Runs a line in the visible PowerShell tab.
  bool runInPowerShell(String line) {
    if (sessions.isEmpty) return false;
    final session = sessions[current];
    final send = session.send;
    if (session.title != 'PowerShell' || send == null) return false;
    session.used = true;
    // Escape first clears anything half typed on that line.
    send('\x1b');
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (mounted && session.send != null) send('$line\r');
    });
    focusCurrent();
    return true;
  }

  // Removes the tabs left over from earlier debug runs.
  void closeNamed(String title) {
    for (var i = sessions.length - 1; i >= 0; i--) {
      if (sessions[i].title == title) closeTab(i);
    }
  }

  // Called when a folder is opened: shows a terminal inside that folder.
  // PowerShell tabs that were never used are closed, so they do not pile
  // up and take memory. Used tabs are kept.
  void openInFolder(String folder) {
    bool unused(Session one) =>
        one.title == shells.first.title && one.run == null && !one.used;
    var ready = sessions
        .indexWhere((one) => unused(one) && one.folder == folder);
    if (ready < 0) {
      openShell(shells.first, folder);
      ready = sessions.length - 1;
    }
    final keep = sessions[ready];
    for (final one in [...sessions]) {
      if (one != keep && unused(one)) closeTab(sessions.indexOf(one));
    }
    selectTab(sessions.indexOf(keep));
  }

  void selectTab(int index) {
    setState(() => current = index);
    focusCurrent();
  }

  void closeTab(int index) {
    final closed = sessions[index];
    closed.run?.close();
    setState(() {
      sessions.removeAt(index);
      if (current > index || current >= sessions.length) current--;
      if (current < 0) current = 0;
    });
    // Free the focus node after the tab has left the screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      closed.focusNode.dispose();
    });
    focusCurrent();
  }

  Widget tabButton(int index) {
    final active = index == current;
    return InkWell(
      onTap: () => selectTab(index),
      child: Container(
        padding: const EdgeInsets.only(left: 12, right: 2),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
                color: active ? accent : Colors.transparent, width: 2),
          ),
        ),
        child: Row(
          children: [
            Text(sessions[index].title,
                style: TextStyle(
                    fontSize: 13, color: active ? accent : Colors.white70)),
            const SizedBox(width: 4),
            smallButton(Icons.close, 'Close tab', () => closeTab(index)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 34,
          child: Row(
            children: [
              const SizedBox(width: 12),
              const Text('TERMINAL',
                  style: TextStyle(fontSize: 12, color: folderColor)),
              const SizedBox(width: 12),
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < sessions.length; i++) tabButton(i),
                  ],
                ),
              ),
              if (sessions.isNotEmpty &&
                  sessions[current].title == flutterShell.title) ...[
                smallButton(Icons.flash_on, 'Hot reload',
                    () => flutterKey('r')),
                smallButton(Icons.restart_alt, 'Hot restart',
                    () => flutterKey('R')),
                smallButton(Icons.stop, 'Quit the app',
                    () => flutterKey('q')),
                const SizedBox(width: 10),
              ],
              if (sessions.isNotEmpty &&
                  sessions[current].run?.reload != null) ...[
                smallButton(Icons.flash_on, 'Hot reload',
                    () => sessions[current].run?.reload?.call(false)),
                smallButton(Icons.restart_alt, 'Hot restart',
                    () => sessions[current].run?.reload?.call(true)),
                const SizedBox(width: 10),
              ],
              smallButton(Icons.add, 'New PowerShell',
                  () => openShell(shells.first)),
              PopupMenuButton<ShellKind>(
                tooltip: 'Choose a terminal',
                onSelected: openShell,
                itemBuilder: (_) => [
                  for (final shell in shells)
                    PopupMenuItem(value: shell, child: Text(shell.title)),
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Icon(Icons.expand_more, size: 16),
                ),
              ),
              const SizedBox(width: 6),
              smallButton(Icons.delete_outline, 'Close this terminal', () {
                if (sessions.isNotEmpty) closeTab(current);
              }),
              smallButton(
                widget.maximized ? Icons.fullscreen_exit : Icons.fullscreen,
                widget.maximized ? 'Restore terminal' : 'Maximize terminal',
                () {
                  widget.onToggleMaximize();
                  focusCurrent();
                },
              ),
              smallButton(Icons.close, 'Hide terminal panel', widget.onHide),
              const SizedBox(width: 4),
            ],
          ),
        ),
        Expanded(
          child: sessions.isEmpty
              ? const Center(child: Text('Press + to open a terminal'))
              : IndexedStack(
                  index: current,
                  sizing: StackFit.expand,
                  children: [
                    for (final session in sessions)
                      if (session.run != null)
                        OutputView(
                          key: session.key,
                          run: session.run!,
                          focusNode: session.focusNode,
                        )
                      else
                        TerminalTab(key: session.key, session: session),
                  ],
                ),
        ),
        CommandBar(onRun: runInPowerShell),
      ],
    );
  }
}

class TerminalTab extends StatefulWidget {
  const TerminalTab({super.key, required this.session});

  final Session session;

  @override
  State<TerminalTab> createState() => _TerminalTabState();
}

class _TerminalTabState extends State<TerminalTab> {
  final Terminal terminal = Terminal(maxLines: 5000);
  final TerminalController controller = TerminalController();
  final ScrollController scrollController = ScrollController();
  final GlobalKey<TerminalViewState> viewKey = GlobalKey<TerminalViewState>();
  Pty? pty;
  Offset? dragStart; // where the mouse button went down
  CellOffset? keyStart; // fixed end of a Shift+arrow selection
  CellOffset? keyEnd; // moving end of a Shift+arrow selection

  @override
  void initState() {
    super.initState();
    // Start after the first frame, so the terminal size is known.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) startShell();
    });
  }

  void startShell() {
    try {
      final shell = Pty.start(
        widget.session.program,
        arguments: widget.session.arguments,
        columns: terminal.viewWidth,
        rows: terminal.viewHeight,
        workingDirectory: widget.session.folder,
        environment: {
          ...Platform.environment,
          // Keeps Git Bash in the opened folder.
          'CHERE_INVOKING': '1',
          ...widget.session.environment,
        },
      );
      pty = shell;
      widget.session.send =
          (text) => shell.write(const Utf8Encoder().convert(text));

      // Shell output goes to the screen.
      shell.output
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(terminal.write);

      shell.exitCode.then((code) {
        widget.session.send = null;
        // Nothing is there to read what is typed now.
        terminal.onOutput = null;
        terminal.onResize = null;
        terminal.write('\r\nShell closed (code $code)\r\n');
      });

      // Typing goes to the shell.
      terminal.onOutput = (data) {
        shell.write(const Utf8Encoder().convert(data));
      };

      terminal.onResize = (width, height, pixelWidth, pixelHeight) {
        shell.resize(height, width);
      };
    } catch (e) {
      terminal.write('Could not start ${widget.session.title}: $e\r\n');
    }
  }

  @override
  void dispose() {
    widget.session.send = null;
    pty?.kill();
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  // Copies the selected text. Returns false if nothing is selected.
  bool copySelection() {
    final selection = controller.selection;
    if (selection == null) return false;
    final text = terminal.buffer.getText(selection);
    Clipboard.setData(ClipboardData(text: text));
    controller.clearSelection();
    return true;
  }

  Future<void> pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && mounted) {
      widget.session.used = true;
      terminal.paste(text);
    }
  }

  // Scrolls the screen to the given position, within its limits.
  void scrollTo(double target) {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    position.jumpTo(target.clamp(
        position.minScrollExtent, position.maxScrollExtent));
  }

  // Keeps the given line on the screen.
  void showLine(int line) {
    final view = viewKey.currentState;
    if (view == null || !scrollController.hasClients) return;
    final height = view.renderTerminal.lineHeight;
    final position = scrollController.position;
    final top = line * height;
    if (top < position.pixels) {
      scrollTo(top);
    } else if (top + height > position.pixels + position.viewportDimension) {
      scrollTo(top + height - position.viewportDimension);
    }
  }

  // Mouse selection: follow the pointer while the left button is held.
  void pointerDown(PointerDownEvent event) {
    widget.session.focusNode.requestFocus();
    final view = viewKey.currentState;
    dragStart = null;
    if (view == null || event.buttons != kPrimaryButton) return;
    final box = view.renderTerminal;
    final local = box.globalToLocal(event.position);
    // Leave the scrollbar strip on the right alone.
    if (local.dx > box.size.width - 14) return;
    dragStart = local;
  }

  void pointerMove(PointerMoveEvent event) {
    final view = viewKey.currentState;
    final start = dragStart;
    if (view == null || start == null) return;
    final box = view.renderTerminal;
    final local = box.globalToLocal(event.position);
    if ((local - start).distance < 4) return;
    keyStart = null;

    // Dragging to the top or bottom edge scrolls the screen.
    if (scrollController.hasClients) {
      final before = scrollController.position.pixels;
      if (local.dy < 4) scrollTo(before - box.lineHeight);
      if (local.dy > box.size.height - 4) scrollTo(before + box.lineHeight);
      // The starting point moves with the text.
      dragStart =
          start.translate(0, before - scrollController.position.pixels);
    }
    final from = dragStart!;
    // Runs after the package's own handler, so this selection wins.
    scheduleMicrotask(() {
      if (mounted) box.selectCharacters(from, local);
    });
  }

  // Shift + arrows, Home and End select text, starting at the cursor.
  bool extendSelection(LogicalKeyboardKey key) {
    if (terminal.isUsingAltBuffer) return false;
    final moves = [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.end,
    ];
    if (!moves.contains(key)) return false;

    if (controller.selection == null || keyStart == null) {
      keyStart = CellOffset(
          terminal.buffer.cursorX, terminal.buffer.absoluteCursorY);
      keyEnd = keyStart;
    }
    final width = terminal.viewWidth;
    final lastRow = terminal.buffer.height - 1;
    var x = keyEnd!.x;
    var y = keyEnd!.y;
    if (key == LogicalKeyboardKey.arrowLeft) x--;
    if (key == LogicalKeyboardKey.arrowRight) x++;
    if (key == LogicalKeyboardKey.arrowUp) y--;
    if (key == LogicalKeyboardKey.arrowDown) y++;
    if (key == LogicalKeyboardKey.home) x = 0;
    if (key == LogicalKeyboardKey.end) x = width;
    if (x < 0) {
      x = y > 0 ? width - 1 : 0;
      y--;
    }
    if (x > width) {
      x = 1;
      y++;
    }
    keyEnd = CellOffset(x, y.clamp(0, lastRow));

    controller.setSelection(
      terminal.buffer.createAnchor(keyStart!.x, keyStart!.y.clamp(0, lastRow)),
      terminal.buffer.createAnchor(keyEnd!.x, keyEnd!.y),
    );
    showLine(keyEnd!.y);
    return true;
  }

  // Ctrl+C copies when text is selected; otherwise it stops the command.
  KeyEventResult handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.character != null) widget.session.used = true;
    final keys = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.keyC &&
        keys.isControlPressed &&
        copySelection()) {
      return KeyEventResult.handled;
    }
    if (keys.isShiftPressed &&
        !keys.isControlPressed &&
        !keys.isAltPressed &&
        extendSelection(event.logicalKey)) {
      return KeyEventResult.handled;
    }
    // Typing removes the selection.
    if (!keys.isControlPressed && event.character != null) {
      controller.clearSelection();
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: scrollController,
      thumbVisibility: true,
      thickness: 12,
      child: Listener(
        onPointerDown: pointerDown,
        onPointerMove: pointerMove,
        child: TerminalView(
          key: viewKey,
          terminal,
          theme: _colors,
          controller: controller,
          scrollController: scrollController,
          focusNode: widget.session.focusNode,
          // Read key presses directly (typing fix for Windows).
          hardwareKeyboardOnly: true,
          padding: const EdgeInsets.all(8),
          // Lets the black panel show behind the text.
          backgroundOpacity: 0,
          onKeyEvent: handleKey,
          onTapUp: (details, cell) => widget.session.focusNode.requestFocus(),
          // Right click: copy the selection, or paste if none.
          onSecondaryTapDown: (details, cell) {
            if (!copySelection()) pasteClipboard();
          },
        ),
      ),
    );
  }
}
