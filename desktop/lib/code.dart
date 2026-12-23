import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'studio.dart';
import 'theme.dart';

const _keywords = {
  'alignas', 'auto', 'bool', 'break', 'case', 'char', 'class', 'const', //
  'constexpr', 'continue', 'default', 'delete', 'do', 'double', 'else', 'enum',
  'extern', 'false', 'float', 'for', 'if', 'inline', 'int', 'int8_t', 'int16_t',
  'int32_t', 'long', 'namespace', 'new', 'nullptr', 'operator', 'private',
  'public', 'return', 'short', 'signed', 'sizeof', 'static', 'struct', 'switch',
  'template', 'this', 'true', 'typedef', 'typename', 'uint8_t', 'uint16_t',
  'uint32_t', 'union', 'unsigned', 'using', 'void', 'volatile', 'while',
};

final _tokens = RegExp(
  r'(//[^\n]*|/\*[\s\S]*?(?:\*/|$))'
  r'''|("(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?)'''
  r'|(^[ \t]*#[^\n]*)'
  r'|\b(\d[\w.]*)'
  r'|\b([A-Za-z_]\w*)\b(?=( *\()?)',
  multiLine: true,
);

/// Text of a C++ file, coloured as it is typed.
class CodeController extends TextEditingController {
  final bool highlight;
  CodeController({super.text, required this.highlight});

  String? _seen;
  Brightness? _light;
  TextSpan? _made;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // Moving the caret must not colour a whole file again.
    if (!highlight || text.length > 200000) {
      return TextSpan(text: text, style: style);
    }
    final light = Theme.of(context).brightness;
    if (_seen == text && _light == light) return _made!;
    final c = context.c, parts = <TextSpan>[];
    var end = 0;
    for (final m in _tokens.allMatches(text)) {
      final color = m[1] != null
          ? c.muted
          : m[2] != null
          ? c.mint
          : m[3] != null || _keywords.contains(m[5])
          ? c.rose
          : m[4] != null || (m[5]?.startsWith('ARC_') ?? false)
          ? c.blue
          : m[6] != null
          ? c.blue
          : null;
      if (color == null) continue;
      if (m.start > end) {
        parts.add(TextSpan(text: text.substring(end, m.start)));
      }
      parts.add(
        TextSpan(
          text: m[0],
          style: TextStyle(color: color),
        ),
      );
      end = m.end;
    }
    parts.add(TextSpan(text: text.substring(end)));
    _seen = text;
    _light = light;
    return _made = TextSpan(style: style, children: parts);
  }
}

/// What the word before the caret can become.
class Hints {
  final Json data;
  final String source;
  const Hints(this.data, this.source);

  static final _word = RegExp(r'[A-Za-z_]\w*$');

  /// The rows that fit at [caret], and how much of the word is typed.
  (List<Json>, int) at(String text, int caret) {
    final before = text.substring(0, caret);
    final line = before.substring(before.lastIndexOf('\n') + 1);
    final typed = _word.firstMatch(line)?[0] ?? '';
    final lead = line.substring(0, line.length - typed.length);
    if (lead.contains('//')) return (const [], 0);
    final sdk = List<Json>.from(data['sdk'] ?? const []);
    final game = List<Json>.from(data['game'] ?? const []);
    Iterable<Json> rows;
    if (lead.endsWith('"')) {
      // The names a script asks for: its own fields and those of the others.
      final asked = RegExp(r'(\w+)\("$').firstMatch(lead)?[1];
      const kinds = {
        'integer': {'int'},
        'boolean': {'bool'},
        'sound': {'sound', 'music'},
        'sprite': {'sprite'},
        'object': {'object'},
        'scene': {'scene'},
      };
      rows = [
        for (final MapEntry(:key, :value)
            in ((data['fields'] ?? const {}) as Map).entries)
          for (final e in (value as Map).entries)
            if (kinds[asked]?.contains(e.value) ?? true)
              {
                'name': e.key,
                'kind': 'field',
                'returns': e.value,
                'about': key == source ? '' : '$key',
              },
      ];
    } else if (RegExp(r'(\w+)(\.|->)$').firstMatch(lead) case final owner?) {
      final type = RegExp(
        '\\b([A-Z]\\w*)\\s*[&*]?\\s*\\b${owner[1]}\\b',
      ).firstMatch(text)?[1];
      rows = sdk.where(
        (r) =>
            (r['kind'] == 'method' || r['kind'] == 'member') &&
            (type == null || r['type'] == type),
      );
    } else if (RegExp(r'([\w:]+)::$').firstMatch(lead) case final space?) {
      final name = space[1]!;
      rows = [...sdk, ...game].where(
        (r) =>
            (r['type'] ?? '') == '' &&
            (r['space'] == name || r['space'] == 'arc::$name'),
      );
    } else {
      if (typed.length < 2) return (const [], 0);
      rows = [
        ...game.where((r) => r['kind'] == 'script'),
        ...sdk,
      ].where((r) => r['kind'] != 'method' && r['kind'] != 'member');
    }
    final low = typed.toLowerCase(), seen = <Object?>{};
    final found = [
      for (final r in rows)
        if ((r['name'] as String).toLowerCase().contains(low) &&
            r['name'] != typed &&
            seen.add((r['name'], r['args'])))
          r,
    ];
    int rank(Json r) =>
        (r['name'] as String).toLowerCase().startsWith(low) ? 0 : 1;
    found.sort((a, b) {
      final by = rank(a) - rank(b);
      return by != 0 ? by : (a['name'] as String).compareTo(b['name']);
    });
    return (found.take(40).toList(), typed.length);
  }

