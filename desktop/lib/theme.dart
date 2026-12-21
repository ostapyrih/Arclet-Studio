import 'package:flutter/material.dart';

/// Arclet Studio colours. Widgets read them through [BuildContext.c].
class Palette extends ThemeExtension<Palette> {
  final Color base, panel, raised, line, text, muted, mint, rose, blue, dots;
  const Palette({
    required this.base,
    required this.panel,
    required this.raised,
    required this.line,
    required this.text,
    required this.muted,
    required this.mint,
    required this.rose,
    required this.blue,
    required this.dots,
  });

  static const dark = Palette(
    base: Color(0xff101318),
    panel: Color(0xff191e26),
    raised: Color(0xff202733),
    line: Color(0xff303641),
    text: Color(0xfff2f5f9),
    muted: Color(0xff96a3b6),
    mint: Color(0xff59e1be),
    rose: Color(0xffff8890),
    blue: Color(0xff98aeff),
    dots: Color(0xff252c36),
  );
  static const light = Palette(
    base: Color(0xfff2f4f7),
    panel: Color(0xffffffff),
    raised: Color(0xffe9edf2),
    line: Color(0xffd3dae3),
    text: Color(0xff17202c),
    muted: Color(0xff566476),
    mint: Color(0xff047a62),
    rose: Color(0xffb8323d),
    blue: Color(0xff3c55b8),
    dots: Color(0xffd9dfe7),
  );

  @override
  Palette copyWith() => this;
  @override
  Palette lerp(Palette? other, double t) => t < .5 ? this : other ?? this;
}

ThemeData studioTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final scheme = ColorScheme.fromSeed(seedColor: p.mint, brightness: brightness)
      .copyWith(
        primary: p.mint,
        onPrimary: brightness == Brightness.dark ? p.base : Colors.white,
        error: p.rose,
        surface: p.panel,
        onSurface: p.text,
        outlineVariant: p.line,
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(7));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.base,
    dividerTheme: DividerThemeData(color: p.line, space: 1, thickness: 1),
    dialogTheme: DialogThemeData(backgroundColor: p.panel),
    cardTheme: CardThemeData(
      color: p.panel,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: p.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: shape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: BorderSide(color: p.line),
      ),
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 400),
    ),
    extensions: [p],
  );
}

extension StudioTheme on BuildContext {
  Palette get c => Theme.of(this).extension<Palette>() ?? Palette.dark;
  TextStyle get small => TextStyle(color: c.muted, fontSize: 12);
  TextStyle get heading =>
      TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w600);
  TextStyle get mono => TextStyle(
    fontFamily: 'DejaVu Sans Mono',
    fontFamilyFallback: const ['Consolas', 'Menlo', 'monospace'],
    color: c.muted,
    fontSize: 12,
  );
}

class Logo extends StatelessWidget {
  const Logo({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      color: context.c.mint,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(Icons.change_history_rounded, color: context.c.panel, size: 23),
  );
}

class Tag extends StatelessWidget {
  final String label;
  final Color color;
  const Tag(this.label, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      color: color.withValues(alpha: .12),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );
}

class DividerHandle extends StatelessWidget {
  final bool vertical;
  final ValueChanged<double> resize;
  final VoidCallback? done;
  const DividerHandle(
    this.resize, {
    super.key,
    this.vertical = true,
    this.done,
  });
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: vertical
        ? SystemMouseCursors.resizeColumn
        : SystemMouseCursors.resizeRow,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: vertical ? (d) => resize(d.delta.dx) : null,
      onHorizontalDragEnd: vertical ? (_) => done?.call() : null,
      onVerticalDragUpdate: vertical ? null : (d) => resize(d.delta.dy),
      onVerticalDragEnd: vertical ? null : (_) => done?.call(),
      child: Container(
        color: context.c.base,
        width: vertical ? 5 : null,
        height: vertical ? null : 5,
        child: Center(
          child: Container(
            width: vertical ? 2 : 34,
            height: vertical ? 34 : 2,
            color: context.c.line,
          ),
        ),
      ),
    ),
  );
}

/// Title, explanation and actions shared by the full-width pages.
class PageFrame extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final Widget child;
  const PageFrame({
    super.key,
    required this.title,
    this.actions = const [],
    required this.child,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 10,
          children: [
            Text(
              title,
              style: TextStyle(
                color: context.c.text,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            Wrap(spacing: 10, runSpacing: 10, children: actions),
          ],
        ),
        const SizedBox(height: 18),
        Expanded(child: child),
      ],
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  required String cancel,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 420, child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(cancel),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
