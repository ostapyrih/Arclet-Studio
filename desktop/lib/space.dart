import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'core.dart';

/// A point or a way in the world: right, up and forward.
class Vec {
  final double x, y, z;
  const Vec(this.x, this.y, this.z);
  static const zero = Vec(0, 0, 0);
  Vec operator +(Vec o) => Vec(x + o.x, y + o.y, z + o.z);
  Vec operator -(Vec o) => Vec(x - o.x, y - o.y, z - o.z);
  Vec operator *(double k) => Vec(x * k, y * k, z * k);
  double dot(Vec o) => x * o.x + y * o.y + z * o.z;
  Vec cross(Vec o) =>
      Vec(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get length => math.sqrt(dot(this));
  Vec get unit => length == 0 ? this : this * (1 / length);
  double operator [](int i) => i == 0
      ? x
      : i == 1
      ? y
      : z;
}

/// The directions of something turned: roll, then pitch, then yaw, as on the
/// console and in Core's space.py.
class Turn {
  final Vec right, up, forward;
  const Turn(this.right, this.up, this.forward);
  static const none = Turn(Vec(1, 0, 0), Vec(0, 1, 0), Vec(0, 0, 1));

  factory Turn.of(num yaw, num pitch, num roll) {
    const k = math.pi / 180;
    final sy = math.sin(yaw * k), cy = math.cos(yaw * k);
    final sp = math.sin(pitch * k), cp = math.cos(pitch * k);
    final sr = math.sin(roll * k), cr = math.cos(roll * k);
    final r = Vec(cy, 0, -sy), u = Vec(-sy * sp, cp, -cy * sp);
    return Turn(r * cr + u * sr, u * cr - r * sr, Vec(sy * cp, sp, cy * cp));
  }

  Vec apply(Vec v) => right * v.x + up * v.y + forward * v.z;
  Vec back(Vec v) => Vec(right.dot(v), up.dot(v), forward.dot(v));

  /// Whole degrees of this turn: yaw, pitch and roll.
  (int, int, int) get angles {
    final pitch = math.asin(forward.y.clamp(-1.0, 1.0));
    final double yaw, roll;
    if (forward.y.abs() > .99999) {
      yaw = math.atan2(-right.z, right.x);
      roll = 0;
    } else {
      yaw = math.atan2(forward.x, forward.z);
      final flat = Turn.of(yaw * 180 / math.pi, pitch * 180 / math.pi, 0);
      roll = math.atan2(right.dot(flat.up), right.dot(flat.right));
    }
    int round(double a) => (a * 180 / math.pi).round();
    return (round(yaw), round(pitch), round(roll));
  }
}

/// Where an object is and how it is turned.
class Place {
  final int x, y, z, yaw, pitch, roll;
  const Place(
    this.x,
    this.y,
    this.z, [
    this.yaw = 0,
    this.pitch = 0,
    this.roll = 0,
  ]);
  static const axes = ['x', 'y', 'z', 'yaw', 'pitch', 'roll'];
  static const home = Place(0, 0, 0);
  factory Place.list(List v) => Place(v[0], v[1], v[2], v[3], v[4], v[5]);
  factory Place.at(Vec p, [Turn turn = Turn.none]) {
    final (yaw, pitch, roll) = turn.angles;
    return Place(p.x.round(), p.y.round(), p.z.round(), yaw, pitch, roll);
  }
  List<int> get list => [x, y, z, yaw, pitch, roll];
  Json get json => Json.fromIterables(axes, list);
  Vec get point => Vec(x.toDouble(), y.toDouble(), z.toDouble());
  Turn get turn => Turn.of(yaw, pitch, roll);
  bool get _straight => yaw == 0 && pitch == 0 && roll == 0;

  /// [inner] is given inside this place; the result is in the world.
  Place nested(Place inner) {
    if (_straight) {
      return Place(
        x + inner.x,
        y + inner.y,
        z + inner.z,
        inner.yaw,
        inner.pitch,
        inner.roll,
      );
    }
    final a = turn, b = inner.turn;
    return Place.at(
      point + a.apply(inner.point),
      Turn(a.apply(b.right), a.apply(b.up), a.apply(b.forward)),
    );
  }

