import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'core.dart';
import 'editor.dart';
import 'theme.dart';

/// The scene as it starts, where objects are picked, moved and dropped.
class SceneCanvas extends StatefulWidget {
  final SceneEditor editor;
  final Size screen;
  final bool grid, snap;
  final int step;
  const SceneCanvas(
    this.editor, {
    super.key,
    required this.screen,
    required this.grid,
    required this.snap,
    required this.step,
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

  Offset _world(Offset view) => (view - _origin) / scale;

  /// Shows the first screen and everything placed around it.
  void fit() {
    final world = _shapes().fold(
      Offset.zero & widget.screen,
      (area, shape) => area.expandToInclude(shape.$2),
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

  /// What can be picked, bottom first: every sprite, or a mark for an object
  /// that shows nothing.
  List<(Json, Rect, ui.Image?)> _shapes() {
    final rows = <(Json, Rect, ui.Image?)>[];
    for (final Json object in editor.layout?['objects'] ?? const []) {
      var drawn = false;
      for (final Json sprite in object['sprites']) {
        final image = editor.art[sprite['asset']];
        if (image == null) continue;
        drawn = true;
        rows.add((
          object,
          Rect.fromLTWH(
            (sprite['x'] as int).toDouble(),
            (sprite['y'] as int).toDouble(),
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          image,
        ));
      }
      if (!drawn) {
        final at = Offset(
          (object['x'] as int).toDouble(),
          (object['y'] as int).toDouble(),
        );
        rows.add((object, at & Size.zero, null));
      }
    }
    return rows;
  }

  bool _hit((Json, Rect, ui.Image?) shape, Offset view) {
    final world = _world(view);
    return shape.$3 == null
        ? (shape.$2.topLeft * scale + _origin - view).distance <= 9
        : shape.$2.contains(world);
  }

  void _down(PointerDownEvent event) {
    if (_held != null || _panning) return;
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
    final String top = hits.last.$1['id'];
    // The selected object can be dragged from under another one; a plain click
    // still picks what is on top.
    final keep = hits.any((s) => s.$1['id'] == editor.object);
    _under = keep ? top : null;
    if (!keep) editor.select(top);
    setState(() {
      _held = editor.object;
      _from = event.localPosition;
      _moved = (0, 0);
      _dragging = false;
    });
  }

  void _move(PointerMoveEvent event) {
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

  void _drop(DragTargetDetails<String> details) {
    final box = context.findRenderObject()! as RenderBox;
    final at = _world(box.globalToLocal(details.offset));
    final image = editor.art[details.data];
    var x = at.dx - (image?.width ?? 0) / 2;
    var y = at.dy - (image?.height ?? 0) / 2;
    final step = widget.snap ? widget.step : 1;
    editor.addObject(
      asset: details.data,
      x: (x / step).round() * step,
      y: (y / step).round() * step,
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
          ? editor.family(editor.object!)
          : const <String>{};
      return DragTarget<String>(
        onAcceptWithDetails: _drop,
        builder: (context, incoming, _) => Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => setState(() {
            _held = null;
            _panning = _dragging = false;
            _moved = (0, 0);
          }),
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent) return;
            GestureBinding.instance.pointerSignalResolver.register(
              event,
              (_) =>
                  zoom(event.scrollDelta.dy > 0 ? -1 : 1, event.localPosition),
            );
          },
          child: ClipRect(
            child: CustomPaint(
              size: Size.infinite,
              painter: _Painter(
                _shapes(),
                widget.screen,
                scale,
                _origin,
                editor.object,
                moving,
                _moved,
                widget.grid ? widget.step : 0,
                incoming.isNotEmpty,
                context.c,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Painter extends CustomPainter {
  final List<(Json, Rect, ui.Image?)> shapes;
  final Size screen;
  final double scale;
  final Offset origin;
  final String? selected;
  final Set<String> moving;
  final (int, int) moved;
  final int grid;
  final bool incoming;
  final Palette c;
  const _Painter(
    this.shapes,
    this.screen,
    this.scale,
    this.origin,
    this.selected,
    this.moving,
    this.moved,
    this.grid,
    this.incoming,
    this.c,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final frame = origin & screen * scale;
    // The console draws on black in either theme.
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0xff0a0c10))
      ..drawRect(frame, Paint()..color = Colors.black);
    final line = Paint()..strokeWidth = 1;
    if (grid > 0 && grid * scale >= 6) {
      final step = grid * scale;
      line.color = Colors.white.withValues(alpha: .07);
      for (var x = origin.dx % step; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      }
      for (var y = origin.dy % step; y < size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
      }
    }
    final by = Offset(moved.$1.toDouble(), moved.$2.toDouble());
    final paint = Paint()..filterQuality = FilterQuality.none;
    Rect place(Json object, Rect area) {
      final at = moving.contains(object['id']) ? area.shift(by) : area;
      return Rect.fromLTWH(
        at.left * scale + origin.dx,
        at.top * scale + origin.dy,
        at.width * scale,
        at.height * scale,
      );
    }

    for (final (object, area, image) in shapes) {
      final shown = object['visible'] != false, at = place(object, area);
      if (image != null) {
        canvas.drawImageRect(
          image,
          Offset.zero & area.size,
          at,
          paint..color = Colors.black.withValues(alpha: shown ? 1 : .25),
        );
      } else {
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
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..color = Palette.dark.muted;
    canvas.drawRect(frame.inflate(.5), border);
    final label = TextPainter(
      text: TextSpan(
        text: '${screen.width.toInt()} × ${screen.height.toInt()}',
        style: TextStyle(color: Palette.dark.muted, fontSize: 11),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, frame.topLeft.translate(0, -label.height - 3));
    label.dispose();
    border
      ..color = Palette.dark.mint
      ..strokeWidth = 2;
    for (final (object, area, image) in shapes) {
      if (object['id'] != selected) continue;
      final at = place(object, area);
      image == null
          ? canvas.drawCircle(at.topLeft, 8, border)
          : canvas.drawRect(at.inflate(1), border);
    }
    if (incoming) {
      canvas.drawRect((Offset.zero & size).deflate(1), border);
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
