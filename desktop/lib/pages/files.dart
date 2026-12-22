import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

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
    }
  }

  @override
  void dispose() {
    _search.dispose();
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
                onChanged: (_) => setState(() {}),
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
          child: rows.isEmpty
              ? Center(
                  child: Text(
                    context.t(studio.files == null ? 'loading' : 'noFiles'),
                    style: context.small,
                  ),
                )
              : ListView.builder(
                  itemExtent: 30,
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _row(rows[i], searching),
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
        onTap: () {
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
              Expanded(flex: 4, child: _tree()),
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