  /// The other way: [world] as a place inside this one.
  Place relative(Place world) {
    final way = world.point - point;
    if (_straight) {
      return Place(
        way.x.round(),
        way.y.round(),
        way.z.round(),
        world.yaw,
        world.pitch,
        world.roll,
      );
    }
    final a = turn, b = world.turn;
    return Place.at(
      a.back(way),
      Turn(a.back(b.right), a.back(b.up), a.back(b.forward)),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Place && '${other.list}' == '$list';
  @override
  int get hashCode => Object.hashAll(list);
}

/// A converted texture of the game.
class Texture3 {
  final int width, height;
  final bool smooth, clamp;
  final int? hole;
  final Uint16List pixels;
  Texture3(Json data)
    : width = data['width'],
      height = data['height'],
      smooth = data['smooth'],
      clamp = data['clamp'],
      hole = data['hole'],
      pixels = _halves(data['pixels']);
  int get bytes => pixels.length * 2;
}

Uint16List _halves(String text) {
  final bytes = base64Decode(text);
  return Uint16List(bytes.length ~/ 2)..setAll(0, [
    for (var i = 0; i + 1 < bytes.length; i += 2) bytes[i] | bytes[i + 1] << 8,
  ]);
}

class Paint3 {
  final int color, shading, alpha;
  final bool glow, back;
  final String? texture;
  Paint3(Json m)
    : color = m['color'],
      shading = m['shading'],
      alpha = m['alpha'],
      glow = m['glow'],
      back = m['back'],
      texture = m['texture'];
}

/// A converted model: what the console gets.
class Model3 {
  final List<Vec> points, normals;
  final Float32List u, v;
  final Uint16List faces;
  final List<Paint3> materials;
  final List<String> names;
  final Vec low, high;
  Model3._(
    this.points,
    this.normals,
    this.u,
    this.v,
    this.faces,
    this.materials,
    this.names,
    this.low,
    this.high,
  );

  factory Model3(Json data) {
    final raw = _halves(data['vertices']), count = raw.length ~/ 8;
    double signed(int at) =>
        (raw[at] < 32768 ? raw[at] : raw[at] - 65536) * 1.0;
    Vec three(int at) => Vec(signed(at), signed(at + 1), signed(at + 2));
    final List low = data['low'], high = data['high'];
    Vec of(List v) => Vec(v[0] * 1.0, v[1] * 1.0, v[2] * 1.0);
    return Model3._(
      [for (var i = 0; i < count; i++) three(i * 8)],
      [for (var i = 0; i < count; i++) three(i * 8 + 5).unit],
      Float32List.fromList([for (var i = 0; i < count; i++) signed(i * 8 + 3)]),
      Float32List.fromList([for (var i = 0; i < count; i++) signed(i * 8 + 4)]),
      _halves(data['faces']),
      [for (final Json m in data['materials']) Paint3(m)],
      [for (final m in data['materials']) m['name']],
      of(low),
      of(high),
    );
  }
  int get triangles => faces.length ~/ 4;
  int get bytes => points.length * 16 + triangles * 8 + materials.length * 20;
}

/// One model of the scene, and the object it belongs to.
class Draw3 {
  final Model3 model;
  final Place place;
  final double scale;
  final bool shadow;
  final int tag;
  const Draw3(
    this.model,
    this.place, {
    this.scale = 1,
    this.shadow = true,
    this.tag = 0,
  });
}

/// The eye of a picture. [focal] is in its pixels; [horizon] is its middle row.
class Eye {
  final Vec at;
  final Turn turn;
  final double focal, middle, horizon;
  const Eye(this.at, this.turn, this.focal, this.middle, this.horizon);

  /// The camera of the game.
  factory Eye.game(Place place, int horizon) =>
      Eye(place.point, place.turn, 96, 80, horizon.toDouble());

  Vec see(Vec world) => turn.back(world - at);

  /// The pixel of a point of the world, or null behind the eye.
  ui.Offset? project(Vec world) {
    final p = see(world);
    return p.z < 1
        ? null
        : ui.Offset(middle + focal * p.x / p.z, horizon - focal * p.y / p.z);
  }

  /// The way from the eye through a pixel.
  Vec ray(ui.Offset pixel) => turn
      .apply(Vec((pixel.dx - middle) / focal, (horizon - pixel.dy) / focal, 1))
      .unit;
}

/// The light and shadow of a scene, as Light3D sets them.
class Sun {
  final Vec toward;
  final int intensity, ambient, strength, floor;
  final String shadow;
  Sun(Json? light)
    : toward = _toward(light?['yaw'] ?? -30, light?['pitch'] ?? 45),
      intensity = light?['intensity'] ?? 192,
      ambient = light?['ambient'] ?? 64,
      shadow = light?['shadow'] ?? 'none',
      strength = light?['strength'] ?? 112,
      floor = light?['floor'] ?? 0;
  static Vec _toward(int yaw, int pitch) {
    final a = yaw * math.pi / 180, b = pitch * math.pi / 180;
    return Vec(
      math.sin(a) * math.cos(b),
      math.sin(b),
      -math.cos(a) * math.cos(b),
    );
  }
}

class _Corner {
  final Vec p; // seen from the eye
  final double u, v, light;
  const _Corner(this.p, this.u, this.v, this.light);
}

/// Draws models the way the console's software driver does: the same light,
/// textures, shadows and colours. Everything here is in pixels of the picture.
class Picture3 {
  final int width, height;
  final Uint16List color;

  /// One over the depth of a pixel, 0 where nothing is.
  final Float32List near;
  final Int32List tags;
  Picture3(this.width, this.height)
    : color = Uint16List(width * height),
      near = Float32List(width * height),
      tags = Int32List(width * height);
  static const _near = 8.0, _far = 4096.0;

  void draw(
    List<Draw3> draws,
    Map<String, Texture3> textures,
    Eye eye,
    Sun sun, {
    int clear = 0,
    Vec? focus,
  }) {
    color.fillRange(0, color.length, clear);
    near.fillRange(0, near.length, 0);
    tags.fillRange(0, tags.length, 0);
    final glass = <(double, void Function())>[];
    for (final one in draws) {
      final model = one.model, turn = one.place.turn, at = one.place.point;
      final world = [
        for (final p in model.points) at + turn.apply(p * one.scale),
      ];
      final seen = [for (final p in world) eye.see(p)];
      for (var i = 0; i < model.faces.length; i += 4) {
        final f = model.faces, a = f[i], b = f[i + 1], c = f[i + 2];
        final paint = model.materials[f[i + 3]];
        if (paint.alpha == 0) continue;
        final flat = (world[b] - world[a]).cross(world[c] - world[a]).unit;
        // The engine takes the normal towards the outside of the face.
        double light(int corner) {
          if (paint.shading == 0 || paint.glow) return -1;
          final own = model.normals[corner];
          return _lit(
            paint.shading > 1 && own.length > 0 ? turn.apply(own) : flat,
            sun,
          );
        }

        final corners = [
          for (final k in [a, b, c])
            _Corner(seen[k], model.u[k], model.v[k], light(k)),
        ];
        final texture = textures[paint.texture];
        void put(bool write) =>
            _face(corners, paint, texture, eye, sun, one.tag, write);
        if (paint.alpha < 255 || paint.glow) {
          glass.add((seen[a].z + seen[b].z + seen[c].z, () => put(false)));
        } else {
          put(true);
        }
      }
    }
    if (sun.strength > 0 && sun.shadow == 'map') {
      _shadowMap(draws, textures, eye, sun, focus ?? Vec.zero);
    } else if (sun.strength > 0 && sun.shadow == 'floor' && sun.toward.y > 0) {
      _shadowFloor(draws, eye, sun);
    }
    glass.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, put) in glass) {
      put();
    }
  }

