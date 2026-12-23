import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core.dart';
import '../listen.dart';
import '../sheet.dart';
import '../space.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

/// One file of the game as an asset: its settings, and what the console gets.
class AssetView extends StatefulWidget {
  final Studio studio;
  final Json file;

  /// The file itself, for what has no picture of its own.
  final Widget source;
  const AssetView(this.studio, this.file, this.source, {super.key});
  @override
  State<AssetView> createState() => _AssetViewState();
}

class _AssetViewState extends State<AssetView> {
  Studio get studio => widget.studio;
  int _which = 0;

  /// The settings on the screen. [_saved] is the entry they started from.
  Json? _draft, _saved, _result;
  String? _error;
  final _sheets = <String, Sheet>{};
  int _request = 0, _reset = 0;
  Timer? _wait;
  bool _working = false;

  List<Json> get _assets => List<Json>.from(widget.file['assets']);
  bool get _dirty => jsonEncode(_draft) != jsonEncode(_saved);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AssetView old) {
    super.didUpdateWidget(old);
    if (old.file != widget.file) {
      // Coming back to the window must not throw away unsaved settings.
      final same = old.file['path'] == widget.file['path'];
      if (!same) _which = 0;
      if (!same ||
          !_dirty ||
          jsonEncode(old.file['assets']) != jsonEncode(widget.file['assets'])) {
        _load();
      }
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _request++;
    _drop();
    super.dispose();
  }

  void _drop() {
    for (final sheet in _sheets.values) {
      sheet.image.dispose();
    }
    _sheets.clear();
  }

  void _load() {
    _wait?.cancel();
    _reset++;
    final assets = _assets;
    if (_which >= assets.length) _which = 0;
    if (assets.isEmpty) {
      _draft = _saved = null;
      _show(null, null);
      return;
    }
    final row = assets[_which];
    _saved = row['entry'];
    _draft = jsonDecode(jsonEncode(_saved));
    _show(row['result'], row['error']);
  }

  /// Decodes what [result] draws, and only then replaces the old picture.
  Future<void> _show(Json? result, String? error) async {
    final request = ++_request;
    final next = <String, Sheet>{};
    if (result != null) {
      final type = _draft?['type'], variants = result['variants'] as Json?;
      if (type == 'texture' && result['texture'] != null) {
        next['color'] = await Sheet.texture(Texture3(result['texture']));
      } else if (type == 'font') {
        next['font'] = await Sheet.font(result, 0xffff);
      } else if (variants != null) {
        final List? palette = result['palette'];
        next['color'] = await Sheet.sprite(variants['color'], palette, false);
        next['mono'] = await Sheet.sprite(
          variants['mono'] ?? variants['color'],
          palette,
          true,
        );
      }
    }
    if (request != _request || !mounted) {
      for (final sheet in next.values) {
        sheet.image.dispose();
      }
      return;
    }
    setState(() {
      // A mistake in the settings keeps the last good picture.
      if (result != null || _draft == null) {
        final old = _sheets.values.toList();
        _sheets
          ..clear()
          ..addAll(next);
        _result = result;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final sheet in old) {
            sheet.image.dispose();
          }
        });
      }
      _error = error;
    });
  }

  void _set(String key, Object? value) {
    setState(() {
      if (value == null) {
        _draft!.remove(key);
      } else {
        _draft![key] = value;
      }
    });
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 250), _preview);
  }

  Future<void> _preview() async {
    final request = ++_request;
    try {
      final result = await studio.assetPreview(_draft!, _saved?['name']);
      if (request == _request) await _show(result, null);
    } catch (e) {
      if (request == _request && mounted) await _show(null, errorText(e));
    }
  }

  Future<void> _run(Future<String?> Function() work) async {
    _wait?.cancel();
    setState(() => _working = true);
    final error = await work();
    if (!mounted) return;
    setState(() {
      _working = false;
      if (error != null) _error = error;
    });
  }

  Future<void> _apply() => _run(
    () => studio.assetChange('asset.apply', {
      'entry': _draft,
      'name': ?_saved?['name'],
    }),
  );

  Future<void> _use() => _run(() async {
    final (entry, error) = await studio.assetPropose(widget.file['path']);
    if (error != null) return error;
    if (entry != null) {
      return studio.assetChange('asset.apply', {'entry': entry});
    }
    // A map with several tile sets: the player of this form chooses one.
    final sprites = List<String>.from(widget.file['sprites']);
    if (sprites.isEmpty) return mounted ? context.t('mapNeedsTiles') : null;
    setState(() {
      _draft = {
        'type': 'tilemap',
        'name': _symbol,
        'file': widget.file['path'],
        'tiles': sprites.first,
      };
      _reset++;
    });
    await _preview();
    return null;
  });

  String get _symbol {
    final name = (widget.file['path'] as String).split('/').last;
    final text = name
        .split('.')
        .first
        .replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
    return text.startsWith(RegExp('[0-9]')) ? '_$text' : text;
  }

  void _type(String type) {
    final size = widget.file['size'] as List?;
    setState(() {
      _draft = {
        'type': type,
        'name': _draft!['name'],
        'file': _draft!['file'],
        if (type == 'sprite') ...{'bpp': 4, 'transparent': 0},
        if (type == 'image' && size != null)
          'size': [for (final int n in size) n.clamp(1, 256)],
      };
      _reset++;
    });
    _preview();
  }

  // Settings

  Widget _row(String label, Widget field) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(child: Text(context.t(label), style: context.small)),
        const SizedBox(width: 8),
        SizedBox(width: 128, child: field),
      ],
    ),
  );

  Widget _text(String id, String value, void Function(String) set) =>
      TextFormField(
        key: ValueKey('$_reset $id'),
        initialValue: value,
        onChanged: set,
        style: TextStyle(fontSize: 13, color: context.c.text),
        decoration: const InputDecoration(isDense: true),
      );

  Widget _number(String id, int value, void Function(int) set) => TextFormField(
    key: ValueKey('$_reset $id'),
    initialValue: '$value',
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(5),
    ],
    onChanged: (text) {
      final number = int.tryParse(text);
      if (number != null) set(number);
    },
    style: TextStyle(fontSize: 13, color: context.c.text),
    decoration: const InputDecoration(isDense: true),
  );

  Widget _pair(String key, List value) {
    List now() => List.of(_draft![key] ?? value);
    return Row(
      children: [
        Expanded(
          child: _number('$key 0', value[0], (n) => _set(key, now()..[0] = n)),
        ),
        Text(' × ', style: context.small),
        Expanded(
          child: _number('$key 1', value[1], (n) => _set(key, now()..[1] = n)),
        ),
      ],
    );
  }

  Widget _choice<T>(T value, Map<T, String> items, ValueChanged<T> set) =>
      DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          isExpanded: true,
          style: TextStyle(fontSize: 13, color: context.c.text),
          items: [
            for (final MapEntry(:key, :value) in items.entries)
              DropdownMenuItem(
                value: key,
                child: Text(value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => set(value as T),
        ),
      );

  Widget _flag(String key) => Align(
    alignment: Alignment.centerLeft,
    child: SizedBox(
      height: 24,
      width: 24,
      child: Checkbox(
        value: _draft![key] ?? false,
        onChanged: (on) => _set(key, on! ? true : null),
      ),
    ),
  );

  Widget _transparent() {
    final int depth = _draft!['bpp'] ?? 4, index = _draft!['transparent'] ?? 0;
    final List palette = _result?['palette'] ?? defaultPalette;
    final color = index < palette.length && index < 1 << depth
        ? palette[index] as int
        : null;
    return Row(
      children: [
        Expanded(
          child: _number('transparent', index, (n) => _set('transparent', n)),
        ),
        const SizedBox(width: 8),
        _Swatch(color),
      ],
    );
  }

  /// How the picture looks on a one-colour screen.
  List<Widget> _mono(Json draft) {
    final own = draft['mono_file'] as String?;
    final int? threshold = draft['mono_threshold'];
    final pictures = {
      ?own,
      for (final Json f in studio.files?['entries'] ?? const [])
        if ('${f['path']}'.toLowerCase().endsWith('.png') &&
            f['path'] != draft['file'])
          f['path'] as String,
    };
    return [
      _row(
        'monoPicture',
        _choice<String>(
          own ?? '',
          {
            '': context.t('monoMade'),
            for (final path in pictures) path: path.split('/').last,
          },
          (path) {
            _draft!.remove('mono_dither');
            _draft!.remove('mono_threshold');
            _set('mono_file', path == '' ? null : path);
          },
        ),
      ),
      if (own == null) ...[
        _row(
          'monoAuto',
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              height: 24,
              width: 24,
              child: Checkbox(
                value: threshold == null && draft['mono_dither'] != true,
                onChanged: (on) {
                  _reset++;
                  _draft!.remove('mono_dither');
                  _set('mono_threshold', on! ? null : 128);
                },
              ),
            ),
          ),
        ),
        if (threshold != null || draft['mono_dither'] == true) ...[
          _row(
            'threshold',
            _number(
              'mono_threshold',
              threshold ?? 128,
              (n) => _set('mono_threshold', n.clamp(1, 255)),
            ),
          ),
          _row('dither', _flag('mono_dither')),
        ],
      ],
    ];
  }

  List<Widget> _fields(Json draft) {
    final types = List<String>.from(widget.file['types']);
    final List size = widget.file['size'] ?? const [1, 1];
    final depth = {4: context.t('colors16'), 8: context.t('colors256')};
    return [
      _row('assetName', _text('name', draft['name'], (v) => _set('name', v))),
      if (types.length > 1 && types.contains(draft['type']))
        _row(
          'assetType',
          _choice<String>(draft['type'], {
            for (final type in types) type: context.t('type_$type'),
          }, _type),
        ),
      if (draft['type'] == 'sprite') ...[
        _row('frame', _pair('frame', draft['frame'] ?? size)),
        _row(
          'depth',
          _choice<int>(draft['bpp'] ?? 4, depth, (bpp) {
            if (bpp == 4 && (draft['transparent'] ?? 0) > 15) {
              _reset++;
              _draft!['transparent'] = 0;
            }
            _set('bpp', bpp);
          }),
        ),
        _row('transparent', _transparent()),
        ..._mono(draft),
      ],
      if (draft['type'] == 'image') ...[
        _row('sizeColor', _pair('size', draft['size'] ?? size)),
        _row(
          'sizeMono',
          _pair('mono_size', draft['mono_size'] ?? draft['size'] ?? size),
        ),
        _row(
          'fit',
          _choice<String>(draft['fit'] ?? 'contain', {
            for (final fit in ['contain', 'cover', 'stretch'])
              fit: context.t('fit_$fit'),
          }, (fit) => _set('fit', fit)),
        ),
        _row(
          'depth',
          _choice<int>(draft['bpp'] ?? 4, depth, (bpp) => _set('bpp', bpp)),
        ),
        ..._mono(draft),
      ],
      if (draft['type'] == 'texture') ...[
        _row('smooth', _flag('smooth')),
        _row('clamp', _flag('clamp')),
      ],
      if (draft['type'] == 'model') ...[
        _row(
          'modelScale',
          _text('scale', '${draft['scale'] ?? 1}', (text) {
            final value = num.tryParse(text.replaceFirst(',', '.'));
            if (value != null) _set('scale', value);
          }),
        ),
        for (final String name in {
          ...?(draft['materials'] as Json?)?.keys,
          for (final m in _result?['model']?['materials'] ?? const [])
            m['name'] as String,
        })
          ..._material(name),
      ],
      if (draft['type'] == 'tilemap')
        _row(
          'tiles',
          _choice<String?>(draft['tiles'], {
            for (final name in {
              ...List<String>.from(widget.file['sprites']),
              draft['tiles'] as String,
            })
              name: name,
          }, (name) => _set('tiles', name)),
        ),
      if (draft['type'] == 'sample') ...[
        _row(
          'maxRate',
          _number(
            'max_rate',
            draft['max_rate'] ?? 11025,
            (n) => _set('max_rate', n),
          ),
        ),
        _row('stereo', _flag('stereo')),
        _row('loop', _flag('loop')),
      ],
    ];
  }

  /// The settings of one material of a model.
  List<Widget> _material(String name) {
    final Json all = _draft!['materials'] ?? const <String, dynamic>{};
    final Json now = all[name] ?? const <String, dynamic>{};
    void set(String key, Object? value) => _set('materials', {
      for (final e in {name: now, ...all}.entries)
        e.key: e.key != name
            ? e.value
            : ({...now, key: value}..removeWhere((_, v) => v == null)),
    });
    Widget flag(String key, bool usual) => Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        height: 24,
        width: 24,
        child: Checkbox(
          value: now[key] ?? usual,
          onChanged: (on) => set(key, on == usual ? null : on),
        ),
      ),
    );
    final hex = RegExp(r'^#[0-9a-fA-F]{6}$');
    return [
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 8),
        child: Text(context.t('material', [name]), style: context.heading),
      ),
      _row(
        'matColor',
        _text('$name color', now['color'] ?? '#ffffff', (text) {
          if (hex.hasMatch(text)) {
            set('color', text.toLowerCase() == '#ffffff' ? null : text);
          }
        }),
      ),
      _row(
        'matTexture',
        _choice<String?>(now['texture'], {
          null: context.t('noTexture'),
          for (final String t in {
            ...List<String>.from(widget.file['textures'] ?? const []),
            ?now['texture'],
          })
            t: t,
        }, (texture) => set('texture', texture)),
      ),
      _row(
        'matShading',
        _choice<String>(now['shading'] ?? 'flat', {
          for (final s in const ['unlit', 'flat', 'gouraud', 'phong'])
            s: context.t('shade_$s'),
        }, (s) => set('shading', s == 'flat' ? null : s)),
      ),
      _row(
        'matAlpha',
        _number(
          '$name alpha',
          now['alpha'] ?? 255,
          (n) => set('alpha', n == 255 ? null : n),
        ),
      ),
      _row('matGlow', flag('glow', false)),
      _row('matBack', flag('back', true)),
    ];
  }

  // The result

  Widget _screen(String label, Widget child) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: context.small),
        const SizedBox(height: 6),
        Expanded(child: child),
      ],
    ),
  );

  Widget _picture() {
    final c = context.c, result = _result, type = _draft?['type'];
    if (result == null) return widget.source;
    if (type == 'model' && result['model'] != null) return ModelView(result);
    final color = _sheets['color'], mono = _sheets['mono'];
    if (type == 'texture' && color != null) return SheetView(color);
    if (type == 'tilemap' && color != null && mono != null) {
      return MapView(studio.prefs.display == 'mono' ? mono : color, result);
    }
    if (color != null && mono != null) {
      return Column(
        children: [
          _screen('Color', SheetView(color)),
          const SizedBox(height: 10),
          _screen('Mono', SheetView(mono)),
        ],
      );
    }
    if (_sheets['font'] case final Sheet font) return SheetView(font);
    if (type == 'palette') {
      return SingleChildScrollView(
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final int color in result['palette']) _Swatch(color)],
        ),
      );
    }
    if (type == 'sample') return WaveView(result['peaks'], c.mint);
    if (type == 'strings') {
      return ListView(
        children: [
          for (final row in [
            {'key': '', 'en': 'English', 'uk': 'Українська'},
            ...List<Json>.from(result['strings']),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final column in ['key', 'en', 'uk'])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          row[column] ?? context.t('noTranslation'),
                          style: row[column] == null
                              ? context.small.copyWith(color: c.rose)
                              : row['key'] == '' || column == 'key'
                              ? context.small
                              : TextStyle(fontSize: 13, color: c.text),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    }
    return widget.source;
  }

  String _facts(Json result) {
    final parts = <String>[];
    switch (_draft?['type']) {
      case 'sprite':
        final Json sprite = result['variants']['color'];
        parts
          ..add('${sprite['width']} × ${sprite['height']}')
          ..add(context.t('frames', [sprite['frames']]));
      case 'texture':
        final Json texture = result['texture'];
        parts.add('${texture['width']} × ${texture['height']}');
      case 'model':
        final Json model = result['model'];
        final List low = model['low'], high = model['high'];
        parts
          ..add(context.t('triangles', [model['triangles']]))
          ..add(
            context.t('modelSize', [
              for (var i = 0; i < 3; i++) high[i] - low[i],
            ]),
          );
      case 'palette':
        parts.add(context.t('colorCount', [result['palette'].length]));
      case 'tilemap':
        parts.add('${result['columns']} × ${result['rows']}');
      case 'font':
        parts
          ..add('${result['width']} × ${result['height']}')
          ..add(context.t('glyphs', [result['codes'].length]));
      case 'sample':
        parts
          ..add(context.t('seconds', [result['seconds']]))
          ..add('${result['rate']} Hz');
      case 'song':
        parts
          ..add(context.t('seconds', [result['seconds']]))
          ..add(context.t('songRows', [result['rows'], result['channels']]));
      case 'strings':
        parts.add(context.t('textCount', [result['strings'].length]));
    }
    parts.add(context.t('bytes', [result['bytes']]));
    return parts.join(' · ');
  }

  Widget _panel() {
    final c = context.c, draft = _draft, result = _result, assets = _assets;
    final busy = _working || studio.busy;
    return ListView(
      padding: const EdgeInsets.only(right: 4, bottom: 16),
      children: [
        if (assets.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, row) in assets.indexed)
                  ChoiceChip(
                    label: Text(
                      '${row['entry']['name']} · '
                      '${context.t('type_${row['entry']['type']}')}',
                    ),
                    selected: i == _which,
                    onSelected: (_) => setState(() {
                      _which = i;
                      _load();
                    }),
                  ),
              ],
            ),
          ),
        if (draft == null) ...[
          Text(context.t('notInGame'), style: context.small),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy ? null : _use,
            child: Text(context.t('useInGame')),
          ),
        ] else ...[
          ..._fields(draft),
          const SizedBox(height: 4),
          if (result != null)
            Text(_facts(result), style: TextStyle(fontSize: 13, color: c.text)),
          if (_saved != null &&
              _error == null &&
              const {'sample', 'song'}.contains(draft['type']))
            Listen(studio, {'name': _saved!['name'], 'entry': draft}),
          for (final String warning in result?['warnings'] ?? const [])
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '⚠ $warning',
                style: context.small.copyWith(color: c.text),
              ),
            ),
        ],
        if (_error case final String error)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(error, style: context.small.copyWith(color: c.rose)),
          ),
        if (draft != null) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: busy || !_dirty || _error != null ? null : _apply,
                child: Text(context.t('apply')),
              ),
              if (_dirty)
                TextButton(
                  onPressed: busy ? null : () => setState(_load),
                  child: Text(context.t('undoChanges')),
                )
              else
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _run(
                          () => studio.assetChange('asset.remove', {
                            'name': _saved!['name'],
                          }),
                        ),
                  child: Text(context.t('removeAsset')),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget? _original() {
    final c = context.c, original = widget.file['original'] as Json?;
    if (original == null || original['changed'] != true) return null;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: original['source'],
              child: Text(
                context.t(
                  original['edited'] == true
                      ? 'originalBoth'
                      : 'originalChanged',
                ),
                style: TextStyle(fontSize: 13, color: c.text),
              ),
            ),
          ),
          TextButton(
            onPressed: _working || studio.busy
                ? null
                : () async {
                    if (original['edited'] == true &&
                        !await confirm(
                          context,
                          title: context.t('reimport'),
                          text: context.t('reimportText'),
                          action: context.t('reimport'),
                          cancel: context.t('cancel'),
                        )) {
                      return;
                    }
                    await _run(
                      () => studio.assetChange('asset.reimport', {
                        'path': widget.file['path'],
                      }),
                    );
                  },
            child: Text(context.t('reimport')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ?_original(),
      Expanded(
        child: LayoutBuilder(
          builder: (_, box) => box.maxWidth < 480
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: math.min(240, box.maxHeight * .4),
                      child: _picture(),
                    ),
                    const SizedBox(height: 12),
                    Expanded(child: _panel()),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _picture()),
                    const SizedBox(width: 18),
                    SizedBox(width: 250, child: _panel()),
                  ],
                ),
        ),
      ),
    ],
  );
}

