import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'editor.dart';
import 'sheet.dart';
import 'space.dart';
import 'studio.dart';
import 'theme.dart';

/// Something on its way from the assets or the tree: an asset, a prefab, a
/// script or an object of the scene.
class Carried {
  final String kind, id, name;

  /// The file it comes from, when a folder can take it.
  final String? path;
  const Carried(this.kind, this.id, this.name, {this.path});
}

/// One drawn or pickable part of an object, in game pixels.
class _Shape {
  final Json object;
  final String kind; // sprite, tiles, shape, text, box, mark
  final Rect area;
  final Json data;
  const _Shape(this.object, this.kind, this.area, [this.data = const {}]);
  String get id => object['id'];
  int get order => object['layer']?['order'] ?? 0;
}

const _anchors = [
  'top-left', 'top', 'top-right', 'left', 'center', 'right', //
  'bottom-left', 'bottom', 'bottom-right',
];

/// Where the start of an anchored object is on the first screen.
Offset anchorOf(Json object, Size screen) {
  final at = _anchors.indexOf(object['anchor'] ?? 'top-left');
  return Offset(at % 3 * screen.width / 2, at ~/ 3 * screen.height / 2);
}

/// What the scene draws, bottom first, and marks for what shows nothing.
List<_Shape> _shapesOf(
  SceneEditor editor,
  Json? layout,
  Size screen,
  String language,
) {
  final rows = <_Shape>[];
  Rect area(Json at, Offset by, num width, num height) => Rect.fromLTWH(
    (at['x'] as int) + by.dx,
    (at['y'] as int) + by.dy,
    width.toDouble(),
    height.toDouble(),
  );
  for (final Json object in layout?['objects'] ?? const []) {
    final by = anchorOf(object, screen), first = rows.length;
    List<Json> part(String key) => List<Json>.from(object[key] ?? const []);
    for (final tiles in part('tiles')) {
      final sheet = editor.art[tiles['asset']];
      if (sheet == null) continue;
      final List grid = tiles['rows'];
      rows.add(
        _Shape(
          object,
          'tiles',
          area(
            tiles,
            by,
            (grid.first as List).length * sheet.width,
            grid.length * sheet.height,
          ),
          tiles,
        ),
      );
    }
    for (final shape in part('shapes')) {
      rows.add(
        _Shape(
          object,
          'shape',
          area(shape, by, shape['width'], shape['height']),
          shape,
        ),
      );
    }
    for (final sprite in part('sprites')) {
      final sheet = editor.art[sprite['asset']];
      if (sheet == null) continue;
      rows.add(
        _Shape(
          object,
          'sprite',
          area(sprite, by, sheet.width, sheet.height),
          sprite,
        ),
      );
    }
    for (final box in part('boxes')) {
      rows.add(
        _Shape(object, 'box', area(box, by, box['width'], box['height']), box),
      );
    }
    for (final text in part('texts')) {
      final letters = editor.letters;
      if (letters == null) continue;
      final String words = text[language], align = text['align'];
      final wide = letters.width(words);
      final int? width = text['width'];
      var place = area(text, by, wide, letters.sheet.height);
      if (width != null) {
        place = place.translate(
          align == 'center'
              ? width / 2
              : align == 'right'
              ? width - 3
              : 3,
          ((text['height'] as int) - 7) ~/ 2 * 1.0,
        );
      }
      place = place.translate(
        align == 'center'
            ? -(wide / 2).floorToDouble()
            : align == 'right'
            ? -wide
            : 0,
        0,
      );
      rows.add(_Shape(object, 'text', place, {...text, 'words': words}));
    }
    if (rows.length == first && object['place'] == null) {
      rows.add(_Shape(object, 'mark', area(object, by, 0, 0)));
    }
  }
  // As the console draws: by order, and as in the list within one order.
  final orders = {for (final row in rows) row.order}.toList()..sort();
  return [
    for (final order in orders) ...rows.where((row) => row.order == order),
  ];
}

