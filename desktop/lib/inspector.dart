import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'canvas.dart';
import 'core.dart';
import 'editor.dart';
import 'listen.dart';
import 'pages/files.dart';
import 'parts.dart';
import 'picker.dart';
import 'reasons.dart';
import 'sheet.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';

/// A word of the component catalogue in the window's language.
String _word(BuildContext context, String key, String name) =>
    strings.containsKey(key) ? context.t(key) : name;

/// The selected object, or the scene itself when nothing is selected.
class Inspector extends StatelessWidget {
  final Studio studio;
  final ValueChanged<String> openFile;
  const Inspector(this.studio, {super.key, required this.openFile});
  SceneEditor get editor => studio.editor;

  /// The first value of each of [fields], or null when the game has nothing for
  /// one. What may be left out is left out.
  static Json? _filled(SceneEditor editor, Json fields, Json? hero) {
    final value = <String, dynamic>{};
    final other = editor.scenes.where((s) => s['id'] != editor.id).firstOrNull;
    for (final MapEntry(:key, value: spec) in fields.entries) {
      if (spec.containsKey('usual')) continue;
      value[key] = spec['new'];
      if (value[key] != null || spec['optional'] == true) continue;
      value[key] = switch (spec['kind']) {
        'asset' => editor.bound(spec['types']).keys.firstOrNull,
        'scene' => (other ?? editor.doc)?['id'],
        'object' => hero?['id'],
        'prefab' =>
          editor.prefabs
              .where((p) => (p['objects'] as List).length == 1)
              .firstOrNull?['id'],
        // Empty: the first number of the game is made with it.
        'value' => editor.values.keys.firstOrNull ?? '',
        _ => null,
      };
      if (value[key] == null) return null;
    }
    return value;
  }

  /// The components a new one of [type] needs, or null when the game has
  /// nothing it could show or lead to yet.
  static List<Json>? made(SceneEditor editor, String type, {Json? on}) {
    final Json fields = editor.catalog['components'][type]['fields'];
    // Whom a camera watches: usually the scripted object.
    final actors = editor.objects.where((o) => o['id'] != on?['id']);
    final hero =
        actors
            .where(
              (o) =>
                  editor.component(o, 'Script') != null &&
                  editor.component(o, 'Box') != null,
            )
            .firstOrNull ??
        actors
            .where((o) => editor.component(o, 'Script') != null)
            .firstOrNull ??
        actors.firstOrNull ??
        on;
    final value = _filled(editor, fields, hero);
    if (value == null) return null;
    value['type'] = type;
    if (type == 'Camera' && editor.component(hero, 'Position2D') != null) {
      value['object'] = hero!['id'];
    }
    if (type == 'Animation') {
      final picture = editor.bound(SceneEditor.graphic).keys.firstOrNull;
      if (picture == null) return null;
      value['clips'] = [ClipsField.fresh(editor, 'clip', picture)];
    }
    return [
      if (type == 'Body' && editor.component(on, 'Box') == null)
        {'type': 'Box', 'width': 16, 'height': 16, 'solid': false},
      value,
    ];
  }

  /// What the game lacks for a new component of [type].
  static String lacks(SceneEditor editor, String type) {
    if (type == 'Animation') return 'needSprite';
    return _missing(editor, editor.catalog['components'][type]['fields']);
  }

  static String _missing(SceneEditor editor, Json fields) {
    for (final Json spec in fields.values) {
      if (spec['new'] != null || spec['optional'] == true) continue;
      if (spec['kind'] == 'prefab') return 'needPrefab';
      if (spec['kind'] == 'asset' &&
          editor.bound(List<String>.from(spec['types'])).isEmpty) {
        return spec['types'].contains('model')
            ? 'needModel'
            : (spec['types'].contains('song') ||
                  spec['types'].contains('sample'))
            ? 'needSound'
            : 'needSprite';
      }
    }
    return 'needOnce';
  }

