import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../code.dart';
import '../canvas.dart';
import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'asset.dart';

const _icons = {
  'folder': Icons.folder_outlined,
  'scene': Icons.landscape_outlined,
  'prefab': Icons.widgets_outlined,
  'script': Icons.code_rounded,
  'image': Icons.image_outlined,
  'sound': Icons.music_note_outlined,
  'text': Icons.notes_rounded,
  'file': Icons.insert_drive_file_outlined,
};

/// Opens a file of the project with the program the computer has for it.
Future<void> _external(String path) async {
  final (command, arguments) = Platform.isWindows
      ? ('explorer', [path.replaceAll('/', r'\')])
      : (Platform.isMacOS ? 'open' : 'xdg-open', [path]);
  try {
    await Process.start(command, arguments, mode: ProcessStartMode.detached);
  } on ProcessException {
    // The path stays on the screen.
  }
}

/// The Project tree of the open game and what the selected entry holds.
class FilesPage extends StatefulWidget {
  final Studio studio;
  final VoidCallback? editScene;
  const FilesPage(this.studio, {super.key, this.editScene});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  Studio get studio => widget.studio;
  final _search = TextEditingController();
  final _keys = FocusNode();
  final _closed = <String>{};
  String _kind = 'all';
  String? _object;
  bool _dropping = false;

  List<Json> get _entries =>
      List<Json>.from(studio.files?['entries'] ?? const []);

  @override
  void initState() {
    super.initState();
    if (studio.core != null && studio.project != null) {
      studio.refreshFiles();
      studio.refreshGit();
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _look());
    }
  }

  Timer? _poll;
  int? _seen;
  bool _looking = false;

  /// Reads the tree again when another program or an agent changed the files.
  Future<void> _look() async {
    if (_looking || studio.busy || studio.files == null) return;
    _looking = true;
    try {
      final rows = <Object>[];
      Future<void> walk(Directory folder) async {
        await for (final entry in folder.list(followLinks: false)) {
          final name = entry.path.split(RegExp(r'[/\\]')).last;
          if (name.startsWith('.') || _unseen.contains(name)) continue;
          if (entry is Directory) {
            rows.add(entry.path);
            await walk(entry);
          } else if (entry is File) {
            final stat = await entry.stat();
            rows.add('${entry.path} ${stat.size} ${stat.modified}');
          }
          if (rows.length > 5000) return;
        }
      }

      await walk(Directory(studio.path!));
      final now = Object.hashAllUnordered(rows), before = _seen;
      _seen = now;
      if (before != null && before != now && mounted) {
        await studio.refreshFiles();
        await studio.refreshGit();
      }
    } on FileSystemException {
      // A file went away meanwhile; the next look sees the rest.
    } finally {
      _looking = false;
    }
  }

  static const _unseen = {
    'build',
    'dist',
    'studio',
    'node_modules',
    '__pycache__',
  };

  @override
  void dispose() {
    _poll?.cancel();
    _wait?.cancel();
    _search.dispose();
    _keys.dispose();
    super.dispose();
  }

  /// The folder a new entry goes to: the selected one, or its own place.
  String _folder(String kind) {
    final entry = studio.entry;
    final String path = entry?['path'] ?? '';
    final folder = entry?['kind'] == 'folder'
        ? path
        : path.contains('/')
        ? path.substring(0, path.lastIndexOf('/'))
        : '';
    if (studio.files?['scenes'] != true || kind == 'folder') return folder;
    final home = {'scene': 'scenes', 'script': 'scripts', 'asset': 'assets'};
    return folder.split('/').first == home[kind] ? folder : home[kind]!;
  }

  Future<void> _add(String kind) async {
    String? source;
    if (kind == 'asset') {
      final files = await openFiles();
      if (files.isEmpty || !mounted) return;
      if (files.length > 1) {
        return studio.importFiles([
          for (final file in files) file.path,
        ], _folder(kind));
      }
      source = files.single.path;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => Language(
        code: studio.prefs.code,
        child: NewEntry(studio, kind, _folder(kind), source),
      ),
    );
  }

  static const _kept = {'game.json', 'studio.json', 'assets.json'};

  bool _movable(Json entry) => studio.canAdd && !_kept.contains(entry['path']);

  Future<void> _rename(Json entry) => showDialog<void>(
    context: context,
    builder: (_) => Language(
      code: studio.prefs.code,
      child: RenameEntry(studio, entry['path']),
    ),
  );

  Future<void> _delete(Json entry) async {
    final String path = entry['path'];
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(studio.t('deleteTitle', [path])),
        content: SizedBox(width: 380, child: Text(studio.t('deleteText'))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(studio.t('cancel')),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(studio.t('deleteEntry')),
          ),
        ],
      ),
    );
    if (sure == true) await studio.removeEntry(path);
  }

  List<PopupMenuEntry<void>> _actions(Json entry) => [
    PopupMenuItem(
      onTap: () => _external(
        entry['kind'] == 'folder'
            ? '${studio.path}/${entry['path']}'
            : File('${studio.path}/${entry['path']}').parent.path,
      ),
      child: Text(studio.t('showInFolder')),
    ),
    PopupMenuItem(
      onTap: () => Clipboard.setData(ClipboardData(text: entry['path'])),
      child: Text(studio.t('copyPath')),
    ),
    if (_movable(entry)) ...[
      PopupMenuItem(
        onTap: () => _rename(entry),
        child: Text(studio.t('renameEntry')),
      ),
      PopupMenuItem(
        onTap: () => _delete(entry),
        child: Text(studio.t('deleteEntry')),
      ),
    ],
  ];

  Future<void> _menu(Json entry, Offset at) async {
    studio.select(entry['path']);
    await showMenu<void>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: _actions(entry),
    );
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    final entry = studio.entry;
    if (event is! KeyDownEvent || entry == null || !_movable(entry)) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      _rename(entry);
    } else if (event.logicalKey == LogicalKeyboardKey.delete) {
      _delete(entry);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  List<Json> get _visible {
    final text = _search.text.trim().toLowerCase();
    final searching = text.isNotEmpty || _kind != 'all';
    return [
      for (final row in _entries)
        if (searching
            ? (_kind == 'all' || row['kind'] == _kind) &&
                  (row['path'] as String)
                      .split('/')
                      .last
                      .toLowerCase()
                      .contains(text)
            : !_closed.any((f) => (row['path'] as String).startsWith('$f/')))
          row,
    ];
  }

  Timer? _wait;
  Json? _found;

  /// Names are filtered at once; the text of files is searched after a pause.
  void _find() {
    setState(() => _found = null);
    _wait?.cancel();
    final text = _search.text.trim();
    if (text.length < 2) return;
    _wait = Timer(const Duration(milliseconds: 300), () async {
      try {
        final found = await studio.searchText(text);
        if (mounted && _search.text.trim() == text) {
          setState(() => _found = found);
        }
      } catch (_) {
        // The project is being closed or changed; the names stay.
      }
    });
  }

  Widget _line(Json row) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: () => studio.openAt(row['path'], row['line']),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${row['path']}:${row['line']}', style: context.small),
          Text(
            row['text'],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.mono,
          ),
        ],
      ),
    ),
  );

  Widget _results(List<Json> rows, List lines) => ListView(
    children: [
      for (final row in rows) SizedBox(height: 30, child: _place(row, true)),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
        child: Text(context.t('inFiles'), style: context.small),
      ),
      for (final Json row in lines) _line(row),
      if (_found!['more'])
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(context.t('moreLines'), style: context.small),
        ),
    ],
  );

  Widget _tree() {
    final c = context.c;
    final searching = _search.text.trim().isNotEmpty || _kind != 'all';
    final rows = _visible;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (_) => _find(),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: context.t('searchFiles'),
                  prefixIcon: const Icon(Icons.search, size: 18),
                ),
              ),
            ),
            const SizedBox(width: 10),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _kind,
                style: TextStyle(fontSize: 13, color: c.text),
                items: [
                  for (final kind in ['all', ..._icons.keys])
                    DropdownMenuItem(
                      value: kind,
                      child: Text(context.t('kind_$kind')),
                    ),
                ],
                onChanged: (value) => setState(() => _kind = value!),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (studio.files?['problem'] case final String problem)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SelectableText(
              problem,
              style: context.small.copyWith(color: c.rose),
            ),
          ),
        Expanded(
          child: _kind == 'all' && (_found?['lines'].isNotEmpty ?? false)
              ? _results(rows, _found!['lines'])
              : rows.isEmpty
              ? Center(
                  child: Text(
                    context.t(studio.files == null ? 'loading' : 'noFiles'),
                    style: context.small,
                  ),
                )
              : ListView.builder(
                  itemExtent: 30,
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _place(rows[i], searching),
                ),
        ),
      ],
    );
  }

  /// How git sees a file, null when it is as in the last commit.
  String? _changed(String path) {
    for (final Json f in studio.git?['files'] ?? const []) {
      if (f['path'] == path) return f['status'];
    }
    return null;
  }

  /// A row can be dragged onto a folder.
  Widget _place(Json row, bool searching) {
    final String path = row['path'];
    final name = path.split('/').last;
    Widget made = _row(row, searching);
    if (_movable(row)) {
      made = Draggable<String>(
        data: path,
        affinity: Axis.horizontal,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          color: context.c.raised,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(name, style: const TextStyle(fontSize: 13)),
          ),
        ),
        child: made,
      );
    }
    if (row['kind'] != 'folder') return made;
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          d.data != path &&
          !path.startsWith('${d.data}/') &&
          d.data.substring(0, math.max(0, d.data.lastIndexOf('/'))) != path,
      onAcceptWithDetails: (d) =>
          studio.moveEntry(d.data, '$path/${d.data.split('/').last}'),
      builder: (context, over, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: over.isEmpty ? null : Border.all(color: context.c.mint),
        ),
        child: made,
      ),
    );
  }

  Widget _row(Json row, bool searching) {
    final c = context.c;
    final String path = row['path'];
    final parts = path.split('/');
    final folder = row['kind'] == 'folder', on = studio.selected == path;
    final start = row['kind'] == 'scene' && row['id'] == studio.files?['start'];
    return Material(
      color: on ? c.raised : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onSecondaryTapUp: (d) => _menu(row, d.globalPosition),
        onTap: () {
          _keys.requestFocus();
          if (folder && !searching && (on || _closed.contains(path))) {
            setState(
              () => _closed.contains(path)
                  ? _closed.remove(path)
                  : _closed.add(path),
            );
          }
          _object = null;
          studio.select(path);
        },
        child: Padding(
          padding: EdgeInsets.only(
            left: 6 + (searching ? 0 : (parts.length - 1) * 16),
            right: 6,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 16,
                child: folder && !searching
                    ? Icon(
                        _closed.contains(path)
                            ? Icons.chevron_right
                            : Icons.expand_more,
                        size: 15,
                        color: c.muted,
                      )
                    : null,
              ),
              Icon(
                _icons[row['kind']],
                size: 17,
                color: on || start ? c.mint : c.muted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Tooltip(
                  message: searching ? path : '',
                  child: Text(
                    parts.last,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.text),
                  ),
                ),
              ),
              if (studio.drafts.containsKey(path))
                Icon(Icons.circle, size: 8, color: c.mint),
              if (row['changed'] == true)
                Tooltip(
                  message: context.t('originalChanged'),
                  child: Icon(Icons.sync_problem, size: 16, color: c.mint),
                ),
              if (start) Text(context.t('startScene'), style: context.small),
              if (_changed(path) case final String status)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Tooltip(
                    message: context.t('gitChanges'),
                    child: Text(
                      status == 'added' ? '+' : '•',
                      style: TextStyle(
                        color: status == 'conflict' ? c.rose : c.mint,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scene(Json scene) {
    final c = context.c;
    final objects = List<Json>.from(scene['objects']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 3,
          child: ScenePicture(
            studio.editor,
            scene,
            screen: studio.prefs.display == 'mono'
                ? const Size(128, 64)
                : const Size(160, 120),
            language: studio.prefs.gameLanguage,
            selected: _object,
          ),
        ),
        const Divider(height: 17),
        Text(context.t('objects', [objects.length]), style: context.small),
        const SizedBox(height: 4),
        Expanded(
          flex: 2,
          child: ListView.builder(
            itemExtent: 28,
            itemCount: objects.length,
            itemBuilder: (context, i) {
              final object = objects[i], on = object['id'] == _object;
              final detail = [
                ?object['prefab'],
                ...object['scripts'],
              ].join(' · ');
              return InkWell(
                onTap: () => setState(() => _object = on ? null : object['id']),
                child: Container(
                  color: on ? c.raised : null,
                  padding: EdgeInsets.only(
                    left: 8 + (object['depth'] as int) * 16,
                    right: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          object['name'],
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: c.text),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          detail,
                          overflow: TextOverflow.ellipsis,
                          style: context.small,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _preview(Json entry) {
    final file = File('${studio.path}/${entry['path']}');
    if (studio.scene case final Json scene) return _scene(scene);
    if (studio.asset case final Json asset) {
      return AssetView(
        studio,
        asset,
        _source(entry, file),
        key: ValueKey(asset['path']),
      );
    }
    return _source(entry, file);
  }

  Widget _source(Json entry, File file) {
    if (entry['kind'] == 'image') {
      return Center(
        child: Image.file(
          file,
          // A change on disk must not show the image Flutter remembers.
          key: ValueKey(file.existsSync() ? file.lastModifiedSync() : 0),
          fit: BoxFit.contain,
          scale: .25,
          filterQuality: FilterQuality.none,
          errorBuilder: (context, _, _) =>
              Text(context.t('noPreview'), style: context.small),
        ),
      );
    }
    if (studio.source != null && studio.selected == entry['path']) {
      return CodeEditor(
        studio,
        entry['path'],
        key: ValueKey('code ${entry['path']}'),
      );
    }
    return const SizedBox();
  }

  Widget _details() {
    final c = context.c, entry = studio.entry;
    if (entry == null) {
      return Center(child: Text(context.t('pickFile'), style: context.small));
    }
    final String path = entry['path'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                path,
                overflow: TextOverflow.ellipsis,
                style: context.heading,
              ),
            ),
            if (studio.scene case final Json scene
                when widget.editScene != null)
              FilledButton.tonal(
                onPressed: () {
                  widget.editScene!();
                  studio.editor.show(scene['id']);
                },
                child: Text(context.t('editScene')),
              ),
            if (studio.drafts.containsKey(path)) ...[
              TextButton(
                onPressed: () => studio.revert(path),
                child: Text(context.t('revert')),
              ),
              FilledButton.tonal(
                onPressed: studio.save,
                child: Text(context.t('save')),
              ),
            ] else if (studio.outdated)
              FilledButton.tonal(
                onPressed: studio.restart,
                child: Text(context.t('restart')),
              ),
            IconButton(
              tooltip: context.t('openOutside'),
              icon: Icon(Icons.open_in_new, size: 18, color: c.muted),
              onPressed: () => _external('${studio.path}/$path'),
            ),
            PopupMenuButton<void>(
              tooltip: context.t('actions'),
              icon: Icon(Icons.more_vert, size: 18, color: c.muted),
              itemBuilder: (_) => _actions(entry),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(child: _preview(entry)),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: context.t('files'),
    actions: [
      if (studio.lastError case final String error)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            error,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.small.copyWith(color: context.c.rose),
          ),
        ),
      if (studio.removed.isNotEmpty)
        IconButton(
          tooltip: context.t('restoreEntry', [studio.removed.last.path]),
          onPressed: studio.canAdd ? studio.restoreEntry : null,
          icon: Icon(Icons.undo, size: 20, color: context.c.muted),
        ),
      IconButton(
        tooltip: context.t('refresh'),
        onPressed: studio.busy ? null : studio.refreshFiles,
        icon: Icon(Icons.refresh, size: 20, color: context.c.muted),
      ),
      PopupMenuButton<String>(
        enabled: studio.canAdd && studio.files != null,
        tooltip: '',
        onSelected: _add,
        itemBuilder: (_) => [
          for (final kind in [
            'folder',
            if (studio.files?['scenes'] == true) 'scene',
            'script',
            'header',
            'asset',
          ])
            PopupMenuItem(
              value: kind,
              child: Text(translate(studio.prefs.code, 'new_$kind')),
            ),
        ],
        child: IgnorePointer(
          child: FilledButton.icon(
            onPressed: !studio.canAdd || studio.files == null ? null : () {},
            icon: const Icon(Icons.add, size: 18),
            label: Text(context.t('add')),
          ),
        ),
      ),
    ],
    child: DropTarget(
      onDragEntered: (_) => setState(() => _dropping = true),
      onDragExited: (_) => setState(() => _dropping = false),
      onDragDone: (drop) {
        setState(() => _dropping = false);
        studio.importFiles([
          for (final file in drop.files) file.path,
        ], _folder('asset'));
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 4,
                child: Focus(
                  focusNode: _keys,
                  onKeyEvent: _key,
                  child: _tree(),
                ),
              ),
              const VerticalDivider(width: 29),
              Expanded(flex: 7, child: _details()),
            ],
          ),
          if (_dropping)
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.c.panel.withValues(alpha: .92),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.c.mint, width: 2),
              ),
              child: Text(
                context.t('dropHere', [
                  _folder('asset').isEmpty ? '/' : '${_folder('asset')}/',
                ]),
                style: context.heading,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Asks for a new path: the same field renames and moves.
class RenameEntry extends StatefulWidget {
  final Studio studio;
  final String path;
  const RenameEntry(this.studio, this.path, {super.key});
  @override
  State<RenameEntry> createState() => _RenameEntryState();
}

class _RenameEntryState extends State<RenameEntry> {
  late final _to = TextEditingController(text: widget.path);
  String? _error;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    // The name without its folder and type is what one usually changes.
    final start = widget.path.lastIndexOf('/') + 1;
    final dot = widget.path.indexOf('.', start);
    _to.selection = TextSelection(
      baseOffset: start,
      extentOffset: dot > start ? dot : widget.path.length,
    );
  }

  @override
  void dispose() {
    _to.dispose();
    super.dispose();
  }

  bool get _valid => _to.text.trim().isNotEmpty && _to.text != widget.path;

  Future<void> _move() async {
    if (!_valid || _working) return;
    setState(() => _working = true);
    final done = await widget.studio.moveEntry(widget.path, _to.text.trim());
    if (!mounted) return;
    if (done) return Navigator.pop(context);
    setState(() {
      _working = false;
      _error = widget.studio.lastError;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('renameEntry')),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _to,
        autofocus: true,
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (_) => _move(),
        decoration: InputDecoration(
          helperText: context.t('renameHint'),
          helperMaxLines: 4,
          errorText: _error,
          errorMaxLines: 4,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _working ? null : () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        onPressed: _valid && !_working ? _move : null,
        child: Text(context.t('save')),
      ),
    ],
  );
}

/// Asks for the name of a new folder, scene, script or asset.
class NewEntry extends StatefulWidget {
  final Studio studio;
  final String kind, folder;
  final String? source;

  /// The object of the open scene that gets the new script.
  final String? object;
  const NewEntry(
    this.studio,
    this.kind,
    this.folder,
    this.source, {
    super.key,
    this.object,
  });
  @override
  State<NewEntry> createState() => _NewEntryState();
}

class _NewEntryState extends State<NewEntry> {
  late final _name = TextEditingController(text: _suggested);
  String? _error;
  bool _working = false;

  String get _suggested {
    final file = widget.source?.split(RegExp(r'[/\\]')).last ?? '';
    final dot = file.lastIndexOf('.');
    return (dot > 0 ? file.substring(0, dot) : file)
        .replaceAll(RegExp('[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^[_-]+|[_-]+$'), '');
  }

  bool get _valid => RegExp(
    widget.kind == 'scene'
        ? r'^[A-Za-z_][A-Za-z0-9_-]{0,63}$'
        : r'^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$',
  ).hasMatch(_name.text);

  Future<void> _create() async {
    if (!_valid || _working) return;
    setState(() => _working = true);
    final done = await widget.studio.add(
      widget.kind,
      widget.folder,
      _name.text,
      widget.source,
      object: widget.object,
    );
    if (!mounted) return;
    if (done) {
      Navigator.pop(context);
    } else {
      setState(() {
        _working = false;
        _error = widget.studio.lastError;
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('new_${widget.kind}')),
    content: SizedBox(
      width: 380,
      child: TextField(
        controller: _name,
        autofocus: true,
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (_) => _create(),
        decoration: InputDecoration(
          labelText: context.t('name'),
          helperText: context.t('entryHint', [
            widget.folder.isEmpty ? '/' : '${widget.folder}/',
          ]),
          helperMaxLines: 2,
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _working ? null : () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        onPressed: _valid && !_working ? _create : null,
        child: Text(context.t('create')),
      ),
    ],
  );
}