/// A scene of the Files page: all of it, as the console would draw it.
class ScenePicture extends StatelessWidget {
  final SceneEditor editor;
  final Json layout;
  final Size screen;
  final String language;
  final String? selected;
  const ScenePicture(
    this.editor,
    this.layout, {
    super.key,
    required this.screen,
    required this.language,
    this.selected,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: editor,
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final shapes = _shapesOf(editor, layout, screen, language);
        final world = shapes.fold(
          Offset.zero & screen,
          (area, shape) => area.expandToInclude(shape.area),
        );
        final room = Size(
          math.max(1, box.maxWidth - 24),
          math.max(1, box.maxHeight - 44),
        );
        final scale = fitScale(room, world.size, 4);
        return ClipRect(
          child: CustomPaint(
            size: Size.infinite,
            painter: _Painter(
              shapes,
              editor,
              editor.tint(layout['background']),
              screen,
              scale,
              box.biggest.center(const Offset(0, 8)) - world.center * scale,
              const {},
              (0, 0),
              0,
              false,
              null,
              const {},
              null,
              {?selected},
            ),
          ),
        );
      },
    ),
  );
}

/// The first screen of a scene, small: what a player sees when it opens.
class SceneFace extends StatefulWidget {
  final Studio studio;
  final String id;

  /// Shown until the picture is there, and for a scene in 3D or one without any.
  final Widget icon;
  const SceneFace(this.studio, this.id, this.icon, {super.key});
  @override
  State<SceneFace> createState() => _SceneFaceState();
}

class _SceneFaceState extends State<SceneFace> {
  Json? _layout;
  Object? _of;
  bool _asking = false;
  SceneEditor get editor => widget.studio.editor;

  @override
  void didUpdateWidget(SceneFace old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _layout = _of = null;
  }

  /// Every edit brings new files, so one more look is enough after each.
  Future<void> _read() async {
    final files = editor.files;
    if (_asking || identical(files, _of)) return;
    _asking = true;
    _of = files;
    Json? next;
    try {
      next = await widget.studio.core?.call('scene.layout', {'id': widget.id});
    } catch (_) {
      // The scene is being repaired or has just gone.
    }
    _asking = false;
    if (mounted) setState(() => _layout = next);
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(editor.files, _of)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _read();
      });
    }
    final Json? layout = _layout;
    if (layout == null) return widget.icon;
    final prefs = widget.studio.prefs;
    final screen = prefs.display == 'mono'
        ? const Size(128, 64)
        : const Size(160, 120);
    final shapes = [
      for (final s in _shapesOf(editor, layout, screen, prefs.gameLanguage))
        // Frames of boxes and marks are for the editor.
        if (s.kind != 'box' && s.kind != 'mark') s,
    ];
    if (shapes.isEmpty) return widget.icon;
    return FittedBox(
      child: ClipRect(
        child: CustomPaint(
          size: screen,
          painter: _Painter(
            shapes,
            editor,
            editor.tint(layout['background']),
            screen,
            1,
            Offset.zero,
            const {},
            (0, 0),
            0,
            false,
            null,
            const {},
            null,
            const {},
            bare: true,
          ),
        ),
      ),
    );
  }
}

Place _placeOf(Json live) => Place(
  live['x'],
  live['y'],
  live['z'],
  live['yaw'],
  live['pitch'],
  live['roll'],
);

/// The camera the running game looks through now, when it is one in 3D.
Eye? _eyeOf(Json state, Json? layout) {
  if (state['deep'] != true) return null;
  final Json? camera = List<Json>.from(
    layout?['cameras'] ?? const [],
  ).where((c) => c['id'] == state['eye']).firstOrNull;
  if (camera == null) return null;
  for (final Json live in state['objects']) {
    if (live['id'] == camera['id'] && live['z'] != null) {
      return Eye.game(_placeOf(live), camera['horizon'] ?? 60);
    }
  }
  return null;
}

/// Whether a part has something [at] a point of it: a level has empty cells.
bool _filled(SceneEditor editor, _Shape shape, Offset at) {
  if (shape.kind != 'tiles') return true;
  final sheet = editor.art[shape.data['asset']]!;
  final List row = shape.data['rows'][at.dy ~/ sheet.height];
  return row[at.dx ~/ sheet.width] >= 0;
}

