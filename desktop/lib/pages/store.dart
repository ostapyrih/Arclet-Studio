import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'account.dart';

/// Everything between a game on this computer and a game in the Store: its
/// project on the server, the Store page, builds for each console and reviews.
class StorePage extends StatefulWidget {
  final Studio studio;

  /// Versions, builds and the review instead of the page players see.
  final bool versions;
  const StorePage(this.studio, {super.key, this.versions = false});
  @override
  State<StorePage> createState() => _StorePageState();
}

class _StorePageState extends State<StorePage> {
  Studio get studio => widget.studio;
  Json? get release => studio.release;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    studio.readListing();
    studio.refreshAccount();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (studio.serverBuilding) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 30),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.t(title), style: context.heading),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );

  /// A step on the server. Its answer comes with the next `release` event.
  Widget _action(
    String label,
    String action, {
    bool on = true,
    bool main = true,
  }) {
    final now = studio.sending == action;
    final VoidCallback? run = on && studio.sending == null
        ? () => studio.ask(action)
        : null;
    final child = Text(now ? context.t('sending') : label);
    return main
        ? FilledButton(onPressed: run, child: child)
        : OutlinedButton(onPressed: run, child: child);
  }

  // The project on the server

  List<Widget> _project() {
    if (studio.account['signedIn'] != true) return [SignIn(studio)];
    final row = release;
    if (row == null) return [const LinearProgressIndicator()];
    final Json? project = row['project'];
    final String? published = project?['published'];
    return [
      if (project != null) ...[
        Text(
          published == null
              ? context.t('cloudOut')
              : context.t('cloudIn', [published]),
        ),
        if (project['owned'] != true)
          Text(context.t('cloudTester'), style: context.small),
      ] else if (row.containsKey('project')) ...[
        Text(context.t('cloudNone', [row['game']])),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _action(context.t('cloudCreate'), 'create'),
            if (_others.isNotEmpty)
              MenuAnchor(
                menuChildren: [
                  for (final other in _others)
                    MenuItemButton(
                      onPressed: () => _link(other),
                      child: Text('${other['title']} (${other['game']})'),
                    ),
                ],
                builder: (context, menu, _) => OutlinedButton(
                  onPressed: studio.sending == null && !studio.busy
                      ? () => menu.isOpen ? menu.close() : menu.open()
                      : null,
                  child: Text(
                    context.t(studio.sending == 'link' ? 'sending' : 'link'),
                  ),
                ),
              ),
          ],
        ),
      ],
      if (row['reason'] case final String text)
        // The website changed while the author was choosing: compare again.
        Problem(
          text.startsWith('conflict on ') ? context.t('syncAgain') : text,
        ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          OutlinedButton(
            onPressed: studio.sending == null ? studio.refreshAccount : null,
            child: Text(context.t('refresh')),
          ),
          if (project != null)
            OutlinedButton(
              onPressed: () => browse(row['page']),
              child: Text(context.t('openConsole')),
            ),
          TextButton(
            onPressed: studio.sending == null ? studio.signOut : null,
            child: Text(context.t('signOut')),
          ),
        ],
      ),
    ];
  }

  /// Projects of this account that the open game may become.
  List<Json> get _others => [
    for (final row in studio.cloud ?? const <Json>[])
      if (row['owned'] == true && row['game'] != release?['game']) row,
  ];

  Future<void> _link(Json other) async {
    if (await confirm(
      context,
      title: studio.t('linkTitle', [other['title']]),
      text: studio.t('linkText', [release?['game'], other['game']]),
      action: studio.t('linkDo'),
      cancel: studio.t('cancel'),
    )) {
      await studio.ask('link', {'game': other['game']});
    }
  }

  // Differences with the server

  String _field(String field) {
    final short = field.replaceFirst(RegExp(r'^(manifest|text|media)\.'), '');
    final key = const {
      'name.en': 'nameEn',
      'name.uk': 'nameUk',
      'description.en': 'aboutEn',
      'description.uk': 'aboutUk',
    }[short];
    if (key != null) return context.t(key);
    return const {
          'author',
          'genre',
          'version',
          'icon',
          'cover',
          'screenshots',
        }.contains(short)
        ? context.t(short)
        : short;
  }

  String _value(Json row, String side) {
    final value = row[side];
    final String field = row['field'];
    if (_empty(value)) return context.t('syncNothing');
    if (field.startsWith('media.')) {
      return context.t('syncPictures', [value is List ? value.length : 1]);
    }
    if (field == 'manifest.genre') return context.t('g_$value');
    return value is String ? value : jsonEncode(value);
  }

  static bool _empty(Object? value) =>
      value == null || value == '' || value is List && value.isEmpty;

  /// A field changed on both sides: the author chooses which value stays.
  Widget _conflict(Json row) {
    final String field = row['field'];
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_field(field)),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final side in const ['local', 'remote'])
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.t(side == 'local' ? 'syncHere' : 'syncServer'),
                        style: context.small,
                      ),
                      Text(
                        _value(row, side),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            emptySelectionAllowed: true,
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: 'local',
                label: Text(context.t('syncLocal')),
              ),
              ButtonSegment(
                value: 'remote',
                label: Text(context.t('syncRemote')),
              ),
            ],
            selected: {?studio.sides[field]},
            onSelectionChanged: (side) => setState(() {
              side.isEmpty
                  ? studio.sides.remove(field)
                  : studio.sides[field] = side.single;
            }),
          ),
        ],
      ),
    );
  }

  /// A field only one side changed, with the value both will have.
  Widget _change(Json row) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    child: Row(
      children: [
        SizedBox(
          width: 190,
          child: Text(_field(row['field']), style: context.small),
        ),
        Expanded(
          child: Text(
            _value(row, row['change'] == 'send' ? 'local' : 'remote'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );

  List<Widget> _sync(Json page) {
    // An absent text and an empty one look the same to the author.
    final rows = studio.differences
        ?.where((r) => !_empty(r['local']) || !_empty(r['remote']))
        .toList();
    final free = studio.sending == null;
    return [
      if (rows != null) ...[
        if (rows.isEmpty)
          Text(context.t('syncSame'))
        else
          for (final (change, title) in const [
            ('conflict', 'syncConflict'),
            ('take', 'syncTake'),
            ('send', 'syncSend'),
          ])
            if (rows.where((r) => r['change'] == change).toList()
                case final group when group.isNotEmpty) ...[
              Text(context.t(title), style: context.small),
              const SizedBox(height: 6),
              _list([
                for (final row in group)
                  change == 'conflict' ? _conflict(row) : _change(row),
              ]),
              const SizedBox(height: 14),
            ],
      ],
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (rows != null && rows.isNotEmpty)
            FilledButton(
              onPressed:
                  free &&
                      rows.every(
                        (r) =>
                            r['change'] != 'conflict' ||
                            studio.sides.containsKey(r['field']),
                      )
                  ? () => studio.ask('sync', {
                      'prefer': {...studio.sides},
                    })
                  : null,
              child: Text(
                context.t(studio.sending == 'sync' ? 'sending' : 'storeSync'),
              ),
            ),
          _action(
            context.t('compare'),
            'compare',
            main: rows == null && (page['missing'] as List).isEmpty,
          ),
        ],
      ),
    ];
  }

  // The Store page

  Future<void> _choose(String slot) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PNG, JPEG', extensions: ['png', 'jpg', 'jpeg']),
      ],
    );
    if (file != null) await studio.addPicture(slot, file.path);
  }

  Widget _picture(String path, double width, VoidCallback remove) {
    final c = context.c, file = File('${studio.path}/$path');
    return Stack(
      children: [
        Container(
          width: width,
          height: 96,
          decoration: BoxDecoration(
            color: c.raised,
            border: Border.all(color: c.line),
            borderRadius: BorderRadius.circular(8),
          ),
          clipBehavior: Clip.antiAlias,
          // From memory: a replaced picture keeps its name.
          child: file.existsSync()
              ? Image.memory(
                  file.readAsBytesSync(),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) =>
                      Icon(Icons.broken_image_outlined, color: c.rose),
                )
              : Icon(Icons.broken_image_outlined, color: c.rose),
        ),
        Positioned(
          right: 2,
          top: 2,
          child: IconButton(
            tooltip: context.t('removePicture'),
            visualDensity: VisualDensity.compact,
            onPressed: remove,
            icon: const Icon(Icons.close, size: 16),
          ),
        ),
      ],
    );
  }

  Widget _pictures(Json page) {
    final List shots = page['screenshots'];
    Widget group(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.t(title), style: context.small),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          ),
        ],
      ),
    );
    Widget choose(String slot) => OutlinedButton(
      onPressed: () => _choose(slot),
      child: Text(context.t('addPicture')),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (slot, width) in [('icon', 96.0), ('cover', 192.0)])
          group(slot, [
            if (page[slot] case final String path)
              _picture(path, width, () => studio.writeListing({slot: null})),
            choose(slot),
          ]),
        group('screenshots', [
          for (final String path in shots)
            _picture(
              path,
              128,
              () => studio.writeListing({
                'screenshots': [...shots.where((p) => p != path)],
              }),
            ),
          if (shots.length < 6) ...[
            choose('screenshot'),
            Tooltip(
              message: context.t('takeShotHint'),
              child: OutlinedButton(
                onPressed: studio.capture,
                child: Text(context.t('takeShot')),
              ),
            ),
          ],
        ]),
      ],
    );
  }

  List<Widget> _page(Json page) {
    Field field(
      String label,
      String text,
      Json Function(String) value, {
      int lines = 1,
    }) => Field(
      key: ValueKey(label),
      label: context.t(label),
      text: text,
      refused: studio.refused(value('')),
      lines: lines,
      save: (text) => studio.writeListing(value(text)),
    );
    Widget pair(Widget a, Widget b) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: a),
          const SizedBox(width: 14),
          Expanded(child: b),
        ],
      ),
    );
    final Json name = page['name'], about = page['description'];
    final List missing = page['missing'];
    return [
      Text(context.t('storeKept'), style: context.small),
      const SizedBox(height: 16),
      pair(
        field(
          'nameEn',
          name['en'],
          (v) => {
            'name': {'en': v},
          },
        ),
        field(
          'nameUk',
          name['uk'],
          (v) => {
            'name': {'uk': v},
          },
        ),
      ),
      pair(
        field(
          'aboutEn',
          about['en'],
          (v) => {
            'description': {'en': v},
          },
          lines: 4,
        ),
        field(
          'aboutUk',
          about['uk'],
          (v) => {
            'description': {'uk': v},
          },
          lines: 4,
        ),
      ),
      pair(
        field('author', page['author'], (v) => {'author': v}),
        InputDecorator(
          decoration: InputDecoration(labelText: context.t('genre')),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              isDense: true,
              isExpanded: true,
              value: page['genre'],
              hint: Text(context.t('genreNone')),
              items: [
                for (final String genre in page['genres'])
                  DropdownMenuItem(
                    value: genre,
                    child: Text(context.t('g_$genre')),
                  ),
              ],
              onChanged: (value) => studio.writeListing({'genre': value}),
            ),
          ),
        ),
      ),
      _pictures(page),
      const SizedBox(height: 18),
      if (missing.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            context.t('missing', [
              missing.map((m) => context.t('m_$m')).join(', '),
            ]),
            style: context.small,
          ),
        ),
      if (_mine) ..._sync(page),
    ];
  }

  bool get _mine =>
      studio.account['signedIn'] == true &&
      release?['project']?['owned'] == true;

  // Builds and reviews

  static String next(String version) {
    final parts = version.split('.').map(int.tryParse).toList();
    if (parts.length != 3 || parts.contains(null)) return version;
    return '${parts[0]}.${parts[1]}.${parts[2]! + 1}';
  }

  Widget _target(Json row) {
    final c = context.c;
    final String status = row['status'];
    final String? error = row['error'];
    final working = const {'queued', 'building'}.contains(status);
    final since = studio.buildSince[row['target']];
    final waited = !working || since == null
        ? Duration.zero
        : DateTime.now().difference(since);
    final clock =
        '${waited.inMinutes}:${'${waited.inSeconds % 60}'.padLeft(2, '0')}';
    final tile = ListTile(
      leading: Icon(
        const {
              'built': Icons.check_circle_outline,
              'failed': Icons.error_outline,
            }[status] ??
            Icons.hourglass_top_rounded,
        size: 20,
        color: status == 'built'
            ? c.mint
            : status == 'failed'
            ? c.rose
            : c.muted,
      ),
      title: Text(row['target']),
      subtitle: working
          ? Text(
              context.t(
                waited.inMinutes >= 6
                    ? 'buildsLate'
                    : status == 'queued'
                    ? 'stepQueued'
                    : 'stepBuilding',
              ),
              style: context.small,
            )
          : error == null
          ? null
          : SelectableText(error, maxLines: 12, style: context.mono),
      trailing: Text(
        context.t(status == 'failed' ? 'buildFailed' : status, [
              row['bytes'] ?? 0,
            ]) +
            (working ? ' · $clock' : ''),
      ),
    );
    return working
        ? Column(children: [tile, const LinearProgressIndicator(minHeight: 2)])
        : tile;
  }

  Widget _list(List<Widget> rows) => Card(
    child: Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const Divider(),
          row,
        ],
      ],
    ),
  );

  List<Widget> _version(Json page) {
    final String version = page['version'];
    final here = release?['version'] == version ? release : null;
    final List targets = here?['targets'] ?? const [];
    final changed = here?['changed'] == true;
    return [
      Row(
        children: [
          SizedBox(
            width: 160,
            child: Field(
              key: const ValueKey('version'),
              label: context.t('version'),
              text: version,
              save: _setVersion,
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: studio.sending == null
                ? () => _setVersion(next(version))
                : null,
            child: Text(context.t('raise', [next(version)])),
          ),
        ],
      ),
      const SizedBox(height: 14),
      if (targets.isEmpty)
        Text(context.t('buildsNone', [version]), style: context.small)
      else ...[
        _list([for (final row in targets) _target(row)]),
        if (changed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(context.t('buildsChanged'), style: context.small),
          ),
      ],
      const SizedBox(height: 12),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _action(
            context.t('upload', [version]),
            'upload',
            on: here != null && targets.isEmpty,
            main: targets.isEmpty,
          ),
          if (targets.any((t) => t['status'] == 'failed'))
            _action(context.t('rebuild'), 'rebuild', main: false),
        ],
      ),
      const SizedBox(height: 6),
      Text(context.t('uploadHint'), style: context.small),
    ];
  }

  Future<bool> _setVersion(String version) async {
    final done = await studio.writeListing({'version': version});
    if (done) await studio.refreshAccount();
    return done;
  }

  List<Widget> _review(Json page) {
    final String version = page['version'];
    final List reviews = release?['project']?['reviews'] ?? const [];
    final List targets = release?['targets'] ?? const [];
    final ready =
        release?['version'] == version &&
        targets.isNotEmpty &&
        targets.every((t) => t['status'] == 'built') &&
        !reviews.any(
          (r) =>
              r['version'] == version &&
              const {'review', 'approved', 'published'}.contains(r['status']),
        );
    return [
      if (reviews.isNotEmpty) ...[
        _list([
          for (final Json row in reviews)
            ListTile(
              title: Text(
                row['kind'] == 'listing'
                    ? context.t('k_listing')
                    : context.t('k_build', [row['version'] ?? '']),
              ),
              subtitle: row['comment'] == null
                  ? null
                  : SelectableText(row['comment']),
              trailing: Tag(
                context.t('r_${row['status']}'),
                row['status'] == 'changes' ? context.c.rose : context.c.mint,
              ),
            ),
        ]),
        const SizedBox(height: 12),
      ],
      FilledButton(
        onPressed: ready && studio.sending == null
            ? () async {
                if (await confirm(
                  context,
                  title: studio.t('submitTitle', [version]),
                  text: studio.t('submitText'),
                  action: studio.t('submit'),
                  cancel: studio.t('cancel'),
                )) {
                  await studio.ask('submit');
                }
              }
            : null,
        child: Text(
          context.t(studio.sending == 'submit' ? 'sending' : 'submit'),
        ),
      ),
      const SizedBox(height: 6),
      Text(context.t('reviewNote'), style: context.small),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final page = studio.listing;
    return PageFrame(
      title: context.t(widget.versions ? 'versions' : 'store'),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _section('project', _project()),
                  if (page != null) ...[
                    if (!widget.versions)
                      _section('storePage', _page(page))
                    else if (_mine) ...[
                      _section('version', _version(page)),
                      _section('review', _review(page)),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A text saved when it is left or confirmed.
class Field extends StatefulWidget {
  final String label, text;
  final int lines;

  /// What was typed here before and could not be saved.
  final String? refused;
  final Future<bool> Function(String text) save;
  const Field({
    super.key,
    required this.label,
    required this.text,
    required this.save,
    this.refused,
    this.lines = 1,
  });
  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  late final text = TextEditingController(text: widget.refused ?? widget.text);
  late final focus = FocusNode()..addListener(_left);

  void _left() {
    if (!focus.hasFocus) _save();
  }

  Future<void> _save() async {
    if (text.text.trim() == widget.text && !_refused) return;
    // What was typed stays, so the author can correct it.
    final done = await widget.save(text.text.trim());
    if (mounted) setState(() => _refused = !done);
  }

  late bool _refused = widget.refused != null;

  @override
  void didUpdateWidget(Field old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text && !focus.hasFocus && !_refused) {
      text.text = widget.text;
    }
  }

  @override
  void dispose() {
    // Leaving the page is leaving the field.
    if (focus.hasFocus) _save();
    focus.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: text,
    focusNode: focus,
    minLines: widget.lines,
    maxLines: widget.lines,
    onSubmitted: widget.lines == 1 ? (_) => _save() : null,
    decoration: InputDecoration(
      labelText: widget.label,
      errorText: _refused ? context.t('notSaved') : null,
    ),
  );
}
