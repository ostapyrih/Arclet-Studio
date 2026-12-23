import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'strings.dart';
import 'theme.dart';

/// One thing to choose: what it is called and what it is for.
class Option<T> {
  final T value;
  final String group, title, about;
  final IconData icon;

  /// Why it cannot be chosen now.
  final String? blocked;
  const Option(
    this.value, {
    required this.group,
    required this.title,
    required this.about,
    required this.icon,
    this.blocked,
  });
}

/// A list with groups, explanations and search next to the widget of [context].
/// The arrows and Enter work while one types.
Future<T?> pick<T>(BuildContext context, List<Option<T>> options) {
  final box = context.findRenderObject()! as RenderBox;
  final code = context.dependOnInheritedWidgetOfExactType<Language>()!.code;
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black26,
    builder: (_) => Language(
      code: code,
      child: CustomSingleChildLayout(
        delegate: _Beside(box.localToGlobal(Offset.zero) & box.size),
        child: _Picker<T>(options),
      ),
    ),
  );
}

class _Beside extends SingleChildLayoutDelegate {
  final Rect anchor;
  const _Beside(this.anchor);
  static const _edge = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) => BoxConstraints(
    maxWidth: (box.maxWidth - 2 * _edge).clamp(0, 340),
    maxHeight: (box.maxHeight - 2 * _edge).clamp(0, 460),
  );

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    anchor.left.clamp(_edge, size.width - child.width - _edge),
    (anchor.bottom + 4).clamp(_edge, size.height - child.height - _edge),
  );

  @override
  bool shouldRelayout(_Beside old) => old.anchor != anchor;
}

class _Picker<T> extends StatefulWidget {
  final List<Option<T>> options;
  const _Picker(this.options);
  @override
  State<_Picker<T>> createState() => _PickerState<T>();
}

class _PickerState<T> extends State<_Picker<T>> {
  final _search = TextEditingController();
  final _current = GlobalKey();
  late int _at = _first();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Option<T>> get _found {
    final words = _search.text.toLowerCase().split(' ');
    return [
      for (final o in widget.options)
        if (words.every(
          '${o.title} ${o.about} ${o.group}'.toLowerCase().contains,
        ))
          o,
    ];
  }

  /// What Enter takes: a name that fits is better than an explanation.
  int _first() {
    final text = _search.text.trim().toLowerCase(), found = _found;
    final named = found.indexWhere(
      (o) => o.blocked == null && o.title.toLowerCase().contains(text),
    );
    return named >= 0 ? named : found.indexWhere((o) => o.blocked == null);
  }

  void _move(int by) {
    final free = [
      for (final (i, o) in _found.indexed)
        if (o.blocked == null) i,
    ];
    if (free.isEmpty) return;
    final now = free.indexOf(_at);
    setState(() => _at = free[(now + by) % free.length]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current.currentContext case final BuildContext row) {
        Scrollable.ensureVisible(row, alignment: .5);
      }
    });
  }

  void _choose(Option<T> option) {
    if (option.blocked == null) Navigator.pop(context, option.value);
  }

  Widget _row(Option<T> o, bool on) {
    final c = context.c, free = o.blocked == null;
    return Opacity(
      opacity: free ? 1 : .5,
      child: Material(
        key: on ? _current : null,
        color: on && free ? c.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: free ? () => _choose(o) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.mint.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(o.icon, size: 17, color: c.mint),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o.title,
                        style: TextStyle(fontSize: 13, color: c.text),
                      ),
                      Text(o.blocked ?? o.about, style: context.small),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, found = _found;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
      },
      child: Material(
        color: c.panel,
        elevation: 12,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: c.line),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              child: TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(fontSize: 13),
                onChanged: (_) => setState(() => _at = _first()),
                onSubmitted: (_) {
                  if (_at >= 0) _choose(_found[_at]);
                },
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                  hintText: context.t('pickSearch'),
                  prefixIcon: const Icon(Icons.search, size: 18),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
              ),
            ),
            Flexible(
              child: found.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text(context.t('noFiles'), style: context.small),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, o) in found.indexed) ...[
                            if (i == 0 || found[i - 1].group != o.group)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                                child: Text(
                                  o.group,
                                  style: context.small.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            _row(o, i == _at),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
