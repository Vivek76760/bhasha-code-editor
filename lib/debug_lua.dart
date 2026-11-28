import 'dart:convert';
import 'dart:io';

import 'debug_link.dart';
import 'debugger.dart';

// Finds Lua: D:\devtools first, then the PATH.
Future<String> findLua() async {
  const usual = r'D:\devtools\lua\lua.exe';
  return Platform.isWindows && File(usual).existsSync() ? usual : 'lua';
}

// Written to a temporary file and run by Lua.
const String _helper = r'''
-- Bhasha Code Editor debug helper for Lua.
-- Lua has no network of its own, so the helper talks through the
-- program's input and error output, with marked lines.
local MARK = "\1BHASHA "
local script = arg[1]
local breaks = {}
local mode, depth = "run", 0

local function quote(words)
  words = words:gsub('[%c"\\]', function(c)
    return string.format("\\u%04x", c:byte())
  end)
  return '"' .. words .. '"'
end

local function send(words)
  io.stdout:flush()
  io.stderr:write(MARK .. words .. "\n")
  io.stderr:flush()
end

-- Waits for the editor: an action and the breakpoint lines.
local function receive()
  while true do
    local line = io.stdin:read("l")
    if line == nil then os.exit(1) end
    if line:sub(1, #MARK) == MARK then
      local action, lines = line:sub(#MARK + 1):match("^(%a+) ?([%d,]*)")
      breaks = {}
      for number in (lines or ""):gmatch("%d+") do
        breaks[tonumber(number)] = true
      end
      return action
    end
  end
end

local function show(value, level)
  if type(value) == "string" then
    return '"' .. value .. '"'
  end
  if type(value) == "function" then
    return "function"
  end
  if type(value) ~= "table" then
    return tostring(value)
  end
  if level > 1 then return "{...}" end
  local parts, count = {}, #value
  for i = 1, math.min(count, 20) do
    parts[#parts + 1] = show(value[i], level + 1)
  end
  for key, item in pairs(value) do
    if #parts >= 20 then break end
    if not (math.type(key) == "integer" and key >= 1 and key <= count) then
      parts[#parts + 1] = tostring(key) .. " = " .. show(item, level + 1)
    end
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function cut(words)
  words = words:gsub("%s+", " ")
  if #words <= 120 then return words end
  local ends = 117
  -- Do not cut a letter in half.
  while ends > 1 and (words:byte(ends + 1) or 0) & 0xC0 == 0x80 do
    ends = ends - 1
  end
  return words:sub(1, ends) .. "..."
end

local function own(info)
  return info.source == "@" .. script
end

local function levels()
  local count = 0
  while debug.getinfo(count + 1, "f") do count = count + 1 end
  return count
end

local function pause(line)
  -- Level 3 from here is the person's code: pause, hook, code.
  local variables, seen = {}, {}
  local locals = {}
  local index = 1
  while true do
    local name, value = debug.getlocal(3, index)
    if not name then break end
    if name:sub(1, 1) ~= "(" and name ~= "_" then
      if not seen[name] then locals[#locals + 1] = name end
      seen[name] = value == nil and "nil" or cut(show(value, 0))
    end
    index = index + 1
  end
  local running = debug.getinfo(3, "f").func
  index = 1
  while true do
    local name, value = debug.getupvalue(running, index)
    if not name then break end
    if name ~= "_ENV" and not seen[name] then
      locals[#locals + 1] = name
      seen[name] = cut(show(value, 0))
    end
    index = index + 1
  end
  for i = 1, math.min(#locals, 100) do
    variables[#variables + 1] =
      "[" .. quote(locals[i]) .. "," .. quote(seen[locals[i]]) .. "]"
  end
  local stack = {}
  local level = 3
  while #stack < 30 do
    local info = debug.getinfo(level, "Sln")
    if not info then break end
    if own(info) then
      local name = info.name or (info.what == "main" and "main" or "function")
      stack[#stack + 1] = '{"name":' .. quote(name) .. ',"line":' ..
        info.currentline .. "}"
    end
    level = level + 1
  end
  send('{"event":"paused","line":' .. line .. ',"variables":[' ..
    table.concat(variables, ",") .. '],"stack":[' ..
    table.concat(stack, ",") .. "]}")
  mode = receive()
end

local function hook(_, line)
  local info = debug.getinfo(2, "S")
  if not own(info) then return end
  local hit = breaks[line]
  if not hit and mode == "run" then return end
  local now = levels()
  if hit or mode == "step" or (mode == "next" and now <= depth)
      or (mode == "out" and now < depth) then
    depth = now
    pause(line)
  end
end

io.stdout:setvbuf("no")
send('{"event":"ready"}')
mode = receive()
-- "start" runs to a breakpoint; "step" stops at the first line.
if mode ~= "step" then mode = "run" end

local folder = script:match("^(.*)[\\/]")
if folder then
  package.path = folder .. "/?.lua;" .. package.path
end
local failed = false
local chunk, mistake = loadfile(script)
if not chunk then
  io.stdout:write(mistake .. "\n")
  failed = true
else
  arg = { [0] = script }
  debug.sethook(hook, "l")
  local fine, problem = xpcall(chunk, debug.traceback)
  debug.sethook()
  if not fine then
    io.stdout:write("\n" .. tostring(problem) .. "\n")
    failed = true
  end
end
if failed then os.exit(1, true) end
''';