  /// The light of a face, 0 to 255: the console squares the cosine.
  static double _lit(Vec normal, Sun sun) {
    final cosine = math.max(0.0, normal.dot(sun.toward));
    return cosine * cosine * sun.intensity;
  }

  static int _shade(int color, double light, int ambient) {
    final k = math.min(255, light + ambient) / 255;
    return ((color >> 11) * k).round() << 11 |
        ((color >> 5 & 63) * k).round() << 5 |
        ((color & 31) * k).round();
  }

  static int _mix(int a, int b, int alpha) {
    int part(int shift, int mask) {
      final x = a >> shift & mask, y = b >> shift & mask;
      return (x + (y - x) * alpha ~/ 255) << shift;
    }

    return part(11, 31) | part(5, 63) | part(0, 31);
  }

  static int _add(int a, int b, int alpha) {
    int part(int shift, int mask) =>
        math.min(
          mask,
          (a >> shift & mask) + (b >> shift & mask) * alpha ~/ 255,
        ) <<
        shift;
    return part(11, 31) | part(5, 63) | part(0, 31);
  }

  static List<_Corner> _clip(List<_Corner> corners) {
    if (corners.every((c) => c.p.z >= _near)) return corners;
    final out = <_Corner>[];
    for (var i = 0; i < corners.length; i++) {
      final a = corners[i], b = corners[(i + 1) % corners.length];
      if (a.p.z >= _near) out.add(a);
      if ((a.p.z >= _near) != (b.p.z >= _near)) {
        final t = (_near - a.p.z) / (b.p.z - a.p.z);
        out.add(
          _Corner(
            a.p + (b.p - a.p) * t,
            a.u + (b.u - a.u) * t,
            a.v + (b.v - a.v) * t,
            a.light + (b.light - a.light) * t,
          ),
        );
      }
    }
    return out;
  }

