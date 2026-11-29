import 'dart:io';

// Finds GDB: on the PATH, or in the usual folders.
Future<String?> findGdb() async {
  if (!Platform.isWindows) return 'gdb';
  try {
    final result = await Process.run('where', ['gdb']);
    for (final line in '${result.stdout}'.split('\n')) {
      final path = line.trim();
      if (path.toLowerCase().endsWith('.exe')) return path;
    }
  } on ProcessException {
    // Look in the usual folders.
  }
  for (final path in const [
    r'D:\devtools\mingw64\bin\gdb.exe',
    r'C:\mingw64\bin\gdb.exe',
    r'C:\msys64\ucrt64\bin\gdb.exe',
    r'C:\msys64\mingw64\bin\gdb.exe',
  ]) {
    if (File(path).existsSync()) return path;
  }
  return null;
}

// Tells the helper which compilers sit beside this GDB.
Map<String, String> gccEnvironment(String gdb) {
  final cut = gdb.lastIndexOf('\\');
  if (cut < 0) return const {};
  final folder = gdb.substring(0, cut);
  final name = Platform.environment.keys.firstWhere(
      (key) => key.toLowerCase() == 'path',
      orElse: () => 'PATH');
  return {
    if (File('$folder\\gcc.exe').existsSync())
      'BHASHA_CC': '$folder\\gcc.exe',
    if (File('$folder\\g++.exe').existsSync())
      'BHASHA_CXX': '$folder\\g++.exe',
    // The built program needs the files in this folder.
    name: '$folder;${Platform.environment[name] ?? ''}',
  };
}

