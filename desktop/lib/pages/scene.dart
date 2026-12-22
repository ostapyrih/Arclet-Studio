import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../agent.dart';
import '../canvas.dart';
import '../core.dart';
import '../editor.dart';
import '../inspector.dart';
import '../sheet.dart';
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
            if (object != null) ...{
              LogicalKeyboardKey.keyD: editor.duplicate,
              LogicalKeyboardKey.keyC: editor.copy,
            },
            if (editor.taken != null) LogicalKeyboardKey.keyV: editor.paste,
          }[key]
        : object == null || !_focus.hasPrimaryFocus
        ? null
        : {
            LogicalKeyboardKey.delete: editor.removeChosen,
            LogicalKeyboardKey.backspace: editor.removeChosen,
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

  static const _sceneOnly = {'Camera', 'Exit'};
  static const _presets = {
    'emptyObject': <String>[],
    'newLayer': ['Tiles'],
    'newText': ['Text'],
    'newButton': ['Button', 'Text'],
    'newShape': ['Shape'],
    'newParticles': ['Particles'],
    'newArea': ['Box'],
    'newPlatform': ['Shape', 'Box', 'Path'],
    'newExit': ['Exit'],
    'newEntry': ['Entry'],
    'newCamera': ['Camera'],
  };

  /// The components of a new object, or null when the game lacks something.
  List<Json>? _parts(String kind) {
    final parts = <Json>[];
    for (final type in _presets[kind]!) {
      final made = Inspector.made(editor, type);
      if (made == null) return null;
      parts.addAll(made);
    }
    if (kind == 'newPlatform') {
      parts[0].addAll({'width': 24, 'height': 4});
      parts[1].addAll({'width': 24, 'height': 4, 'through': true});
    }
    if (kind == 'newButton') {
      parts.insert(0, {
        'type': 'Box',
        'width': 60,
        'height': 13,
        'solid': false,
      });
      parts.last['align'] = 'center';
    }
    if (kind == 'newButton' || kind == 'newText') {
      parts.insert(0, {'type': 'Screen', 'anchor': 'top-left'});
    }
    return parts;
  }

  Future<void> _create(String kind) async {
    final name = context.t(kind == 'emptyObject' ? 'newObject' : kind);
    final parts = _parts(kind);
    if (parts == null) return;
    final layer = kind == 'newLayer';
    if (await editor.make(name, parts, x: layer ? 0 : 8, y: layer ? 0 : 8) &&
        layer) {
      editor.use(Brush.draw);
    }
  }

  void _dropped(Carried what, int x, int y) => what.kind == 'prefab'
      ? editor.make(what.name, const [], x: x, y: y, prefab: what.id)
      : editor.make(
          what.name,
          [
            {'type': 'Sprite', 'asset': what.id},
          ],
          x: x,
          y: y,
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
            PopupMenuButton<String>(
              tooltip: context.t('addObject'),
              enabled: editor.doc != null && editor.catalog.isNotEmpty,
              icon: const Icon(Icons.add, size: 18),
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              onSelected: _create,
              itemBuilder: (_) => [
                for (final kind in _presets.entries)
                  if (editor.isScene || !kind.value.any(_sceneOnly.contains))
                    PopupMenuItem(
                      value: kind.key,
                      height: 38,
                      enabled: _parts(kind.key) != null,
                      child: Text(translate(studio.prefs.code, kind.key)),
                    ),
              ],
            ),
            _icon(
              Icons.copy_outlined,
              'duplicate',
              object == null ? null : editor.duplicate,
            ),
            _icon(
              Icons.delete_outline,
              'deleteObject',
              object == null ? null : editor.removeChosen,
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
                        ? DragTarget<Carried>(
                            onWillAcceptWithDetails: (d) =>
                                d.data.kind == 'object',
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
              onPressed: editor.dirty.isEmpty ? null : studio.save,
              icon: const Icon(Icons.save_outlined, size: 17),
              label: Text(context.t(editor.dirty.isEmpty ? 'saved' : 'save')),
            ),
          ),
        ],
      ),
    );
  }

  /// The files are wrong, so there is no scene to show. The text goes to an agent or a chat.
  Widget _broken(String text) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.t('sceneBroken'), style: context.heading),
            const SizedBox(height: 8),
            Text(context.t('sceneBrokenText'), style: context.small),
            CopyBox(studio, context.t('sceneError'), text),
            if (studio.newerSdk case final Json next)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: FilledButton(
                  onPressed: studio.busy
                      ? null
                      : () => studio.selectSdk(next['version']),
                  child: Text(context.t('moveSdk', [next['version']])),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor,
    builder: (context, _) {
      final prefs = studio.prefs;
      if (studio.files?['problem'] case final String text
          when editor.doc == null) {
        return _broken(text);
      }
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
                  LayoutBuilder(
                    // In a small window the tools scroll sideways.
                    builder: (context, size) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: size.maxWidth),
                        child: IntrinsicWidth(child: _tools()),
                      ),
                    ),
                  ),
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
                        language: prefs.gameLanguage,
                        drop: _dropped,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const VerticalDivider(),
            SizedBox(
              width: 290,
              child: Material(
                color: context.c.panel,
                child: Inspector(studio, openFile: widget.openFile),
              ),
            ),
          ],
        ),
      );
    },
  );
}

