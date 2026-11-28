import 'package:flutter/material.dart';

// Black with blue lines, like VS Code's high contrast look.
const Color accent = Color(0xFF6FC3DF);

const Color folderColor = Color(0xFFE8B84A);
const Color goodColor = Color(0xFF6BCB77);
const Color badColor = Color(0xFFFF6B6B);
const Color addColor = Color(0xFFB388FF);

// The colour of a button, chosen by its picture.
Color iconColor(IconData icon) {
  if (icon == Icons.close || icon == Icons.delete_outline) return badColor;
  if (icon == Icons.add ||
      icon == Icons.note_add_outlined ||
      icon == Icons.save_outlined ||
      icon == Icons.keyboard_return) {
    return goodColor;
  }
  if (icon == Icons.create_new_folder_outlined) return folderColor;
  return accent;
}

ThemeData appTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: accent,
      surface: Colors.black,
      onSurface: Colors.white,
    ),
    scaffoldBackgroundColor: Colors.black,
    visualDensity: VisualDensity.compact,
    fontFamily: 'Segoe UI',
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: accent,
        side: const BorderSide(color: accent),
      ),
    ),
    popupMenuTheme: const PopupMenuThemeData(color: Color(0xFF111111)),
    menuTheme: const MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(Color(0xFF111111)),
        side: WidgetStatePropertyAll(BorderSide(color: accent)),
      ),
    ),
  );
}

// A rounded box with a blue border.
class PanelBox extends StatelessWidget {
  const PanelBox({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(6),
      ),
      // Drawn on top, so rows inside cannot cover the border.
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: accent.withAlpha(150)),
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

// The gap between two panels. Drag it to change their size.
class Splitter extends StatelessWidget {
  const Splitter({super.key, required this.vertical, required this.onDrag});

  // true: an upright line that moves left and right.
  final bool vertical;
  final void Function(double delta) onDrag;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: vertical
          ? SystemMouseCursors.resizeLeftRight
          : SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate:
            vertical ? (details) => onDrag(details.delta.dx) : null,
        onVerticalDragUpdate:
            vertical ? null : (details) => onDrag(details.delta.dy),
        child: SizedBox(
          width: vertical ? 5 : double.infinity,
          height: vertical ? double.infinity : 5,
        ),
      ),
    );
  }
}

// A small icon button used in panel headers.
Widget smallButton(IconData icon, String tip, VoidCallback onPressed) {
  return IconButton(
    icon: Icon(icon, size: 16, color: iconColor(icon)),
    tooltip: tip,
    onPressed: onPressed,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
  );
}