  Widget _component(
    BuildContext context,
    Json object,
    Json component, {
    String? instance,
  }) {
    final c = context.c;
    final Json changed = instance == null
        ? const {}
        : object['overrides']?[component['id']] ?? const {};
    void send(String key, Object? value) {
      final script =
          component['type'] == 'Script' && !{'source', 'enabled'}.contains(key);
      Json op(String key, Object? value) => instance == null
          ? {
              'op': script ? 'field' : 'set',
              'id': component['id'],
              'field': key,
              'value': value,
            }
          : {
              'op': 'override',
              'id': instance,
              'component': component['id'],
              'field': key,
              'value': value,
            };
      final words = component['type'] == 'Text' && key == 'strings'
          ? texts(value as String?)
          : const <String>[];
      editor.apply([
        op(key, value),
        if (words.isNotEmpty && !words.contains(component['text']))
          op('text', words.first),
      ]);
    }

    final wrong = [
      for (final p in editor.wrong(object['id']))
        if (p['component'] == component['id']) p,
    ];
    // This Studio does not know it: it can only be read about and removed.
    final unfit = editor.problems.any(
      (p) => p['unfit'] == true && p['component'] == component['id'],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 17),
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: _word(
                  context,
                  'a_${component['type']}',
                  component['type'],
                ),
                child: Row(
                  children: [
                    Icon(partIcon(component['type']), size: 16, color: c.mint),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _word(
                          context,
                          'c_${component['type']}',
                          component['type'],
                        ),
                        overflow: TextOverflow.ellipsis,
                        style: context.heading,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // A script of an instance keeps to its prefab here.
            if (!unfit &&
                editor.catalog['components']?[component['type']]?['fields']?['enabled'] !=
                    null &&
                (instance == null || component['type'] != 'Script'))
              Tooltip(
                message: context.t('componentOn'),
                child: SizedBox(
                  height: 26,
                  child: Checkbox(
                    visualDensity: VisualDensity.compact,
                    value:
                        (changed['enabled'] ?? component['enabled']) != false,
                    onChanged: (next) => send('enabled', next),
                  ),
                ),
              ),
            if (instance == null)
              IconButton(
                tooltip: context.t('removeComponent'),
                visualDensity: VisualDensity.compact,
                onPressed: () => editor.remove(component['id']),
                icon: Icon(Icons.close, size: 16, color: c.muted),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (final p in wrong) _problem(context, p),
        if (!unfit)
          ComponentFields(
            studio,
            component,
            changed: changed,
            send: send,
            reset: (key) => editor.apply([
              {
                'op': 'reset',
                'id': instance,
                'component': component['id'],
                'field': key,
              },
            ]),
            openFile: openFile,
            paints: instance == null,
          ),
      ],
    );
  }

  Widget _problem(BuildContext context, Json problem) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Icon(Icons.error_outline, size: 15, color: context.c.rose),
        Expanded(
          child: Text(
            explain(problem['reason'], studio.prefs.code),
            style: context.small.copyWith(color: context.c.rose),
          ),
        ),
      ],
    ),
  );

  /// The words of a translations asset.
  List<String> texts(String? id) {
    if (id == null) return const [];
    for (final Json e in editor.files['assets.json'] ?? const []) {
      if (e['name'] != editor.bindings[id]) continue;
      try {
        final data = jsonDecode(
          File('${studio.path}/${e['file']}').readAsStringSync(),
        );
        return List<String>.from((data['en'] as Map).keys);
      } catch (_) {
        return const []; // Core says what is wrong with the file.
      }
    }
    return const [];
  }

  /// Components this object can still take. An empty list is a new script.
  List<Option<List<Json>>> _possible(BuildContext context, Json object) {
    final has = {for (final Json c in object['components']) c['type']};
    final space = has.contains('Position3D'), flat = has.contains('Position2D');
    final Json known =
        editor.catalog['components'] ?? const <String, dynamic>{};
    const looks = {'Sprite', 'Tiles', 'Animation', 'Shape', 'Model'};
    final result = <Option<List<Json>>>[];
    void add(
      String type,
      List<Json> parts, {
      String? title,
      String? about,
      String? blocked,
    }) => result.add(
      Option(
        parts,
        group: context.t(
          'g_${partGroups.entries.firstWhere((g) => g.value.containsKey(type), orElse: () => partGroups.entries.first).key}',
        ),
        title: title ?? _word(context, 'c_$type', type),
        about: about ?? _word(context, 'a_$type', ''),
        icon: partIcon(type),
        blocked: blocked == null ? null : context.t(blocked),
      ),
    );
    final order = [for (final g in partGroups.values) ...g.keys];
    final own = {
      for (final Json c in object['components'])
        if (c['type'] == 'Script') c['source'],
    };
    if (own.length < 8) {
      add(
        'Script',
        const [],
        title: context.t('newScript'),
        about: context.t('a_newScript'),
      );
      for (final s in editor.scripts.entries) {
        if (own.contains(s.key)) continue;
        add(
          'Script',
          [
            {'type': 'Script', 'source': s.key},
          ],
          title: s.value['type'],
          about: s.key,
        );
      }
    }
    for (final e in known.entries) {
      if (e.key == 'Script' ||
          has.contains(e.key) && e.value['several'] != true ||
          e.value['scene'] == true && !editor.isScene ||
          e.value['space'] == true && !space ||
          e.value['flat'] == true && space ||
          e.key == 'Light3D' && flat && !editor.deep ||
          e.key == 'Body' && has.contains('Path') ||
          e.key == 'Path' && has.contains('Body') ||
          looks.contains(e.key) && has.any(looks.contains)) {
        continue;
      }
      if (e.value['single'] == true &&
          editor.objects.any((o) => editor.component(o, e.key) != null)) {
        continue;
      }
      final parts = made(editor, e.key, on: object);
      add(
        e.key,
        parts ?? const [],
        blocked: parts == null ? lacks(editor, e.key) : null,
      );
    }
    final names = partGroups.keys.map((g) => context.t('g_$g')).toList();
    int place(Option<List<Json>> o) =>
        names.indexOf(o.group) * 100 +
        (o.value.isEmpty && o.blocked == null
            ? 0
            : order.indexWhere((t) => partIcon(t) == o.icon));
    // Same group and place keep the order they came in.
    final sorted = result.indexed.toList()
      ..sort((a, b) {
        final by = place(a.$2) - place(b.$2);
        return by != 0 ? by : a.$1 - b.$1;
      });
    return [for (final (_, o) in sorted) o];
  }

  Future<void> _newScript(BuildContext context, Json object) async {
    final before = studio.selected;
    await showDialog<void>(
      context: context,
      builder: (_) => Language(
        code: studio.prefs.code,
        child: NewEntry(
          studio,
          'script',
          'scripts',
          null,
          object: object['id'],
        ),
      ),
    );
    final entry = studio.entry;
    if (entry?['kind'] == 'script' && entry?['path'] != before) {
      openFile(entry!['path']);
    }
  }

  Widget _object(BuildContext context, Json object) {
    final String id = object['id'];
    final under = editor.family(id);
    final possible = _possible(context, object);
    final prefab = editor.prefab(object['prefab']);
    return ListView(
      key: ValueKey(id),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
      children: [
        ValueField(
          value: object['name'],
          style: context.heading,
          commit: (name) => editor.set(id, 'name', name),
        ),
        if (prefab != null)
          _instance(context, object, prefab)
        else if (editor.isScene)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: () => editor.studio.makePrefab(object),
              icon: const Icon(Icons.widgets_outlined, size: 16),
              label: Text(context.t('makePrefab')),
            ),
          ),
        const SizedBox(height: 8),
        for (final p in editor.wrong(id))
          if (p['component'] == null) _problem(context, p),
        Pair(
          context.t('visible'),
          Align(
            alignment: Alignment.centerLeft,
            child: Checkbox(
              value: object['visible'] != false,
              onChanged: (next) => editor.set(id, 'visible', next),
            ),
          ),
        ),
        Pair(
          context.t('parent'),
          Choice(
            object['parent'],
            {
              null: context.t('noParent'),
              for (final o in editor.objects)
                if (!under.contains(o['id'])) o['id']: o['name'],
            },
            (next) => editor.apply([
              {'op': 'move', 'id': id, 'parent': next},
            ]),
          ),
        ),
        Pair(
          context.t('order'),
          Wrap(
            children: [
              for (final front in [false, true])
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: () => _reorder(object, front),
                  child: Text(context.t(front ? 'toFront' : 'toBack')),
                ),
            ],
          ),
        ),
        for (final component in List<Json>.from(object['components']))
          _component(context, object, component),
        if (prefab != null) ..._inside(context, object, prefab),
        const Divider(height: 25),
        Builder(
          builder: (at) => OutlinedButton.icon(
            onPressed: possible.isEmpty
                ? null
                : () async {
                    final parts = await pick(at, possible);
                    if (parts == null || !at.mounted) return;
                    parts.isEmpty
                        ? await _newScript(at, object)
                        : await editor.attach(id, parts);
                  },
            icon: const Icon(Icons.add, size: 17),
            label: Text(context.t('addComponent')),
          ),
        ),
      ],
    );
  }

  /// The prefab an instance is made of, and what to do with the two.
  Widget _instance(BuildContext context, Json object, Json prefab) {
    final changes = object['overrides'] != null;
    Widget action(String label, VoidCallback? press) => TextButton(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: press,
      child: Text(context.t(label)),
    );
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.c.blue.withValues(alpha: .5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${context.t('prefab')}: ${prefab['name']}',
            style: context.heading.copyWith(color: context.c.blue),
          ),
          Wrap(
            children: [
              action('openPrefab', () => editor.show(prefab['id'])),
              action(
                'unpackPrefab',
                () => editor.apply([
                  {'op': 'unpack', 'id': object['id']},
                ]),
              ),
              if (changes) ...[
                action(
                  'resetAll',
                  () => editor.apply([
                    {'op': 'reset', 'id': object['id']},
                  ]),
                ),
                action(
                  'applyPrefab',
                  () => editor.apply([
                    {'op': 'promote', 'id': object['id']},
                  ]),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// What the instance takes from its prefab, and what it has of its own.
  List<Widget> _inside(BuildContext context, Json object, Json prefab) {
    final inside = List<Json>.from(prefab['objects']);
    return [
      for (final part in inside) ...[
        if (part != inside.first && (part['components'] as List).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(part['name'], style: context.small),
          ),
        for (final component in List<Json>.from(part['components']))
          _component(context, object, component, instance: object['id']),
      ],
    ];
  }

  /// First or last among the objects with the same parent.
  void _reorder(Json object, bool front) {
    final near = editor
        .children(object['parent'])
        .where((o) => o['id'] != object['id']);
    if (near.isEmpty) return;
    editor.apply([
      {
        'op': 'move',
        'id': object['id'],
        'parent': object['parent'],
        if (front) 'after': near.last['id'] else 'before': near.first['id'],
      },
    ]);
  }

  Widget _document(BuildContext context, Json doc) => ListView(
    key: ValueKey(doc['id']),
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
    children: [
      ValueField(
        value: doc['name'],
        style: context.heading,
        commit: (name) => editor.set(doc['id'], 'name', name),
      ),
      const SizedBox(height: 12),
      if (editor.isScene)
        doc['id'] == editor.start
            ? Text(context.t('isStart'), style: context.small)
            : Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: () => editor.apply([
                    {'op': 'start', 'id': doc['id']},
                  ]),
                  child: Text(context.t('makeStart')),
                ),
              ),
      const SizedBox(height: 14),
      Text(context.t('sceneHint'), style: context.small),
      const Divider(height: 25),
      NumbersField(editor),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (editor.also.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.t('chosenMany', [editor.chosen.length]),
              style: context.heading,
            ),
            const SizedBox(height: 6),
            Text(context.t('chosenHint'), style: context.small),
          ],
        ),
      );
    }
    if (editor.selected case final Json object) return _object(context, object);
    if (editor.doc case final Json doc) return _document(context, doc);
    return Center(child: Text(context.t('loading'), style: context.small));
  }
}

