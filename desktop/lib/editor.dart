import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';

import 'core.dart';
import 'sheet.dart';
import 'space.dart';
import 'studio.dart';

enum Brush { draw, area, erase }

/// The open scene, its unsaved changes and what is selected in it. Core owns
/// the documents and the history; this keeps the last state it reported.
class SceneEditor extends ChangeNotifier {
  final Studio studio;
  Json files = const {};
  List<String> dirty = const [];
  int undos = 0, redos = 0;

  /// The scene or prefab on the canvas and the object selected in it.
  String? id, object;

  /// More selected objects next to [object].
  Set<String> also = const {};

  /// Objects taken with Copy: the scene or prefab they are in, and their IDs.
  (String, List<String>)? taken;
  Json? layout;

  /// What a draft may have for a while, but a game cannot start with:
  /// {file, object, component, reason}.
  List<Json> problems = const [];

  /// The document that was already shown with its first camera.
  String? _looked;

  /// Every graphic of the game with all its frames, by asset ID.
  Map<String, Sheet> art = const {};

  /// The models and textures of a game in 3D.
  Map<String, Model3> models = const {};
  Map<String, Texture3> textures = const {};

  /// What the 3D camera of the scene sees at the start, as the console draws
  /// it: transparent where there is nothing.
  ui.Image? shot;
  int _shots = 0;

  /// The game's colours, by their numbers.
  List<int> palette = defaultPalette;
  Colours colours = Colours(defaultPalette);

  /// What components and script fields hold, as Core describes them.
  Json catalog = const {};
  Letters? letters;

  /// The brush of the open tile layer: null to move objects as usual.
  Brush? brush;
  int tile = 0;
  String? error;

  /// Files changed outside while there were edits here: one side has to go.
  bool conflict = false;
  Object? _artFor;
  bool _closed = false;
  Future<void> _queue = Future.value();
  SceneEditor(this.studio);

  Map<String, dynamic> get bindings => files['studio.json']?['assets'] ?? {};
  Map<String, dynamic> get scripts =>
      files['studio.json']?['runtime']?['scripts'] ?? {};

  /// The numbers all scenes share: name to {start, save}.
  Json get values => files['studio.json']?['runtime']?['values'] ?? const {};

  /// Every tag that a Box of the game has or waits for.
  Set<String> get tags => {
    for (final doc in [...scenes, ...prefabs])
      for (final Json o in doc['objects'])
        if (component(o, 'Box') ?? component(o, 'Box3D') case final Json box)
          for (final key in ['tag', 'touches'])
            if ('${box[key] ?? ''}'.isNotEmpty) box[key],
  };
  String? get start => files['studio.json']?['start'];

  /// Assets of the given types: ID to name.
  Map<String, String> bound(List<dynamic> types) {
    final kinds = {
      for (final Json e in files['assets.json'] ?? const [])
        e['name']: e['type'],
    };
    return {
      for (final e in bindings.entries)
        if (types.contains(kinds[e.value])) e.key: e.value,
    };
  }

  /// The colour of a shape or background on the display that is shown.
  int tint(Json? of) =>
      of?[studio.prefs.display == 'mono' ? 'mono' : 'color'] ?? 0;

  /// The type of the asset with this name.
  String? typeOf(String? name) => [
    for (final Json e in files['assets.json'] ?? const [])
      if (e['name'] == name) e['type'] as String,
  ].firstOrNull;

  static const graphic = ['sprite', 'image'];

  List<Json> _docs(String kind) => [
    for (final e in files.entries)
      if (e.key.endsWith('.$kind.json')) e.value as Json,
  ];
  List<Json> get scenes => _docs('scene');
  List<Json> get prefabs => _docs('prefab');
  bool get isScene => scenes.any((doc) => doc['id'] == id);

  Json? get doc =>
      [...scenes, ...prefabs].where((doc) => doc['id'] == id).firstOrNull;
  List<Json> get objects => List<Json>.from(doc?['objects'] ?? const []);
  Json? get selected => objects.where((o) => o['id'] == object).firstOrNull;
  Json? placed(String? id) => List<Json>.from(
    layout?['objects'] ?? const [],
  ).where((o) => o['id'] == id).firstOrNull;

  Json? component(Json? object, String type) => List<Json>.from(
    object?['components'] ?? const [],
  ).where((c) => c['type'] == type).firstOrNull;

  /// Whether the scene has something in 3D.
  bool get deep =>
      (layout?['objects'] as List? ?? const []).any((o) => o['place'] != null);

