import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import 'core.dart';
import 'sheet.dart';
import 'theme.dart';

int _rgb(int r, int g, int b) => (r >> 3) << 11 | (g >> 2) << 5 | b >> 3;

/// The palette of a game without its own, as in the engine: 16 colours, a
/// 6 × 6 × 6 cube and a grey ramp.
final List<int> defaultPalette = [
  for (final c in const [
    0x000000, 0x1d2b53, 0x7e2553, 0x008751, 0xab5236, 0x5f574f, 0xc2c3c7, //
    0xfff1e8, 0xff004d, 0xffa300, 0xffec27, 0x00e436, 0x29adff, 0x83769c,
    0xff77a8, 0xffccaa,
  ])
    _rgb(c >> 16, c >> 8 & 255, c & 255),
  for (var n = 0; n < 216; n++) _rgb(n ~/ 36 * 51, n ~/ 6 % 6 * 51, n % 6 * 51),
  for (var i = 0; i < 24; i++)
    _rgb(i * 255 ~/ 23, i * 255 ~/ 23, i * 255 ~/ 23),
];

/// The first frame of a converted SDK sprite, as `editor.preview` returns it.
Future<ui.Image> decodeSprite(
  Json variant,
  List? palette, {
  bool mono = false,
}) {
  final colors = palette == null ? defaultPalette : List<int>.from(palette);
  final int w = variant['width'], h = variant['height'];
  final wide = variant['bpp'] == 8, stride = wide ? w : (w + 1) ~/ 2;
  final data = base64Decode(variant['data']);
  final pixels = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final byte = data[y * stride + (wide ? x : x ~/ 2)];
      final index = wide ? byte : (x.isEven ? byte >> 4 : byte & 15);
      if (index == variant['transparent'] || index >= colors.length) continue;
      final at = (y * w + x) * 4;
      final c = !mono
          ? colors[index]
          : monoPixel(colors[index], x, y)
          ? 0xffff
          : 0;
      pixels[at] = (c >> 11) * 255 ~/ 31;
      pixels[at + 1] = (c >> 5 & 63) * 255 ~/ 63;
      pixels[at + 2] = (c & 31) * 255 ~/ 31;
      pixels[at + 3] = 255;
    }
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    w,
    h,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}

/// A scene as it starts: every sprite in drawing order and the first screen.
class SceneView extends StatelessWidget {
  final Json scene;
  final Map<String, ui.Image> art;
  final Size screen;
  final String? selected;
  const SceneView({
    super.key,
    required this.scene,
    required this.art,
    required this.screen,
    this.selected,
  });

  @override
  Widget build(BuildContext context) => ClipRect(
    child: CustomPaint(
      painter: _ScenePainter(scene, art, screen, selected, context.c),
      size: Size.infinite,
    ),
  );
}

class _ScenePainter extends CustomPainter {
  final Json scene;
  final Map<String, ui.Image> art;
  final Size screen;
  final String? selected;
  final Palette c;
  const _ScenePainter(this.scene, this.art, this.screen, this.selected, this.c);

  Iterable<(Json, ui.Image, Rect)> get _sprites sync* {
    for (final Json object in scene['objects']) {
      for (final Json sprite in object['sprites']) {
        final image = art[sprite['asset']];
        if (image == null) continue;
        yield (
          object,
          image,
          Rect.fromLTWH(
            (sprite['x'] as int).toDouble(),
            (sprite['y'] as int).toDouble(),
            image.width.toDouble(),
            image.height.toDouble(),
          ),
        );
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final first = Offset.zero & screen;
    final sprites = _sprites.toList();
    final world = sprites.fold(first, (r, s) => r.expandToInclude(s.$3));
    final fit = math.min(
      (size.width - 32) / world.width,
      (size.height - 32) / world.height,
    );
    if (fit <= 0) return;
    final scale = fit >= 1 ? math.min(fit.floorToDouble(), 6.0) : fit;
    canvas
      ..translate(
        ((size.width - world.width * scale) / 2).roundToDouble(),
        ((size.height - world.height * scale) / 2).roundToDouble(),
      )
      ..scale(scale)
      ..translate(-world.left, -world.top)
      ..drawRect(world, Paint()..color = Colors.black);
    final paint = Paint()..filterQuality = FilterQuality.none;
    for (final (_, image, place) in sprites) {
      canvas.drawImage(image, place.topLeft, paint);
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1 / scale
      ..color = c.muted;
    canvas.drawRect(first, line);
    line
      ..color = c.mint
      ..strokeWidth = 2 / scale;
    for (final (object, _, place) in sprites) {
      if (object['id'] == selected) canvas.drawRect(place, line);
    }
  }

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old.scene != scene ||
      old.art != art ||
      old.screen != screen ||
      old.selected != selected ||
      old.c != c;
}