/// A named value of the Inspector.
class Pair extends StatelessWidget {
  final String label;
  final Widget field;
  final VoidCallback? reset;
  const Pair(this.label, this.field, {super.key, this.reset});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        SizedBox(
          width: 88,
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: reset == null
                ? context.small
                : context.small.copyWith(
                    color: context.c.blue,
                    fontWeight: FontWeight.w700,
                  ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: field),
        if (reset != null)
          InkWell(
            onTap: reset,
            child: Tooltip(
              message: context.t('resetValue'),
              child: Icon(Icons.undo, size: 15, color: context.c.blue),
            ),
          ),
      ],
    ),
  );
}

class Choice extends StatelessWidget {
  final String? value;
  final Map<String?, String> options;
  final ValueChanged<String?> set;
  const Choice(this.value, this.options, this.set, {super.key});
  @override
  Widget build(BuildContext context) => DropdownButtonHideUnderline(
    child: DropdownButton<String?>(
      isDense: true,
      isExpanded: true,
      value: options.containsKey(value) ? value : null,
      style: TextStyle(fontSize: 13, color: context.c.text),
      items: [
        for (final e in options.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) => next == value ? null : set(next),
    ),
  );
}

/// A field that also takes what is dropped on it.
class _Landing extends StatelessWidget {
  final bool Function(Carried what) fits;
  final ValueChanged<String> land;
  final Widget child;
  const _Landing(this.fits, this.land, this.child);
  @override
  Widget build(BuildContext context) => DragTarget<Carried>(
    onWillAcceptWithDetails: (d) => fits(d.data),
    onAcceptWithDetails: (d) => land(d.data.id),
    builder: (context, over, _) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: over.isEmpty ? Colors.transparent : context.c.mint,
        ),
      ),
      child: child,
    ),
  );
}

/// The values of one component, drawn from Core's catalogue.
class ComponentFields extends StatelessWidget {
  final Studio studio;
  final Json component, changed;
  final void Function(String key, Object? value) send;
  final ValueChanged<String> reset, openFile;
  final bool paints;
  const ComponentFields(
    this.studio,
    this.component, {
    super.key,
    required this.changed,
    required this.send,
    required this.reset,
    required this.openFile,
    required this.paints,
  });
  SceneEditor get editor => studio.editor;

  Object? _now(String key, Object? own) =>
      changed.containsKey(key) ? changed[key] : own;

  Widget _field(BuildContext context, String key, Json spec, Object? own) =>
      _value(context, key, spec, _now(key, own), (next) => send(key, next));

