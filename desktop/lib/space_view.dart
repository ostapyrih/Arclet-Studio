import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'canvas.dart';
import 'core.dart';
import 'editor.dart';
import 'sheet.dart';
import 'space.dart';
import 'strings.dart';
import 'theme.dart';

/// What the handles of the selected object do.
enum Handles { move, turn, size }

const _x = Vec(1, 0, 0), _y = Vec(0, 1, 0), _z = Vec(0, 0, 1);
const _axes = [_x, _y, _z];
const _colours = [Color(0xffff5d6c), Color(0xff7bd88f), Color(0xff5aa9ff)];

/// The world of a scene in 3D: looked at from any side, where objects are
/// picked, moved, turned, sized and dropped.
class SpaceCanvas extends StatefulWidget {
  final SceneEditor editor;
  final bool grid, snap;
  final int step;
  final Handles handles;
  final void Function(Carried what, Place at) drop;
  const SpaceCanvas(
    this.editor, {
    super.key,
    required this.grid,
    required this.snap,
    required this.step,
    required this.handles,
    required this.drop,
  });
  @override
  State<SpaceCanvas> createState() => SpaceCanvasState();
}

enum _Act { none, orbit, pan, handle, object }

class SpaceCanvasState extends State<SpaceCanvas> {
  /// Where each scene was looked at from, while the window is open.
  static final _views = <String, (Vec, double, double, double)>{};
  SceneEditor get editor => widget.editor;
  Vec target = Vec.zero;
  double distance = 200, yaw = 30, pitch = -30;
  String? _fitted;
  Size _view = Size.zero;

  _Act _act = _Act.none;
  Offset _from = Offset.zero;
  bool _moving = false, _picks = false;
  int _axis = -1; // of the handle; 3 is the middle one
  int? _over;
  Map<String, Place> _start = const {}, _moved = const {};
  double _sized = 1, _angle = 0;

  /// The picture on the screen, and what it was made for.
  ui.Image? _image;
  Picture3? _picture;
  Object? _shown;
  bool _painting = false;

  Turn get _turn => Turn.of(yaw, pitch, 0);

  /// The eye in logical pixels of the view.
  Eye get eye {
    final turn = _turn;
    return Eye(
      target - turn.forward * distance,
      turn,
      _view.height * .9,
      _view.width / 2,
      _view.height / 2,
    );
  }

  List<Json> get _rows =>
      List<Json>.from(editor.layout?['objects'] ?? const []);

  /// Everything a part of the scene in 3D takes, for looking at it.
  (Vec, Vec)? _bounds(Iterable<Json> rows) {
    var low = const Vec(1e9, 1e9, 1e9), high = const Vec(-1e9, -1e9, -1e9);
    void add(Vec p) {
      low = Vec(
        math.min(low.x, p.x),
        math.min(low.y, p.y),
        math.min(low.z, p.z),
      );
      high = Vec(
        math.max(high.x, p.x),
        math.max(high.y, p.y),
        math.max(high.z, p.z),
      );
    }

    for (final row in rows) {
      final List? place = row['place'];
      if (place == null) continue;
      final models = List<Json>.from(row['models'] ?? const []);
      final blocks = List<Json>.from(row['blocks'] ?? const []);
      if (models.isEmpty && blocks.isEmpty) add(Place.list(place).point);
      for (final m in models) {
        final model = editor.models[m['asset']], at = Place.list(m['place']);
        if (model == null) continue;
        for (final p in [model.low, model.high]) {
          add(at.point + at.turn.apply(p * (m['scale'] / 100)));
        }
      }
      for (final corner in blocks.expand((b) => _corners(b, null, 1))) {
        add(corner);
      }
    }
    return low.x > high.x ? null : (low, high);
  }