enum _Edge { above, inside, below }

class _Row extends StatefulWidget {
  final SceneEditor editor;
  final Json object;
  final int depth;
  final bool folded;
  final VoidCallback onFold;
  const _Row(
    this.editor,
    this.object, {
    required this.depth,
    required this.folded,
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

  void _drop(Carried moving) {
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
    final c = context.c, on = editor.chosen.contains(id);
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
                    : shown && widget.object['prefab'] != null
                    ? c.blue
                    : shown
                    ? c.text
                    : c.muted,
              ),
            ),
          ),
          if (on || !shown)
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
    return DragTarget<Carried>(
      onWillAcceptWithDetails: (d) =>
          d.data.kind == 'object' && !editor.family(d.data.id).contains(id),
      onMove: (d) {
        final edge = _at(d.offset);
        if (edge != _edge) setState(() => _edge = edge);
      },
      onLeave: (_) => setState(() => _edge = null),
      onAcceptWithDetails: (d) => _drop(d.data),
      builder: (context, _, _) => Draggable<Carried>(
        data: Carried('object', id, widget.object['name']),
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
          onTap: () {
            final keys = HardwareKeyboard.instance;
            editor.select(
              id,
              more:
                  keys.isShiftPressed ||
                  keys.isControlPressed ||
                  keys.isMetaPressed,
            );
          },
          child: row,
        ),
      ),
    );
  }
}

/// The pictures, sounds and prefabs of the game, ready to be dragged onto the
/// scene or into a field of the Inspector.
class AssetStrip extends StatefulWidget {
  final Studio studio;
  final ValueChanged<String> openFile;
  const AssetStrip(this.studio, {super.key, required this.openFile});
  @override
  State<AssetStrip> createState() => _AssetStripState();
}

class _AssetStripState extends State<AssetStrip> {
  bool _over = false;
  SceneEditor get editor => widget.studio.editor;

  Widget _tile(
    Carried what,
    Sheet? sheet,
    IconData icon,
    VoidCallback? open, [
    VoidCallback? press,
  ]) {
    final c = context.c;
    final picture = Container(
      width: 56,
      height: 56,
      padding: const EdgeInsets.all(5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: what.kind == 'prefab' ? c.blue : c.line),
      ),
      child: sheet == null
          ? Icon(icon, size: 20, color: Palette.dark.muted)
          : SizedBox.expand(child: FittedBox(child: CellView(sheet, 0))),
    );
    return Draggable<Carried>(
      data: what,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child: Opacity(opacity: .8, child: picture),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: press,
        onDoubleTap: open,
        child: SizedBox(
          width: 72,
          child: Column(
            children: [
              picture,
              const SizedBox(height: 4),
              Text(
                what.name,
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

  Future<void> _hear(String id, String name) async {
    final error = await widget.studio.hear('tile $id', {'name': name});
    if (error != null) widget.studio.note(error);
  }

  /// The first picture a prefab shows.
  Sheet? _face(Json prefab) {
    for (final Json object in prefab['objects']) {
      for (final Json c in object['components']) {
        final asset = c['type'] == 'Animation'
            ? (c['clips'] as List).first['asset']
            : c['asset'];
        if (editor.art[asset] case final Sheet sheet) return sheet;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor,
    builder: (context, _) {
      final entries = {
        for (final Json e in editor.files['assets.json'] ?? const [])
          e['name']: e,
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
          child: editor.bindings.isEmpty && editor.prefabs.isEmpty
              ? Center(child: Text(context.t('noAssets'), style: context.small))
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 8,
                    children: [
                      for (final prefab in editor.prefabs)
                        _tile(
                          Carried('prefab', prefab['id'], prefab['name']),
                          _face(prefab),
                          Icons.widgets_outlined,
                          () => editor.show(prefab['id']),
                        ),
                      for (final e in editor.bindings.entries)
                        _tile(
                          Carried(
                            SceneEditor.graphic.contains(
                                  entries[e.value]?['type'],
                                )
                                ? 'art'
                                : 'asset',
                            e.key,
                            e.value,
                          ),
                          editor.art[e.key],
                          switch (entries[e.value]?['type']) {
                            _ when widget.studio.hearing == 'tile ${e.key}' =>
                              Icons.stop_rounded,
                            'sample' || 'song' => Icons.volume_up_outlined,
                            'strings' => Icons.translate,
                            _ => Icons.broken_image_outlined,
                          },
                          entries[e.value]?['file'] == null
                              ? null
                              : () =>
                                    widget.openFile(entries[e.value]!['file']),
                          const {
                                'sample',
                                'song',
                              }.contains(entries[e.value]?['type'])
                              ? () => _hear(e.key, e.value)
                              : null,
                        ),
                    ],
                  ),
                ),
        ),
      );
    },
  );
}