  Widget _value(
    BuildContext context,
    String key,
    Json spec,
    Object? value,
    ValueChanged<Object?> set,
  ) {
    final none = spec['optional'] == true
        ? {
            null: context.t(
              component['type'] == 'Event' && key == 'value'
                  ? 'always'
                  : 'noParent',
            ),
          }
        : null;
    return switch (spec['kind']) {
      'int' when key == 'color' || key == 'mono' => _Colour(
        editor,
        value as int,
        set,
      ),
      'int' => ValueField(
        value: '$value',
        number: true,
        commit: (text) => set(int.parse(text)),
      ),
      'bool' => Align(
        alignment: Alignment.centerLeft,
        child: Checkbox(value: value == true, onChanged: set),
      ),
      'choice' => Choice(value as String?, {
        ...?none,
        for (final String v in spec['values']) v: _word(context, 'v_$v', v),
      }, set),
      'asset' => _Landing(
        (what) =>
            const {'art', 'asset', 'model'}.contains(what.kind) &&
            editor.bound(spec['types']).containsKey(what.id),
        set,
        Choice(value as String?, {
          ...?none,
          ...editor.bound(spec['types']),
        }, set),
      ),
      'object' => _Landing(
        (what) =>
            what.kind == 'object' &&
            editor.objects.any((o) => o['id'] == what.id),
        set,
        Choice(value as String?, {
          ...?none,
          for (final o in editor.objects) o['id']: o['name'],
        }, set),
      ),
      'scene' => Choice(value as String?, {
        ...?none,
        for (final doc in editor.scenes) doc['id']: doc['name'],
      }, set),
      'prefab' => _Landing(
        (what) =>
            what.kind == 'prefab' &&
            (editor.prefab(what.id)?['objects'] as List?)?.length == 1,
        set,
        Choice(value as String?, {
          ...?none,
          for (final doc in editor.prefabs)
            if ((doc['objects'] as List).length == 1 || doc['id'] == value)
              doc['id']: doc['name'],
        }, set),
      ),
      'value' => Row(
        children: [
          Expanded(
            child: Choice(value as String?, {
              ...?none,
              for (final name in editor.values.keys) name: name,
            }, set),
          ),
          IconButton(
            tooltip: context.t('gameNumbers'),
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.tune, size: 16, color: context.c.muted),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => Language(
                code: studio.prefs.code,
                child: AlertDialog(
                  content: SizedBox(
                    width: 380,
                    child: ListenableBuilder(
                      listenable: editor,
                      builder: (_, _) =>
                          SingleChildScrollView(child: NumbersField(editor)),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(studio.t('close')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      'tag' => Row(
        children: [
          Expanded(
            child: ValueField(
              value: value as String? ?? '',
              empty: true,
              commit: set,
            ),
          ),
          if (editor.tags.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: context.t('usedTags'),
              icon: Icon(
                Icons.arrow_drop_down,
                size: 18,
                color: context.c.muted,
              ),
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              onSelected: set,
              itemBuilder: (_) => [
                for (final tag in editor.tags)
                  PopupMenuItem(value: tag, height: 36, child: Text(tag)),
              ],
            ),
        ],
      ),
      'spot' => Choice(value as String?, {...?none, ...editor.spots}, set),
      'name' => ValueField(value: value as String, commit: set),
      'text' => _text(context, value as String, set),
      _ => Text('$value', style: context.small),
    };
  }

  Widget _text(BuildContext context, String value, ValueChanged<Object?> set) {
    final words = Inspector(
      studio,
      openFile: openFile,
    ).texts(_now('strings', component['strings']) as String?);
    return words.isEmpty
        ? ValueField(value: value, commit: set)
        : Choice(value, {for (final w in words) w: w}, set);
  }

  @override
  Widget build(BuildContext context) {
    final String type = component['type'];
    VoidCallback? back(String key) =>
        changed.containsKey(key) ? () => reset(key) : null;
    if (type == 'Script') {
      final String source = component['source'];
      final Json kinds = editor.scripts[source]?['fields'] ?? const {};
      final Json values = component['values'] ?? const {};
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => openFile(source),
              icon: const Icon(Icons.code_rounded, size: 16),
              label: Text(source.split('/').last),
            ),
          ),
          for (final e in kinds.entries)
            Pair(
              e.key,
              _field(
                context,
                e.key,
                editor.catalog['script']?[e.value] ?? {'kind': e.value},
                values[e.key],
              ),
              reset: back(e.key),
            ),
          if (paints)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => Language(
                    code: studio.prefs.code,
                    child: _Fields(editor, source),
                  ),
                ),
                icon: const Icon(Icons.tune, size: 16),
                label: Text(context.t('addField')),
              ),
            ),
        ],
      );
    }
    final Json fields = editor.catalog['components']?[type]?['fields'] ?? {};
    if (type == 'Position2D') {
      return Row(
        children: [
          for (final key in ['x', 'y']) ...[
            Text(key.toUpperCase(), style: context.small),
            const SizedBox(width: 8),
            Expanded(
              child: _field(
                context,
                key,
                fields[key] ?? {'kind': 'int'},
                component[key],
              ),
            ),
            if (key == 'x') const SizedBox(width: 14),
          ],
          if (back('x') ?? back('y') case final VoidCallback press)
            InkWell(
              onTap: () {
                press();
                if (changed.containsKey('x')) back('y')?.call();
              },
              child: Icon(Icons.undo, size: 15, color: context.c.blue),
            ),
        ],
      );
    }
    if (type == 'Position3D') {
      return Column(
        children: [
          for (final keys in const [
            ['x', 'y', 'z'],
            ['yaw', 'pitch', 'roll'],
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  for (final (i, key) in keys.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _word(context, 'f_$key', key),
                            overflow: TextOverflow.ellipsis,
                            style: context.small,
                          ),
                          _field(
                            context,
                            key,
                            fields[key] ?? {'kind': 'int'},
                            component[key],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      );
    }
    Object? own(String key) => component[key] ?? fields[key]?['usual'];
    // A field that means something only with some values of another one.
    final hidden = <String>{
      'enabled',
      for (final MapEntry(:key, value: spec) in fields.entries)
        if (spec['on'] case final Json on)
          for (final e in on.entries)
            if (!(e.value as List).contains(_now(e.key, own(e.key)))) key,
      if (type == 'Event' && _now('value', own('value')) == null) ...[
        'test',
        'amount',
      ],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(:key, value: spec) in fields.entries)
          if (hidden.contains(key))
            const SizedBox.shrink()
          else if (spec['kind'] == 'actions')
            _actions(
              context,
              List<Json>.from(_now(key, component[key]) as List),
              (acts) => send(key, acts),
            )
          else if (spec['kind'] == 'clips')
            ClipsField(
              editor,
              List<Json>.from(_now(key, component[key]) as List),
              (clips) => send(key, clips),
            )
          else if (spec['kind'] == 'rows') ...[
            if (paints)
              TilePalette(
                editor,
                component['asset'],
                List<int>.from(component['solid']),
                List<int>.from(component['through'] ?? const []),
                send,
              ),
          ] else if (spec['kind'] == 'moving') ...[
            if (paints)
              _MovingField(
                editor,
                component['asset'],
                List<Json>.from(component['moving'] ?? const []),
                (moving) => send('moving', moving),
              ),
          ] else if (spec['kind'] != 'tiles')
            Pair(
              _word(
                context,
                strings.containsKey('f_$type.$key') ? 'f_$type.$key' : 'f_$key',
                key,
              ),
              _field(context, key, spec, own(key)),
              reset: back(key),
            ),
        if (type == 'Text' && editor.values.isNotEmpty)
          Text(
            context.t('textNumbers', ['{${editor.values.keys.first}}']),
            style: context.small,
          ),
      ],
    );
  }

  /// The object whose component this is, when it stands in the open document.
  Json? get _owner => editor.objects.where((o) {
    final inside = editor.prefab(o['prefab'])?['objects'] as List? ?? const [];
    return [
      ...o['components'],
      for (final p in inside) ...p['components'],
    ].any((c) => c['id'] == component['id']);
  }).firstOrNull;

  /// The types of components [act] can switch, as far as one can tell now.
  List<String> _switchable(Json act, List<dynamic> all) {
    final target = switch (act['who'] ?? 'self') {
      'self' => _owner,
      'object' =>
        editor.objects.where((o) => o['id'] == act['object']).firstOrNull,
      _ => null,
    };
    if (target == null) return List<String>.from(all);
    final inside = editor.prefab(target['prefab'])?['objects'] as List?;
    final has = {
      for (final c in [
        ...target['components'],
        ...?inside?.firstOrNull?['components'],
      ])
        c['type'],
    };
    return [
      for (final String type in all)
        if (has.contains(type) || type == act['component']) type,
    ];
  }

  /// What an Event does, one action under another.
  Widget _actions(
    BuildContext context,
    List<Json> acts,
    ValueChanged<List<Json>> set,
  ) {
    final c = context.c;
    final Json known = editor.catalog['actions'], who = editor.catalog['who'];
    final whole = editor.catalog['whole'] as List;
    Json fields(String action) => {
      if (!whole.contains(action)) ...who,
      ...known[action],
    };
    void put(int i, Json act) => set([...acts]..[i] = act);

    Widget action(int i, Json act) {
      final String name = act['do'];
      final Json specs = fields(name);
      Object? own(String key) => act[key] ?? specs[key]?['usual'];
      final asset = editor.bindings[act['asset']];
      bool shown(String key, Json spec) {
        if (spec['on'] case final Json on) {
          for (final e in on.entries) {
            if (!(e.value as List).contains(own(e.key))) return false;
          }
        }
        // A song repeats when it is written so.
        return key != 'repeat' || editor.typeOf(asset) != 'song';
      }

      Widget field(String key, Json spec) {
        void next(Object? value) =>
            put(i, {...act, key: value}..removeWhere((_, v) => v == null));
        if (key == 'component') {
          return Choice(act[key], {
            for (final type in _switchable(act, spec['values']))
              type: _word(context, 'c_$type', type),
          }, next);
        }
        return _value(context, key, spec, own(key), next);
      }

      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 2, 6, 4),
        decoration: BoxDecoration(
          color: c.raised,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(actionIcons[name], size: 16, color: c.mint),
                const SizedBox(width: 8),
                Expanded(
                  child: Tooltip(
                    message: _word(context, 'about_$name', ''),
                    child: Text(
                      _word(context, 'do_$name', name),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (i > 0)
                  IconButton(
                    tooltip: context.t('actionUp'),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.arrow_upward, size: 15, color: c.muted),
                    onPressed: () => set(
                      [...acts]
                        ..removeAt(i)
                        ..insert(i - 1, act),
                    ),
                  ),
                IconButton(
                  tooltip: context.t('actionRemove'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close, size: 15, color: c.muted),
                  onPressed: () => set([...acts]..removeAt(i)),
                ),
              ],
            ),
            for (final MapEntry(:key, value: spec) in specs.entries)
              if (shown(key, spec))
                Pair(
                  _word(
                    context,
                    strings.containsKey('f_$name.$key')
                        ? 'f_$name.$key'
                        : 'f_$key',
                    key,
                  ),
                  field(key, spec),
                ),
            if (name == 'play' && asset != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Listen(studio, {
                  'name': asset,
                  'volume': own('volume'),
                  'pan': own('pan'),
                }),
              ),
          ],
        ),
      );
    }

