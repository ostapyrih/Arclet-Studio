import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../canvas.dart';
import '../core.dart';
import '../editor.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'files.dart';

/// The scene, the tree of its objects and the properties of the selected one.
class ScenePage extends StatefulWidget {
  final Studio studio;
  final ValueChanged<String> openFile;
  const ScenePage(this.studio, {super.key, required this.openFile});
  @override
  State<ScenePage> createState() => _ScenePageState();
}

class _ScenePageState extends State<ScenePage> {
  Studio get studio => widget.studio;
  SceneEditor get editor => studio.editor;
  final _focus = FocusNode(debugLabel: 'scene');
  final _canvas = GlobalKey<SceneCanvasState>();
  final _folded = <String>{};

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool get _canHide => studio.project?['sdk'] != '0.2.1';

  /// Shortcuts of the scene. A text field keeps its own.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final inside = FocusManager.instance.primaryFocus?.context;
    if (event is KeyUpEvent ||
        inside?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance, key = event.logicalKey;
    final command = keys.isControlPressed || keys.isMetaPressed;
    final object = editor.object;
    final far = keys.isShiftPressed ? 8 : 1;
    final VoidCallback? action = command
        ? {
            LogicalKeyboardKey.keyZ: keys.isShiftPressed
                ? editor.redo
                : editor.undo,
            LogicalKeyboardKey.keyY: editor.redo,
            if (object != null)
              LogicalKeyboardKey.keyD: () => editor.duplicate(object),
          }[key]
        : object == null || !_focus.hasPrimaryFocus
        ? null
        : {
            LogicalKeyboardKey.delete: () => editor.remove(object),
            LogicalKeyboardKey.backspace: () => editor.remove(object),
            LogicalKeyboardKey.escape: () => editor.select(null),
            LogicalKeyboardKey.arrowLeft: () => editor.nudge(object, -far, 0),
            LogicalKeyboardKey.arrowRight: () => editor.nudge(object, far, 0),
            LogicalKeyboardKey.arrowUp: () => editor.nudge(object, 0, -far),
            LogicalKeyboardKey.arrowDown: () => editor.nudge(object, 0, far),
          }[key];
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  Widget _icon(IconData icon, String tip, VoidCallback? press) => IconButton(
    tooltip: context.t(tip),
    visualDensity: VisualDensity.compact,
    onPressed: press,
    icon: Icon(icon, size: 18),
  );

  Future<void> _newScene() async {
    await showDialog<void>(
      context: context,
      builder: (_) => Language(
        code: studio.prefs.code,
        child: NewEntry(studio, 'scene', 'scenes', null),
      ),
    );
    final entry = studio.entry;
    if (entry?['kind'] == 'scene' && entry?['id'] != editor.id) {
      await editor.show(entry!['id']);
    }
  }

  Widget _picker() => DropdownButtonHideUnderline(
    child: DropdownButton<String>(
      isExpanded: true,
      value: editor.doc?['id'],
      style: TextStyle(fontSize: 13, color: context.c.text),
      items: [
        for (final doc in [...editor.scenes, ...editor.prefabs])
          DropdownMenuItem(
            value: doc['id'],
            child: Row(
              children: [
                Icon(
                  editor.scenes.contains(doc)
                      ? Icons.landscape_outlined
                      : Icons.widgets_outlined,
                  size: 16,
                  color: doc['id'] == editor.start
                      ? context.c.mint
                      : context.c.muted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(doc['name'], overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        DropdownMenuItem(value: '', child: Text(context.t('new_scene'))),
      ],
      onChanged: (id) => id == '' ? _newScene() : editor.show(id!),
    ),
  );

  /// The tree as it is drawn: each object, then what hangs under it.
  List<(Json, int)> _tree() {
    final rows = <(Json, int)>[];
    void add(String? parent, int depth) {
      for (final object in editor.children(parent)) {
        rows.add((object, depth));
        if (!_folded.contains(object['id'])) add(object['id'], depth + 1);
      }
    }

    add(null, 0);
    return rows;
  }

  Widget _hierarchy() {
    final object = editor.object, rows = _tree();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 6, 0),
          child: _picker(),
        ),
        Row(
          children: [
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.t('hierarchy'),
                overflow: TextOverflow.ellipsis,
                style: context.heading,
              ),
            ),
            _icon(
              Icons.add,
              'addObject',
              editor.doc == null ? null : editor.addObject,
            ),
            _icon(
              Icons.copy_outlined,
              'duplicate',
              object == null ? null : () => editor.duplicate(object),
            ),
            _icon(
              Icons.delete_outline,
              'deleteObject',
              object == null ? null : () => editor.remove(object),
            ),
          ],
        ),
        const Divider(),
        Expanded(
          child: Listener(
            onPointerDown: (_) => _focus.requestFocus(),
            child: rows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(context.t('noObjects'), style: context.small),
                  )
                : ListView.builder(
                    itemExtent: 28,
                    itemCount: rows.length + 1,
                    itemBuilder: (_, i) => i == rows.length
                        ? DragTarget<_Moving>(
                            onAcceptWithDetails: (d) => editor.apply([
                              {'op': 'move', 'id': d.data.id},
                            ]),
                            builder: (_, over, _) => Container(
                              color: over.isEmpty
                                  ? Colors.transparent
                                  : context.c.raised,
                            ),
                          )
                        : _Row(
                            editor,
                            rows[i].$1,
                            depth: rows[i].$2,
                            folded: _folded.contains(rows[i].$1['id']),
                            canHide: _canHide,
                            onFold: () => setState(() {
                              final String id = rows[i].$1['id'];
                              _folded.remove(id) || _folded.add(id);
                            }),
                          ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _tools() {
    final c = context.c, prefs = studio.prefs;
    return Container(
      color: c.panel,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          _icon(Icons.undo, 'undo', editor.undos > 0 ? editor.undo : null),
          _icon(Icons.redo, 'redo', editor.redos > 0 ? editor.redo : null),
          const SizedBox(width: 6),
          _icon(Icons.remove, 'zoomOut', () => _canvas.currentState?.zoom(-1)),
          _icon(Icons.add, 'zoomIn', () => _canvas.currentState?.zoom(1)),
          _icon(
            Icons.fit_screen_outlined,
            'fitScene',
            () => _canvas.currentState?.fit(),
          ),
          PopupMenuButton<int>(
            tooltip: context.t('gridMenu'),
            icon: Icon(
              Icons.grid_4x4,
              size: 18,
              color: prefs.snap ? c.mint : null,
            ),
            onSelected: (value) => prefs.change(() {
              if (value == -1) {
                prefs.showGrid = !prefs.showGrid;
              } else if (value == 0) {
                prefs.snap = !prefs.snap;
              } else {
                prefs.grid = value;
              }
            }),
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: -1,
                checked: prefs.showGrid,
                child: Text(studio.t('showGrid')),
              ),
              CheckedPopupMenuItem(
                value: 0,
                checked: prefs.snap,
                child: Text(studio.t('snapGrid')),
              ),
              const PopupMenuDivider(),
              for (final step in [4, 8, 16, 32])
                CheckedPopupMenuItem(
                  value: step,
                  checked: prefs.grid == step,
                  child: Text(studio.t('gridStep', [step])),
                ),
            ],
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Tooltip(
                message: editor.error ?? '',
                child: Text(
                  editor.error ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.small.copyWith(color: c.rose),
                ),
              ),
            ),
          ),
          if (editor.conflict)
            TextButton(
              onPressed: () async {
                if (await confirm(
                  context,
                  title: studio.t('takeDisk'),
                  text: studio.t('takeDiskText'),
                  action: studio.t('takeDisk'),
                  cancel: studio.t('cancel'),
                )) {
                  await editor.discard();
                }
              },
              child: Text(context.t('takeDisk')),
            ),
          Tooltip(
            message: 'Ctrl+S',
            child: TextButton.icon(
              onPressed: editor.dirty.isEmpty ? null : editor.save,
              icon: const Icon(Icons.save_outlined, size: 17),
              label: Text(context.t(editor.dirty.isEmpty ? 'saved' : 'save')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor,
    builder: (context, _) {
      final prefs = studio.prefs;
      return Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _key,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 220,
              child: Material(color: context.c.panel, child: _hierarchy()),
            ),
            const VerticalDivider(),
            Expanded(
              child: Column(
                children: [
                  _tools(),
                  const Divider(),
                  Expanded(
                    child: Listener(
                      onPointerDown: (_) => _focus.requestFocus(),
                      child: SceneCanvas(
                        editor,
                        key: _canvas,
                        screen: prefs.display == 'mono'
                            ? const Size(128, 64)
                            : const Size(160, 120),
                        grid: prefs.showGrid,
                        snap: prefs.snap,
                        step: prefs.grid,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const VerticalDivider(),
            SizedBox(
              width: 264,
              child: Material(
                color: context.c.panel,
                child: Inspector(
                  editor,
                  canHide: _canHide,
                  openFile: widget.openFile,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// An object on its way to another place in the tree.
class _Moving {
  final String id;
  const _Moving(this.id);
}

enum _Edge { above, inside, below }

class _Row extends StatefulWidget {
  final SceneEditor editor;
  final Json object;
  final int depth;
  final bool folded, canHide;
  final VoidCallback onFold;
  const _Row(
    this.editor,
    this.object, {
    required this.depth,
    required this.folded,
    required this.canHide,
    required this.onFold,
  });
  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  _Edge? _edge;
  SceneEditor get editor => widget.editor;
  String get id => widget.object['id'];

  _Edge _at(Offset global) {
    final box = context.findRenderObject()! as RenderBox;
    final y = box.globalToLocal(global).dy / box.size.height;
    return y < .25
        ? _Edge.above
        : y > .75
        ? _Edge.below
        : _Edge.inside;
  }

  void _drop(_Moving moving) {
    final edge = _edge ?? _Edge.inside;
    final String? parent = widget.object['parent'];
    editor.apply([
      {
        'op': 'move',
        'id': moving.id,
        'parent': edge == _Edge.inside ? id : parent,
        if (edge == _Edge.above) 'before': id,
        if (edge == _Edge.below) 'after': id,
      },
    ], then: moving.id);
    setState(() => _edge = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c, on = editor.object == id;
    final shown = editor.placed(id)?['visible'] != false;
    final family = editor.children(id).isNotEmpty;
    final row = Container(
      decoration: BoxDecoration(
        color: _edge == _Edge.inside || on ? c.raised : Colors.transparent,
        border: Border(
          top: BorderSide(
            width: 2,
            color: _edge == _Edge.above ? c.mint : Colors.transparent,
          ),
          bottom: BorderSide(
            width: 2,
            color: _edge == _Edge.below ? c.mint : Colors.transparent,
          ),
        ),
      ),
      padding: EdgeInsets.only(left: 4 + widget.depth * 14, right: 4),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: family
                ? InkWell(
                    onTap: widget.onFold,
                    child: Icon(
                      widget.folded ? Icons.chevron_right : Icons.expand_more,
                      size: 15,
                      color: c.muted,
                    ),
                  )
                : null,
          ),
          Expanded(
            child: Text(
              widget.object['name'],
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: on
                    ? c.mint
                    : shown
                    ? c.text
                    : c.muted,
              ),
            ),
          ),
          if (widget.canHide && (on || !shown))
            InkWell(
              onTap: () =>
                  editor.set(id, 'visible', widget.object['visible'] == false),
              child: Tooltip(
                message: context.t('visible'),
                child: Icon(
                  shown
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 16,
                  color: c.muted,
                ),
              ),
            ),
        ],
      ),
    );
    return DragTarget<_Moving>(
      onWillAcceptWithDetails: (d) => !editor.family(d.data.id).contains(id),
      onMove: (d) {
        final edge = _at(d.offset);
        if (edge != _edge) setState(() => _edge = edge);
      },
      onLeave: (_) => setState(() => _edge = null),
      onAcceptWithDetails: (d) => _drop(d.data),
      builder: (context, _, _) => Draggable<_Moving>(
        data: _Moving(id),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          color: c.raised,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              widget.object['name'],
              style: TextStyle(fontSize: 13, color: c.text),
            ),
          ),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => editor.select(id),
          child: row,
        ),
      ),
    );
  }
}

/// The selected object, or the scene itself when nothing is selected.
class Inspector extends StatelessWidget {
  final SceneEditor editor;
  final bool canHide;
  final ValueChanged<String> openFile;
  const Inspector(
    this.editor, {
    super.key,
    required this.canHide,
    required this.openFile,
  });

  Widget _pair(BuildContext context, String label, Widget field) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        SizedBox(
          width: 88,
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.small,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: field),
      ],
    ),
  );

  Widget _choice(
    BuildContext context,
    String? value,
    Map<String?, String> options,
    ValueChanged<String?> set,
  ) => DropdownButtonHideUnderline(
    child: DropdownButton<String?>(
      isDense: true,
      isExpanded: true,
      value: options.containsKey(value) ? value : null,
      style: TextStyle(fontSize: 13, color: context.c.text),
      items: [
        for (final e in options.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) => next == value ? null : set(next),
    ),
  );

  Widget _number(String owner, String key, int value, {bool script = false}) =>
      ValueField(
        value: '$value',
        number: true,
        commit: (text) => editor.apply([
          {
            'op': script ? 'field' : 'set',
            'id': owner,
            'field': key,
            'value': int.parse(text),
          },
        ]),
      );

  List<Widget> _fields(BuildContext context, Json c) {
    final String id = c['id'];
    switch (c['type']) {
      case 'Position2D':
        return [
          Row(
            children: [
              for (final key in ['x', 'y']) ...[
                Text(key.toUpperCase(), style: context.small),
                const SizedBox(width: 8),
                Expanded(child: _number(id, key, c[key])),
                if (key == 'x') const SizedBox(width: 14),
              ],
            ],
          ),
        ];
      case 'Sprite':
        return [
          _pair(
            context,
            context.t('picture'),
            _choice(
              context,
              c['asset'],
              editor.bindings.cast(),
              (next) => editor.set(id, 'asset', next),
            ),
          ),
        ];
      case 'Transition':
        return [
          _pair(
            context,
            context.t('button'),
            _choice(context, c['button'], {
              for (final b in buttons) b: b.toUpperCase(),
            }, (next) => editor.set(id, 'button', next)),
          ),
          _pair(
            context,
            context.t('target'),
            _choice(context, c['target'], {
              for (final doc in editor.scenes) doc['id']: doc['name'],
            }, (next) => editor.set(id, 'target', next)),
          ),
        ];
      default:
        final String source = c['source'];
        final Map<String, dynamic> kinds =
            editor.scripts[source]?['fields'] ?? {};
        final Map<String, dynamic> values = c['values'] ?? {};
        return [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => openFile(source),
              child: Text(source.split('/').last),
            ),
          ),
          for (final field in kinds.entries)
            _pair(context, field.key, switch (field.value) {
              'bool' => Align(
                alignment: Alignment.centerLeft,
                child: Checkbox(
                  value: values[field.key] == true,
                  onChanged: (next) => editor.apply([
                    {
                      'op': 'field',
                      'id': id,
                      'field': field.key,
                      'value': next,
                    },
                  ]),
                ),
              ),
              'object' => _choice(
                context,
                values[field.key],
                {for (final o in editor.objects) o['id']: o['name']},
                (next) => editor.apply([
                  {'op': 'field', 'id': id, 'field': field.key, 'value': next},
                ]),
              ),
              _ => _number(id, field.key, values[field.key], script: true),
            }),
        ];
    }
  }

  static const buttons = ['a', 'b', 'up', 'down', 'left', 'right'];

  /// Components this object can still take, by what the menu calls them.
  Map<String, Json> _possible(BuildContext context, Json object) {
    final has = {for (final Json c in object['components']) c['type']};
    final other = editor.scenes.where((s) => s['id'] != editor.id).firstOrNull;
    final used = {
      for (final o in editor.objects)
        for (final Json c in o['components'])
          if (c['type'] == 'Transition') c['button'],
    };
    final free = buttons.where((b) => !used.contains(b)).firstOrNull;
    return {
      if (!has.contains('Position2D'))
        context.t('c_Position2D'): {'type': 'Position2D', 'x': 0, 'y': 0},
      if (!has.contains('Sprite') && editor.bindings.isNotEmpty)
        context.t('c_Sprite'): {
          'type': 'Sprite',
          'asset': editor.bindings.keys.first,
        },
      if (!has.contains('Script'))
        for (final s in editor.scripts.entries)
          '${context.t('c_Script')}: ${s.value['type']}': {
            'type': 'Script',
            'source': s.key,
            'values': {
              for (final f in (s.value['fields'] as Map).entries)
                f.key: switch (f.value) {
                  'bool' => false,
                  'object' => object['id'],
                  _ => 0,
                },
            },
          },
      if (editor.isScene && free != null)
        context.t('c_Transition'): {
          'type': 'Transition',
          'button': free,
          'target': (other ?? editor.doc!)['id'],
        },
    };
  }

  Widget _object(BuildContext context, Json object) {
    final c = context.c;
    final String id = object['id'];
    final under = editor.family(id);
    final possible = _possible(context, object);
    return ListView(
      key: ValueKey(id),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
      children: [
        ValueField(
          value: object['name'],
          style: context.heading,
          commit: (name) => editor.set(id, 'name', name),
        ),
        const SizedBox(height: 10),
        _pair(
          context,
          context.t('visible'),
          Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: canHide ? '' : context.t('visibleSdk'),
              child: Checkbox(
                value: object['visible'] != false,
                onChanged: canHide
                    ? (next) => editor.set(id, 'visible', next)
                    : null,
              ),
            ),
          ),
        ),
        _pair(
          context,
          context.t('parent'),
          _choice(
            context,
            object['parent'],
            {
              null: context.t('noParent'),
              for (final o in editor.objects)
                if (!under.contains(o['id'])) o['id']: o['name'],
            },
            (next) => editor.apply([
              {'op': 'move', 'id': id, 'parent': next},
            ]),
          ),
        ),
        _pair(
          context,
          context.t('order'),
          Wrap(
            children: [
              for (final front in [false, true])
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: () => _reorder(object, front),
                  child: Text(context.t(front ? 'toFront' : 'toBack')),
                ),
            ],
          ),
        ),
        if (object['prefab'] case final String prefab)
          _pair(
            context,
            context.t('prefab'),
            TextButton(
              onPressed: () => editor.show(prefab),
              child: Text(prefab, overflow: TextOverflow.ellipsis),
            ),
          ),
        for (final component in List<Json>.from(object['components'])) ...[
          const Divider(height: 17),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.t('c_${component['type']}'),
                  style: context.heading,
                ),
              ),
              IconButton(
                tooltip: context.t('removeComponent'),
                visualDensity: VisualDensity.compact,
                onPressed: () => editor.remove(component['id']),
                icon: Icon(Icons.close, size: 16, color: c.muted),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ..._fields(context, component),
        ],
        const Divider(height: 25),
        PopupMenuButton<Json>(
          tooltip: '',
          enabled: possible.isNotEmpty,
          onSelected: (made) => editor.apply([
            {
              'op': 'add',
              'id': id,
              'value': {'id': SceneEditor.fresh(), ...made},
            },
          ]),
          itemBuilder: (_) => [
            for (final e in possible.entries)
              PopupMenuItem(value: e.value, child: Text(e.key)),
          ],
          child: IgnorePointer(
            child: OutlinedButton.icon(
              onPressed: possible.isEmpty ? null : () {},
              icon: const Icon(Icons.add, size: 17),
              label: Text(context.t('addComponent')),
            ),
          ),
        ),
      ],
    );
  }

  /// First or last among the objects with the same parent.
  void _reorder(Json object, bool front) {
    final near = editor
        .children(object['parent'])
        .where((o) => o['id'] != object['id']);
    if (near.isEmpty) return;
    editor.apply([
      {
        'op': 'move',
        'id': object['id'],
        'parent': object['parent'],
        if (front) 'after': near.last['id'] else 'before': near.first['id'],
      },
    ]);
  }

  Widget _document(BuildContext context, Json doc) => ListView(
    key: ValueKey(doc['id']),
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
    children: [
      ValueField(
        value: doc['name'],
        style: context.heading,
        commit: (name) => editor.set(doc['id'], 'name', name),
      ),
      const SizedBox(height: 12),
      if (editor.isScene)
        doc['id'] == editor.start
            ? Text(context.t('isStart'), style: context.small)
            : Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: () => editor.apply([
                    {'op': 'start', 'id': doc['id']},
                  ]),
                  child: Text(context.t('makeStart')),
                ),
              ),
      const SizedBox(height: 14),
      Text(context.t('sceneHint'), style: context.small),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (editor.selected case final Json object) return _object(context, object);
    if (editor.doc case final Json doc) return _document(context, doc);
    return Center(child: Text(context.t('loading'), style: context.small));
  }
}

/// A value typed by hand. It is taken on Enter or when the field is left, and
/// Escape brings the old one back.
class ValueField extends StatefulWidget {
  final String value;
  final bool number;
  final TextStyle? style;
  final ValueChanged<String> commit;
  const ValueField({
    super.key,
    required this.value,
    required this.commit,
    this.number = false,
    this.style,
  });
  @override
  State<ValueField> createState() => _ValueFieldState();
}

class _ValueFieldState extends State<ValueField> {
  late final _text = TextEditingController(text: widget.value);
  late final _focus = FocusNode()..addListener(_left);

  void _left() {
    if (!_focus.hasFocus) _commit();
  }

  String? _sent; // on its way to the scene

  void _commit() {
    final text = _text.text.trim();
    if (text == (_sent ?? widget.value)) return;
    if (text.isEmpty || widget.number && int.tryParse(text) == null) {
      _text.text = widget.value;
    } else {
      _sent = text;
      widget.commit(widget.number ? '${int.parse(text)}' : text);
    }
  }

  @override
  void didUpdateWidget(ValueField old) {
    super.didUpdateWidget(old);
    _sent = null;
    // Also after a refused edit: the field shows what the scene holds.
    if (!_focus.hasFocus || old.value != widget.value) {
      _text.text = widget.value;
    }
  }

  @override
  void dispose() {
    // Selecting another object ends the editing of this one.
    _focus.removeListener(_left);
    _commit();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () {
        _text.text = widget.value;
        _focus.unfocus();
      },
    },
    child: TextField(
      controller: _text,
      focusNode: _focus,
      onSubmitted: (_) => _commit(),
      style: widget.style ?? TextStyle(fontSize: 13, color: context.c.text),
      inputFormatters: [
        if (widget.number)
          FilteringTextInputFormatter.allow(RegExp(r'^-?\d{0,10}')),
      ],
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: 6),
      ),
    ),
  );
}