/// The object of the running game under a point of its screen, the front one.
Json? runningAt(
  SceneEditor editor,
  Json state,
  Json? layout,
  Map<String, Json> prefabs,
  Offset point,
  Size screen,
  String language,
) {
  final placed = {
    for (final Json o in layout?['objects'] ?? const []) o['id'] as String: o,
  };
  final objects = List<Json>.from(state['objects']);
  Json? made(Json live) {
    final String id = live['id'];
    // What an Event or a script made is drawn as its prefab.
    if (live['copy'] != true || placed.containsKey(id)) return placed[id];
    for (final prefab in prefabs.values) {
      for (final Json o in prefab['objects']) {
        if (o['id'] == id) return o;
      }
    }
    return null;
  }

  final eye = _eyeOf(state, layout);
  if (eye != null) {
    // In 3D the pixel tells whose it is.
    final picture = Picture3(160, 120)
      ..draw(
        [
          for (final (i, live) in objects.indexed)
            if (live['visible'] != false && live['z'] != null)
              if (made(live) case final Json object)
                for (final m in object['models'] ?? const [])
                  if (editor.models[m['asset']] case final Model3 model)
                    Draw3(
                      model,
                      SceneEditor.follow(object, Place.list(m['place']), {
                        object['id']: _placeOf(live),
                      }),
                      scale: m['scale'] / 100,
                      shadow: false,
                      tag: i + 1,
                    ),
        ],
        const {},
        eye,
        Sun(null),
      );
    final hit = picture.tag(point);
    if (hit > 0) return objects[hit - 1];
    // A small thing far away is hard to hit: the nearest middle will do.
    (double, Json)? near;
    for (final Json live in state['objects']) {
      if (live['visible'] == false ||
          live['z'] == null ||
          live['id'] == state['eye']) {
        continue;
      }
      final seen = eye.project(_placeOf(live).point);
      if (seen == null) continue;
      final far = (seen - point).distance;
      if (far < 8 && (near == null || far < near.$1)) near = (far, live);
    }
    if (near != null) return near.$2;
  }
  final camera = List<num>.from(state['camera'] ?? const [0, 0]);
  (int, int, Json)? best;
  for (final (i, live) in objects.indexed) {
    if (live['visible'] == false || live['z'] != null) continue;
    final object = made(live);
    if (object == null) continue;
    final by = anchorOf(object, screen);
    final fixed = object['anchor'] != null;
    // A camera in 3D does not show the flat world, only what is on the screen.
    if (state['deep'] == true && !fixed) continue;
    final Json? layer = object['layer'];
    final look = fixed
        ? Offset.zero
        : Offset(
            camera[0] * (layer?['move_x'] ?? 100) / 100,
            camera[1] * (layer?['move_y'] ?? 100) / 100,
          );
    // Where it was in the scene, and how far it has gone since.
    final start = Offset(
      (object['x'] as num).toDouble(),
      (object['y'] as num).toDouble(),
    );
    final now = Offset(
      (live['x'] as num).toDouble(),
      (live['y'] as num).toDouble(),
    );
    final shapes = _shapesOf(
      editor,
      {
        'objects': [object],
      },
      screen,
      language,
    ).where((s) => s.kind != 'mark');
    for (final shape in shapes) {
      final area = shape.area.shift(
        (fixed ? now - by : now) - start - (fixed ? Offset.zero : look),
      );
      if (!area.contains(point) ||
          !_filled(editor, shape, point - area.topLeft)) {
        continue;
      }
      // A level is behind what stands in it, whatever the order.
      final rank = shape.kind == 'tiles' ? -10000 : shape.order;
      if (best == null || rank >= best.$1) best = (rank, i, live);
    }
  }
  return best?.$3;
}

/// The scene as it starts, where objects are picked, moved, painted and dropped.
class SceneCanvas extends StatefulWidget {
  final SceneEditor editor;
  final Size screen;
  final bool grid, snap;
  final int step;
  final String language;
  final void Function(Carried what, int x, int y) drop;
  const SceneCanvas(
    this.editor, {
    super.key,
    required this.screen,
    required this.grid,
    required this.snap,
    required this.step,
    required this.language,
    required this.drop,
  });
  @override
  State<SceneCanvas> createState() => SceneCanvasState();
}