  /// Calls [pixel] for every pixel of a face with its weights of the corners
  /// and one over its depth.
  void _fill(
    List<Vec> poly,
    Eye eye,
    void Function(int at, int i, double b, double c, double w) pixel, {
    int cull = 0,
  }) {
    final x = Float64List(poly.length), y = Float64List(poly.length);
    final w = Float64List(poly.length);
    for (var i = 0; i < poly.length; i++) {
      w[i] = 1 / poly[i].z;
      x[i] = eye.middle + eye.focal * poly[i].x * w[i];
      y[i] = eye.horizon - eye.focal * poly[i].y * w[i];
    }
    for (var i = 1; i + 1 < poly.length; i++) {
      final area =
          (x[i] - x[0]) * (y[i + 1] - y[0]) - (y[i] - y[0]) * (x[i + 1] - x[0]);
      if (area == 0 || cull != 0 && (area > 0) == (cull < 0)) continue;
      final top = math.max(0, math.min(y[0], math.min(y[i], y[i + 1])).floor());
      final bottom = math.min(
        height - 1,
        math.max(y[0], math.max(y[i], y[i + 1])).ceil(),
      );
      final left = math.max(
        0,
        math.min(x[0], math.min(x[i], x[i + 1])).floor(),
      );
      final right = math.min(
        width - 1,
        math.max(x[0], math.max(x[i], x[i + 1])).ceil(),
      );
      final inverse = 1 / area;
      final stepB = (y[i + 1] - y[0]) * inverse;
      final stepC = -(y[i] - y[0]) * inverse;
      for (var row = top; row <= bottom; row++) {
        final dy = row + .5 - y[0], dx = left + .5 - x[0];
        var b = (dx * (y[i + 1] - y[0]) - dy * (x[i + 1] - x[0])) * inverse;
        var c = (dy * (x[i] - x[0]) - dx * (y[i] - y[0])) * inverse;
        var at = row * width + left;
        for (var column = left; column <= right; column++) {
          if (b >= 0 && c >= 0 && b + c <= 1) {
            final depth = w[0] + (w[i] - w[0]) * b + (w[i + 1] - w[0]) * c;
            if (depth > 1 / _far) pixel(at, i, b, c, depth);
          }
          b += stepB;
          c += stepC;
          at++;
        }
      }
    }
  }

