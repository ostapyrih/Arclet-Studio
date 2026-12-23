import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import 'core.dart';
import 'space.dart';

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

const _bayer = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];

/// Whether a Mono screen lights this pixel, as the engine decides it: five
/// levels of brightness drawn with an ordered pattern.
bool monoPixel(int color, int x, int y) {
  final r = (color >> 11) << 3, g = (color >> 5 & 63) << 2;
  final b = (color & 31) << 3;
  final light = (77 * r + 150 * g + 29 * b) >> 8;
  return (light * 4 + 127) ~/ 255 * 4 > _bayer[(y & 3) * 4 + (x & 3)];
}

/// Equal pictures side by side, one transparent pixel apart: the frames of a
/// sprite or the letters of a font.
class Sheet {
  final ui.Image image;
  final int columns, width, height, count;
  const Sheet(this.image, this.columns, this.width, this.height, this.count);

  Rect cell(int i) => Rect.fromLTWH(
    (i % columns * (width + 1)).toDouble(),
    (i ~/ columns * (height + 1)).toDouble(),
    width.toDouble(),
    height.toDouble(),
  );

  /// [pixel] gives the RGB565 colour of a pixel, or -1 where there is none.
  static Future<Sheet> make(
    int width,
    int height,
    int count,
    bool mono,
    int Function(int cell, int x, int y) pixel,
  ) {
    final columns = math.max(
      1,
      math.min(count, math.max(8, 160 ~/ (width + 1))),
    );
    final w = columns * (width + 1) - 1;
    final h = (count / columns).ceil() * (height + 1) - 1;
    final pixels = Uint8List(w * h * 4);
    for (var i = 0; i < count; i++) {
      final left = i % columns * (width + 1), top = i ~/ columns * (height + 1);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          var c = pixel(i, x, y);
          if (c < 0) continue;
          if (mono) c = monoPixel(c, x, y) ? 0xffff : 0;
          final at = ((top + y) * w + left + x) * 4;
          pixels[at] = (c >> 11) * 255 ~/ 31;
          pixels[at + 1] = (c >> 5 & 63) * 255 ~/ 63;
          pixels[at + 2] = (c & 31) * 255 ~/ 31;
          pixels[at + 3] = 255;
        }
      }
    }
    final done = Completer<Sheet>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      (image) => done.complete(Sheet(image, columns, width, height, count)),
    );
    return done.future;
  }

  /// Every frame of a converted SDK sprite.
  static Future<Sheet> sprite(Json variant, List? palette, bool mono) {
    final colors = palette == null ? defaultPalette : List<int>.from(palette);
    final int w = variant['width'], h = variant['height'];
    final wide = variant['bpp'] == 8, stride = wide ? w : (w + 1) ~/ 2;
    final data = base64Decode(variant['data']);
    return make(w, h, variant['frames'], mono, (frame, x, y) {
      final byte = data[(frame * h + y) * stride + (wide ? x : x ~/ 2)];
      final index = wide ? byte : (x.isEven ? byte >> 4 : byte & 15);
      return index == variant['transparent'] || index >= colors.length
          ? -1
          : colors[index];
    });
  }

  /// A texture of a model as the game has it.
  static Future<Sheet> texture(Texture3 t) =>
      make(t.width, t.height, 1, false, (_, x, y) {
        final color = t.pixels[y * t.width + x];
        return color == t.hole ? -1 : color;
      });

  /// The letters of a converted SDK font, in the order of their codes.
  static Future<Sheet> font(Json font, int color) {
    final int w = font['width'], h = font['height'];
    final bits = base64Decode(font['bits']), stride = (w + 7) ~/ 8;
    final count = math.min((font['codes'] as List).length, 2048);
    return make(
      w,
      h,
      count,
      false,
      (i, x, y) => bits[(i * h + y) * stride + x ~/ 8] >> (7 - x % 8) & 1 == 1
          ? color
          : -1,
    );
  }
}

/// The font of the engine, as texts of a scene show it.
class Letters {
  final Sheet sheet;
  final int spacing;
  final Map<int, int> places;
  const Letters(this.sheet, this.spacing, this.places);

  static Future<Letters> of(Json font) async => Letters(
    await Sheet.font(font, 0xffff),
    font['spacing'],
    {for (final (i, code) in (font['codes'] as List).indexed) code as int: i},
  );

