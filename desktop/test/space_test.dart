import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/space.dart';
import 'package:flutter_test/flutter_test.dart';

String halves(List<int> values) {
  final raw = ByteData(values.length * 2);
  for (final (i, v) in values.indexed) {
    raw.setInt16(i * 2, v, Endian.little);
  }
  return base64Encode(raw.buffer.asUint8List());
}

/// A square of 20 units that looks at the camera, in one colour.
Model3 square(
  int color, {
  int shading = 0,
  int alpha = 255,
  bool back = false,
}) => Model3({
  'vertices': halves([
    for (final (x, y, u, v) in const [
      (-10, -10, 0, 1024),
      (-10, 10, 0, 0),
      (10, 10, 1024, 0),
      (10, -10, 1024, 1024),
    ]) ...[x, y, 0, u, v, 0, 0, 0],
  ]),
  'faces': halves([0, 1, 2, 0, 0, 2, 3, 0]),
  'materials': [
    {
      'name': 'M',
      'color': color,
      'shading': shading,
      'alpha': alpha,
      'glow': false,
      'back': back,
      'texture': null,
    },
  ],
  'low': [-10, -10, 0],
  'high': [10, 10, 0],
});

void main() {
  test('places in places turn as in Core', () {
    const outer = Place(10, 20, 30, 90, 0, 0), inner = Place(0, 0, 5, 0, 30, 0);
    final world = outer.nested(inner);
    expect(world, const Place(15, 20, 30, 90, 30, 0));
    expect(outer.relative(world), inner);
    for (final p in const [
      Place(1, 2, 3, 40, -20, 70),
      Place(1, 2, 3, -170, 80, -5),
    ]) {
      final (yaw, pitch, roll) = p.turn.angles;
      expect([yaw, pitch, roll], [p.yaw, p.pitch, p.roll]);
    }
  });

  test('a picture has the nearest model, its number and its light', () {
    final picture = Picture3(160, 120);
    final eye = Eye.game(const Place(0, 0, -96), 60);
    final sun = Sun({
      'yaw': 0,
      'pitch': 0,
      'intensity': 255,
      'ambient': 0,
      'shadow': 'none',
    });
    picture.draw(
      [
        Draw3(square(0xf800), const Place(0, 0, 40), tag: 1, scale: 4),
        Draw3(square(0x07e0), Place.home, tag: 2),
      ],
      const {},
      eye,
      sun,
      clear: 0x1234,
    );
    int at(int x, int y) => picture.color[y * 160 + x];
    expect((at(80, 60), picture.tag(const Offset(80, 60))), (0x07e0, 2));
    // Ten units to the right are ten pixels at this distance.
    expect((at(88, 60), at(92, 60)), (0x07e0, 0xf800));
    expect((at(2, 2), picture.tag(const Offset(2, 2))), (0x1234, 0));

    // From behind it is not there, unless the material has two sides.
    void behind(bool back) => picture.draw(
      [Draw3(square(0xffff, back: back), const Place(0, 0, 0, 180), tag: 1)],
      const {},
      eye,
      sun,
    );
    behind(false);
    expect(at(80, 60), 0);
    behind(true);
    expect(at(80, 60), 0xffff);

    // A face turned away from the light by 60 degrees has a quarter of it.
    picture.draw(
      [Draw3(square(0xffff, shading: 1), const Place(0, 0, 0, 60), tag: 1)],
      const {},
      eye,
      sun,
    );
    expect((at(80, 60) >> 11) / 31, closeTo(.25, .04));
  });

  test('half of a translucent colour, and a shadow on the floor', () {
    final picture = Picture3(160, 120);
    final eye = Eye.game(const Place(0, 0, -96), 60);
    picture.draw(
      [
        Draw3(square(0xf800, alpha: 128), Place.home, tag: 2),
        Draw3(square(0xffff), const Place(0, 0, 10), tag: 1, scale: 3),
      ],
      const {},
      eye,
      Sun(null),
    );
    final mixed = picture.color[60 * 160 + 80];
    expect(mixed >> 11, 31);
    expect(mixed & 31, closeTo(15, 1));

    // From above: a small plate over a large one, with the light from behind.
    final above = Eye.game(const Place(0, 200, 0, 0, -90), 60);
    Json light(String shadow) => {
      'yaw': 0,
      'pitch': 45,
      'shadow': shadow,
      'strength': 255,
      'floor': 0,
    };
    for (final kind in ['none', 'floor', 'map']) {
      picture.draw(
        [
          Draw3(
            square(0xffff),
            const Place(0, 0, 0, 0, -90),
            scale: 5,
            shadow: false,
            tag: 1,
          ),
          Draw3(
            square(0x07e0, back: true),
            const Place(0, 40, 0, 0, -90),
            tag: 2,
          ),
        ],
        const {},
        above,
        Sun(light(kind)),
        focus: Vec.zero,
      );
      expect(picture.tag(const Offset(80, 60)), 2, reason: kind);
      expect(picture.tag(const Offset(98, 60)), 1, reason: kind);
      // Forty units above the floor, so its shadow is forty units further.
      final dark = picture.color[41 * 160 + 80] == 0;
      expect(dark, kind != 'none', reason: kind);
      expect(picture.color[75 * 160 + 80], isNot(0), reason: kind);
    }
  });

  test('a pixel looks back at the point it shows', () {
    final eye = Eye.game(const Place(5, 60, -120, 20, -25, 0), 50);
    const point = Vec(12, 4, 30);
    final spot = eye.project(point)!, way = eye.ray(spot);
    final far = (point - eye.at).length;
    expect((eye.at + way * far - point).length, lessThan(1e-6));
    expect(eye.project(eye.at - eye.turn.forward * 5), isNull);
    expect(math.max(way.length, 1), closeTo(1, 1e-9));
  });

  test('colours are the nearest ones of the palette', () {
    final colours = Colours([0, 0xf800, 0x001f, 0xffff]);
    expect(colours[0xe104], 0xff0000ff);
    expect(colours[0xffff], 0xffffffff);
  });
}
