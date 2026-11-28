// Built-in dialogs on the widgets layer only.
//
// The package does not import `package:flutter/material.dart` (deprecated since Flutter 3.50) or
// `package:material_ui`, so its default dialogs work the same in apps built with the legacy
// Material library, with `material_ui` or with `cupertino_ui`. The look follows the caller: the
// text style comes from the caller's `DefaultTextStyle` and the accent from `DefaultSelectionStyle`
// (set to the primary color by `MaterialApp`). Apps that want their own design pass a builder.
import 'package:flutter/widgets.dart';

/// Colors and text style of the built-in dialogs, taken from the calling context.
@immutable
class PlainDialogStyle {
  /// Creates a style.
  const PlainDialogStyle({
    required this.text,
    required this.accent,
    required this.onAccent,
    required this.surface,
  });

  /// Derives the style from [context] (the widget that opens the dialog).
  factory PlainDialogStyle.of(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    final callerColor = base.color;
    final dark = callerColor != null && callerColor.computeLuminance() > 0.5;
    final accent = DefaultSelectionStyle.of(context).cursorColor ?? const Color(0xFF006A6A);
    return PlainDialogStyle(
      text: base.copyWith(
        color: dark ? const Color(0xFFE6E0E9) : const Color(0xFF1D1B20),
        fontSize: 14,
        height: 1.43,
        fontWeight: FontWeight.w400,
        decoration: TextDecoration.none,
      ),
      accent: accent,
      onAccent: accent.computeLuminance() > 0.5 ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      surface: dark ? const Color(0xFF2B2930) : const Color(0xFFF3EDF7),
    );
  }

  /// Body text style.
  final TextStyle text;

  /// Accent color (filled button, check box, text button label).
  final Color accent;

  /// Text color on [accent].
  final Color onAccent;

  /// Dialog background.
  final Color surface;
}

class _PlainDialogScope extends InheritedWidget {
  const _PlainDialogScope({required this.style, required super.child});

  final PlainDialogStyle style;

  @override
  bool updateShouldNotify(_PlainDialogScope old) => old.style != style;
}

PlainDialogStyle _styleOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_PlainDialogScope>()?.style ??
    PlainDialogStyle.of(context);

/// Shows a modal dialog built with widgets only (see the file comment).
Future<T?> showPlainDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = false,
  bool useRootNavigator = true,
}) {
  final style = PlainDialogStyle.of(context);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierDismissible ? 'Dismiss' : null,
    barrierColor: const Color(0x8A000000),
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (ctx, animation, secondaryAnimation) => _PlainDialogScope(
      style: style,
      child: Builder(builder: builder),
    ),
    transitionBuilder: (ctx, animation, secondaryAnimation, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    ),
  );
}

/// A dialog card: title, scrollable content and a row of actions.
class PlainDialog extends StatelessWidget {
  /// Creates a dialog.
  const PlainDialog({super.key, required this.title, required this.content, required this.actions});

  /// Title text.
  final String title;

  /// Body (scrolls when it is too tall).
  final Widget content;

  /// Buttons, end-aligned.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final s = _styleOf(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: title,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: s.surface,
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [
                  BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 8)),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: DefaultTextStyle(
                  style: s.text,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title, style: s.text.copyWith(fontSize: 22, height: 1.27)),
                      const SizedBox(height: 16),
                      Flexible(child: SingleChildScrollView(child: content)),
                      const SizedBox(height: 20),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: actions,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A dialog button: text style, or filled with the accent color.
class PlainDialogButton extends StatelessWidget {
  /// Creates a button.
  const PlainDialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.filled = false,
  });

  /// Button text.
  final String label;

  /// Tap handler.
  final VoidCallback onPressed;

  /// Filled with the accent color (primary action).
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final s = _styleOf(context);
    return Semantics(
      button: true,
      enabled: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 64),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          decoration: filled
              ? BoxDecoration(color: s.accent, borderRadius: BorderRadius.circular(20))
              : null,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: s.text.copyWith(
              color: filled ? s.onAccent : s.accent,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// A check box with a label; the whole row is tappable.
class PlainDialogCheck extends StatelessWidget {
  /// Creates a check row.
  const PlainDialogCheck({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
  });

  /// Checked state.
  final bool value;

  /// Called with the new state.
  final ValueChanged<bool> onChanged;

  /// Label text.
  final String label;

  @override
  Widget build(BuildContext context) {
    final s = _styleOf(context);
    final border = s.text.color ?? const Color(0xFF1D1B20);
    return Semantics(
      checked: value,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: value ? s.accent : null,
                  border: Border.all(color: value ? s.accent : border, width: 2),
                  borderRadius: BorderRadius.circular(2),
                ),
                child: value ? CustomPaint(painter: _CheckPainter(s.onAccent)) : null,
              ),
              const SizedBox(width: 16),
              Expanded(child: Text(label)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path()
      ..moveTo(size.width * 0.15, size.height * 0.5)
      ..lineTo(size.width * 0.4, size.height * 0.75)
      ..lineTo(size.width * 0.85, size.height * 0.25);
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color;
}
