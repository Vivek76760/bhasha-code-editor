import 'dart:io';

// A file can belong to a whole project. Then the project is built, not
// the one file.
class Project {
  const Project(this.kind, this.folder, this.file, this.runFolder);

  // cargo, csharp, go or flutter
  final String kind;
  // The folder that holds the project file.
  final String folder;
  // The project file itself.
  final String file;
  // Where the run command is started.
  final String runFolder;

  String get name => folder.substring(folder.lastIndexOf('\\') + 1);
}

// true if the file is somewhere inside the folder.
bool insideFolder(String path, String folder) {
  var start = folder.replaceAll('/', '\\').toLowerCase();
  if (!start.endsWith('\\')) start = '$start\\';
  return path.replaceAll('/', '\\').toLowerCase().startsWith(start);
}

// The nearest folder above the file for which look() finds something.
(String, String)? _above(String path, String? Function(Directory) look) {
  var folder = File(path).parent;
  while (true) {
    try {
      final found = look(folder);
      if (found != null) return (folder.path, found);
    } on FileSystemException {
      // A folder that cannot be read holds no project of ours.
    }
    if (folder.parent.path == folder.path) return null;
    folder = folder.parent;
  }
}

String? _named(Directory folder, String name) {
  final file = File('${folder.path}${Platform.pathSeparator}$name');
  return file.existsSync() ? file.path : null;
}

// The project this file belongs to, or null for a file on its own.
Project? findProject(String path) {
  final lower = path.toLowerCase();
  final here = File(path).parent.path;
  bool under(String root, String folder) =>
      insideFolder(path, '$root${Platform.pathSeparator}$folder');

  if (lower.endsWith('.rs')) {
    final found = _above(path, (folder) => _named(folder, 'Cargo.toml'));
    if (found == null || !under(found.$1, 'src')) return null;
    return Project('cargo', found.$1, found.$2, found.$1);
  }
  if (lower.endsWith('.cs')) {
    final found = _above(path, (folder) {
      for (final item in folder.listSync()) {
        if (item is File && item.path.toLowerCase().endsWith('.csproj')) {
          return item.path;
        }
      }
      return null;
    });
    if (found == null) return null;
    return Project('csharp', found.$1, found.$2, found.$1);
  }
  if (lower.endsWith('.go') && !lower.endsWith('_test.go')) {
    final found = _above(path, (folder) => _named(folder, 'go.mod'));
    if (found == null) return null;
    var program = false;
    try {
      program = RegExp(r'^package\s+main\b', multiLine: true)
          .hasMatch(File(path).readAsStringSync());
    } on FileSystemException {
      // Run from the top folder.
    }
    return Project('go', found.$1, found.$2, program ? here : found.$1);
  }
  if (lower.endsWith('.dart')) {
    final found = _above(path, (folder) => _named(folder, 'pubspec.yaml'));
    if (found == null || !under(found.$1, 'lib')) return null;
    try {
      if (!File(found.$2).readAsStringSync().contains('sdk: flutter')) {
        return null;
      }
    } on FileSystemException {
      return null;
    }
    return Project('flutter', found.$1, found.$2, found.$1);
  }
  return null;
}