  /// Where an object is in the world, or null when it is flat.
  Place? spot(String? id) => switch (placed(id)?['place']) {
    final List place => Place.list(place),
    _ => null,
  };

  /// What the scene draws in 3D. The tag of an object is its number, from 1.
  List<Draw3> draws({
    Map<String, Place> moved = const {},
    double resized = 1,
    Set<String> sized = const {},
  }) => [
    for (final (i, Json o) in List<Json>.from(
      layout?['objects'] ?? const [],
    ).indexed)
      if (o['visible'] != false)
        for (final m in o['models'] ?? const [])
          if (models[m['asset']] case final Model3 model)
            Draw3(
              model,
              follow(o, Place.list(m['place']), moved),
              scale: m['scale'] / 100 * (sized.contains(o['id']) ? resized : 1),
              shadow: m['shadow'],
              tag: i + 1,
            ),
  ];

  /// The place of a part of [object] while the object is being moved.
  static Place follow(Json object, Place part, Map<String, Place> moved) {
    final to = moved[object['id']];
    if (to == null) return part;
    return to.nested(Place.list(object['place']).relative(part));
  }

  /// Where the shadow is made: around what the camera follows, or before it.
  Vec get focus {
    final Json? camera = layout?['camera'];
    if (camera == null) return Vec.zero;
    if (spot(camera['object']) case final Place who) return who.point;
    final eye = Place.list(camera['place']);
    return eye.point + eye.turn.forward * 128;
  }

  /// The tile layer of the selected object.
  Json? get layer => component(selected, 'Tiles');

  /// The document a component of a prefab belongs to, for its instances.
  Json? prefab(String? id) => prefabs.where((d) => d['id'] == id).firstOrNull;

  /// Every object of every scene, for a script that opens a scene at one of them.
  Map<String, String> get spots => {
    for (final doc in scenes)
      for (final Json o in doc['objects'])
        o['id']: '${doc['name']} / ${o['name']}',
  };

  /// Whether the open scene starts with a camera in 3D.
  bool get opensDeep {
    final cameras = List<Json>.from(layout?['cameras'] ?? const []);
    if (cameras.isEmpty) return deep;
    return cameras.firstWhere(
          (c) => c['first'] == true,
          orElse: () => cameras.first,
        )['space'] ==
        true;
  }

  /// What keeps the game from starting: of one object, or of the open document.
  List<Json> wrong([String? object]) => [
    for (final p in problems)
      if (p['file'] == _file && (object == null || p['object'] == object)) p,
  ];
  String? get _file => files.entries
      .where((e) => e.value is Json && e.value == doc && doc != null)
      .map((e) => e.key)
      .firstOrNull;

  Set<String> get chosen => {?object, ...also};

  /// The selected objects without those that move with a selected parent.
  List<String> get roots {
    final all = {for (final o in objects) o['id'] as String: o['parent']};
    bool under(String id) {
      for (var up = all[id]; up != null; up = all[up]) {
        if (chosen.contains(up)) return true;
      }
      return false;
    }

    return [
      for (final id in all.keys)
        if (chosen.contains(id) && !under(id)) id,
    ];
  }

  void use(Brush? next) {
    brush = next;
    notifyListeners();
  }

  void pick(int number) {
    tile = number;
    if (brush == null || brush == Brush.erase) brush = Brush.draw;
    notifyListeners();
  }

  List<Json> children(String? parent) => [
    for (final o in objects)
      if (o['parent'] == parent) o,
  ];

  /// An object and everything under it.
  Set<String> family(String id) => {
    id,
    for (final child in children(id)) ...family(child['id']),
  };

  static int _made = 0;
  static String fresh() =>
      'id_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${(_made++).toRadixString(36)}';

  /// One edit at a time, in the order they were made.
  Future<bool> _run(Future<void> Function() work) {
    final done = _queue.then((_) async {
      if (_closed || studio.core == null) return false;
      try {
        await work();
        error = null;
        return true;
      } catch (e) {
        error = studio.say(e);
        studio.refuse(error!);
        return false;
      } finally {
        if (!_closed) notifyListeners();
      }
    });
    _queue = done;
    return done;
  }

  Future<Json> _call(String method, [Json params = const {}]) async =>
      await studio.core!.call(method, params);

  Future<bool> load() => _run(() async {
    var state = await _call('editor.open');
    if (state['recovery'] == true) {
      // Edits of a window that closed or crashed without saving.
      try {
        state = await _call('editor.recover');
      } catch (_) {
        conflict = true;
        await _take(state);
        rethrow;
      }
      conflict = (state['conflicts'] as Map).isNotEmpty;
      studio.note(studio.t('logRecovered'));
    }
    await _take(state);
  });