  void _face(
    List<_Corner> corners,
    Paint3 paint,
    Texture3? texture,
    Eye eye,
    Sun sun,
    int tag,
    bool write,
  ) {
    final poly = _clip(corners);
    if (poly.length < 3) return;
    final base = paint.color, lit = poly.first.light >= 0;
    final flat = !lit || paint.shading == 1;
    final plain = lit && flat && texture == null
        ? _shade(base, poly.first.light, sun.ambient)
        : base;
    _fill([for (final c in poly) c.p], eye, cull: paint.back ? 0 : 1, (
      at,
      i,
      b,
      c,
      w,
    ) {
      if (w <= near[at]) return;
      final a = 1 - b - c;
      var out = plain;
      if (texture != null || !flat) {
        final p = poly[0], q = poly[i], r = poly[i + 1];
        final wp = a / p.p.z / w, wq = b / q.p.z / w, wr = c / r.p.z / w;
        if (texture != null) {
          final found = _texel(
            texture,
            p.u * wp + q.u * wq + r.u * wr,
            p.v * wp + q.v * wq + r.v * wr,
          );
          if (found < 0) return;
          out = base == 0xffff ? found : _multiply(found, base);
        }
        if (lit) {
          out = _shade(
            out,
            flat ? p.light : p.light * wp + q.light * wq + r.light * wr,
            sun.ambient,
          );
        }
      }
      if (write) {
        near[at] = w;
        color[at] = out;
      } else {
        color[at] = paint.glow
            ? _add(color[at], out, paint.alpha)
            : _mix(color[at], out, paint.alpha);
      }
      tags[at] = tag;
    });
  }

  static int _multiply(int a, int b) =>
      ((a >> 11) * (b >> 11) / 31).round() << 11 |
      ((a >> 5 & 63) * (b >> 5 & 63) / 63).round() << 5 |
      ((a & 31) * (b & 31) / 31).round();

  /// The colour of a texture where 1024 is one repeat, or -1 for a hole.
  static int _texel(Texture3 t, double u, double v) {
    int at(int x, int y) {
      if (t.clamp) {
        x = x.clamp(0, t.width - 1);
        y = y.clamp(0, t.height - 1);
      } else {
        x %= t.width;
        y %= t.height;
      }
      return t.pixels[y * t.width + x];
    }

    final x = u * t.width / 1024, y = v * t.height / 1024;
    if (!t.smooth) {
      final found = at(x.floor(), y.floor());
      return found == t.hole ? -1 : found;
    }
    final left = (x - .5).floor(), top = (y - .5).floor();
    final across = ((x - .5 - left) * 255).round();
    return _mix(
      _mix(at(left, top), at(left + 1, top), across),
      _mix(at(left, top + 1), at(left + 1, top + 1), across),
      ((y - .5 - top) * 255).round(),
    );
  }

  void _darken(int at, int loss) => color[at] = _mix(color[at], 0, loss);

  /// Shadows of the opaque models around [focus], in cells of four units.
  void _shadowMap(
    List<Draw3> draws,
    Map<String, Texture3> textures,
    Eye eye,
    Sun sun,
    Vec focus,
  ) {
    const cells = 64, half = 128.0, bias = 2.0;
    final axis = sun.toward * -1;
    final x = (axis.y.abs() > .9 ? const Vec(1, 0, 0) : const Vec(0, 1, 0))
        .cross(axis)
        .unit;
    final y = axis.cross(x);
    final map = Float32List(cells * cells)
      ..fillRange(0, cells * cells, double.infinity);
    Vec into(Vec world) {
      final p = world - focus;
      const k = cells / 2 / half;
      return Vec(
        cells / 2 + x.dot(p) * k,
        cells / 2 + y.dot(p) * k,
        axis.dot(p),
      );
    }

    for (final one in draws.where((d) => d.shadow)) {
      final turn = one.place.turn, at = one.place.point, m = one.model;
      final points = [
        for (final p in m.points) into(at + turn.apply(p * one.scale)),
      ];
      for (var i = 0; i < m.faces.length; i += 4) {
        final paint = m.materials[m.faces[i + 3]];
        if (paint.alpha < 255 ||
            paint.glow ||
            textures[paint.texture]?.hole != null) {
          continue;
        }
        final a = points[m.faces[i]], b = points[m.faces[i + 1]];
        final c = points[m.faces[i + 2]];
        final area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
        if (area == 0) continue;
        final top = math.max(0, math.min(a.y, math.min(b.y, c.y)).floor());
        final end = math.min(
          cells - 1,
          math.max(a.y, math.max(b.y, c.y)).ceil(),
        );
        final left = math.max(0, math.min(a.x, math.min(b.x, c.x)).floor());
        final right = math.min(
          cells - 1,
          math.max(a.x, math.max(b.x, c.x)).ceil(),
        );
        for (var row = top; row <= end; row++) {
          for (var column = left; column <= right; column++) {
            final dx = column + .5 - a.x, dy = row + .5 - a.y;
            final s = (dx * (c.y - a.y) - dy * (c.x - a.x)) / area;
            final t = (dy * (b.x - a.x) - dx * (b.y - a.y)) / area;
            if (s < 0 || t < 0 || s + t > 1) continue;
            final depth = a.z + (b.z - a.z) * s + (c.z - a.z) * t;
            final cell = row * cells + column;
            if (depth < map[cell]) map[cell] = depth;
          }
        }
      }
    }
    for (var at = 0; at < near.length; at++) {
      if (near[at] == 0) continue;
      final z = 1 / near[at];
      final p = into(
        eye.at +
            eye.turn.apply(
              Vec(
                (at % width + .5 - eye.middle) / eye.focal * z,
                (eye.horizon - at ~/ width - .5) / eye.focal * z,
                z,
              ),
            ),
      );
      if (p.x < 0 || p.y < 0 || p.x >= cells || p.y >= cells) continue;
      if (p.z.abs() > half) continue;
      if (map[p.y.floor() * cells + p.x.floor()] < p.z - bias) {
        _darken(at, sun.strength);
      }
    }
  }