    Json? fresh(String name) {
      final made = Inspector._filled(editor, known[name], null);
      if (made == null) return null;
      final act = {'do': name, ...made};
      if (made.containsKey('component')) {
        final types = _switchable({}, known[name]['component']['values']);
        if (types.isEmpty) return null;
        act['component'] = types.first;
      }
      return act;
    }

    Future<void> add(BuildContext at) async {
      final act = await pick(at, [
        for (final MapEntry(key: name, value: icon) in actionIcons.entries)
          Option<Json>(
            fresh(name) ?? const {},
            group: context.t('eventActions'),
            title: _word(context, 'do_$name', name),
            about: _word(context, 'about_$name', ''),
            icon: icon,
            blocked: fresh(name) != null
                ? null
                : context.t(
                    name == 'enable' || name == 'disable'
                        ? 'needSwitch'
                        : Inspector._missing(editor, known[name]),
                  ),
          ),
      ]);
      if (act == null) return;
      if (act['value'] == '') {
        // The first number of the game.
        act['value'] = editor.freshValue();
        if (!await editor.apply([SceneEditor.newValue(act['value'])])) return;
      }
      set([...acts, act]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Text(context.t('eventActions'), style: context.small),
        ),
        for (final (i, act) in acts.indexed) action(i, act),
        Align(
          alignment: Alignment.centerLeft,
          child: Builder(
            builder: (at) => TextButton.icon(
              onPressed: () => add(at),
              icon: const Icon(Icons.add, size: 16),
              label: Text(context.t('addAction')),
            ),
          ),
        ),
      ],
    );
  }
}