  Future<void> _take(Json state) async {
    files = state['files'];
    dirty = List<String>.from(state['dirty']);
    problems = List<Json>.from(state['problems'] ?? const []);
    undos = state['undo'];
    redos = state['redo'];
    if (doc == null) {
      id = start;
      object = null;
    }
    if (selected == null) object = null;
    final here = {for (final o in objects) o['id']};
    also = object == null ? const {} : also.where(here.contains).toSet();
    if (layer == null) brush = null;
    if (catalog.isEmpty) {
      catalog = await _call('scene.components');
      letters = await Letters.of(catalog['font']);
    }
    layout = id == null ? null : await _call('scene.layout', {'id': id});
    if (_looked != id && layout != null) {
      _looked = id;
      if (studio.features['space'] == true && studio.prefs.space != opensDeep) {
        studio.prefs.change(() {
          studio.prefs.space = opensDeep;
          if (opensDeep) studio.prefs.display = 'color';
        });
      }
    }
    await _pictures();
    await _shoot();
  }

  Future<void> _shoot() async {
    final number = ++_shots;
    final Json? camera = layout?['camera'];
    ui.Image? next;
    if (camera != null && studio.prefs.display != 'mono') {
      final picture = Picture3(160, 120)
        ..draw(
          draws(),
          textures,
          Eye.game(Place.list(camera['place']), camera['horizon']),
          Sun(layout!['light']),
          focus: focus,
        );
      next = await picture.image(picture.paint(colours));
    }
    if (number != _shots || _closed) {
      next?.dispose();
      return;
    }
    final old = shot;
    shot = next;
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  /// Converted pictures change only with the assets and the display.
  Future<void> _pictures() async {
    final mono = studio.prefs.display == 'mono';
    final key = '$mono ${files['assets.json']} $bindings ${studio.artRevision}';
    if (key == _artFor) return;
    final next = <String, Sheet>{};
    final shapes = <String, Model3>{}, paints = <String, Texture3>{};
    final old = colours;
    palette = defaultPalette;
    for (final asset in bound(const [...graphic, 'model']).keys) {
      try {
        final art = await _call('editor.preview', {'id': asset});
        palette = List<int>.from(art['palette'] ?? defaultPalette);
        if (art['model'] case final Json model) {
          final made = shapes[asset] = Model3(model);
          for (final e in (art['textures'] as Json).entries) {
            paints[e.key] ??= Texture3(e.value);
          }
          colours = Colours(palette);
          final face = await portrait(made, paints, colours, 56);
          next[asset] = Sheet(face, 1, 56, 56, 1);
          continue;
        }
        final Json variants = art['variants'];
        next[asset] = await Sheet.sprite(
          (mono ? variants['art_mono'] : null) ??
              variants['art'] ??
              variants.values.first,
          art['palette'],
          mono,
        );
      } catch (e) {
        error = studio.say(e); // The others still show.
      }
    }
    final previous = art.values.toList();
    art = next;
    models = shapes;
    textures = paints;
    colours = '${old.palette}' == '$palette' ? old : Colours(palette);
    _artFor = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final sheet in previous) {
        sheet.image.dispose();
      }
    });
  }

  Future<void> show(String next) async {
    if (next == id) return;
    id = next;
    object = null;
    also = const {};
    layout = null;
    notifyListeners();
    await load();
  }

  /// Selects one object, or with [more] adds it to the others or takes it out.
  void select(String? next, {bool more = false}) {
    if (more && next != null && object != null) {
      if (!chosen.contains(next)) {
        also = chosen;
        object = next;
      } else {
        final left = chosen..remove(next);
        object = left.firstOrNull;
        also = left.skip(1).toSet();
      }
    } else {
      if (next == object && also.isEmpty) return;
      object = next;
      also = const {};
    }
    brush = layer == null ? null : brush;
    notifyListeners();
  }

  /// A group of changes that undo as one. Selects [then] afterwards, or the
  /// object the last change made when [follow] is set.
  Future<bool> apply(List<Json> changes, {String? then, bool follow = false}) =>
      _edit(() => changes, then: then, follow: follow);

  /// [changes] are made when their turn comes, from the state they change.
  Future<bool> _edit(
    List<Json> Function() changes, {
    String? then,
    bool follow = false,
  }) => _run(() async {
    final wanted = changes();
    if (wanted.isEmpty) return;
    final reply = await _call('editor.apply', {'changes': wanted});
    if (reply['applied'] != true) {
      final Json problem = reply['diagnostic'];
      throw StateError(
        [
          problem['field'],
          problem['reason'],
        ].where((text) => '${text ?? ''}'.isNotEmpty).join(': '),
      );
    }
    if (follow) {
      final last = (reply['ids'] as List).last;
      final made = List<String>.from(last is List ? last : [last]);
      object = made.first;
      also = made.skip(1).toSet();
    }
    if (then != null) {
      object = then;
      also = const {};
    }
    await _take(await _call('editor.open'));
  });

  /// Takes back the last change or makes it again. Returns the files it moved,
  /// when it was a change of files.
  Future<Json?> step(String way) async {
    Json? file;
    await _run(() async {
      file = (await _call('editor.$way'))['file'];
      await _take(await _call('editor.open'));
    });
    return file;
  }

  /// Writes the edits to the game. False when its files changed meanwhile.
  Future<bool> save() => _run(() async {
    if (dirty.isEmpty) return;
    final reply = await _call('editor.save');
    if (reply['saved'] != true) {
      conflict = true;
      throw StateError(studio.t('sceneConflict'));
    }
    conflict = false;
    await _take(await _call('editor.open'));
  });

  /// Drops the edits and takes what is on disk.
  Future<bool> discard() => _run(() async {
    final state = await _call('editor.reload', {'discard': true});
    conflict = false;
    await _take(state);
  });

  // Edits

  /// Puts tiles in the layer: (column, row) to tile, -1 to erase.
  Future<bool> paint(String component, Map<(int, int), int> cells) => apply([
    {
      'op': 'paint',
      'id': component,
      'cells': [
        for (final e in cells.entries) [e.key.$1, e.key.$2, e.value],
      ],
    },
  ]);

  /// Makes the object with its children a prefab.
  Future<bool> extract(Json object) {
    final base = '${object['name']}'
        .replaceAll(RegExp('[^A-Za-z0-9_]+'), '_')
        .replaceAll(RegExp(r'^[0-9_]+|_+$'), '')
        .toLowerCase();
    final taken = {
      for (final d in [...scenes, ...prefabs]) d['id'],
      ...bindings.keys,
      for (final d in [...scenes, ...prefabs])
        for (final o in d['objects']) o['id'],
    };
    final stem = base.isEmpty ? 'prefab' : base;
    var name = stem;
    for (var n = 2; taken.contains(name); n++) {
      name = '${stem}_$n';
    }
    return apply([
      {
        'op': 'prefab',
        'id': object['id'],
        'prefab': name,
        'name': object['name'],
      },
    ]);
  }

  /// A new object with these components, in front of the others.
  Future<bool> make(
    String name,
    List<Json> components, {
    int x = 0,
    int y = 0,
    Place? place,
    String? prefab,
  }) {
    final made = {
      ..._object(name, x, y, place, [
        for (final c in components) {'id': fresh(), ...c},
      ]),
      'prefab': ?prefab,
    };
    return apply([
      {'op': 'add', 'id': id, 'value': made},
    ], then: made['id']);
  }

  Json _object(String name, int x, int y, Place? place, List<Json> more) => {
    'id': fresh(),
    'name': name,
    'components': [
      place == null
          ? {'id': fresh(), 'type': 'Position2D', 'x': x, 'y': y}
          : {'id': fresh(), 'type': 'Position3D', ...place.json},
      ...more,
    ],
  };

  Future<bool> remove(String id) => apply([
    {'op': 'remove', 'id': id},
  ]);

  /// Removes the selected objects.
  Future<bool> removeChosen() => apply([
    for (final id in roots) {'op': 'remove', 'id': id},
  ]);
  Future<bool> duplicate() => apply([
    {'op': 'duplicate', 'id': roots.first, 'ids': roots.sublist(1)},
  ], follow: true);

  void copy() {
    if (object == null) return;
    taken = (id!, roots);
    notifyListeners();
  }

  /// Puts what was copied into the open scene or prefab, also from another one.
  Future<bool> paste() async {
    final (from, ids) = taken!;
    final there = {
      for (final d in [...scenes, ...prefabs])
        if (d['id'] == from)
          for (final Json o in d['objects']) o['id'],
    };
    final left = ids.where(there.contains).toList();
    if (left.isEmpty) {
      taken = null;
      notifyListeners();
      return false;
    }
    return apply([
      {
        'op': from == id ? 'duplicate' : 'copy',
        'id': left.first,
        'ids': left.sublist(1),
        if (from != id) 'scene': id,
      },
    ], follow: true);
  }

  /// A name no number of the game has yet.
  String freshValue([String stem = 'score']) {
    var name = stem;
    for (var n = 2; values.containsKey(name); n++) {
      name = '$stem$n';
    }
    return name;
  }

  /// Adds components to an object. A game without numbers gets its first one
  /// with the first component that needs it.
  Future<bool> attach(String id, List<Json> parts) {
    final needs = parts.any((p) => p.containsKey('value') && p['value'] == '');
    final name = freshValue();
    return apply([
      if (needs) newValue(name),
      for (final part in parts)
        {
          'op': 'add',
          'id': id,
          'value': {
            'id': fresh(),
            ...part,
            if (part['value'] == '') 'value': name,
          },
        },
    ]);
  }

  static Json newValue(String name) => {
    'op': 'value',
    'id': name,
    'value': {'start': 0, 'save': false},
  };
  Future<bool> set(String id, String field, Object? value) => apply([
    {'op': 'set', 'id': id, 'field': field, 'value': value},
  ]);

  /// Moves the selected objects by whole pixels, with everything under them.
  Future<bool> nudge(String id, int dx, int dy) {
    if (dx == 0 && dy == 0) return Future.value(true);
    return _edit(
      () => [
        for (final one in roots.contains(id) ? roots : [id])
          ..._shift(one, dx, dy),
      ],
    );
  }

  // In 3D

  /// Puts objects at places of the world. What is under them comes along.
  Future<bool> settle(Map<String, Place> places) => _edit(
    () => [
      for (final MapEntry(key: id, value: world) in places.entries)
        ..._settle(id, world),
    ],
  );

  List<Json> _settle(String id, Place world) {
    final object = objects.firstWhere((o) => o['id'] == id);
    final around = spot(object['parent']);
    final to = (around?.relative(world) ?? world).json;
    final own = component(object, 'Position3D');
    return own == null
        ? [
            {
              'op': 'add',
              'id': id,
              'value': {'id': fresh(), 'type': 'Position3D', ...to},
            },
          ]
        : [
            for (final e in to.entries)
              if (own[e.key] != e.value)
                {
                  'op': 'set',
                  'id': own['id'],
                  'field': e.key,
                  'value': e.value,
                },
          ];
  }

  /// Moves the selected objects in the world by whole units.
  Future<bool> shift(int dx, int dy, int dz) => settle({
    for (final id in roots)
      if (spot(id) case final Place at)
        id: Place(at.x + dx, at.y + dy, at.z + dz, at.yaw, at.pitch, at.roll),
  });

  /// Makes the model and the box of the selected objects larger or smaller.
  Future<bool> resize(double by) => _edit(() {
    final changes = <Json>[];
    for (final object in objects.where((o) => chosen.contains(o['id']))) {
      final inside = prefab(object['prefab'])?['objects'] as List?;
      for (final (Json? owner, instance) in [
        (object, false),
        (inside?.firstOrNull as Json?, true),
      ]) {
        for (final (type, fields, most) in const [
          ('Model', ['scale'], 10000),
          ('Box3D', ['width', 'height', 'depth', 'x', 'y', 'z'], 32767),
        ]) {
          final part = component(owner, type);
          if (part == null) continue;
          final Json now = {
            ...part,
            if (instance) ...?object['overrides']?[part['id']],
          };
          for (final key in fields) {
            final int old = now[key], place = 'xyz'.contains(key) ? -32768 : 1;
            final next = (old * by).round().clamp(place, most);
            if (next == old) continue;
            changes.add({
              'op': instance ? 'override' : 'set',
              'id': instance ? object['id'] : part['id'],
              if (instance) 'component': part['id'],
              'field': key,
              'value': next,
            });
          }
        }
      }
    }
    return changes;
  });

  List<Json> _shift(String id, int dx, int dy) {
    final item = objects.firstWhere((o) => o['id'] == id);
    final spot = List<Json>.from(
      item['components'],
    ).where((c) => c['type'] == 'Position2D').firstOrNull;
    return spot == null
        ? [
            {
              'op': 'add',
              'id': id,
              'value': {'id': fresh(), 'type': 'Position2D', 'x': dx, 'y': dy},
            },
          ]
        : [
            for (final (key, delta) in [('x', dx), ('y', dy)])
              if (delta != 0)
                {
                  'op': 'set',
                  'id': spot['id'],
                  'field': key,
                  'value': (spot[key] as int) + delta,
                },
          ];
  }

  @override
  void dispose() {
    _closed = true;
    for (final sheet in art.values) {
      sheet.image.dispose();
    }
    letters?.sheet.image.dispose();
    shot?.dispose();
    super.dispose();
  }
}
