import 'dart:io';

import 'package:flutter/material.dart';

import 'editor.dart' show baseName;
import 'theme.dart';

// Returns the drives found on this computer.
List<String> findDrives() {
  final found = <String>[];
  for (var code = 'A'.codeUnitAt(0); code <= 'Z'.codeUnitAt(0); code++) {
    final drive = '${String.fromCharCode(code)}:\\';
    try {
      if (Directory(drive).existsSync()) found.add(drive);
    } on FileSystemException {
      // A drive that is not ready is left out.
    }
  }
  return found;
}

// Writes a typed folder path the same way the tree writes it.
String cleanPath(String path) {
  var result = path.trim().replaceAll('/', '\\');
  while (result.length > 3 && result.endsWith('\\')) {
    result = result.substring(0, result.length - 1);
  }
  if (result.length == 2 && result.endsWith(':')) result = '$result\\';
  if (result.length >= 2 && result[1] == ':') {
    result = result[0].toUpperCase() + result.substring(1);
  }
  return result;
}

// Each kind of file has its own colour.
const Map<String, Color> _fileColors = {
  'py': Color(0xFF4FA3E3),
  'bpy': Color(0xFFFF9F43),
  'brs': Color(0xFFFF9F43),
  'bjs': Color(0xFFFF9F43),
  'bts': Color(0xFFFF9F43),
  'bdart': Color(0xFFFF9F43),
  'bjava': Color(0xFFFF9F43),
  'bkt': Color(0xFFFF9F43),
  'bc': Color(0xFFFF9F43),
  'bcpp': Color(0xFFFF9F43),
  'bgo': Color(0xFFFF9F43),
  'bcs': Color(0xFFFF9F43),
  'brb': Color(0xFFFF9F43),
  'bphp': Color(0xFFFF9F43),
  'blua': Color(0xFFFF9F43),
  'dart': Color(0xFF40C4C4),
  'js': Color(0xFFF2D64B),
  'ts': Color(0xFF4F8EF7),
  'html': Color(0xFFFF7043),
  'css': Color(0xFF9C7BF5),
  'json': Color(0xFFD4C24A),
  'md': Color(0xFF7FB2FF),
  'png': Color(0xFFB388FF),
  'jpg': Color(0xFFB388FF),
  'pdf': Color(0xFFFF6B6B),
  'exe': Color(0xFF6BCB77),
};

// One visible line of the tree.
class _Line {
  const _Line(this.path, this.name, this.depth, this.icon,
      {this.isFolder = false, this.note = false});

  final String path;
  final String name;
  final int depth;
  final IconData icon;
  final bool isFolder;
  final bool note;
}

// The file tree: an opened folder, or This PC with all drives.
class ExplorerTree extends StatefulWidget {
  const ExplorerTree({
    super.key,
    required this.workspace,
    required this.selected,
    required this.refresh,
    required this.onSelectFolder,
    required this.onOpenFile,
  });

  // The opened folder. null shows This PC with all drives.
  final String? workspace;
  final String selected;
  final int refresh;
  final void Function(String path) onSelectFolder;
  final void Function(String path) onOpenFile;

  @override
  State<ExplorerTree> createState() => _ExplorerTreeState();
}

class _ExplorerTreeState extends State<ExplorerTree> {
  static const String root = 'This PC';

  // Folders that are open (the arrow points down). Windows ignores letter case.
  final Set<String> open = {root.toLowerCase()};
  // Contents of open folders. null means the folder could not be read.
  final Map<String, List<FileSystemEntity>?> contents = {};
  List<String> drives = findDrives();
  String? selectedFile;

  @override
  void initState() {
    super.initState();
    final workspace = widget.workspace;
    if (workspace != null) open.add(workspace.toLowerCase());
    reveal(widget.selected);
  }

  @override
  void didUpdateWidget(ExplorerTree old) {
    super.didUpdateWidget(old);
    if (old.refresh != widget.refresh) {
      contents.clear();
      drives = findDrives(); // picks up a newly inserted USB drive
      reveal(widget.selected);
    } else if (old.selected != widget.selected) {
      reveal(widget.selected);
    }
  }