/// The values a script shows in the Inspector.
class _Fields extends StatefulWidget {
  final SceneEditor editor;
  final String source;
  const _Fields(this.editor, this.source);
  @override
  State<_Fields> createState() => _FieldsState();
}

class _FieldsState extends State<_Fields> {
  final _name = TextEditingController();
  String _kind = 'int';
  Json get _now =>
      Json.from(widget.editor.scripts[widget.source]?['fields'] ?? const {});
  bool get _valid =>
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$').hasMatch(_name.text) &&
      !_now.containsKey(_name.text);

  Future<void> _set(Json fields) async {
    await widget.editor.apply([
      {'op': 'fields', 'source': widget.source, 'fields': fields},
    ]);
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    if (!_valid) return;
    await _set({..._now, _name.text: _kind});
    if (mounted) setState(_name.clear);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.source.split('/').last),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in _now.entries)
            Row(
              children: [
                Expanded(child: Text(e.key)),
                Text(context.t('k_${e.value}'), style: context.small),
                IconButton(
                  tooltip: context.t('removeField'),
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => _set(_now..remove(e.key)),
                ),
              ],
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _name,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _add(),
            decoration: InputDecoration(labelText: context.t('fieldName')),
          ),
          const SizedBox(height: 10),
          Pair(
            context.t('fieldKind'),
            Choice(_kind, {
              for (final String k
                  in (widget.editor.catalog['script'] as Json).keys)
                k: context.t('k_$k'),
            }, (next) => setState(() => _kind = next!)),
          ),
          if (widget.editor.error case final String error)
            Text(error, style: context.small.copyWith(color: context.c.rose)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('close')),
      ),
      FilledButton(
        onPressed: _valid ? _add : null,
        child: Text(context.t('add')),
      ),
    ],
  );
}

/// One of the game's colours by its number.
class _Colour extends StatelessWidget {
  final SceneEditor editor;
  final int value;
  final ValueChanged<Object?> set;
  const _Colour(this.editor, this.value, this.set);

  Widget _swatch(BuildContext context, int i, double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: i < editor.palette.length ? shade(editor.palette[i]) : null,
      border: Border.all(
        color: i == value ? context.c.mint : context.c.line,
        width: i == value ? 2 : 1,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: MenuAnchor(
      menuChildren: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: SizedBox(
            width: 16 * 17,
            child: Wrap(
              children: [
                for (var i = 0; i < math.min(255, editor.palette.length); i++)
                  Builder(
                    builder: (context) => InkWell(
                      onTap: () {
                        MenuController.maybeOf(context)?.close();
                        set(i);
                      },
                      child: Tooltip(
                        message: '$i',
                        child: _swatch(context, i, 17),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
      builder: (context, menu, _) => InkWell(
        onTap: () => menu.isOpen ? menu.close() : menu.open(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _swatch(context, value, 20),
            const SizedBox(width: 8),
            Text('$value', style: context.small),
          ],
        ),
      ),
    ),
  );
}

/// The numbers all scenes share, such as coins and lives.
class NumbersField extends StatelessWidget {
  final SceneEditor editor;
  const NumbersField(this.editor, {super.key});

  @override
  Widget build(BuildContext context) {
    Future<bool> put(String name, Object? value, [String? renamed]) =>
        editor.apply([
          {'op': 'value', 'id': name, 'value': value, 'renamed': ?renamed},
        ]);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.t('gameNumbers'), style: context.heading),
        const SizedBox(height: 4),
        Text(context.t('gameNumbersHint'), style: context.small),
        const SizedBox(height: 6),
        for (final MapEntry(key: name, :value) in editor.values.entries)
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ValueField(
                  value: name,
                  commit: (next) => put(name, value, next),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ValueField(
                  value: '${value['start']}',
                  number: true,
                  commit: (text) =>
                      put(name, {...value, 'start': int.parse(text)}),
                ),
              ),
              Tooltip(
                message: context.t('numberSaved'),
                child: Checkbox(
                  visualDensity: VisualDensity.compact,
                  value: value['save'] == true,
                  onChanged: (next) => put(name, {...value, 'save': next}),
                ),
              ),
              IconButton(
                tooltip: context.t('removeField'),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 15, color: context.c.muted),
                onPressed: () => put(name, null),
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () =>
                editor.apply([SceneEditor.newValue(editor.freshValue())]),
            icon: const Icon(Icons.add, size: 16),
            label: Text(context.t('addNumber')),
          ),
        ),
        if (editor.error case final String error)
          Text(error, style: context.small.copyWith(color: context.c.rose)),
      ],
    );
  }
}

/// Tiles that show several pictures one after another: water, lava, torches.
class _MovingField extends StatelessWidget {
  final SceneEditor editor;
  final String asset;
  final List<Json> moving;
  final ValueChanged<List<Json>> set;
  const _MovingField(this.editor, this.asset, this.moving, this.set);

  @override
  Widget build(BuildContext context) {
    final sheet = editor.art[asset], tile = editor.tile;
    if (sheet == null) return const SizedBox();
    final scale = math.max(1, (18 / sheet.width).ceil()).toDouble();
    Widget number(Json row, String key) => Expanded(
      child: ValueField(
        value: '${row[key]}',
        number: true,
        commit: (text) => set([
          for (final one in moving)
            one == row ? {...one, key: int.parse(text)} : one,
        ]),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (moving.isNotEmpty)
          Text(context.t('movingHint'), style: context.small),
        for (final row in moving)
          Row(
            children: [
              CellView(sheet, row['tile'], scale: scale),
              const SizedBox(width: 10),
              number(row, 'count'),
              const SizedBox(width: 10),
              number(row, 'ms'),
              IconButton(
                tooltip: context.t('removeField'),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 15, color: context.c.muted),
                onPressed: () => set([
                  for (final one in moving)
                    if (one != row) one,
                ]),
              ),
            ],
          ),
        if (tile + 1 < sheet.count && moving.every((m) => m['tile'] != tile))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => set([
                ...moving,
                {'tile': tile, 'count': 2, 'ms': 200},
              ]),
              icon: CellView(sheet, tile, scale: scale),
              label: Text(context.t('addMoving')),
            ),
          ),
      ],
    );
  }
}

