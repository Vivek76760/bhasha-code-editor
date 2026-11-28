import 'package:flutter/material.dart';

import 'highlight.dart';
import 'theme.dart';

// Line numbers beside the text. Click one to add or remove a breakpoint.
class LineGutter extends StatefulWidget {
  const LineGutter({
    super.key,
    required this.text,
    required this.scroll,
    required this.focus,
    required this.changes,
    required this.breakpoints,
    required this.pausedLine,
    this.onToggle,
  });

  final TextEditingController text;
  final ScrollController scroll;
  final FocusNode focus;
  // Tells when breakpoints or the paused line change.
  final Listenable changes;
  final Set<int> Function() breakpoints;
  final int? Function() pausedLine;
  // null for files that cannot be debugged.
  final void Function(int line)? onToggle;

  @override
  State<LineGutter> createState() => _LineGutterState();
}

class _LineGutterState extends State<LineGutter> {
  String? counted;
  List<int> starts = const [0];
  // The lines on screen: number, top and bottom.
  final List<(int, double, double)> shown = [];

  // Where every line begins. Counted again only when the text changes.
  List<int> lineStarts() {
    final words = widget.text.text;
    if (!identical(words, counted)) {
      counted = words;
      final found = [0];
      var at = words.indexOf('\n');
      while (at >= 0) {
        found.add(at + 1);
        at = words.indexOf('\n', at + 1);
      }
      starts = found;
    }
    return starts;
  }

  void paintLines(Canvas canvas, Size size) {
    shown.clear();
    final editable = widget.focus.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    final own = context.findRenderObject() as RenderBox?;
    if (editable == null || !editable.hasSize || own == null) {
      // The text is not drawn yet. Try once more after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    canvas.clipRect(Offset.zero & size);
    final lines = lineStarts();
    final shift = editable.localToGlobal(Offset.zero).dy -
        own.localToGlobal(Offset.zero).dy;
    Rect caret(int index) => editable
        .getLocalRectForCaret(TextPosition(offset: lines[index]))
        .shift(Offset(0, shift));

    // Find the first line on screen without measuring them all.
    var low = 0;
    var high = lines.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (caret(middle).top <= 0) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }

    final cursor = widget.text.selection.baseOffset;
    final marks = widget.breakpoints();
    final paused = widget.pausedLine();
    final code = widget.text;
    final wrong = <int>{
      if (code is CodeController)
        for (final one in code.problems) one.line,
    };
    for (var i = low; i < lines.length; i++) {
      final box = caret(i);
      if (box.top > size.height) break;
      final bottom =
          i + 1 < lines.length ? caret(i + 1).top : box.top + box.height;
      final number = i + 1;
      shown.add((number, box.top, bottom));
      final middle = box.top + box.height / 2;
      if (paused == number) {
        canvas.drawRect(Rect.fromLTWH(0, box.top, size.width, box.height),
            Paint()..color = Colors.amber.withAlpha(110));
      }
      if (marks.contains(number)) {
        canvas.drawCircle(Offset(9, middle), 5, Paint()..color = Colors.red);
      }
      final here = cursor >= lines[i] &&
          (i + 1 == lines.length || cursor < lines[i + 1]);
      final label = TextPainter(
        text: TextSpan(
          text: '$number',
          style: TextStyle(
            fontFamily: 'Consolas',
            fontSize: 13,
            color: wrong.contains(number)
                ? Colors.redAccent
                : (here ? Colors.white : Colors.white38),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas,
          Offset(size.width - label.width - 4, middle - label.height / 2));
      label.dispose();
    }
  }

  void click(TapDownDetails details) {
    final y = details.localPosition.dy;
    for (final (number, top, bottom) in shown) {
      if (y >= top && y < bottom) {
        widget.onToggle?.call(number);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.text, widget.changes]),
      builder: (context, _) {
        final digits = '${lineStarts().length}'.length;
        return MouseRegion(
          cursor: widget.onToggle == null
              ? MouseCursor.defer
              : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.onToggle == null ? null : click,
            child: Container(
              width: 28 + 8.0 * (digits < 2 ? 2 : digits),
              decoration: BoxDecoration(
                border: Border(
                    right: BorderSide(color: accent.withAlpha(40))),
              ),
              child: CustomPaint(
                painter: _GutterPainter(this),
                size: Size.infinite,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GutterPainter extends CustomPainter {
  _GutterPainter(this.gutter)
      : super(
          repaint: Listenable.merge([
            gutter.widget.scroll,
            gutter.widget.text,
            gutter.widget.changes,
          ]),
        );

  final _LineGutterState gutter;

  @override
  void paint(Canvas canvas, Size size) => gutter.paintLines(canvas, size);

  @override
  bool shouldRepaint(_GutterPainter old) => true;
}
