import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';

import 'core.dart';
import 'scene.dart';
import 'studio.dart';

/// The open scene, its unsaved changes and what is selected in it. Core owns
/// the documents and the history; this keeps the last state it reported.
class SceneEditor extends ChangeNotifier {
  final Studio studio;
  Json files = const {};
  List<String> dirty = const [];
  int undos = 0, redos = 0;

  /// The scene or prefab on the canvas and the object selected in it.
  String? id, object;
  Json? layout;

  /// First frames of every graphic of the game, by asset ID.
  Map<String, ui.Image> art = const {};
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
  String? get start => files['studio.json']?['start'];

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
        error = errorText(e);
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
    undos = state['undo'];
    redos = state['redo'];
    if (doc == null) {
      id = start;
      object = null;
    }
    if (selected == null) object = null;
    layout = id == null ? null : await _call('scene.layout', {'id': id});
    await _pictures();
  }

  /// Converted pictures change only with the assets and the display.
  Future<void> _pictures() async {
    final mono = studio.prefs.display == 'mono';
    final key = '$mono ${files['assets.json']} $bindings ${studio.artRevision}';
    if (key == _artFor) return;
    final next = <String, ui.Image>{};
    for (final asset in bindings.keys) {
      try {
        final art = await _call('editor.preview', {'id': asset});
        final Json variants = art['variants'];
        next[asset] = await decodeSprite(
          (mono ? variants['art_mono'] : null) ??
              variants['art'] ??
              variants.values.first,
          art['palette'],
          mono: mono,
        );
      } catch (e) {
        error = errorText(e); // The others still show.
      }
    }
    final previous = art.values.toList();
    art = next;
    _artFor = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final image in previous) {
        image.dispose();
      }
    });
  }

  Future<void> show(String next) async {
    if (next == id) return;
    id = next;
    object = null;
    layout = null;
    notifyListeners();
    await load();
  }

  void select(String? next) {
    if (next == object) return;
    object = next;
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
    final reply = await _call('editor.apply', {'changes': changes()});
    if (reply['applied'] != true) {
      final Json problem = reply['diagnostic'];
      throw StateError(
        [
          problem['field'],
          problem['reason'],
        ].where((text) => '${text ?? ''}'.isNotEmpty).join(': '),
      );
    }
    if (follow) object = (reply['ids'] as List).last;
    if (then != null) object = then;
    await _take(await _call('editor.open'));
  });

  Future<bool> step(String method) => _run(() async {
    await _call(method);
    await _take(await _call('editor.open'));
  });
  Future<void> undo() async => undos > 0 ? await step('editor.undo') : null;
  Future<void> redo() async => redos > 0 ? await step('editor.redo') : null;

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

  Json _object(String name, int? x, int? y, List<Json> more) => {
    'id': fresh(),
    'name': name,
    'components': [
      {'id': fresh(), 'type': 'Position2D', 'x': x ?? 0, 'y': y ?? 0},
      ...more,
    ],
  };

  Future<bool> addObject({String? asset, int? x, int? y}) {
    final made = _object(
      asset == null ? studio.t('newObject') : bindings[asset],
      x,
      y,
      [
        if (asset != null) {'id': fresh(), 'type': 'Sprite', 'asset': asset},
      ],
    );
    return apply([
      {'op': 'add', 'id': id, 'value': made},
    ], then: made['id']);
  }

  Future<bool> remove(String id) => apply([
    {'op': 'remove', 'id': id},
  ]);
  Future<bool> duplicate(String id) => apply([
    {'op': 'duplicate', 'id': id},
  ], follow: true);
  Future<bool> set(String id, String field, Object? value) => apply([
    {'op': 'set', 'id': id, 'field': field, 'value': value},
  ]);

  /// Moves an object by whole pixels, with everything under it.
  Future<bool> nudge(String id, int dx, int dy) {
    if (dx == 0 && dy == 0) return Future.value(true);
    return _edit(() => _shift(id, dx, dy));
  }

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
    for (final image in art.values) {
      image.dispose();
    }
    super.dispose();
  }
}