// Lua. The helper runs the program in the Output tab.
class LuaDebug extends SocketDebug {
  LuaDebug(super.debugger, super.script, {required this.pauseFirst}) {
    // There is no connection to wait for.
    giveUp?.cancel();
  }

  // false runs the program without stopping.
  final bool pauseFirst;
  final Directory folder = Directory.systemTemp.createTempSync('bhasha_lua_');
  // Writes one line to the program's input.
  void Function(String line)? tell;
  String held = '';

  static const String mark = '\x01BHASHA ';

  @override
  List<String> get arguments {
    final helper =
        File('${folder.path}${Platform.pathSeparator}bhasha_debug.lua')
          ..writeAsStringSync(_helper);
    return [helper.path, script];
  }

  // Not used: there is no address to find.
  @override
  RegExp get address => RegExp(r'(?!)');

  @override
  RegExp get noise => RegExp(r'(?!)');

  @override
  Future<void> begin(String url) async {}

  // Takes the helper's marked lines out of what the program writes.
  @override
  String read(String words) {
    held += words;
    final shown = StringBuffer();
    while (true) {
      final start = held.indexOf('\x01');
      if (start < 0) {
        shown.write(held);
        held = '';
        break;
      }
      shown.write(held.substring(0, start));
      held = held.substring(start);
      // The program's own writing, not a mark: show it.
      if (!held.startsWith(mark) && !mark.startsWith(held)) {
        shown.write(held[0]);
        held = held.substring(1);
        continue;
      }
      final end = held.indexOf('\n');
      if (end < 0) break; // The rest is on its way.
      final line = held.substring(0, end).trimRight();
      held = held.substring(end + 1);
      guard(heard(line.substring(mark.length)));
    }
    return shown.toString();
  }

  Future<void> heard(String words) async {
    final message = jsonDecode(words) as Map<String, dynamic>;
    if (message['event'] == 'ready') {
      say(pauseFirst && mine(debugger.breaksFor('lua')).isEmpty
          ? 'step'
          : 'start', pauseFirst ? debugger.breaksFor('lua') : const {});
      return;
    }
    final line = message['line'] as int;
    debugger.paused(
        this,
        PauseInfo(<String, dynamic>{
          'file': script,
          'line': line,
          'variables': message['variables'],
          'stack': [
            for (final item in message['stack'] as List)
              <String, dynamic>{
                'name': (item as Map)['name'],
                'file': script,
                'line': item['line'],
              },
          ],
        }));
  }

  // The lines with a breakpoint in the opened file.
  List<int> mine(Map<String, List<int>> breaks) => [
        for (final item in breaks.entries)
          if (item.key.toLowerCase() == script.toLowerCase()) ...item.value,
      ];

  void say(String action, Map<String, List<int>> breaks) {
    tell?.call('$mark$action ${mine(breaks).join(',')}');
  }

  @override
  Future<void> act(String action, Map<String, List<int>> breaks) async {
    say(action, breaks);
  }

  @override
  void close() {
    if (closed) return;
    super.close();
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows will clear it with other temporary files.
    }
  }
}