// Written to a temporary file and run inside GDB.
const String cHelper = r'''
# Bhasha Code Editor debug helper for C, C++ and Rust. Runs inside GDB.
import json
import os
import queue
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading

import gdb

link = socket.create_connection(
    ('127.0.0.1', int(os.environ.pop('BHASHA_DEBUG_PORT'))), timeout=20)
link.settimeout(None)
incoming = link.makefile('r', encoding='utf-8')
commands = queue.Queue()
ended = {}
signals = []

# Makes printf show at once, also before the program asks for input.
UNBUFFERED = """#include <stdio.h>
__attribute__((constructor)) static void bhasha_unbuffered(void) {
    setvbuf(stdout, 0, _IONBF, 0);
}
"""


def say(words):
    # Straight to the Output tab; GDB's own writing is switched off.
    os.write(1, (words + '\n').encode('utf-8', 'replace'))


def send(message):
    try:
        link.sendall((json.dumps(message) + '\n').encode('utf-8'))
    except OSError:
        pass


def quiet(command):
    # GDB's own messages are not shown to the person.
    return gdb.execute(command, from_tty=False, to_string=True)


def running():
    return gdb.selected_inferior().pid


def listen():
    # Runs beside the program, so Stop works while it is busy.
    try:
        for line in incoming:
            message = json.loads(line)
            if message.get('cmd') == 'stop':
                break
            commands.put(message)
    except (OSError, ValueError):
        pass
    try:
        if running():
            os.kill(running(), getattr(signal, 'SIGKILL', signal.SIGTERM))
    finally:
        os._exit(1)


def same(a, b):
    return os.path.normcase(os.path.abspath(a)) == os.path.normcase(
        os.path.abspath(b))


class Session:
    def __init__(self, script):
        self.script = script
        self.home = os.path.normcase(project or os.path.dirname(script))
        self.breaks = {}

    def file_of(self, frame):
        # The person's own file for this place, or None.
        sal = frame.find_sal()
        if sal.symtab is None or not sal.line:
            return None
        path = os.path.abspath(sal.symtab.fullname())
        if not os.path.isfile(path):
            return None
        if not os.path.normcase(path).startswith(os.path.join(self.home, '')):
            return None
        return self.script if same(path, self.script) else path

    def use_breaks(self, breaks):
        for point in gdb.breakpoints():
            point.delete()
        self.breaks = breaks
        if is_rust(self.script):
            # A Rust crash (panic) is not a signal: stop where it begins.
            quiet('break std::panicking::rust_panic')
        for path, lines in breaks.items():
            for line in lines:
                try:
                    quiet('break -source "%s" -line %d'
                          % (path.replace('\\', '/'), line))
                except gdb.error as error:
                    say('Breakpoint skipped at line %d: %s' % (line, error))

    def describe(self, value):
        try:
            # Rust: show what a reference points to, not its address.
            if (is_rust(self.script)
                    and value.type.code == gdb.TYPE_CODE_PTR):
                target = value.dereference()
                target.fetch_lazy()
                value = target
        except Exception:
            pass
        try:
            words = value.format_string(max_elements=40, repeats=10)
        except Exception:
            try:
                words = str(value)
            except Exception:
                return '<cannot show>'
        words = ' '.join(words.split())
        return words if len(words) <= 120 else words[:117] + '...'

    def variables(self, frame):
        found = []
        seen = set()
        now = frame.find_sal().line
        try:
            block = frame.block()
        except RuntimeError:
            return found
        while block is not None and not (block.is_global or block.is_static):
            for symbol in block:
                if not (symbol.is_variable or symbol.is_argument):
                    continue
                # Not yet made: its line has not run.
                if not symbol.is_argument and symbol.line >= now:
                    continue
                name = symbol.name
                if name in seen or name.startswith('__'):
                    continue
                # The hidden counter Rust makes for a "for" loop.
                if (is_rust(self.script) and name == 'iter'
                        and str(symbol.type).startswith('core::')):
                    continue
                seen.add(name)
                try:
                    value = symbol.value(frame)
                except Exception:
                    continue
                found.append([name, self.describe(value)])
                if len(found) == 100:
                    return found
            if block.function is not None:
                break
            block = block.superblock
        return found

    def pause(self, frame):
        stack = []
        step = frame
        while step is not None and len(stack) < 30:
            path = self.file_of(step)
            if path is not None:
                stack.append({'name': step.name() or '(code)', 'file': path,
                              'line': step.find_sal().line})
            step = step.older()
        send({'event': 'paused', 'file': self.file_of(frame),
              'line': frame.find_sal().line,
              'variables': self.variables(frame), 'stack': stack})

    def run(self, pause_first):
        if pause_first and not any(self.breaks.values()):
            quiet('tbreak ' + (rust_main if is_rust(self.script)
                               else 'main'))
        command = 'run'
        crashed = None
        while True:
            signals.clear()
            quiet(command)
            if not running():
                break
            gdb.newest_frame().select()
            if is_rust(self.script) and str(
                    gdb.newest_frame().name()).endswith('rust_panic'):
                signals.append('panic')
            if signals:
                # A crash: show the place, then end.
                crashed = signals[-1]
                frame = gdb.newest_frame()
                while frame is not None and self.file_of(frame) is None:
                    frame = frame.older()
                say('\nThe program crashed (%s).' % crashed)
                if frame is not None and ended.get('debug'):
                    self.pause(frame)
                    commands.get()
                quiet('kill')
                break
            frame = gdb.newest_frame()
            if self.file_of(frame) is None:
                # A step went into library code: come back out.
                # Past the end of main, just let the program finish.
                older = frame.older()
                while older is not None and self.file_of(older) is None:
                    older = older.older()
                command = 'finish' if older is not None else 'continue'
                continue
            self.pause(frame)
            message = commands.get()
            # Breakpoints may have been added or removed while paused.
            self.use_breaks(message.get('breaks', {}))
            action = message.get('cmd')
            command = {'next': 'next', 'step': 'step',
                       'out': 'finish'}.get(action, 'continue')
            if command == 'finish' and frame.older() is None:
                command = 'continue'
        if crashed:
            return 'the program crashed (%s)' % crashed
        code = ended.get('code')
        return None if not code else 'the program ended with code %s' % code


# Set for a Cargo project: its top folder.
project = None
# Where a Rust program begins.
rust_main = 'program::main'


def compile_cargo(script):
    # Cargo builds the whole project and says where the program is.
    global rust_main
    words = ['cargo', 'build',
             '--message-format=json-render-diagnostics']
    env = dict(os.environ)
    if os.name == 'nt':
        words += ['--target', 'x86_64-pc-windows-gnu']
        linker = env.get('BHASHA_CC')
        if linker:
            env['CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER'] = linker
    done = subprocess.Popen(words, cwd=project, env=env,
                            stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE)
    programs = []
    for line in done.stdout:
        try:
            message = json.loads(line.decode('utf-8', 'replace'))
        except ValueError:
            continue
        target = message.get('target') or {}
        if (message.get('reason') == 'compiler-artifact'
                and message.get('executable')
                and 'bin' in target.get('kind', [])):
            programs.append((message['executable'], target))
    if done.wait() != 0:
        return None
    if not programs:
        say('This project does not make a program that can be run.')
        return None

    def choice(item):
        source = os.path.normcase(item[1].get('src_path', ''))
        if source == os.path.normcase(script):
            return 0
        return 1 if source.endswith(os.path.join('src', 'main.rs')) else 2

    program, target = sorted(programs, key=choice)[0]
    rust_main = target['name'].replace('-', '_') + '::main'
    return program


def is_rust(script):
    return script.lower().endswith(('.rs', '.brs'))


def compile_rust(script, folder, source=None):
    program = os.path.join(folder, 'program.exe')
    words = ['rustc', '-g', '--edition', '2024', '--crate-name', 'program',
             '-o', program, script]
    if source is not None:
        # The Rust form of a .brs file is built, but errors, breakpoints and
        # the debugger still point at the file the person wrote.
        copy = os.path.join(folder, os.path.basename(script))
        with open(copy, 'w', encoding='utf-8', newline='') as out:
            out.write(source)
        words[-1] = copy
        words[1:1] = ['--remap-path-prefix',
                      folder + '=' + os.path.dirname(script)]
    if os.name == 'nt':
        # GDB reads the GNU kind of Windows program, not the Microsoft kind.
        words[1:1] = ['--target', 'x86_64-pc-windows-gnu']
        linker = os.environ.get('BHASHA_CC')
        if linker:
            words[1:1] = ['-C', 'linker=' + linker]
    done = subprocess.run(words, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    text = done.stdout.decode('utf-8', 'replace').strip()
    if text:
        say(text)
    return program if done.returncode == 0 else None


def show_rust_values():
    # Rust brings its own rules for showing text, lists and maps.
    try:
        sysroot = subprocess.run(
            ['rustc', '--print', 'sysroot'], stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE).stdout.decode('utf-8').strip()
        sys.path.append(os.path.join(sysroot, 'lib', 'rustlib', 'etc'))
        import gdb_lookup
        space = gdb.selected_inferior().progspace
        if hasattr(gdb_lookup, 'register_printers'):
            gdb_lookup.register_printers(space)
        else:
            gdb_lookup.register_printers_to_objfile(space)
    except Exception:
        pass  # Values still show, only less neatly.


def compile_program(script, folder, source=None):
    if project and script.lower().endswith('.rs'):
        return compile_cargo(script)
    if is_rust(script):
        return compile_rust(script, folder, source)
    cpp = not script.lower().endswith('.c')
    compiler = os.environ.get('BHASHA_CXX' if cpp else 'BHASHA_CC')
    compiler = compiler or ('g++' if cpp else 'gcc')
    c_compiler = os.environ.get('BHASHA_CC') or 'gcc'
    helper = os.path.join(folder, 'unbuffered.c')
    with open(helper, 'w') as out:
        out.write(UNBUFFERED)
    helper_object = os.path.join(folder, 'unbuffered.o')
    program = os.path.join(folder, 'program.exe')
    for words in (
            [c_compiler, '-c', helper, '-o', helper_object],
            [compiler, '-g', '-O0', script, helper_object, '-o', program]
            + ([] if cpp else ['-lm'])):
        done = subprocess.run(words, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT)
        text = done.stdout.decode('utf-8', 'replace').strip()
        if text:
            say(text)
        if done.returncode != 0:
            return None
    return program


def on_exit(event):
    ended['code'] = getattr(event, 'exit_code', None)


def on_stop(event):
    if isinstance(event, gdb.SignalEvent):
        signals.append(event.stop_signal)


def main():
    send({'hello': os.environ.pop('BHASHA_DEBUG_TOKEN')})
    start = json.loads(incoming.readline())
    script = os.path.abspath(start['script'])
    global project
    project = os.environ.pop('BHASHA_PROJECT', None)
    os.chdir(os.environ.pop('BHASHA_CWD', None) or os.path.dirname(script))
    threading.Thread(target=listen, daemon=True).start()
    for setting in ('confirm off', 'pagination off', 'breakpoint pending on',
                    'print thread-events off', 'print inferior-events off',
                    'print null-stop on', 'startup-with-shell off',
                    'charset UTF-8', 'host-charset UTF-8',
                    'target-charset UTF-8'):
        try:
            quiet('set ' + setting)
        except gdb.error:
            pass
    gdb.events.exited.connect(on_exit)
    gdb.events.stop.connect(on_stop)
    folder = tempfile.mkdtemp(prefix='bhasha_c_')
    problem = None
    try:
        program = compile_program(
            script, folder, (start.get('words') or {}).get('rust_source'))
        if program is None:
            problem = 'the program did not compile'
        else:
            quiet('file "%s"' % program.replace('\\', '/'))
            if is_rust(script):
                show_rust_values()
            ended['debug'] = start.get('pause_first', True)
            session = Session(script)
            session.use_breaks(start.get('breaks', {}))
            problem = session.run(ended['debug'])
    except Exception as error:
        problem = str(error)
        say('Debugger problem: %s' % problem)
    finally:
        try:
            if running():
                quiet('kill')
        except gdb.error:
            pass
        shutil.rmtree(folder, ignore_errors=True)
    say('\n--- Finished with errors ---' if problem
        else '\n--- Finished ---')
    send({'event': 'finished', 'error': problem})


main()
''';