/// The pictures of the game, ready to be dragged onto the scene.
class AssetStrip extends StatefulWidget {
  final Studio studio;
  final ValueChanged<String> openFile;
  const AssetStrip(this.studio, {super.key, required this.openFile});
  @override
  State<AssetStrip> createState() => _AssetStripState();
}

class _AssetStripState extends State<AssetStrip> {
  bool _over = false;

  Widget _tile(BuildContext context, String id, String name, String? file) {
    final c = context.c, image = widget.studio.editor.art[id];
    final picture = Container(
      width: 56,
      height: 56,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.line),
      ),
      child: image == null
          ? Icon(Icons.broken_image_outlined, size: 18, color: c.muted)
          : RawImage(
              image: image,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.none,
            ),
    );
    return Draggable<String>(
      data: id,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child: Opacity(opacity: .8, child: picture),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: file == null ? null : () => widget.openFile(file),
        child: SizedBox(
          width: 72,
          child: Column(
            children: [
              picture,
              const SizedBox(height: 4),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.small,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.studio.editor,
    builder: (context, _) {
      final editor = widget.studio.editor;
      final files = {
        for (final Json e in editor.files['assets.json'] ?? const [])
          e['name']: e['file'],
      };
      return DropTarget(
        onDragEntered: (_) => setState(() => _over = true),
        onDragExited: (_) => setState(() => _over = false),
        onDragDone: (drop) {
          setState(() => _over = false);
          widget.studio.importFiles([
            for (final file in drop.files) file.path,
          ], 'assets');
        },
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              width: 2,
              color: _over ? context.c.mint : Colors.transparent,
            ),
          ),
          alignment: Alignment.topLeft,
          child: editor.bindings.isEmpty
              ? Center(child: Text(context.t('noAssets'), style: context.small))
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 8,
                    children: [
                      for (final e in editor.bindings.entries)
                        _tile(context, e.key, e.value, files[e.value]),
                    ],
                  ),
                ),
        ),
      );
    },
  );
}
