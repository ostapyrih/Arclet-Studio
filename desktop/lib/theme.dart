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
  Widget build(BuildContext context) => Image.asset(
    'installer/icon.png',
    width: 30,
    height: 30,
    filterQuality: FilterQuality.medium,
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

/// A tab of a panel or of the middle of the editor.
class PanelTab extends StatelessWidget {
  final String label;
  final bool on, dot;
  final IconData? icon;
  final VoidCallback press;
  final VoidCallback? close;
  const PanelTab(
    this.label, {
    super.key,
    required this.on,
    required this.press,
    this.icon,
    this.dot = false,
    this.close,
  });
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: press,
        child: Container(
          height: 34,
          padding: EdgeInsets.only(left: 12, right: close == null ? 12 : 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: on ? c.mint : Colors.transparent,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: on ? c.mint : c.muted),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: on ? c.text : c.muted),
                ),
              ),
              if (dot)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(Icons.circle, size: 7, color: c.mint),
                ),
              if (close != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: InkResponse(
                    radius: 12,
                    onTap: close,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.close, size: 14, color: c.muted),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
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

/// Asks for a name. Null when the person changed their mind.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String value,
  required String action,
  required String cancel,
}) {
  final text = TextEditingController(text: value)
    ..selection = TextSelection(baseOffset: 0, extentOffset: value.length);
  void done(BuildContext ctx) {
    final name = text.text.trim();
    Navigator.pop(ctx, name.isEmpty || name == value ? null : name);
  }

  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 340,
        child: TextField(
          controller: text,
          autofocus: true,
          onSubmitted: (_) => done(ctx),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(cancel)),
        FilledButton(onPressed: () => done(ctx), child: Text(action)),
      ],
    ),
  );
}

/// A narrow field that filters what is under it.
class SearchField extends StatelessWidget {
  final TextEditingController text;
  final String hint;
  final VoidCallback changed;
  const SearchField(
    this.text, {
    super.key,
    required this.hint,
    required this.changed,
  });
  @override
  Widget build(BuildContext context) => TextField(
    controller: text,
    style: const TextStyle(fontSize: 13),
    onChanged: (_) => changed(),
    decoration: InputDecoration(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 9),
      hintText: hint,
      hintMaxLines: 1,
      prefixIcon: const Icon(Icons.search, size: 18),
      prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      suffixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      suffixIcon: text.text.isEmpty
          ? null
          : InkWell(
              onTap: () {
                text.clear();
                changed();
              },
              child: const Icon(Icons.close, size: 15),
            ),
    ),
  );
}