class SceneCanvasState extends State<SceneCanvas> {
  static const _zooms = [.25, .5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0, 16.0];
  SceneEditor get editor => widget.editor;
  double scale = 1;
  Offset _origin = Offset.zero; // where the world's (0, 0) is in the view
  Size _view = Size.zero;
  String? _fitted;

  /// The object being dragged, where it was held, and how far it has come.
  String? _held, _under;
  Offset _from = Offset.zero;
  (int, int) _moved = (0, 0);
  bool _panning = false, _dragging = false;

  /// The stroke of the brush, and the cell where it began.
  Map<(int, int), int> _stroke = {};
  (int, int)? _corner, _hover;
  bool _erasing = false;

  Offset _world(Offset view) => (view - _origin) / scale;

  /// Shows the first screen and everything placed around it.
  void fit() {
    final world = _shapes().fold(
      Offset.zero & widget.screen,
      (area, shape) => area.expandToInclude(shape.area),
    );
    final room = math.min(
      (_view.width - 48) / world.width,
      (_view.height - 48) / world.height,
    );
    scale = _zooms.lastWhere((z) => z <= room, orElse: () => _zooms.first);
    final middle = _view.center(Offset.zero) - world.center * scale;
    _origin = Offset(middle.dx.roundToDouble(), middle.dy.roundToDouble());
    if (mounted) setState(() {});
  }

  void zoom(int by, [Offset? at]) {
    final now = _zooms.indexWhere((z) => z >= scale);
    final next = _zooms[(now + by).clamp(0, _zooms.length - 1)];
    final point = at ?? _view.center(Offset.zero), world = _world(point);
    setState(() {
      scale = next;
      final origin = point - world * scale;
      _origin = Offset(origin.dx.roundToDouble(), origin.dy.roundToDouble());
    });
  }

  Offset _anchor(Json object) => anchorOf(object, widget.screen);
  List<_Shape> _shapes() =>
      _shapesOf(editor, editor.layout, widget.screen, widget.language);

  bool _hit(_Shape shape, Offset view) {
    final world = _world(view);
    if (shape.kind == 'mark') {
      return (shape.area.topLeft * scale + _origin - view).distance <= 9;
    }
    return shape.area.contains(world) &&
        _filled(editor, shape, world - shape.area.topLeft);
  }

  // The brush

  /// The layer the brush works on: its component, picture and corner.
  (Json, Sheet, Offset)? get _layer {
    final layer = editor.layer, sheet = editor.art[layer?['asset']];
    final placed = editor.placed(editor.object);
    if (editor.brush == null || sheet == null || placed == null) return null;
    final at = Offset(
      (placed['x'] as int).toDouble(),
      (placed['y'] as int).toDouble(),
    );
    return (layer!, sheet, at + _anchor(placed));
  }

  (int, int) _cell(Offset view) {
    final (_, sheet, corner) = _layer!;
    final at = _world(view) - corner;
    return ((at.dx / sheet.width).floor(), (at.dy / sheet.height).floor());
  }

  void _touch(Offset view) {
    final to = _cell(view), from = _corner ??= to;
    final tile = _erasing || editor.brush == Brush.erase ? -1 : editor.tile;
    setState(() {
      _hover = to;
      if (editor.brush == Brush.area) {
        final cells = <(int, int), int>{};
        for (
          var y = math.min(from.$2, to.$2);
          y <= math.max(from.$2, to.$2);
          y++
        ) {
          for (
            var x = math.min(from.$1, to.$1);
            x <= math.max(from.$1, to.$1);
            x++
          ) {
            if (cells.length < 65536) cells[(x, y)] = tile;
          }
        }
        _stroke = cells;
      } else {
        // Every cell on the way: a fast hand must not leave gaps.
        final steps = math.max(
          (to.$1 - from.$1).abs(),
          (to.$2 - from.$2).abs(),
        );
        for (var i = 0; i <= steps; i++) {
          final t = steps == 0 ? 0 : i / steps;
          _stroke[(
                (from.$1 + (to.$1 - from.$1) * t).round(),
                (from.$2 + (to.$2 - from.$2) * t).round(),
              )] =
              tile;
        }
        _corner = to;
      }
    });
  }