  /// The shapes of the models laid on the floor.
  void _shadowFloor(List<Draw3> draws, Eye eye, Sun sun) {
    final done = Uint8List(near.length);
    for (final one in draws.where((d) => d.shadow)) {
      final turn = one.place.turn, at = one.place.point, m = one.model;
      final points = [
        for (final p in m.points)
          _Corner(eye.see(_laid(at + turn.apply(p * one.scale), sun)), 0, 0, 0),
      ];
      for (var i = 0; i < m.faces.length; i += 4) {
        final poly = _clip([
          for (var k = 0; k < 3; k++) points[m.faces[i + k]],
        ]);
        if (poly.length < 3) continue;
        _fill([for (final c in poly) c.p], eye, (at, i, b, c, w) {
          if (done[at] == 1 || near[at] == 0 || w * 1.02 < near[at]) return;
          done[at] = 1;
          _darken(at, sun.strength);
        });
      }
    }
  }

  static Vec _laid(Vec p, Sun sun) {
    final over = math.max(0.0, p.y - sun.floor);
    final moved = p - sun.toward * (over / sun.toward.y);
    return Vec(moved.x, sun.floor.toDouble(), moved.z);
  }

  /// The object at a pixel, 0 for none.
  int tag(ui.Offset at) {
    final x = at.dx.floor(), y = at.dy.floor();
    return x < 0 || y < 0 || x >= width || y >= height
        ? 0
        : tags[y * width + x];
  }

  /// RGBA of the picture in the colours the game has. What shows nothing is
  /// [back], or transparent.
  Uint32List paint(Colours colours, [int? back]) {
    final out = Uint32List(color.length);
    for (var i = 0; i < out.length; i++) {
      out[i] = near[i] == 0 && tags[i] == 0 ? back ?? 0 : colours[color[i]];
    }
    return out;
  }