  /// What to write for a row, and where the caret goes from its end.
  static (String, int) insertion(Json row) {
    final String name = row['name'];
    if (row['kind'] != 'function' && row['kind'] != 'method') return (name, 0);
    return (row['args'] as String? ?? '').isEmpty
        ? ('$name()', 0)
        : ('$name()', -1);
  }
}

/// A text file of the game with colours, SDK hints and the compiler's marks.
class CodeEditor extends StatefulWidget {
  final Studio studio;
  final String path;
  const CodeEditor(this.studio, this.path, {super.key});
  @override
  State<CodeEditor> createState() => CodeEditorState();
}

class CodeEditorState extends State<CodeEditor> {
  static const _line = 19.0, _pad = 8.0;
  Studio get studio => widget.studio;
  late final CodeController text = CodeController(
    text: studio.codeOf(widget.path),
    highlight: widget.path.contains(RegExp(r'\.(c|cc|cpp|h|hpp)$')),
  );
  late final focus = FocusNode(onKeyEvent: _key);
  final _down = ScrollController(), _across = ScrollController();
  double _char = 8;
  List<Json> _rows = const [];
  int _typed = 0, _chosen = 0, _handled = -1;
  String _last = '';
  bool get _script => widget.path.startsWith('scripts/') || text.highlight;

  @override
  void initState() {
    super.initState();
    _last = text.text;
    text.addListener(_changed);
    focus.addListener(() {
      if (!focus.hasFocus) _close();
    });
    if (_script) studio.loadHints();
    WidgetsBinding.instance.addPostFrameCallback((_) => _goTo());
  }