  Future<void> _paint() async {
    final cells = _stroke, layer = editor.layer;
    _corner = null;
    if (layer != null && cells.isNotEmpty) {
      // The stroke stays on the screen until Core has it.
      await editor.paint(layer['id'], Map.of(cells));
    }
    if (mounted) setState(() => _stroke = {});
  }

  // The pointer

  void _down(PointerDownEvent event) {
    if (_held != null || _panning || _corner != null) return;
    if (_layer != null && event.buttons != kMiddleMouseButton) {
      if (HardwareKeyboard.instance.isAltPressed) return _sample(event);
      _erasing = event.buttons == kSecondaryButton;
      return _touch(event.localPosition);
    }
    if (event.buttons != kPrimaryButton) {
      _panning = true;
      return;
    }
    final hits = _shapes().where((s) => _hit(s, event.localPosition)).toList();
    if (hits.isEmpty) {
      _panning = true;
      editor.select(null);
      return;
    }
    final top = hits.last, keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed || keys.isControlPressed || keys.isMetaPressed) {
      _panning = true;
      return editor.select(top.id, more: true);
    }
    // The selected object can be dragged from under another one; a plain click
    // still picks what is on top.
    final keep = hits.any((s) => editor.chosen.contains(s.id));
    _under = keep ? top.id : null;
    if (!keep) editor.select(top.id);
    // A level is not something to pull by accident: the first click picks it.
    if (!keep && top.kind == 'tiles') {
      _panning = true;
      return;
    }
    setState(() {
      _held = editor.object;
      _from = event.localPosition;
      _moved = (0, 0);
      _dragging = false;
    });
  }

  /// Takes the tile under the pointer for the brush.
  void _sample(PointerDownEvent event) {
    final (x, y) = _cell(event.localPosition);
    final rows = [
      for (final String row in editor.layer!['rows']) row.split(','),
    ];
    if (y < 0 || y >= rows.length || x < 0 || x >= rows[y].length) return;
    final tile = int.tryParse(rows[y][x]) ?? -1;
    if (tile >= 0) editor.pick(tile);
  }

  void _move(PointerMoveEvent event) {
    if (_corner != null) return _touch(event.localPosition);
    if (_panning) {
      setState(() => _origin += event.delta);
      return;
    }
    if (_held == null) return;
    final way = event.localPosition - _from;
    if (!_dragging && way.distance < 4) return;
    var dx = (way.dx / scale).round(), dy = (way.dy / scale).round();
    if (widget.snap) {
      final spot = editor.placed(_held);
      if (spot == null) return;
      final int x = spot['x'], y = spot['y'];
      dx = ((x + dx) / widget.step).round() * widget.step - x;
      dy = ((y + dy) / widget.step).round() * widget.step - y;
    }
    setState(() {
      _dragging = true;
      _moved = (dx, dy);
    });
  }

  Future<void> _up() async {
    if (_corner != null) return _paint();
    final held = _held, moved = _moved, dragged = _dragging;
    _panning = false;
    if (held == null) return;
    if (dragged) {
      _dragging = false;
      _held = null;
      // The picture stays where it was dropped until Core has placed it.
      await editor.nudge(held, moved.$1, moved.$2);
      if (mounted) setState(() => _moved = (0, 0));
    } else {
      if (_under case final String top) editor.select(top);
      setState(() => _held = null);
    }
  }

  void _drop(DragTargetDetails<Carried> details) {
    final box = context.findRenderObject()! as RenderBox;
    final at = _world(box.globalToLocal(details.offset));
    final sheet = editor.art[details.data.id];
    final x = at.dx - (sheet?.width ?? 0) / 2;
    final y = at.dy - (sheet?.height ?? 0) / 2;
    final step = widget.snap ? widget.step : 1;
    widget.drop(
      details.data,
      (x / step).round() * step,
      (y / step).round() * step,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _view = box.biggest;
      if (editor.layout != null && _fitted != editor.id) {
        _fitted = editor.id;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) fit();
        });
      }
      final moving = _moved != (0, 0) && editor.object != null
          ? {for (final id in editor.chosen) ...editor.family(id)}
          : const <String>{};
      final layer = _layer;
      return DragTarget<Carried>(
        onWillAcceptWithDetails: (d) =>
            const {'art', 'prefab'}.contains(d.data.kind),
        onAcceptWithDetails: _drop,
        builder: (context, incoming, _) => MouseRegion(
          cursor: layer == null
              ? MouseCursor.defer
              : SystemMouseCursors.precise,
          onHover: layer == null
              ? null
              : (event) {
                  final cell = _cell(event.localPosition);
                  if (cell != _hover) setState(() => _hover = cell);
                },
          onExit: (_) => setState(() => _hover = null),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: (_) => _up(),
            onPointerCancel: (_) => setState(() {
              _held = _corner = null;
              _stroke = {};
              _panning = _dragging = false;
              _moved = (0, 0);
            }),
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent) return;
              GestureBinding.instance.pointerSignalResolver.register(
                event,
                (_) => zoom(
                  event.scrollDelta.dy > 0 ? -1 : 1,
                  event.localPosition,
                ),
              );
            },
            child: ClipRect(
              child: CustomPaint(
                size: Size.infinite,
                painter: _Painter(
                  _shapes(),
                  editor,
                  editor.tint(editor.layout?['background']),
                  widget.screen,
                  scale,
                  _origin,
                  moving,
                  _moved,
                  widget.grid ? widget.step : 0,
                  incoming.isNotEmpty,
                  layer,
                  _stroke,
                  _hover,
                  editor.chosen,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Painter extends CustomPainter {
  final List<_Shape> shapes;
  final SceneEditor editor;
  final int background;
  final Size screen;
  final double scale;
  final Offset origin;
  final Set<String> moving;
  final (int, int) moved;
  final int grid;
  final bool incoming;
  final (Json, Sheet, Offset)? layer;
  final Map<(int, int), int> stroke;
  final (int, int)? hover;
  final Set<String> selected;

  /// Only what the console draws, without the frame and the size.
  final bool bare;
  const _Painter(
    this.shapes,
    this.editor,
    this.background,
    this.screen,
    this.scale,
    this.origin,
    this.moving,
    this.moved,
    this.grid,
    this.incoming,
    this.layer,
    this.stroke,
    this.hover,
    this.selected, {
    this.bare = false,
  });

  Rect _view(Rect area) => Rect.fromLTWH(
    area.left * scale + origin.dx,
    area.top * scale + origin.dy,
    area.width * scale,
    area.height * scale,
  );

  Color _colour(int index) => index < editor.palette.length
      ? shade(editor.palette[index])
      : index == 0
      ? Colors.black
      : Colors.white;

  /// Where a part shows: once, or side by side over what the scene shows.
  List<Rect> _copies(_Shape shape, Rect at, Size size) {
    final Json layer = shape.object['layer'] ?? const <String, dynamic>{};
    if (at.isEmpty) return [at];
    List<double> steps(bool repeat, double from, double length, double end) => [
      if (repeat)
        for (var p = from % length - length; p < end; p += length) p
      else
        from,
    ];
    final rows = steps(
      layer['repeat_y'] == true,
      at.top,
      at.height,
      size.height,
    );
    final columns = steps(
      layer['repeat_x'] == true,
      at.left,
      at.width,
      size.width,
    );
    // Zoomed far out, a small picture would be drawn thousands of times.
    if (rows.length * columns.length > 4000) return [at];
    return [
      for (final y in rows)
        for (final x in columns) Offset(x, y) & at.size,
    ];
  }

  /// Where the selected objects with a Path go.
  void _paths(Canvas canvas, Paint outline, Rect Function(_Shape) place) {
    outline.strokeWidth = 1;
    for (final id in selected) {
      final object = editor.objects.where((o) => o['id'] == id).firstOrNull;
      final inside = editor.prefab(object?['prefab'])?['objects'] as List?;
      final Json? own =
          editor.component(object, 'Path') ??
          editor.component(inside?.firstOrNull, 'Path');
      if (own == null) continue;
      final Json path = {...own, ...?object?['overrides']?[own['id']]};
      final by = Offset(
        (path['x'] as int).toDouble(),
        (path['y'] as int).toDouble(),
      );
      final parts = shapes.where((s) => s.id == id);
      if (parts.isEmpty) continue;
      final at = parts.map(place).reduce((a, b) => a.expandToInclude(b));
      final end = at.shift(by * scale);
      outline.color = Palette.dark.mint.withValues(alpha: .7);
      canvas
        ..drawLine(at.center, end.center, outline)
        ..drawRect(end, outline)
        ..drawCircle(end.center, 3, outline);
    }
  }

  void _figure(Canvas canvas, Json shape, Rect at, bool shown) {
    final fill = shape['fill'] == true, form = shape['form'];
    final paint = Paint()
      ..isAntiAlias = false
      ..color = _colour(editor.tint(shape)).withValues(alpha: shown ? 1 : .25)
      ..strokeWidth = scale
      ..style = fill ? PaintingStyle.fill : PaintingStyle.stroke;
    // The border of the console is inside the figure.
    final inner = at.deflate(math.min(scale, at.shortestSide) / 2);
    switch (form) {
      case 'rect':
        canvas.drawRect(fill ? at : inner, paint);
      case 'circle':
        final round = inner.topLeft & Size.square(inner.width);
        canvas.drawOval(
          fill ? at.topLeft & Size.square(at.width) : round,
          paint,
        );
      case 'line':
        canvas.drawLine(inner.topLeft, inner.bottomRight, paint);
      default:
        canvas.drawLine(inner.bottomLeft, inner.topRight, paint);
    }
  }

  void _tiles(
    Canvas canvas,
    Size size,
    _Shape shape,
    Offset corner,
    Paint paint,
  ) {
    final sheet = editor.art[shape.data['asset']]!;
    final List rows = shape.data['rows'];
    final w = sheet.width * scale, h = sheet.height * scale;
    // Only what is in the view: a level can be thousands of tiles wide.
    final top = math.max(0, (-corner.dy / h).floor());
    final bottom = math.min(
      rows.length,
      ((size.height - corner.dy) / h).ceil(),
    );
    for (var y = top; y < bottom; y++) {
      final List row = rows[y];
      final left = math.max(0, (-corner.dx / w).floor());
      final right = math.min(row.length, ((size.width - corner.dx) / w).ceil());
      for (var x = left; x < right; x++) {
        final int tile = row[x];
        if (tile < 0 || tile >= sheet.count) continue;
        canvas.drawImageRect(
          sheet.image,
          sheet.cell(tile),
          Rect.fromLTWH(corner.dx + x * w, corner.dy + y * h, w, h),
          paint,
        );
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = origin & screen * scale;
    // The console draws on black in either theme.
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0xff0a0c10))
      ..drawRect(frame, Paint()..color = _colour(background));
    final line = Paint()..strokeWidth = 1;
    // The brush needs the cells of its layer rather than the usual grid.
    final wide = layer?.$2.width ?? grid, high = layer?.$2.height ?? grid;
    if (wide > 0 && wide * scale >= 6 && high * scale >= 6) {
      final from = origin + (layer?.$3 ?? Offset.zero) * scale;
      line.color = Colors.white.withValues(alpha: layer == null ? .07 : .13);
      for (
        var x = from.dx % (wide * scale);
        x < size.width;
        x += wide * scale
      ) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      }
      for (
        var y = from.dy % (high * scale);
        y < size.height;
        y += high * scale
      ) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
      }
    }
    final by = Offset(moved.$1.toDouble(), moved.$2.toDouble());
    final paint = Paint()..filterQuality = FilterQuality.none;
    Rect place(_Shape shape) =>
        _view(moving.contains(shape.id) ? shape.area.shift(by) : shape.area);
    final outline = Paint()..style = PaintingStyle.stroke;

    // The console draws 3D over the layers behind and under the others.
    var world = editor.shot;
    void models() {
      if (world case final ui.Image picture) {
        canvas.drawImageRect(
          picture,
          const Rect.fromLTWH(0, 0, 160, 120),
          origin & const Size(160, 120) * scale,
          Paint()..filterQuality = FilterQuality.none,
        );
      }
      world = null;
    }

    for (final shape in shapes) {
      if (shape.order >= 0) models();
      final shown = shape.object['visible'] != false, at = place(shape);
      paint.color = Colors.black.withValues(alpha: shown ? 1 : .25);
      switch (shape.kind) {
        case 'tiles':
          for (final copy in _copies(shape, at, size)) {
            _tiles(canvas, size, shape, copy.topLeft, paint);
          }
        case 'shape':
          for (final copy in _copies(shape, at, size)) {
            _figure(canvas, shape.data, copy, shown);
          }
        case 'sprite':
          final sheet = editor.art[shape.data['asset']]!;
          final int frame = shape.data['frame'];
          for (final copy in _copies(shape, at, size)) {
            canvas.save();
            if (shape.data['flip'] == true) {
              canvas
                ..translate(copy.left + copy.right, 0)
                ..scale(-1, 1);
            }
            canvas
              ..drawImageRect(
                sheet.image,
                sheet.cell(frame < sheet.count ? frame : 0),
                copy,
                paint,
              )
              ..restore();
          }
        case 'text':
          final int index = shape.data['color'];
          canvas
            ..save()
            ..translate(at.left, at.top)
            ..scale(scale);
          editor.letters!.paint(
            canvas,
            shape.data['words'],
            Offset.zero,
            _colour(index).withValues(alpha: shown ? 1 : .25),
          );
          canvas.restore();
        case 'box':
          final color = shape.data['solid'] == true
              ? Palette.dark.rose
              : Palette.dark.blue;
          canvas.drawRect(
            at,
            outline
              ..strokeWidth = 1
              ..color = color.withValues(alpha: shown ? .55 : .2),
          );
        default:
          line.color = Palette.dark.blue.withValues(alpha: shown ? .9 : .4);
          canvas
            ..drawLine(
              at.topLeft.translate(-5, 0),
              at.topLeft.translate(5, 0),
              line,
            )
            ..drawLine(
              at.topLeft.translate(0, -5),
              at.topLeft.translate(0, 5),
              line,
            );
      }
    }
    models();
    if (bare) return;
    _brush(canvas, paint);
    outline
      ..strokeWidth = 1
      ..color = Palette.dark.muted;
    canvas.drawRect(frame.inflate(.5), outline);
    final label = TextPainter(
      text: TextSpan(
        text: '${screen.width.toInt()} × ${screen.height.toInt()}',
        style: TextStyle(color: Palette.dark.muted, fontSize: 11),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, frame.topLeft.translate(0, -label.height - 3));
    label.dispose();
    outline
      ..color = Palette.dark.mint
      ..strokeWidth = layer == null ? 2 : 1;
    for (final shape in shapes) {
      if (!selected.contains(shape.id)) continue;
      final at = place(shape);
      shape.kind == 'mark'
          ? canvas.drawCircle(at.topLeft, 8, outline)
          : canvas.drawRect(at.inflate(1), outline);
    }
    _paths(canvas, outline, place);
    if (incoming) {
      canvas.drawRect((Offset.zero & size).deflate(1), outline);
    }
  }

  /// The stroke so far, and the cell under the pointer.
  void _brush(Canvas canvas, Paint paint) {
    final (_, sheet, corner) = layer ?? (const <String, dynamic>{}, null, null);
    if (sheet == null || corner == null) return;
    Rect cell((int, int) at) => _view(
      Rect.fromLTWH(
        corner.dx + at.$1 * sheet.width,
        corner.dy + at.$2 * sheet.height,
        sheet.width.toDouble(),
        sheet.height.toDouble(),
      ),
    );
    void put((int, int) at, int tile, double alpha) {
      if (tile < 0 || tile >= sheet.count) {
        canvas.drawRect(
          cell(at),
          Paint()..color = Palette.dark.rose.withValues(alpha: .35),
        );
      } else {
        canvas.drawImageRect(
          sheet.image,
          sheet.cell(tile),
          cell(at),
          paint..color = Colors.black.withValues(alpha: alpha),
        );
      }
    }

    for (final e in stroke.entries) {
      put(e.key, e.value, 1);
    }
    if (hover case final at? when stroke.isEmpty) {
      put(at, editor.brush == Brush.erase ? -1 : editor.tile, .6);
      canvas.drawRect(
        cell(at),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Palette.dark.mint,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