/// One RGB565 colour, or a crossed box when the index has none.
class _Swatch extends StatelessWidget {
  final int? color;
  const _Swatch(this.color);
  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: context.c.line),
      color: switch (color) {
        final int v => Color.fromARGB(
          255,
          (v >> 11) * 255 ~/ 31,
          (v >> 5 & 63) * 255 ~/ 63,
          (v & 31) * 255 ~/ 31,
        ),
        _ => null,
      },
    ),
    child: color == null
        ? Icon(Icons.close, size: 14, color: context.c.muted)
        : null,
  );
}

/// A model as the console draws it, turned with the mouse.
class ModelView extends StatefulWidget {
  final Json result;
  const ModelView(this.result, {super.key});
  @override
  State<ModelView> createState() => _ModelViewState();
}

class _ModelViewState extends State<ModelView> {
  late Model3 _model;
  late Map<String, Texture3> _textures;
  late Colours _colours;
  double _yaw = 30, _pitch = -25, _zoom = 1;
  ui.Image? _image;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(ModelView old) {
    super.didUpdateWidget(old);
    if (old.result != widget.result) _read();
  }

  void _read() {
    _model = Model3(widget.result['model']);
    _textures = {
      for (final e in (widget.result['textures'] as Json).entries)
        e.key: Texture3(e.value),
    };
    _colours = Colours(
      List<int>.from(widget.result['palette'] ?? defaultPalette),
    );
    _paint();
  }

  Future<void> _paint() async {
    final request = ++_request;
    final next = await portrait(
      _model,
      _textures,
      _colours,
      240,
      yaw: _yaw,
      pitch: _pitch,
      zoom: _zoom,
    );
    if (!mounted || request != _request) return next.dispose();
    final old = _image;
    setState(() => _image = next);
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        _zoom = (_zoom * (event.scrollDelta.dy > 0 ? 1 / 1.2 : 1.2)).clamp(
          .4,
          2.0,
        );
        _paint();
      });
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (move) {
        _yaw += move.delta.dx * .6;
        _pitch = (_pitch - move.delta.dy * .6).clamp(-90, 90);
        _paint();
      },
      child: ColoredBox(
        color: Colors.black,
        child: SizedBox.expand(
          child: RawImage(
            image: _image,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.none,
          ),
        ),
      ),
    ),
  );
}