  @override
  void didUpdateWidget(CodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The file was changed outside, or by an agent.
    final now = studio.codeOf(widget.path);
    if (now != text.text) {
      final at = math.min(math.max(0, text.selection.baseOffset), now.length);
      _last = now;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          text.value = TextEditingValue(
            text: now,
            selection: TextSelection.collapsed(offset: at),
          );
        }
      });
    }
    if (studio.jump != _handled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goTo());
    }
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  /// Puts the caret on the line the console asked for.
  void _goTo() {
    if (!mounted || studio.jump == _handled) return;
    _handled = studio.jump;
    final line = studio.jumpLine;
    if (line == null) return;
    studio.jumpLine = null; // the next file opens as usual
    final lines = text.text.split('\n');
    var at = 0;
    for (var i = 0; i < math.min(line - 1, lines.length - 1); i++) {
      at += lines[i].length + 1;
    }
    text.selection = TextSelection.collapsed(offset: at);
    focus.requestFocus();
    if (_down.hasClients) {
      _down.jumpTo(
        ((line - 6) * _line).clamp(0, _down.position.maxScrollExtent),
      );
    }
  }

  void _close() {
    if (_rows.isNotEmpty && mounted) setState(() => _rows = const []);
  }

  void _changed() {
    if (text.text == _last) {
      // Only the caret moved.
      _close();
      return;
    }
    final grown = text.text.length > _last.length;
    _last = text.text;
    studio.edited(widget.path, text.text);
    if (grown) {
      _suggest();
    } else {
      _rows.isEmpty ? null : _suggest();
    }
    setState(() {});
  }

  void _suggest() {
    final at = text.selection;
    if (!_script || !at.isCollapsed || at.baseOffset < 0) return _close();
    final (rows, typed) = Hints(
      studio.hints,
      widget.path,
    ).at(text.text, at.baseOffset);
    setState(() {
      _rows = rows;
      _typed = typed;
      _chosen = 0;
    });
  }

  void _put(String insert, {int back = 0, int caret = 0}) {
    final at = text.selection;
    final from = at.start - back;
    final all = text.text.replaceRange(from, at.end, insert);
    text.value = TextEditingValue(
      text: all,
      selection: TextSelection.collapsed(offset: from + insert.length + caret),
    );
  }

  void _take(Json row) {
    final (insert, caret) = Hints.insertion(row);
    _put(insert, back: _typed, caret: caret);
    _close();
    focus.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey, keys = HardwareKeyboard.instance;
    if (keys.isControlPressed && key == LogicalKeyboardKey.space) {
      _suggest();
      return KeyEventResult.handled;
    }
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (_rows.isNotEmpty) {
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        final by = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        setState(() => _chosen = (_chosen + by) % _rows.length);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.tab) {
        _take(_rows[_chosen]);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        _close();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.tab && text.selection.isValid) {
      _put('  ');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter && text.selection.isValid) {
      // The next line starts where this one does, one step in after a brace.
      final before = text.text.substring(0, text.selection.start);
      final line = before.substring(before.lastIndexOf('\n') + 1);
      final lead = RegExp(r'^[ \t]*').firstMatch(line)![0]!;
      _put('\n$lead${line.trimRight().endsWith('{') ? '  ' : ''}');
      _close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Where the caret is, in the text's own coordinates.
  Offset get _caret {
    final at = text.selection.baseOffset.clamp(0, text.text.length);
    final before = text.text.substring(0, at);
    final start = before.lastIndexOf('\n') + 1;
    return Offset(
      (at - start - _typed) * _char,
      '\n'.allMatches(before).length * _line,
    );
  }

  Widget _popup(BoxConstraints box, double gutter) {
    final c = context.c, row = _rows[_chosen];
    const wide = 460.0, high = 190.0;
    final at =
        _caret + Offset(gutter - _across.offset, _pad + _line - _down.offset);
    final below = at.dy + high + 40 < box.maxHeight;
    final detail = [
      if ((row['returns'] ?? '') != '') row['returns'],
      '${row['name']}${row['args'] == null ? '' : '(${row['args']})'}',
    ].join(' ');
    return Positioned(
      left: math.max(0, math.min(at.dx, box.maxWidth - wide - 8)),
      top: below ? at.dy : null,
      bottom: below ? null : box.maxHeight - at.dy + _line,
      width: math.min(wide, box.maxWidth),
      child: TextFieldTapRegion(
        child: Material(
          elevation: 6,
          color: c.raised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: c.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 132),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemExtent: 22,
                  controller: ScrollController(
                    initialScrollOffset: math.max(0, (_chosen - 4) * 22),
                  ),
                  key: ValueKey(_chosen > 4 ? _chosen : 0),
                  itemCount: _rows.length,
                  itemBuilder: (context, i) => InkWell(
                    canRequestFocus: false,
                    onTap: () => _take(_rows[i]),
                    child: Container(
                      color: i == _chosen
                          ? c.mint.withValues(alpha: .18)
                          : null,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        '${_rows[i]['name']}',
                        overflow: TextOverflow.ellipsis,
                        style: context.mono.copyWith(color: c.text),
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: Text(
                  [
                    detail,
                    if ((row['about'] ?? '') != '') row['about'],
                  ].join('\n'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.small,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final style = context.mono.copyWith(
      color: c.text,
      fontSize: 13,
      height: _line / 13,
      letterSpacing: 0,
    );
    final ruler = TextPainter(
      text: TextSpan(text: 'M' * 20, style: style),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();
    _char = ruler.width / 20;
    ruler.dispose();
    final lines = text.text.split('\n');
    final longest = lines.fold(0, (n, line) => math.max(n, line.length));
    final marks = {
      for (final p in studio.problems.reversed)
        if (p['file'] == widget.path && p['line'] is int) p['line'] as int: p,
    };
    final gutter = '${lines.length}'.length * _char + 30;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Scrollbar(
            controller: _down,
            child: SingleChildScrollView(
              controller: _down,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: gutter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: _pad),
                      child: Column(
                        children: [
                          for (var i = 1; i <= lines.length; i++)
                            _number(i, marks[i], style),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _across,
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: math.max(
                          box.maxWidth - gutter,
                          longest * _char + 40,
                        ),
                        child: TextField(
                          controller: text,
                          focusNode: focus,
                          maxLines: null,
                          minLines: math.max(
                            1,
                            ((box.maxHeight - 2 * _pad) / _line).floor(),
                          ),
                          readOnly: studio.docs[widget.path]?.readOnly ?? false,
                          autocorrect: false,
                          enableSuggestions: false,
                          smartDashesType: SmartDashesType.disabled,
                          smartQuotesType: SmartQuotesType.disabled,
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          style: style,
                          strutStyle: StrutStyle.fromTextStyle(
                            style,
                            forceStrutHeight: true,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            isCollapsed: true,
                            filled: false,
                            contentPadding: EdgeInsets.symmetric(
                              vertical: _pad,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_rows.isNotEmpty && focus.hasFocus) _popup(box, gutter),
        ],
      ),
    );
  }

  Widget _number(int line, Json? mark, TextStyle style) {
    final c = context.c;
    final bad = mark?['severity'] == 'error';
    final number = Container(
      height: _line,
      alignment: Alignment.topRight,
      padding: const EdgeInsets.only(right: 14),
      color: mark == null
          ? null
          : (bad ? c.rose : c.blue).withValues(alpha: .25),
      child: Text(
        '$line',
        strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
        style: style.copyWith(
          color: mark == null ? c.muted : c.text,
          fontWeight: mark == null ? null : FontWeight.w700,
        ),
      ),
    );
    return mark == null
        ? number
        : Tooltip(message: mark['message'], child: number);
  }
}