  double width(String text) =>
      text.runes.length * (sheet.width + spacing) - spacing.toDouble();

  /// Draws [text] in game pixels.
  void paint(Canvas canvas, String text, Offset at, Color color) {
    final paint = Paint()
      ..filterQuality = FilterQuality.none
      ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn);
    var x = at.dx;
    for (final code in text.runes) {
      if (places[code] ?? places[0x3f] case final int place) {
        canvas.drawImageRect(
          sheet.image,
          sheet.cell(place),
          Rect.fromLTWH(
            x,
            at.dy,
            sheet.width.toDouble(),
            sheet.height.toDouble(),
          ),
          paint,
        );
      }
      x += sheet.width + spacing;
    }
  }
}

/// RGB565 as a colour of the window.
Color shade(int pixel) => Color.fromARGB(
  255,
  (pixel >> 11) * 255 ~/ 31,
  (pixel >> 5 & 63) * 255 ~/ 63,
  (pixel & 31) * 255 ~/ 31,
);

/// The scale that fits, in whole pixels when the picture is small enough.
double fitScale(Size box, Size picture, [double most = 8]) {
  final fit = math.min(box.width / picture.width, box.height / picture.height);
  return fit >= 1 ? math.min(fit.floorToDouble(), most) : math.max(fit, 0.01);
}

/// Every cell of a sheet on the black of a screen.
class SheetView extends StatelessWidget {
  final Sheet sheet;
  final Color back;
  const SheetView(this.sheet, {super.key, this.back = Colors.black});
  @override
  Widget build(BuildContext context) => ClipRect(
    child: CustomPaint(
      painter: _SheetPainter(sheet, back),
      size: Size.infinite,
    ),
  );
}

class _SheetPainter extends CustomPainter {
  final Sheet sheet;
  final Color back;
  const _SheetPainter(this.sheet, this.back);
  @override
  void paint(Canvas canvas, Size size) {
    final image = sheet.image;
    canvas.scale(
      fitScale(size, Size(image.width.toDouble(), image.height.toDouble())),
    );
    final fill = Paint()..color = back;
    for (var i = 0; i < sheet.count; i++) {
      canvas.drawRect(sheet.cell(i), fill);
    }
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  @override
  bool shouldRepaint(_SheetPainter old) =>
      old.sheet != sheet || old.back != back;
}

/// A tile map as the game draws it from the top left corner.
class MapView extends StatelessWidget {
  final Sheet tiles;
  final Json map;
  const MapView(this.tiles, this.map, {super.key});
  @override
  Widget build(BuildContext context) => ClipRect(
    child: CustomPaint(painter: _MapPainter(tiles, map), size: Size.infinite),
  );
}

class _MapPainter extends CustomPainter {
  final Sheet tiles;
  final Json map;
  final Uint8List cells;
  _MapPainter(this.tiles, this.map) : cells = base64Decode(map['cells']);
  @override
  void paint(Canvas canvas, Size size) {
    final int columns = map['columns'], rows = map['rows'];
    final w = tiles.width.toDouble(), h = tiles.height.toDouble();
    final world = Size(columns * w, rows * h);
    canvas
      ..scale(fitScale(size, world))
      ..drawRect(Offset.zero & world, Paint()..color = Colors.black);
    final paint = Paint()..filterQuality = FilterQuality.none;
    for (var i = 0; i < cells.length; i++) {
      if (cells[i] >= tiles.count) continue;
      canvas.drawImageRect(
        tiles.image,
        tiles.cell(cells[i]),
        Rect.fromLTWH(i % columns * w, i ~/ columns * h, w, h),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.tiles != tiles || old.map != map;
}

/// The loudness of a sound over its length.
class WaveView extends StatelessWidget {
  final List peaks;
  final Color color;
  const WaveView(this.peaks, this.color, {super.key});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _WavePainter(peaks, color), size: Size.infinite);
}

class _WavePainter extends CustomPainter {
  final List peaks;
  final Color color;
  const _WavePainter(this.peaks, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final step = size.width / peaks.length, middle = size.height / 2;
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.max(1, step * .8);
    for (var i = 0; i < peaks.length; i++) {
      final x = (i + .5) * step;
      final reach = math.max(.5, (peaks[i] as num) / 128 * middle);
      canvas.drawLine(
        Offset(x, middle - reach),
        Offset(x, middle + reach),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.peaks != peaks || old.color != color;
}
