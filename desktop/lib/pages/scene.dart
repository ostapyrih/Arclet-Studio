import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../agent.dart';
import '../canvas.dart';
import '../core.dart';
import '../editor.dart';
import '../inspector.dart';
import '../sheet.dart';
import '../space.dart';
import '../space_view.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'files.dart';

/// The scene and the tree of its objects: two panels of the editor with one
/// focus, so that the shortcuts work in both.
class SceneDesk extends ChangeNotifier {
  final State owner;
  final Studio studio;
  SceneDesk(this.owner, this.studio);
  SceneEditor get editor => studio.editor;
  BuildContext get context => owner.context;
  final focus = FocusNode(debugLabel: 'scene');
  final _canvas = GlobalKey<SceneCanvasState>();
  final _space = GlobalKey<SpaceCanvasState>();
  final _folded = <String>{};
  Handles _handles = Handles.move;

  /// Whether the scene is shown in 3D: only for a game that may have it.
  bool get deep =>
      studio.features['space'] == true &&
      studio.prefs.space &&
      studio.prefs.display != 'mono';

  void setState(VoidCallback change) {
    change();
    notifyListeners();
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  /// The Inspector goes back from an asset to the objects.
  void _touch() {
    focus.requestFocus();
    studio.look(false);
  }

  /// Shortcuts of the scene. A text field keeps its own.
  KeyEventResult key(FocusNode node, KeyEvent event) {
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
        : object == null || !focus.hasPrimaryFocus
        ? null
        : {
            LogicalKeyboardKey.delete: editor.removeChosen,
            LogicalKeyboardKey.backspace: editor.removeChosen,
            LogicalKeyboardKey.escape: () => editor.select(null),
            if (deep) ...{
              LogicalKeyboardKey.keyW: () => _handle(Handles.move),
              LogicalKeyboardKey.keyE: () => _handle(Handles.turn),
              LogicalKeyboardKey.keyR: () => _handle(Handles.size),
              LogicalKeyboardKey.keyF: () => _space.currentState?.fit(),
            },
            LogicalKeyboardKey.arrowLeft: () => _nudge(object, -far, 0),
            LogicalKeyboardKey.arrowRight: () => _nudge(object, far, 0),
            LogicalKeyboardKey.arrowUp: () => _nudge(object, 0, -far),
            LogicalKeyboardKey.arrowDown: () => _nudge(object, 0, far),
          }[key];
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  Widget _icon(
    IconData icon,
    String tip,
    VoidCallback? press, [
    bool on = false,
  ]) => IconButton(
    tooltip: context.t(tip),
    visualDensity: VisualDensity.compact,
    onPressed: press,
    icon: Icon(icon, size: 18, color: on ? context.c.mint : null),
  );

  void _handle(Handles handles) => setState(() => _handles = handles);

  /// The arrows move along the floor of a scene in 3D, away from the eye with
  /// the one up.
  void _nudge(String object, int dx, int dy) {
    final view = _space.currentState;
    if (!deep || view == null || editor.spot(object) == null) {
      editor.nudge(object, dx, dy);
      return;
    }
    final (x, z) = view.along(dx, -dy);
    editor.shift(x, 0, z);
  }

  /// Flat, or in 3D. A game that has no 3D yet is asked about it once.
  Future<void> _look(bool space) async {
    if (space && studio.features['space'] != true) {
      if (!await confirm(
        context,
        title: studio.t('addSpace'),
        text: studio.t('addSpaceText'),
        action: studio.t('addSpace'),
        cancel: studio.t('cancel'),
      )) {
        return;
      }
      if (!await studio.enableSpace()) return;
    }
    studio.prefs.change(() {
      studio.prefs.space = space;
      if (space) studio.prefs.display = 'color';
    });
    setState(() {});
  }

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
      studio.show('scene');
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

  static const _sceneOnly = {'Camera', 'Exit', 'Camera3D', 'Light3D'};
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
  static const _spacePresets = {
    'newPlace': <String>[],
    'newModel': ['Model'],
    'newBlock': ['Box3D'],
    'newEye': ['Camera3D'],
    'newLight': ['Light3D'],
  };

  /// The components of a new object, or null when the game lacks something.
  List<Json>? _parts(String kind) {
    final parts = <Json>[];
    for (final type in _presets[kind] ?? _spacePresets[kind]!) {
      // One camera and one light are enough for a scene.
      if (editor.catalog['components'][type]?['single'] == true &&
          _spacePresets.containsKey(kind) &&
          editor.objects.any((o) => editor.component(o, type) != null)) {
        return null;
      }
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
    if (_spacePresets.containsKey(kind)) {
      if (!deep) await _look(true);
      final at = kind == 'newEye'
          ? const Place(0, 60, -120, 0, -25, 0)
          : _space.currentState?.middle ?? Place.home;
      await editor.make(name, parts, place: at);
      return;
    }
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

  void _placed(Carried what, Place at) => editor.make(
    what.name,
    [
      if (what.kind == 'model') {'type': 'Model', 'asset': what.id},
    ],
    place: at,
    prefab: what.kind == 'prefab' ? what.id : null,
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
                for (final kind in {
                  if (deep) ..._spacePresets,
                  ..._presets,
                  if (!deep && studio.features['space'] == true)
                    ..._spacePresets,
                }.entries)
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
            onPointerDown: (_) => _touch(),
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
          for (final space in [false, true])
            Tooltip(
              message: context.t(space ? 'viewSpace' : 'viewFlat'),
              child: TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(34, 30),
                  padding: EdgeInsets.zero,
                  foregroundColor: space == deep ? c.mint : c.muted,
                ),
                onPressed: editor.doc == null || space == deep
                    ? null
                    : () => _look(space),
                child: Text(
                  space ? '3D' : '2D',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: space == deep ? c.mint : c.muted,
                  ),
                ),
              ),
            ),
          const SizedBox(width: 6),
          if (deep) ...[
            for (final (handles, icon, tip) in const [
              (Handles.move, Icons.open_with, 'handleMove'),
              (Handles.turn, Icons.threesixty, 'handleTurn'),
              (Handles.size, Icons.open_in_full, 'handleSize'),
            ])
              _icon(icon, tip, () => _handle(handles), _handles == handles),
            const SizedBox(width: 6),
          ],
          _icon(
            Icons.remove,
            'zoomOut',
            () => deep
                ? _space.currentState?.zoom(-1)
                : _canvas.currentState?.zoom(-1),
          ),
          _icon(
            Icons.add,
            'zoomIn',
            () => deep
                ? _space.currentState?.zoom(1)
                : _canvas.currentState?.zoom(1),
          ),
          _icon(
            Icons.fit_screen_outlined,
            'fitScene',
            () =>
                deep ? _space.currentState?.fit() : _canvas.currentState?.fit(),
          ),
          if (deep)
            PopupMenuButton<int>(
              tooltip: context.t('lookFrom'),
              icon: const Icon(Icons.view_in_ar_outlined, size: 18),
              onSelected: (axis) => _space.currentState?.look(axis),
              itemBuilder: (_) => [
                for (final (i, side) in const [
                  'fromRight',
                  'fromTop',
                  'fromFront',
                ].indexed)
                  PopupMenuItem(
                    value: i,
                    height: 38,
                    child: Text(studio.t(side)),
                  ),
              ],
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
            message: keys('Ctrl+S'),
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

  Widget _live(Widget Function() build) => ListenableBuilder(
    listenable: Listenable.merge([editor, this]),
    builder: (_, _) => build(),
  );

  Widget hierarchy() =>
      _live(() => Material(color: context.c.panel, child: _hierarchy()));

  Widget view() => _live(() {
    final prefs = studio.prefs;
    if (studio.files?['problem'] case final String text
        when editor.doc == null) {
      return _broken(text);
    }
    return Column(
      children: [
        LayoutBuilder(
          // In a small window the tools scroll sideways.
          builder: (_, size) => SingleChildScrollView(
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
            onPointerDown: (_) => _touch(),
            child: deep
                ? SpaceCanvas(
                    editor,
                    key: _space,
                    grid: prefs.showGrid,
                    snap: prefs.snap,
                    step: prefs.grid,
                    handles: _handles,
                    drop: _placed,
                  )
                : SceneCanvas(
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
    );
  });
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
                            switch (entries[e.value]?['type']) {
                              'sprite' || 'image' => 'art',
                              'model' => 'model',
                              _ => 'asset',
                            },
                            e.key,
                            e.value,
                          ),
                          editor.art[e.key],
                          switch (entries[e.value]?['type']) {
                            _ when widget.studio.hearing == 'tile ${e.key}' =>
                              Icons.stop_rounded,
                            'sample' || 'song' => Icons.volume_up_outlined,
                            'strings' => Icons.translate,
                            'texture' => Icons.texture,
                            'model' => Icons.view_in_ar_outlined,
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