  /// Shows the selected objects, or the whole scene without a selection.
  void fit() {
    final chosen = _rows.where((r) => editor.chosen.contains(r['id']));
    final found =
        _bounds(chosen) ??
        _bounds(
          _rows.where(
            (r) =>
                (r['models'] as List? ?? const []).isNotEmpty ||
                (r['blocks'] as List? ?? const []).isNotEmpty,
          ),
        );
    setState(() {
      if (found == null) {
        target = Vec.zero;
        distance = 200;
      } else {
        target = (found.$1 + found.$2) * .5;
        distance = ((found.$2 - found.$1).length * 1.2).clamp(24, 3000);
      }
    });
    _remember();
  }

  /// The whole axes nearest to right and away as this view shows them.
  (int, int) along(int right, int away) {
    final a = (yaw / 90).round() * 90;
    final turn = Turn.of(a, 0, 0);
    final way = turn.right * right.toDouble() + turn.forward * away.toDouble();
    return (way.x.round(), way.z.round());
  }

  /// Where a new object goes: on the floor in the middle of the view.
  Place get middle => Place(target.x.round(), 0, target.z.round());

  void _remember() {
    if (editor.id case final String id) {
      _views[id] = (target, distance, yaw, pitch);
    }
  }

  void zoom(int by) {
    setState(() => distance = (distance * math.pow(1.2, -by)).clamp(12, 4000));
    _remember();
  }

  /// Looks along an axis: 0 from the right, 1 from above, 2 from the front.
  void look(int axis) {
    setState(() {
      yaw = const [-90.0, 0.0, 0.0][axis];
      pitch = axis == 1 ? -90 : 0;
    });
    _remember();
  }

  /// The eight corners of a Box3D. It stays along the axes of the world, as on
  /// the console: a quarter turn swaps its sides.
  List<Vec> _corners(Json box, Place? moved, double sized) {
    final at = moved ?? Place.list(box['place']);
    final quarter = at.yaw % 180 == 90;
    final way = Turn.of(
      at.yaw,
      0,
      0,
    ).apply(Vec(box['x'] * 1.0, box['y'] * 1.0, box['z'] * 1.0) * sized);
    final middle = at.point + way;
    final w = box[quarter ? 'depth' : 'width'] * sized / 2;
    final h = box['height'] * sized / 2;
    final d = box[quarter ? 'width' : 'depth'] * sized / 2;
    return [
      for (var i = 0; i < 8; i++)
        middle +
            Vec(i & 1 == 0 ? -w : w, i & 2 == 0 ? -h : h, i & 4 == 0 ? -d : d),
    ];
  }

  // The picture

