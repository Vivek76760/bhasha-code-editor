import 'package:flutter/material.dart';

import 'commands.dart' show plain;
import 'highlight.dart';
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
Set<String> _inFile = {};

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
    _inFile = {for (final found in _anyWord.allMatches(text)) found[0]!};
  }
  final matches = <String>{
    for (final word in {..._inFile, ...known})
      if (word != typed[0] && plain(word).startsWith(begin)) word,
  }.toList()
    ..sort((a, b) =>
        a.length != b.length ? a.length - b.length : a.compareTo(b));
  return Suggestions(from + typed.start, matches.take(8).toList());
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
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: code,
          builder: (context, _, __) {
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