/// The tiles of a layer: what the brush draws, and which of them are solid.
class TilePalette extends StatefulWidget {
  final SceneEditor editor;
  final String asset;
  final List<int> solid, through;
  final void Function(String key, List<int> tiles) mark;
  const TilePalette(
    this.editor,
    this.asset,
    this.solid,
    this.through,
    this.mark, {
    super.key,
  });
  @override
  State<TilePalette> createState() => _TilePaletteState();
}

class _TilePaletteState extends State<TilePalette> {
  /// The field that a click on a tile changes instead of choosing it.
  String? _marks;
  SceneEditor get editor => widget.editor;

  @override
  Widget build(BuildContext context) {
    final c = context.c, sheet = editor.art[widget.asset];
    if (sheet == null) return const SizedBox();
    final scale = math.max(1, (24 / sheet.width).ceil()).toDouble();
    Widget tool(IconData icon, String tip, bool on, VoidCallback press) =>
        IconButton(
          tooltip: context.t(tip),
          visualDensity: VisualDensity.compact,
          onPressed: press,
          icon: Icon(icon, size: 18, color: on ? c.mint : c.muted),
        );
    void use(Brush? brush) {
      setState(() => _marks = null);
      editor.use(brush);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          children: [
            tool(
              Icons.near_me_outlined,
              'toolSelect',
              editor.brush == null && _marks == null,
              () => use(null),
            ),
            tool(
              Icons.brush_outlined,
              'toolBrush',
              editor.brush == Brush.draw,
              () => use(Brush.draw),
            ),
            tool(
              Icons.crop_square,
              'toolArea',
              editor.brush == Brush.area,
              () => use(Brush.area),
            ),
            tool(
              Icons.auto_fix_normal_outlined,
              'toolErase',
              editor.brush == Brush.erase,
              () => use(Brush.erase),
            ),
            for (final (key, icon, tip) in const [
              ('solid', Icons.shield_outlined, 'toolSolid'),
              ('through', Icons.vertical_align_top, 'toolThrough'),
            ])
              tool(icon, tip, _marks == key, () {
                editor.use(null);
                setState(() => _marks = _marks == key ? null : key);
              }),
          ],
        ),
        Text(
          context.t(switch (_marks) {
            'solid' => 'solidHint',
            'through' => 'throughHint',
            _ => 'brushHint',
          }),
          style: context.small,
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 3,
              runSpacing: 3,
              children: [
                for (var i = 0; i < math.min(sheet.count, 255); i++)
                  InkWell(
                    onTap: () {
                      if (_marks case final String key) {
                        final now = key == 'solid'
                            ? widget.solid
                            : widget.through;
                        widget.mark(
                          key,
                          now.contains(i)
                              ? [...now.where((n) => n != i)]
                              : ([...now, i]..sort()),
                        );
                      } else {
                        editor.pick(i);
                      }
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.black,
                        border: Border.all(
                          width: 2,
                          color: _marks == null && editor.tile == i
                              ? c.mint
                              : widget.solid.contains(i)
                              ? c.rose.withValues(
                                  alpha: _marks == 'solid' ? 1 : .5,
                                )
                              : widget.through.contains(i)
                              ? c.blue.withValues(
                                  alpha: _marks == 'through' ? 1 : .5,
                                )
                              : Colors.transparent,
                        ),
                      ),
                      child: CellView(sheet, i, scale: scale),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// One frame of a sheet.
class CellView extends StatelessWidget {
  final Sheet sheet;
  final int cell;
  final double scale;
  const CellView(this.sheet, this.cell, {super.key, this.scale = 1});
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(sheet.width * scale, sheet.height * scale),
    painter: _CellPainter(sheet, cell),
  );
}

class _CellPainter extends CustomPainter {
  final Sheet sheet;
  final int cell;
  const _CellPainter(this.sheet, this.cell);
  @override
  void paint(Canvas canvas, Size size) {
    if (cell >= sheet.count) return;
    canvas.drawImageRect(
      sheet.image,
      sheet.cell(cell),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.none,
    );
  }

  @override
  bool shouldRepaint(_CellPainter old) =>
      old.sheet != sheet || old.cell != cell;
}

/// The clips of an animation: frames, speed and when each one is shown.
class ClipsField extends StatefulWidget {
  final SceneEditor editor;
  final List<Json> clips;
  final ValueChanged<List<Json>> set;
  const ClipsField(this.editor, this.clips, this.set, {super.key});

  static Json fresh(SceneEditor editor, String name, String asset) => {
    for (final MapEntry(:key, value: spec)
        in (editor.catalog['clip'] as Json).entries)
      key: spec['new'],
    'name': name,
    'asset': asset,
  };

  @override
  State<ClipsField> createState() => _ClipsFieldState();
}

class _ClipsFieldState extends State<ClipsField> {
  int _open = 0, _step = 0;
  Timer? _timer;
  int _ms = 0;
  SceneEditor get editor => widget.editor;
  Json get clip => widget.clips[_open.clamp(0, widget.clips.length - 1)];

  void _play() {
    final int ms = clip['ms'];
    if (_ms == ms && _timer != null) return;
    _timer?.cancel();
    _ms = ms;
    _timer = Timer.periodic(
      Duration(milliseconds: math.max(16, ms)),
      (_) => setState(() => _step++),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _change(Json next) => widget.set([
    for (final c in widget.clips)
      if (c == clip)
        {...c, ...next}
      // The clip that comes next is known by its name.
      else if (next['name'] case final String name
          when c['next'] == clip['name'])
        {...c, 'next': name}
      else
        c,
  ]);

  @override
  Widget build(BuildContext context) {
    final c = context.c, clip = this.clip;
    final sheet = editor.art[clip['asset']];
    final frames = List<int>.from(clip['frames']);
    if (frames.length > 1) {
      _play();
    } else {
      _timer?.cancel();
      _timer = null;
    }
    final scale = sheet == null
        ? 1.0
        : math.max(1, (28 / sheet.height).floor()).toDouble();
    final Json fields = editor.catalog['clip'];
    Widget cell(int i, VoidCallback? press) => InkWell(
      onTap: press,
      child: Container(
        color: Colors.black,
        padding: const EdgeInsets.all(2),
        child: CellView(sheet!, i, scale: scale),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (i, one) in widget.clips.indexed)
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                label: Text(one['name'], style: const TextStyle(fontSize: 12)),
                selected: one == clip,
                onSelected: (_) => setState(() {
                  _open = i;
                  _step = 0;
                }),
              ),
            IconButton(
              tooltip: context.t('addClip'),
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.add, size: 17, color: c.muted),
              onPressed: () {
                final names = {for (final one in widget.clips) one['name']};
                var n = widget.clips.length + 1;
                while (names.contains('clip$n')) {
                  n++;
                }
                _open = widget.clips.length;
                widget.set([
                  ...widget.clips,
                  ClipsField.fresh(editor, 'clip$n', clip['asset']),
                ]);
              },
            ),
            if (widget.clips.length > 1)
              IconButton(
                tooltip: context.t('removeClip'),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.delete_outline, size: 17, color: c.muted),
                onPressed: () => widget.set([
                  for (final one in widget.clips)
                    if (one != clip)
                      {...one, if (one['next'] == clip['name']) 'next': null},
                ]),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (sheet != null) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                color: Colors.black,
                padding: const EdgeInsets.all(6),
                child: CellView(
                  sheet,
                  frames[_step % frames.length],
                  scale: scale * 2,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.t('clipFrames'), style: context.small),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 3,
                      runSpacing: 3,
                      children: [
                        for (final (i, frame) in frames.indexed)
                          cell(
                            frame,
                            frames.length == 1
                                ? null
                                : () =>
                                      _change({'frames': frames..removeAt(i)}),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(context.t('allFrames'), style: context.small),
          const SizedBox(height: 3),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 110),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 3,
                runSpacing: 3,
                children: [
                  for (var i = 0; i < math.min(sheet.count, 256); i++)
                    cell(i, () => _change({'frames': frames..add(i)})),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Pair(
          context.t('name'),
          ValueField(
            value: clip['name'],
            commit: (name) => _change({'name': name}),
          ),
        ),
        Pair(
          context.t('f_asset'),
          _Landing(
            (what) => what.kind == 'art',
            (id) => _change({
              'asset': id,
              'frames': [0],
            }),
            Choice(
              clip['asset'],
              editor.bound(SceneEditor.graphic),
              (id) => _change({
                'asset': id,
                'frames': [0],
              }),
            ),
          ),
        ),
        Pair(
          context.t('f_ms'),
          ValueField(
            value: '${clip['ms']}',
            number: true,
            commit: (text) => _change({'ms': int.parse(text)}),
          ),
        ),
        Pair(
          context.t('f_clip.when'),
          Choice(clip['when'], {
            null: context.t('byScript'),
            for (final String v in fields['when']['values'])
              v: _word(context, 'v_$v', v),
          }, (next) => _change({'when': next})),
        ),
        Pair(
          context.t('f_loop'),
          Align(
            alignment: Alignment.centerLeft,
            child: Checkbox(
              value: clip['loop'] == true,
              onChanged: (next) => _change({'loop': next}),
            ),
          ),
        ),
        if (clip['loop'] != true)
          Pair(
            context.t('f_next'),
            Choice(clip['next'], {
              null: context.t('noParent'),
              for (final one in widget.clips)
                if (one != clip) one['name']: one['name'],
            }, (next) => _change({'next': next})),
          ),
        Pair(
          context.t('f_sound'),
          _Landing(
            (what) => editor.bound(['sample']).containsKey(what.id),
            (id) => _change({'sound': id}),
            Choice(clip['sound'], {
              null: context.t('noParent'),
              ...editor.bound(['sample']),
            }, (next) => _change({'sound': next})),
          ),
        ),
      ],
    );
  }
}

/// A value typed by hand. It is taken on Enter or when the field is left, and
/// Escape brings the old one back.
class ValueField extends StatefulWidget {
  final String value;
  final bool number, empty;
  final TextStyle? style;
  final ValueChanged<String> commit;
  const ValueField({
    super.key,
    required this.value,
    required this.commit,
    this.number = false,
    this.empty = false,
    this.style,
  });
  @override
  State<ValueField> createState() => _ValueFieldState();
}

class _ValueFieldState extends State<ValueField> {
  late final _text = TextEditingController(text: widget.value);
  late final _focus = FocusNode()..addListener(_left);

  void _left() {
    if (!_focus.hasFocus) _commit();
  }

  String? _sent; // on its way to the scene

  void _commit() {
    final text = _text.text.trim();
    if (text == (_sent ?? widget.value)) return;
    if (text.isEmpty && !widget.empty ||
        widget.number && int.tryParse(text) == null) {
      _text.text = widget.value;
    } else {
      _sent = text;
      widget.commit(widget.number ? '${int.parse(text)}' : text);
    }
  }

  @override
  void didUpdateWidget(ValueField old) {
    super.didUpdateWidget(old);
    _sent = null;
    // Also after a refused edit: the field shows what the scene holds.
    if (!_focus.hasFocus || old.value != widget.value) {
      _text.text = widget.value;
    }
  }

  @override
  void dispose() {
    // Selecting another object ends the editing of this one.
    _focus.removeListener(_left);
    _commit();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () {
        _text.text = widget.value;
        _focus.unfocus();
      },
    },
    child: TextField(
      controller: _text,
      focusNode: _focus,
      onSubmitted: (_) => _commit(),
      style: widget.style ?? TextStyle(fontSize: 13, color: context.c.text),
      inputFormatters: [
        if (widget.number)
          FilteringTextInputFormatter.allow(RegExp(r'^-?\d{0,10}')),
      ],
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: 6),
      ),
    ),
  );
}