  Future<void> _paint() async {
    if (_painting || _view.isEmpty) return;
    final chosen = editor.chosen;
    final key = (
      editor.layout,
      editor.models,
      Object.hash(target.x, target.y, target.z, distance, yaw, pitch),
      _view,
      Object.hash(_moved.entries.join(), _sized),
      chosen.join(' '),
      (widget.grid, widget.step),
    );
    if (key == _shown) return;
    _painting = true;
    _shown = key;
    // Large views are drawn with doubled pixels, so that turning stays smooth.
    final pixel = _view.width * _view.height > 500000 ? 2.0 : 1.0;
    final picture = Picture3(
      math.max(1, (_view.width / pixel).floor()),
      math.max(1, (_view.height / pixel).floor()),
    );
    final eye = this.eye,
        small = Eye(
          eye.at,
          eye.turn,
          eye.focal / pixel,
          eye.middle / pixel,
          eye.horizon / pixel,
        );
    picture.draw(
      editor.draws(moved: _moved, resized: _sized, sized: chosen),
      editor.textures,
      small,
      Sun(editor.layout?['light']),
      focus: editor.focus,
    );
    final background = editor.tint(editor.layout?['background']);
    final pixels = picture.paint(
      editor.colours,
      Colours.rgba(
        background < editor.palette.length ? editor.palette[background] : 0,
      ),
    );
    _lines(picture, pixels, small, chosen);
    final image = await picture.image(pixels);
    _painting = false;
    if (!mounted) return image.dispose();
    final old = _image;
    setState(() {
      _image = image;
      _picture = picture;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  void _lines(
    Picture3 picture,
    Uint32List pixels,
    Eye eye,
    Set<String> chosen,
  ) {
    int rgb(Color c) => c.toARGB32() & 0xffffff;
    if (widget.grid) {
      // The floor of the world, with cells that suit the distance.
      var step = widget.step.toDouble();
      while (step * 40 < distance) {
        step *= 2;
      }
      final around = (
        (target.x / step).round() * step,
        (target.z / step).round() * step,
      );
      for (var i = -20; i <= 20; i++) {
        for (final across in [true, false]) {
          final at = (across ? around.$2 : around.$1) + i * step;
          final zero = at.abs() < .5;
          final a = across
              ? Vec(around.$1 - 20 * step, 0, at)
              : Vec(at, 0, around.$2 - 20 * step);
          final b = across
              ? Vec(around.$1 + 20 * step, 0, at)
              : Vec(at, 0, around.$2 + 20 * step);
          picture.line(
            pixels,
            eye,
            a,
            b,
            zero ? rgb(_colours[across ? 0 : 2]) : 0xffffff,
            zero ? .5 : .13,
          );
        }
      }
    }
    for (final row in _rows) {
      final on = chosen.contains(row['id']);
      for (final Json box in row['blocks'] ?? const []) {
        final corners = _corners(
          box,
          _moved.containsKey(row['id'])
              ? SceneEditor.follow(row, Place.list(box['place']), _moved)
              : null,
          on ? _sized : 1,
        );
        final color = on
            ? Palette.dark.mint
            : box['solid'] == true
            ? Palette.dark.rose
            : Palette.dark.blue;
        for (var i = 0; i < 8; i++) {
          for (final bit in [1, 2, 4]) {
            if (i & bit != 0) continue;
            picture.line(
              pixels,
              eye,
              corners[i],
              corners[i | bit],
              rgb(color),
              on ? .9 : .4,
            );
          }
        }
      }
    }
    picture.outline(pixels, {
      for (final (i, row) in _rows.indexed)
        if (chosen.contains(row['id'])) i + 1,
    }, rgb(Palette.dark.mint));
    // What the camera of the game takes in.
    final Json? camera = editor.layout?['camera'];
    if (camera != null && chosen.contains(camera['id'])) {
      final at = _moved[camera['id']] ?? Place.list(camera['place']);
      final game = Eye.game(at, camera['horizon']);
      final ends = [
        for (final corner in const [
          Offset(0, 0),
          Offset(160, 0),
          Offset(160, 120),
          Offset(0, 120),
        ])
          at.point + game.ray(corner) * 60,
      ];
      for (var i = 0; i < 4; i++) {
        for (final (a, b) in [
          (at.point, ends[i]),
          (ends[i], ends[(i + 1) % 4]),
        ]) {
          picture.line(pixels, eye, a, b, rgb(Palette.dark.mint), .8);
        }
      }
    }
  }

  // The handles

  Place? get _held {
    final id = editor.object;
    return id == null ? null : _moved[id] ?? editor.spot(id);
  }

  /// The length of the handles in the world: the same on the screen everywhere.
  double _reach(Vec at) =>
      math.max(8.0, (at - eye.at).dot(eye.turn.forward)) / eye.focal * 78;

  static double _toLine(Offset p, Offset a, Offset b) {
    final way = b - a, long = way.distanceSquared;
    final t = long == 0
        ? 0.0
        : (((p - a).dx * way.dx + (p - a).dy * way.dy) / long).clamp(0.0, 1.0);
    return (p - a - way * t).distance;
  }

  /// The ring of an axis on the screen.
  List<Offset?> _ring(Vec at, int axis, double reach) {
    final u = _axes[(axis + 1) % 3], v = _axes[(axis + 2) % 3];
    return [
      for (var i = 0; i <= 48; i++)
        eye.project(
          at +
              u * (math.cos(i * math.pi / 24) * reach) +
              v * (math.sin(i * math.pi / 24) * reach),
        ),
    ];
  }

  /// How far the handles of the selected object reach in the world.
  double get reach => _reach(_held!.point);

  int _handleAt(Offset p) {
    final at = _held?.point, middle = at == null ? null : eye.project(at);
    if (at == null || middle == null) return -1;
    final reach = _reach(at);
    if (widget.handles == Handles.size) {
      return _toLine(p, middle, middle + const Offset(46, -46)) < 8 ? 3 : -1;
    }
    var best = -1, near = 8.0;
    for (var axis = 0; axis < 3; axis++) {
      double way = double.infinity;
      if (widget.handles == Handles.move) {
        final end = eye.project(at + _axes[axis] * reach);
        // An axis that points at the eye cannot be pulled.
        if (end != null && (end - middle).distance > 10) {
          way = _toLine(p, middle, end);
        }
      } else if (_axes[axis].dot((at - eye.at).unit).abs() > .12) {
        final ring = _ring(at, axis, reach);
        for (var i = 0; i + 1 < ring.length; i++) {
          if (ring[i] case final Offset a) {
            if (ring[i + 1] case final Offset b) {
              way = math.min(way, _toLine(p, a, b));
            }
          }
        }
      }
      if (way < near) {
        near = way;
        best = axis;
      }
    }
    return best;
  }

  /// Where the way through a pixel meets a plane.
  Vec? _meet(Offset pixel, Vec at, Vec normal) {
    final ray = eye.ray(pixel), slope = ray.dot(normal);
    if (slope.abs() < 1e-4) return null;
    final far = (at - eye.at).dot(normal) / slope;
    return far <= 0 || far > 20000 ? null : eye.at + ray * far;
  }

  double? _angleAt(Offset pixel, Vec at, int axis) {
    final met = _meet(pixel, at, _axes[axis]);
    if (met == null) return null;
    final way = met - at;
    return math.atan2(way[(axis + 2) % 3], way[(axis + 1) % 3]);
  }

  static Vec _spin(Vec v, int axis, double by) {
    final a = v[(axis + 1) % 3], b = v[(axis + 2) % 3];
    final c = math.cos(by), s = math.sin(by);
    final out = [0.0, 0.0, 0.0];
    out[axis] = v[axis];
    out[(axis + 1) % 3] = a * c - b * s;
    out[(axis + 2) % 3] = a * s + b * c;
    return Vec(out[0], out[1], out[2]);
  }

  // The pointer

  void _down(PointerDownEvent event) {
    if (_act != _Act.none) return;
    _from = event.localPosition;
    _moving = false;
    _picks = event.buttons == kPrimaryButton;
    if (event.buttons == kMiddleMouseButton) {
      _act = _Act.pan;
      return;
    }
    if (event.buttons != kPrimaryButton) {
      _act = HardwareKeyboard.instance.isShiftPressed ? _Act.pan : _Act.orbit;
      return;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed) {
      _act = _Act.orbit;
      return;
    }
    _start = {for (final id in editor.roots) id: ?editor.spot(id)};
    _axis = _handleAt(_from);
    if (_axis >= 0) {
      _act = _Act.handle;
      _angle = _angleAt(_from, _held!.point, _axis % 3) ?? 0;
      setState(() {});
      return;
    }
    final id = pick(_from);
    if (id == null) {
      _act = _Act.orbit;
      return;
    }
    if (keys.isShiftPressed || keys.isControlPressed || keys.isMetaPressed) {
      return editor.select(id, more: true);
    }
    // A click picks. What is picked can be pulled along the floor; anywhere
    // else the pointer turns the view.
    _act = editor.chosen.contains(id) ? _Act.object : _Act.orbit;
  }

  /// The object at a point of the view.
  String? pick(Offset at) {
    // Marks are above everything, as they are drawn.
    for (final (row, spot) in _marks()) {
      if ((spot - at).distance <= 11) return row['id'];
    }
    final picture = _picture, rows = _rows;
    final tag = picture?.tag(at * (picture.width / _view.width)) ?? 0;
    if (tag > 0 && tag <= rows.length) return rows[tag - 1]['id'];
    // Boxes without a model, by their edges.
    for (final row in rows.reversed) {
      if ((row['models'] as List? ?? const []).isNotEmpty) continue;
      for (final Json box in row['blocks'] ?? const []) {
        final spots = [for (final c in _corners(box, null, 1)) eye.project(c)];
        for (var i = 0; i < 8; i++) {
          for (final bit in [1, 2, 4]) {
            if (i & bit != 0) continue;
            final a = spots[i], b = spots[i | bit];
            if (a != null && b != null && _toLine(at, a, b) < 5) {
              return row['id'];
            }
          }
        }
      }
    }
    return null;
  }

  /// Objects that show nothing in the world: cameras, lights, empty ones.
  Iterable<(Json, Offset)> _marks() sync* {
    for (final row in _rows) {
      if (row['place'] == null ||
          (row['models'] as List? ?? const []).isNotEmpty ||
          (row['blocks'] as List? ?? const []).isNotEmpty) {
        continue;
      }
      final at = _moved[row['id']] ?? Place.list(row['place']);
      if (eye.project(at.point) case final Offset spot) yield (row, spot);
    }
  }

  void _move(PointerMoveEvent event) {
    if (_act == _Act.none) return;
    final way = event.localPosition - _from;
    if (!_moving && way.distance < 4) return;
    _moving = true;
    switch (_act) {
      case _Act.orbit:
        setState(() {
          yaw = (yaw + event.delta.dx * .4) % 360;
          pitch = (pitch - event.delta.dy * .4).clamp(-90, 90);
        });
      case _Act.pan:
        final by = distance / eye.focal;
        setState(() {
          target =
              target -
              eye.turn.right * (event.delta.dx * by) +
              eye.turn.up * (event.delta.dy * by);
        });
      case _Act.object:
        _slide(event.localPosition);
      case _Act.handle:
        _pull(event.localPosition);
      case _Act.none:
    }
  }

  double _snapped(double v, num step) =>
      widget.snap ? (v / step).round() * step.toDouble() : v;

  void _shift(Vec by) => setState(() {
    final first = _start[editor.object] ?? _start.values.firstOrNull;
    if (first == null) return;
    // Snapped are the places in the world, not the ways to them.
    double on(double from, double way) =>
        way == 0 ? 0 : _snapped(from + way, widget.step) - from;
    final way = Vec(
      on(first.point.x, by.x),
      on(first.point.y, by.y),
      on(first.point.z, by.z),
    );
    _moved = {
      for (final e in _start.entries)
        e.key: Place(
          e.value.x + way.x.round(),
          e.value.y + way.y.round(),
          e.value.z + way.z.round(),
          e.value.yaw,
          e.value.pitch,
          e.value.roll,
        ),
    };
  });

  /// Along the floor, at the height of the object.
  void _slide(Offset to) {
    final at = _start[editor.object]?.point;
    if (at == null) return;
    final a = _meet(_from, at, _y), b = _meet(to, at, _y);
    if (a != null && b != null) _shift(Vec(b.x - a.x, 0, b.z - a.z));
  }

  void _pull(Offset to) {
    final first = _start[editor.object];
    if (first == null) return;
    final at = first.point, way = to - _from;
    switch (widget.handles) {
      case Handles.move:
        final reach = _reach(at), axis = _axes[_axis];
        final a = eye.project(at), b = eye.project(at + axis * reach);
        if (a == null || b == null) return;
        final along = b - a;
        final far =
            (way.dx * along.dx + way.dy * along.dy) /
            along.distanceSquared *
            reach;
        _shift(axis * far);
      case Handles.turn:
        final now = _angleAt(to, at, _axis);
        if (now == null) return;
        var by = now - _angle;
        by = (by + math.pi) % (2 * math.pi) - math.pi;
        final step = (widget.snap ? 15 : 1) * math.pi / 180;
        by = (by / step).round() * step;
        setState(() {
          _moved = {
            for (final e in _start.entries)
              e.key: Place.at(
                e.value.point,
                Turn(
                  _spin(e.value.turn.right, _axis, by),
                  _spin(e.value.turn.up, _axis, by),
                  _spin(e.value.turn.forward, _axis, by),
                ),
              ),
          };
        });
      case Handles.size:
        final by = math.pow(2, (way.dx - way.dy) / 100).toDouble();
        setState(() => _sized = (_snapped(by, .1)).clamp(.05, 20));
    }
  }

  Future<void> _up() async {
    final act = _act, moved = _moved, sized = _sized, still = !_moving;
    _act = _Act.none;
    _axis = -1;
    if (act == _Act.orbit || act == _Act.pan) {
      if (still && _picks) editor.select(pick(_from));
      return _remember();
    }
    if (act == _Act.object && still) {
      if (pick(_from) case final String id) editor.select(id);
    }
    // The picture stays as it was left until Core has it.
    if (sized != 1) await editor.resize(sized);
    if (moved.isNotEmpty) await editor.settle(moved);
    if (mounted) {
      setState(() {
        _moved = const {};
        _sized = 1;
      });
    }
  }

  void _drop(DragTargetDetails<Carried> details) {
    final box = context.findRenderObject()! as RenderBox;
    final pixel = box.globalToLocal(details.offset);
    // On the floor of the world, or before the eye when the floor is not there.
    final at =
        _meet(pixel, Vec.zero, _y) ??
        eye.at + eye.ray(pixel) * math.min(distance, 400);
    final step = widget.snap ? widget.step : 1;
    int on(double v) => (v / step).round() * step;
    var up = 0;
    if (editor.models[details.data.id] case final Model3 model) {
      up = -model.low.y.round(); // it stands on the floor
    }
    widget.drop(details.data, Place(on(at.x), on(at.y) + up, on(at.z)));
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Widget _facts(BuildContext context) {
    final draws = editor.draws();
    final triangles = draws.fold(0, (sum, d) => sum + d.model.triangles);
    final models = {for (final d in draws) d.model};
    final paints = {
      for (final m in models)
        for (final p in m.materials) ?p.texture,
    };
    final bytes =
        models.fold(0, (sum, m) => sum + m.bytes) +
        paints.fold(0, (sum, t) => sum + (editor.textures[t]?.bytes ?? 0));
    return Text(
      context.t('spaceFacts', [
        draws.length,
        triangles,
        (bytes / 1024).toStringAsFixed(1),
      ]),
      style: TextStyle(fontSize: 11, color: Palette.dark.text),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _view = box.biggest;
      if (editor.layout != null && _fitted != editor.id) {
        final first = _fitted == null || _views[editor.id] == null;
        _fitted = editor.id;
        if (_views[editor.id] case final view?) {
          target = view.$1;
          distance = view.$2;
          yaw = view.$3;
          pitch = view.$4;
        } else if (first) {
          final found = _bounds(_rows.where((r) => r['camera'] == null));
          if (found != null) {
            target = (found.$1 + found.$2) * .5;
            distance = ((found.$2 - found.$1).length * 1.2).clamp(24, 3000);
          }
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _paint();
      });
      final shot = editor.shot;
      return DragTarget<Carried>(
        onWillAcceptWithDetails: (d) =>
            d.data.kind == 'prefab' || d.data.kind == 'model',
        onAcceptWithDetails: _drop,
        builder: (context, incoming, _) => MouseRegion(
          onHover: (event) {
            final over = _handleAt(event.localPosition);
            if (over != (_over ?? -1)) setState(() => _over = over);
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: (_) => _up(),
            onPointerCancel: (_) => setState(() {
              _act = _Act.none;
              _axis = -1;
              _moved = const {};
              _sized = 1;
            }),
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent) return;
              GestureBinding.instance.pointerSignalResolver.register(
                event,
                (_) => zoom(event.scrollDelta.dy > 0 ? -1 : 1),
              );
            },
            child: Stack(
              children: [
                ClipRect(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _SpacePainter(this, _image, incoming.isNotEmpty),
                  ),
                ),
                Positioned(
                  left: 10,
                  bottom: 8,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xb00a0c10),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: _facts(context),
                      ),
                    ),
                  ),
                ),
                if (shot != null)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: Palette.dark.line),
                          color: _back(editor),
                        ),
                        child: RawImage(
                          image: shot,
                          width: 160,
                          height: 120,
                          filterQuality: FilterQuality.none,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Color _back(SceneEditor editor) {
  final index = editor.tint(editor.layout?['background']);
  return index < editor.palette.length
      ? shade(editor.palette[index])
      : Colors.black;
}

class _SpacePainter extends CustomPainter {
  final SpaceCanvasState view;
  final ui.Image? image;
  final bool incoming;
  const _SpacePainter(this.view, this.image, this.incoming);

  void _icon(Canvas canvas, Offset at, IconData icon, Color color) {
    final text = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 18,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, at - text.size.center(Offset.zero));
    text.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xff0a0c10),
    );
    if (image case final ui.Image picture) {
      canvas.drawImageRect(
        picture,
        Offset.zero & Size(picture.width.toDouble(), picture.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.none,
      );
    }
    final editor = view.editor, eye = view.eye;
    for (final (row, at) in view._marks()) {
      final on = editor.chosen.contains(row['id']);
      final List marks = row['marks'] ?? const [];
      _icon(
        canvas,
        at,
        marks.contains('Camera3D')
            ? Icons.videocam_outlined
            : marks.contains('Light3D')
            ? Icons.light_mode_outlined
            : Icons.control_camera,
        on ? Palette.dark.mint : Colors.white.withValues(alpha: .8),
      );
    }
    final at = view._held?.point, middle = at == null ? null : eye.project(at);
    if (at != null && middle != null) _handles(canvas, at, middle);
    if (incoming) {
      canvas.drawRect(
        (Offset.zero & size).deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Palette.dark.mint,
      );
    }
  }

  void _handles(Canvas canvas, Vec at, Offset middle) {
    final eye = view.eye, reach = view._reach(at);
    final active = view._axis >= 0 ? view._axis : view._over ?? -1;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    if (view.widget.handles == Handles.size) {
      line
        ..strokeWidth = active == 3 ? 4 : 2.5
        ..color = Palette.dark.mint;
      final end = middle + const Offset(46, -46);
      canvas
        ..drawLine(middle, end, line)
        ..drawRect(
          Rect.fromCircle(center: end, radius: 5),
          Paint()..color = Palette.dark.mint,
        );
      return;
    }
    for (var axis = 0; axis < 3; axis++) {
      line
        ..strokeWidth = axis == active ? 4 : 2.5
        ..color = _colours[axis];
      if (view.widget.handles == Handles.move) {
        final end = eye.project(at + _axes[axis] * reach);
        if (end == null || (end - middle).distance <= 10) continue;
        final way = (end - middle) / (end - middle).distance;
        final side = Offset(-way.dy, way.dx);
        canvas
          ..drawLine(middle, end - way * 8, line)
          ..drawPath(
            Path()..addPolygon([
              end,
              end - way * 12 + side * 5,
              end - way * 12 - side * 5,
            ], true),
            Paint()..color = _colours[axis],
          );
      } else {
        final ring = view._ring(at, axis, reach);
        for (var i = 0; i + 1 < ring.length; i++) {
          if (ring[i] case final Offset a) {
            if (ring[i + 1] case final Offset b) canvas.drawLine(a, b, line);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_SpacePainter old) => true;
}