  /// A line of the world over the painted picture, hidden by what is nearer.
  void line(Uint32List into, Eye eye, Vec from, Vec to, int rgb, double alpha) {
    var a = eye.see(from), b = eye.see(to);
    if (a.z < _near && b.z < _near) return;
    if (a.z < _near) a = a + (b - a) * ((_near - a.z) / (b.z - a.z));
    if (b.z < _near) b = b + (a - b) * ((_near - b.z) / (a.z - b.z));
    double column(Vec p) => eye.middle + eye.focal * p.x / p.z;
    double row(Vec p) => eye.horizon - eye.focal * p.y / p.z;
    var x0 = column(a), y0 = row(a), w0 = 1 / a.z;
    var x1 = column(b), y1 = row(b), w1 = 1 / b.z;
    // Only the part inside the picture: a line can be thousands of pixels long.
    var start = 0.0, end = 1.0;
    for (final (p, d, size) in [
      (x0, x1 - x0, width - 1.0),
      (y0, y1 - y0, height - 1.0),
    ]) {
      if (d == 0) {
        if (p < 0 || p > size) return;
        continue;
      }
      final s = -p / d, t = (size - p) / d;
      start = math.max(start, math.min(s, t));
      end = math.min(end, math.max(s, t));
    }
    if (start >= end) return;
    final dx = x1 - x0, dy = y1 - y0, dw = w1 - w0;
    x1 = x0 + dx * end;
    y1 = y0 + dy * end;
    w1 = w0 + dw * end;
    x0 += dx * start;
    y0 += dy * start;
    w0 += dw * start;
    final steps = math.max((x1 - x0).abs(), (y1 - y0).abs()).ceil();
    for (var i = 0; i <= steps; i++) {
      final t = steps == 0 ? 0.0 : i / steps;
      final x = (x0 + (x1 - x0) * t).round(), y = (y0 + (y1 - y0) * t).round();
      if (x < 0 || y < 0 || x >= width || y >= height) continue;
      final at = y * width + x;
      if ((w0 + (w1 - w0) * t) * 1.004 < near[at]) continue;
      into[at] = blend(into[at], rgb, alpha);
    }
  }

  /// The border of the chosen objects.
  void outline(Uint32List into, Set<int> chosen, int rgb) {
    bool on(int at) => chosen.contains(tags[at]);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final at = y * width + x;
        if (!on(at)) continue;
        if (x == 0 ||
            y == 0 ||
            x == width - 1 ||
            y == height - 1 ||
            !on(at - 1) ||
            !on(at + 1) ||
            !on(at - width) ||
            !on(at + width)) {
          into[at] = blend(0, rgb, 1);
        }
      }
    }
  }

  /// A pixel of [Uint32List] in the byte order R, G, B, A.
  static int blend(int under, int rgb, double alpha) {
    int part(int below, int above) =>
        (below + (above - below) * alpha).round() & 255;
    return part(under & 255, rgb >> 16 & 255) |
        part(under >> 8 & 255, rgb >> 8 & 255) << 8 |
        part(under >> 16 & 255, rgb & 255) << 16 |
        0xff000000;
  }

  Future<ui.Image> image(Uint32List pixels) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels.buffer.asUint8List(),
      width,
      height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }
}

/// The nearest colour the console can show for each RGB565 value.
class Colours {
  final List<int> palette;
  final _known = Uint32List(65536);
  Colours(this.palette);

  static int rgba(int c) =>
      (c >> 11) * 255 ~/ 31 |
      ((c >> 5 & 63) * 255 ~/ 63) << 8 |
      ((c & 31) * 255 ~/ 31) << 16 |
      0xff000000;

  int operator [](int color) {
    if (_known[color] != 0) return _known[color];
    var best = color, distance = 1 << 30;
    // The last colour stands for what is transparent.
    for (final (i, c) in palette.indexed) {
      if (i == 255) break;
      final r = ((c >> 11) - (color >> 11)) * 2;
      final g = (c >> 5 & 63) - (color >> 5 & 63);
      final b = ((c & 31) - (color & 31)) * 2;
      final way = r * r + g * g + b * b;
      if (way < distance) {
        distance = way;
        best = c;
      }
    }
    return _known[color] = rgba(best);
  }
}

/// A small picture of one model, seen a little from above.
Future<ui.Image> portrait(
  Model3 model,
  Map<String, Texture3> textures,
  Colours colours,
  int size, {
  double yaw = 30,
  double pitch = -25,
  double zoom = 1,
}) {
  final middle = (model.low + model.high) * .5;
  final reach = math.max(1.0, (model.high - model.low).length / 2);
  final turn = Turn.of(yaw, pitch, 0);
  // Far enough that a model of any size is in front of the near plane.
  final scale = 64 / reach, away = 64 * 2.4 / zoom;
  final picture = Picture3(size, size)
    ..draw(
      [Draw3(model, Place.home, scale: scale)],
      textures,
      Eye(
        middle * scale - turn.forward * away,
        turn,
        size * 1.05,
        size / 2,
        size / 2,
      ),
      Sun(null),
    );
  return picture.image(picture.paint(colours));
}
