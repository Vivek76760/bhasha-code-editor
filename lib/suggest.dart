import 'package:flutter/material.dart';

import 'commands.dart' show plain;
import 'highlight.dart';
import 'smart.dart';
import 'theme.dart';

final RegExp _anyWord =
    RegExp(r'[\p{L}_][\p{L}\p{M}\p{N}_]*', unicode: true);
final RegExp _endWord =
    RegExp(r'[\p{L}_][\p{L}\p{M}\p{N}_]*$', unicode: true);

// Words that can finish what is being typed, and where that typing began.
class Suggestions {
  const Suggestions(this.start, this.words);

  final int start;
  final List<String> words;

  static const Suggestions none = Suggestions(0, []);
}

// The words of the last text, so they are not collected twice.
String? _counted;
Map<String, int> _inFile = {}; // word -> how often it is used
Set<String> _afterDot = {};

// Suggests words from the file itself and from the language.
Suggestions suggest(CodeController code) {
  final known = languageWords(code.path);
  final text = code.text;
  final selection = code.selection;
  if (known == null ||
      text.length > CodeController.most ||
      !selection.isValid ||
      !selection.isCollapsed) {
    return Suggestions.none;
  }
  final cursor = selection.start;
  // The language server's words, when they are for exactly this place.
  if (smartHelp.on &&
      smartHelp.words.isNotEmpty &&
      smartHelp.forCursor == cursor &&
      smartHelp.forText == text) {
    return Suggestions(smartHelp.start, smartHelp.words);
  }
  // Not in the middle of a word.
  if (cursor < text.length &&
      _anyWord.matchAsPrefix(text.substring(cursor, cursor + 1)) != null) {
    return Suggestions.none;
  }
  final from = cursor > 80 ? cursor - 80 : 0;
  final typed = _endWord.firstMatch(text.substring(from, cursor));
  if (typed == null || typed[0]!.length < 2) return Suggestions.none;
  final begin = plain(typed[0]!);

  if (!identical(text, _counted)) {
    _counted = text;
    _inFile = {};
    _afterDot = {};
    for (final found in _anyWord.allMatches(text)) {
      final word = found[0]!;
      _inFile[word] = (_inFile[word] ?? 0) + 1;
      if (found.start > 0 && text[found.start - 1] == '.') {
        _afterDot.add(word);
      }
    }
  }
  final start = from + typed.start;
  // The word being typed does not count as already used.
  int uses(String word) =>
      (_inFile[word] ?? 0) - (word == typed[0] ? 1 : 0);
  List<String> fitting(Iterable<String> words) => [
        for (final word in words)
          if (word != typed[0] && plain(word).startsWith(begin)) word,
      ];
  // After a dot, the names used after dots come first.
  var matches = start > 0 && text[start - 1] == '.'
      ? fitting(_afterDot)
      : <String>[];
  if (matches.isEmpty) matches = fitting({..._inFile.keys, ...known});
  matches.sort((a, b) {
    final more = uses(b) - uses(a);
    if (more != 0) return more;
    return a.length != b.length ? a.length - b.length : a.compareTo(b);
  });
  return Suggestions(start, matches.take(8).toList());
}

// A strip under the file with words to click.
class SuggestBar extends StatelessWidget {
  const SuggestBar({super.key, required this.code, required this.onPick});

  final CodeController code;
  final void Function(String word) onPick;

  @override
  Widget build(BuildContext context) {
    if (languageWords(code.path) == null) return const SizedBox.shrink();
    // Clicking here must not take the cursor out of the file.
    return TextFieldTapRegion(
      child: Container(
        height: 30,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: accent.withAlpha(60))),
        ),
        child: AnimatedBuilder(
          animation: Listenable.merge([code, smartHelp]),
          builder: (context, _) {
            final words = suggest(code).words;
            if (words.isEmpty) {
              return const Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.only(left: 10),
                  child: Text('Suggestions show here as you type',
                      style: TextStyle(fontSize: 12, color: Colors.white38)),
                ),
              );
            }
            return ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < words.length; i++)
                  InkWell(
                    canRequestFocus: false,
                    onTap: () => onPick(words[i]),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        // Tab takes the first one.
                        i == 0 ? '${words[i]}   (Tab)' : words[i],
                        style: TextStyle(
                          fontFamily: 'Consolas',
                          fontSize: 13,
                          color: i == 0 ? goodColor : Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