  // Opens every folder on the way to this path.
  void reveal(String path) {
    final parts = path.split('\\').where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) return;
    var current = '${parts.first}\\';
    open.add(current.toLowerCase());
    for (final part in parts.skip(1)) {
      current = current.endsWith('\\') ? '$current$part' : '$current\\$part';
      open.add(current.toLowerCase());
    }
  }

  List<FileSystemEntity>? read(String path) {
    return contents.putIfAbsent(path.toLowerCase(), () {
      try {
        final list = Directory(path).listSync(followLinks: false).where((item) {
          // Windows system folders that File Explorer also hides.
          final name = baseName(item.path);
          return !name.startsWith(r'$') && name != 'System Volume Information';
        }).toList();
        list.sort((a, b) {
          if ((a is Directory) != (b is Directory)) {
            return a is Directory ? -1 : 1;
          }
          return a.path.toLowerCase().compareTo(b.path.toLowerCase());
        });
        return list;
      } on FileSystemException {
        return null;
      }
    });
  }

  void addFolder(List<_Line> lines, String path, int depth) {
    final items = read(path);
    if (items == null) {
      lines.add(_Line(path, 'Cannot open this folder', depth, Icons.block,
          note: true));
      return;
    }
    for (final item in items) {
      if (item is Directory) {
        final isOpen = open.contains(item.path.toLowerCase());
        lines.add(_Line(item.path, baseName(item.path), depth,
            isOpen ? Icons.folder_open : Icons.folder,
            isFolder: true));
        if (isOpen) addFolder(lines, item.path, depth + 1);
      } else {
        lines.add(_Line(item.path, baseName(item.path), depth,
            Icons.description_outlined));
      }
    }
  }

  List<_Line> visibleLines() {
    final workspace = widget.workspace;
    if (workspace != null) {
      final top = [
        _Line(workspace, baseName(workspace), 0, Icons.folder_open,
            isFolder: true),
      ];
      if (open.contains(workspace.toLowerCase())) {
        addFolder(top, workspace, 1);
      }
      return top;
    }
    final lines = [
      const _Line(root, root, 0, Icons.computer, isFolder: true),
    ];
    if (!open.contains(root.toLowerCase())) return lines;
    for (final drive in drives) {
      lines.add(_Line(drive, 'Local Disk (${drive.substring(0, 2)})', 1,
          Icons.storage,
          isFolder: true));
      if (open.contains(drive.toLowerCase())) addFolder(lines, drive, 2);
    }
    return lines;
  }

  void tap(_Line line) {
    if (line.note) return;
    if (!line.isFolder) {
      setState(() => selectedFile = line.path);
      widget.onOpenFile(line.path);
      return;
    }
    final key = line.path.toLowerCase();
    setState(() {
      selectedFile = null;
      if (open.remove(key)) {
        contents.remove(key); // read again next time it is opened
      } else {
        open.add(key);
      }
    });
    if (line.path != root) widget.onSelectFolder(line.path);
  }

  Color colorOf(_Line line) {
    if (line.note) return badColor;
    if (line.icon == Icons.computer || line.icon == Icons.storage) {
      return accent;
    }
    if (line.isFolder) return folderColor;
    return _fileColors[line.name.toLowerCase().split('.').last] ??
        Colors.white70;
  }

  // The > or v arrow in front of a folder.
  Widget sign(_Line line) {
    if (!line.isFolder) return const SizedBox(width: 16);
    final isOpen = open.contains(line.path.toLowerCase());
    return Icon(isOpen ? Icons.expand_more : Icons.chevron_right,
        size: 16, color: accent);
  }

  @override
  Widget build(BuildContext context) {
    final lines = visibleLines();
    // Only the lines on screen are drawn, which saves memory.
    return ListView.builder(
      itemCount: lines.length,
      itemExtent: 24,
      itemBuilder: (context, index) {
        final line = lines[index];
        final marked = selectedFile != null
            ? line.path == selectedFile
            : line.path.toLowerCase() == widget.selected.toLowerCase();
        return Material(
          color: marked ? Colors.white12 : Colors.transparent,
          child: InkWell(
            onTap: () => tap(line),
            child: Padding(
              padding: EdgeInsets.only(left: 6.0 + line.depth * 12, right: 6),
              child: Row(
                children: [
                  sign(line),
                  const SizedBox(width: 3),
                  Icon(line.icon, size: 16, color: colorOf(line)),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(line.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
