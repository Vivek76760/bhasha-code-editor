import 'dart:convert';
import 'dart:io';

// Checking a file for errors runs that language's own tool on it, so it
// is done only in folders the person has said they trust. The list is
// kept in a small file next to the app.

File _list() => File('${File(Platform.resolvedExecutable).parent.path}'
    '${Platform.pathSeparator}trusted_folders.json');

String _clean(String folder) {
  var words = folder.toLowerCase().replaceAll('/', '\\');
  while (words.endsWith('\\')) {
    words = words.substring(0, words.length - 1);
  }
  return words;
}

Set<String>? _trusted;

Set<String> _load() {
  final loaded = _trusted;
  if (loaded != null) return loaded;
  final found = <String>{};
  try {
    final data = jsonDecode(_list().readAsStringSync());
    if (data is List) found.addAll(data.whereType<String>());
  } on FormatException {
    // A damaged list: ask again.
  } on FileSystemException {
    // No list yet.
  }
  return _trusted = found;
}

// A trusted folder covers the folders inside it. A whole drive such as
// D:\ covers only the files directly in it.
bool isTrustedFolder(String folder) {
  final wanted = _clean(folder);
  return _load().any((one) =>
      wanted == one || (!one.endsWith(':') && wanted.startsWith('$one\\')));
}

void trustFolder(String folder) {
  _load().add(_clean(folder));
  try {
    _list().writeAsStringSync(jsonEncode(_load().toList()));
  } on FileSystemException {
    // Not saved: it is trusted until the app is closed.
  }
}
