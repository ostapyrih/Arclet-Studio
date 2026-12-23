import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../canvas.dart' show Carried, SceneFace;
import '../code.dart';
import '../core.dart';
import '../editor.dart';
import '../inspector.dart' show CellView;
import '../sheet.dart';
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
  'model': Icons.view_in_ar_outlined,
  'sound': Icons.music_note_outlined,
  'text': Icons.notes_rounded,
  'file': Icons.insert_drive_file_outlined,
};

/// The icon of an open file.
IconData kindIcon(String path) {
  final low = path.toLowerCase();
  return _icons[low.endsWith('.png')
      ? 'image'
      : low.endsWith('.obj')
      ? 'model'
      : low.endsWith('.wav')
      ? 'sound'
      : RegExp(r'\.(c|cc|cpp|h|hpp)$').hasMatch(low)
      ? 'script'
      : 'text']!;
}

/// Opens a file of the project with the program the computer has for it.
Future<void> openOutside(String path) async {
  final (command, arguments) = Platform.isWindows
      ? ('explorer', [path.replaceAll('/', r'\')])
      : (Platform.isMacOS ? 'open' : 'xdg-open', [path]);
  try {
    await Process.start(command, arguments, mode: ProcessStartMode.detached);
  } on ProcessException {
    // The path stays on the screen.
  }
}

/// The files of the open game as a panel of the editor.
class FilesPanel extends StatefulWidget {
  final Studio studio;

  /// A narrow tree beside the code, where one click opens a file. Otherwise the
  /// folders are on the left and the chosen one is open on the right; a click
  /// picks a file there and a double one opens it.
  final bool single;
  const FilesPanel(this.studio, {super.key, this.single = false});
  @override
  State<FilesPanel> createState() => _FilesPanelState();
}

class _FilesPanelState extends State<FilesPanel> {
  Studio get studio => widget.studio;
  final _search = TextEditingController();
  final _keys = FocusNode();
  final _closed = <String>{};
  String _kind = 'all';

  /// The folder on the right, and the selection it was last moved to.
  String _here = 'assets';
  String? _seen;
  (String, DateTime)? _last;
  bool _dropping = false;

  List<Json> get _entries =>
      List<Json>.from(studio.files?['entries'] ?? const []);

  @override
  void dispose() {
    _wait?.cancel();
    _search.dispose();
    _keys.dispose();
    super.dispose();
  }

  /// The folder a new entry goes to: the selected one, or its own place.
  String _folder(String kind) {
    final entry = studio.entry;
    final String path = entry?['path'] ?? '';
    final folder = !widget.single
        ? _here
        : entry?['kind'] == 'folder'
        ? path
        : path.contains('/')
        ? path.substring(0, path.lastIndexOf('/'))
        : '';
    if (studio.files?['scenes'] != true || kind == 'folder') return folder;
    final home = {'scene': 'scenes', 'script': 'scripts', 'asset': 'assets'};
    return folder.split('/').first == home[kind] ? folder : home[kind]!;
  }

  static String _parent(String path) =>
      path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';

  void _enter(String folder) => setState(() {
    _here = folder;
    _search.clear();
    _found = null;
    _kind = 'all';
  });

  /// Follows a file that was picked elsewhere, and leaves a folder that is gone.
  void _follow() {
    final entry = studio.entry;
    // A file that was just made is followed once the list has it.
    if (studio.selected != _seen &&
        (entry != null || studio.selected == null)) {
      _seen = studio.selected;
      if (entry != null && entry['kind'] != 'folder') {
        _here = _parent(entry['path']);
      }
    }
    if (studio.files != null &&
        _here.isNotEmpty &&
        !_entries.any((e) => e['kind'] == 'folder' && e['path'] == _here)) {
      _here = '';
    }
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

  /// What the menu and the keys work on. Objects of the scene may be picked instead.
  List<Json> get _picked => studio.aside || studio.files?['scenes'] != true
      ? studio.picked
      : const [];

  static bool get _command {
    final keys = HardwareKeyboard.instance;
    return keys.isControlPressed || keys.isMetaPressed;
  }

  Future<void> _duplicate(List<Json> entries) => studio.duplicateEntries([
    for (final e in entries)
      if (e['kind'] != 'folder') e['path'],
  ]);

  Future<void> _rename(Json entry) => showDialog<void>(
    context: context,
    builder: (_) => Language(
      code: studio.prefs.code,
      child: RenameEntry(studio, entry['path']),
    ),
  );

  Future<void> _delete(List<Json> entries) => showDialog<void>(
    context: context,
    builder: (_) =>
        Language(code: studio.prefs.code, child: DeleteEntry(studio, entries)),
  );

  PopupMenuItem<T> _item<T>(
    IconData icon,
    String name, {
    T? value,
    VoidCallback? press,
  }) => PopupMenuItem(
    value: value,
    onTap: press,
    height: 36,
    child: Row(
      children: [
        Icon(icon, size: 17, color: context.c.muted),
        const SizedBox(width: 10),
        Flexible(child: Text(studio.t(name), overflow: TextOverflow.ellipsis)),
      ],
    ),
  );

  List<PopupMenuEntry<void>> _actions(List<Json> all) =>
      all.length == 1 ? _forOne(all.single) : _changes(all);

  List<PopupMenuEntry<void>> _changes(List<Json> all) => [
    if (all.every(_movable)) ...[
      if (all.every((e) => e['kind'] != 'folder'))
        _item(
          Icons.control_point_duplicate_rounded,
          'duplicate',
          press: () => _duplicate(all),
        ),
      if (all.length == 1)
        _item(
          Icons.drive_file_rename_outline_rounded,
          'renameEntry',
          press: () => _rename(all.single),
        ),
      _item(
        Icons.delete_outline_rounded,
        'deleteEntry',
        press: () => _delete(all),
      ),
    ],
  ];

  List<PopupMenuEntry<void>> _forOne(Json entry) => [
    if (entry['kind'] != 'folder') ...[
      _item(
        Icons.open_in_full_rounded,
        'openFile',
        press: () => studio.openEntry(entry['path']),
      ),
      _item(
        Icons.open_in_new_rounded,
        'openOutside',
        press: () => openOutside('${studio.path}/${entry['path']}'),
      ),
    ],
    _item(
      Icons.folder_open_outlined,
      'showInFolder',
      press: () => openOutside(
        entry['kind'] == 'folder'
            ? '${studio.path}/${entry['path']}'
            : File('${studio.path}/${entry['path']}').parent.path,
      ),
    ),
    _item(
      Icons.copy_rounded,
      'copyPath',
      press: () => Clipboard.setData(ClipboardData(text: entry['path'])),
    ),
    if (_movable(entry)) ...[
      const PopupMenuDivider(),
      ..._changes([entry]),
    ],
  ];

  static const _new = {
    'folder': Icons.create_new_folder_outlined,
    'scene': Icons.landscape_outlined,
    'script': Icons.code_rounded,
    'header': Icons.data_object_rounded,
    'asset': Icons.file_download_outlined,
  };

  List<PopupMenuEntry<String>> _additions() => [
    for (final e in _new.entries)
      if (e.key != 'scene' || studio.files?['scenes'] == true)
        _item(e.value, 'new_${e.key}', value: e.key),
  ];

  Future<void> _newHere(Offset at) async {
    if (!studio.canAdd || studio.files == null) return;
    final kind = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: _additions(),
    );
    if (kind != null) await _add(kind);
  }

  Future<void> _menu(Json entry, Offset at) async {
    _keys.requestFocus();
    if (!studio.marked(entry['path'])) _pick(entry['path']);
    final items = _actions(_picked);
    if (items.isEmpty) return;
    await showMenu<void>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: items,
    );
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    final all = _picked, entry = all.isEmpty ? null : studio.entry;
    if (event is KeyUpEvent || !_keys.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    if (_command) {
      final back = HardwareKeyboard.instance.isShiftPressed ? 'redo' : 'undo';
      final VoidCallback? action = switch (event.logicalKey) {
        LogicalKeyboardKey.keyZ => () => studio.step(back),
        LogicalKeyboardKey.keyY => () => studio.step('redo'),
        LogicalKeyboardKey.keyA => () => studio.markAll([
          for (final row in _visible) row['path'],
        ]),
        LogicalKeyboardKey.keyD
            when all.isNotEmpty &&
                all.every((e) => _movable(e) && e['kind'] != 'folder') =>
          () => _duplicate(all),
        _ => null,
      };
      action?.call();
      return action == null ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (!widget.single && step != 0) {
      final rows = _visible;
      if (rows.isEmpty) return KeyEventResult.handled;
      final at = rows.indexWhere((r) => r['path'] == studio.selected);
      _pick(rows[(at + step).clamp(0, rows.length - 1)]['path']);
      return KeyEventResult.handled;
    }
    if (entry == null) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      _open(entry);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent || !all.every(_movable)) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.f2 && all.length == 1) {
      _rename(entry);
    } else if (event.logicalKey == LogicalKeyboardKey.delete ||
        // The Delete key of a Mac.
        Platform.isMacOS && event.logicalKey == LogicalKeyboardKey.backspace) {
      _delete(all);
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
            : widget.single
            ? !_closed.any((f) => (row['path'] as String).startsWith('$f/'))
            : _parent(row['path']) == _here)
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
      for (final row in rows) SizedBox(height: 26, child: _place(row, true)),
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

  bool get _searching => _search.text.trim().isNotEmpty || _kind != 'all';

  Widget _field() => TextField(
    controller: _search,
    style: const TextStyle(fontSize: 13),
    onChanged: (_) => _find(),
    decoration: InputDecoration(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 9),
      hintText: context.t('searchFiles'),
      hintMaxLines: 1,
      prefixIcon: const Icon(Icons.search, size: 18),
      prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
    ),
  );

  Widget _filter() => PopupMenuButton<String>(
    tooltip: context.t('kind_$_kind'),
    initialValue: _kind,
    style: const ButtonStyle(visualDensity: VisualDensity.compact),
    icon: Icon(
      Icons.filter_list_rounded,
      size: 18,
      color: _kind == 'all' ? null : context.c.mint,
    ),
    onSelected: (value) => setState(() => _kind = value),
    itemBuilder: (_) => [
      _item(Icons.apps_rounded, 'kind_all', value: 'all'),
      for (final e in _icons.entries)
        _item(e.value, 'kind_${e.key}', value: e.key),
    ],
  );

  Widget? _problem() => switch (studio.files?['problem']) {
    final String problem => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SelectableText(
        problem,
        style: context.small.copyWith(color: context.c.rose),
      ),
    ),
    _ => null,
  };

  bool get _inText => _kind == 'all' && (_found?['lines'].isNotEmpty ?? false);

  Widget _list(List<Json> rows, bool flat) => ListView.builder(
    itemExtent: 26,
    itemCount: rows.length,
    itemBuilder: (context, i) => _place(rows[i], flat),
  );

  Widget _tree() {
    final rows = _visible;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(context.t('files'), style: context.heading)),
            ..._tools(),
          ],
        ),
        Row(
          children: [
            Expanded(child: _field()),
            _filter(),
          ],
        ),
        const SizedBox(height: 6),
        ?_problem(),
        Expanded(
          child: _inText
              ? _results(rows, _found!['lines'])
              : rows.isEmpty
              ? Center(
                  child: Text(
                    context.t(studio.files == null ? 'loading' : 'noFiles'),
                    style: context.small,
                  ),
                )
              : _list(rows, _searching),
        ),
      ],
    );
  }

  // The folders on the left, the open one on the right

  Widget _browser() {
    final c = context.c;
    _follow();
    final rows = _visible, prefs = studio.prefs;
    Widget contents() => _inText
        ? _results(rows, _found!['lines'])
        : rows.isEmpty
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _searching ? Icons.search_off : Icons.file_download_outlined,
                  size: 26,
                  color: c.muted,
                ),
                const SizedBox(height: 6),
                Text(
                  context.t(
                    studio.files == null
                        ? 'loading'
                        : _searching
                        ? 'noFiles'
                        : 'emptyFolder',
                  ),
                  textAlign: TextAlign.center,
                  style: context.small,
                ),
              ],
            ),
          )
        : !prefs.tiles
        ? _list(rows, true)
        : ListenableBuilder(
            listenable: studio.editor,
            builder: (context, _) {
              final known = _assets();
              return GridView.builder(
                padding: const EdgeInsets.only(top: 2, bottom: 8),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 96,
                  mainAxisExtent: 94,
                  mainAxisSpacing: 2,
                  crossAxisSpacing: 2,
                ),
                itemCount: rows.length,
                itemBuilder: (context, i) => _tile(rows[i], known),
              );
            },
          );
    return LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (box.maxWidth > 460) ...[
            SizedBox(
              width: math.min(190, box.maxWidth * .28),
              child: _folders(),
            ),
            const VerticalDivider(width: 13),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _crumbs(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: math.min(240, box.maxWidth * .28),
                      child: _field(),
                    ),
                    _filter(),
                    IconButton(
                      tooltip: context.t(prefs.tiles ? 'asList' : 'asTiles'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          prefs.change(() => prefs.tiles = !prefs.tiles),
                      icon: Icon(
                        prefs.tiles
                            ? Icons.view_list_rounded
                            : Icons.grid_view_rounded,
                        size: 18,
                      ),
                    ),
                    ..._tools(),
                  ],
                ),
                const SizedBox(height: 4),
                ?_problem(),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onSecondaryTapUp: (d) => _newHere(d.globalPosition),
                    child: contents(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The way to the open folder. Each part leads back to it.
  Widget _crumbs() {
    final parts = _here.isEmpty ? const <String>[] : _here.split('/');
    Widget part(String name, String folder, bool last) => _landing(
      folder,
      InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: () => _enter(folder),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            name,
            style: TextStyle(
              fontSize: 13,
              color: last ? context.c.text : context.c.muted,
              fontWeight: last ? FontWeight.w600 : null,
            ),
          ),
        ),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      child: Row(
        children: [
          part(context.t('projectRoot'), '', parts.isEmpty),
          for (final (i, name) in parts.indexed) ...[
            Icon(Icons.chevron_right, size: 15, color: context.c.muted),
            part(
              name,
              parts.sublist(0, i + 1).join('/'),
              i == parts.length - 1,
            ),
          ],
        ],
      ),
    );
  }

  Widget _folders() {
    final c = context.c;
    final rows = [
      for (final row in _entries)
        if (row['kind'] == 'folder' &&
            !_closed.any((f) => (row['path'] as String).startsWith('$f/')))
          row,
    ];
    Widget line(Json? row) {
      final String path = row?['path'] ?? '';
      final on = path == _here && !_searching;
      final parent =
          row != null &&
          _entries.any(
            (e) => e['kind'] == 'folder' && _parent(e['path']) == path,
          );
      return _landing(
        path,
        Material(
          color: on ? c.raised : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () {
              _keys.requestFocus();
              _enter(path);
            },
            onSecondaryTapUp: row == null
                ? null
                : (d) => _menu(row, d.globalPosition),
            child: Padding(
              padding: EdgeInsets.only(
                left: row == null ? 6 : 4 + path.split('/').length * 14,
                right: 6,
              ),
              child: Row(
                children: [
                  if (row != null)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: parent
                          ? () => setState(
                              () => _closed.contains(path)
                                  ? _closed.remove(path)
                                  : _closed.add(path),
                            )
                          : null,
                      child: SizedBox(
                        width: 16,
                        height: 26,
                        child: parent
                            ? Icon(
                                _closed.contains(path)
                                    ? Icons.chevron_right
                                    : Icons.expand_more,
                                size: 15,
                                color: c.muted,
                              )
                            : null,
                      ),
                    ),
                  Icon(
                    row == null
                        ? Icons.inventory_2_outlined
                        : on
                        ? Icons.folder_open_rounded
                        : Icons.folder_outlined,
                    size: 16,
                    color: on ? c.mint : c.muted,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      row == null
                          ? context.t('projectRoot')
                          : path.split('/').last,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ListView.builder(
      itemExtent: 26,
      itemCount: rows.length + 1,
      itemBuilder: (_, i) => line(i == 0 ? null : rows[i - 1]),
    );
  }

  /// The asset of the game each file is: its ID in scenes and its entry.
  Map<String, (String, Json)> _assets() {
    final editor = studio.editor;
    final ids = {for (final e in editor.bindings.entries) e.value: e.key};
    return {
      for (final Json e
          in (editor.files['assets.json'] as List? ?? const []).reversed)
        if (ids[e['name']] case final String id) e['file']: (id, e),
    };
  }

  /// The first picture a prefab shows.
  Sheet? _face(String? id) {
    final SceneEditor editor = studio.editor;
    for (final Json object in editor.prefab(id)?['objects'] ?? const []) {
      for (final Json c in object['components']) {
        Json from = c;
        if (c['type'] == 'Animation') {
          if ((c['clips'] as List).isEmpty) continue;
          from = c['clips'][0];
        }
        final asset = from['asset'];
        if (editor.art[asset] case final Sheet sheet) return sheet;
      }
    }
    return null;
  }

  /// What a scene or the Inspector gets when the file is dropped there.
  Carried _carried(Json row, [Map<String, (String, Json)>? known]) {
    final String path = row['path'];
    if (row['kind'] == 'prefab' && row['id'] != null) {
      final name = studio.editor.prefab(row['id'])?['name'] ?? row['id'];
      return Carried('prefab', row['id'], name, path: path);
    }
    if ((known ?? _assets())[path] case (final String id, final Json entry)) {
      return Carried(
        switch (entry['type']) {
          'sprite' || 'image' => 'art',
          'model' => 'model',
          _ => 'asset',
        },
        id,
        entry['name'],
        path: path,
      );
    }
    return Carried('file', path, projectName(path), path: path);
  }

  Future<void> _hear(String id, String name) async {
    final error = await studio.hear('tile $id', {'name': name});
    if (error != null) studio.note(error);
  }

  Widget _tile(Json row, Map<String, (String, Json)> known) {
    final c = context.c;
    final String path = row['path'];
    final asset = known[path], what = _carried(row, known);
    final on = studio.marked(path), folder = row['kind'] == 'folder';
    final sheet = row['kind'] == 'prefab'
        ? _face(row['id'])
        : studio.editor.art[asset?.$1];
    final type = asset?.$2['type'];
    final sound = type == 'sample' || type == 'song';
    final playing = sound && studio.hearing == 'tile ${asset!.$1}';
    final start = row['kind'] == 'scene' && row['id'] == studio.files?['start'];
    final icon = Icon(
      switch (type) {
        'strings' => Icons.translate,
        'tilemap' => Icons.grid_on_rounded,
        'font' => Icons.font_download_outlined,
        'sample' || 'song' => Icons.music_note_outlined,
        _ => _icons[row['kind']],
      },
      size: folder ? 36 : 26,
      color: folder || start ? c.mint : c.muted,
    );
    final picture = SizedBox(
      width: 56,
      height: 56,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: sheet != null || row['kind'] == 'image'
              ? Colors.black
              : folder
              ? null
              : c.base,
          borderRadius: BorderRadius.circular(6),
          border: folder
              ? null
              : Border.all(color: row['kind'] == 'prefab' ? c.blue : c.line),
        ),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: row['kind'] == 'scene' && row['id'] != null
              ? SceneFace(studio, row['id'], icon)
              : sheet != null
              ? FittedBox(child: CellView(sheet, 0))
              : row['kind'] == 'image'
              ? Image.file(
                  File('${studio.path}/$path'),
                  key: ValueKey(studio.artRevision),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                  errorBuilder: (_, _, _) => icon,
                )
              : icon,
        ),
      ),
    );
    final status = _changed(path);
    Widget mark(String tip, IconData icon, Color color) => Tooltip(
      message: context.t(tip),
      child: Icon(icon, size: 13, color: color),
    );
    final tile = Material(
      color: on ? c.raised : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: on ? c.mint : Colors.transparent),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onSecondaryTapUp: (d) => _menu(row, d.globalPosition),
        onTap: () => _tap(row),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Tooltip(
                    waitDuration: const Duration(milliseconds: 600),
                    message: what.kind == 'file'
                        ? path
                        : '$path\n${context.t('dragHint')}',
                    child: picture,
                  ),
                  if (sound)
                    Positioned(
                      right: -8,
                      bottom: -4,
                      child: IconButton.filledTonal(
                        tooltip: context.t(playing ? 'listenStop' : 'listen'),
                        constraints: const BoxConstraints.tightFor(
                          width: 26,
                          height: 26,
                        ),
                        padding: EdgeInsets.zero,
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _hear(asset!.$1, asset.$2['name']),
                        icon: Icon(
                          playing
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 16,
                        ),
                      ),
                    ),
                  Positioned(
                    right: 3,
                    top: 3,
                    child: Column(
                      children: [
                        if (studio.drafts.containsKey(path) || status != null)
                          mark(
                            'gitChanges',
                            Icons.circle,
                            status == 'conflict' ? c.rose : c.mint,
                          ),
                        if (row['changed'] == true)
                          mark('originalChanged', Icons.sync_problem, c.mint),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                start
                    ? '${_short(path)} · ${context.t('startScene')}'
                    : _short(path),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.small.copyWith(
                  fontSize: 11.5,
                  color: on ? c.text : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final made = _drag(row, what, tile, picture);
    return folder ? _landing(path, made) : made;
  }

  /// Scenes and prefabs are known by their names alone.
  static String _short(String path) =>
      projectName(path).replaceFirst(RegExp(r'\.(scene|prefab)\.json$'), '');

  void _pick(String path) {
    studio.look(true);
    studio.select(path);
  }

  void _open(Json row) => row['kind'] == 'folder' && !widget.single
      ? _enter(row['path'])
      : studio.openEntry(row['path']);

  /// Ctrl picks one more file, Shift everything up to it.
  bool _more(Json row) {
    if (_command) {
      studio.mark(row['path']);
      return true;
    }
    final from = _picked.isEmpty ? null : studio.selected;
    if (!HardwareKeyboard.instance.isShiftPressed || from == null) return false;
    final paths = [for (final r in _visible) r['path'] as String];
    final a = paths.indexOf(from), b = paths.indexOf(row['path']);
    if (a < 0) return false;
    studio.markAll([
      from,
      for (var i = math.min(a, b); i <= math.max(a, b); i++)
        if (i != a) paths[i],
    ]);
    return true;
  }

  void _tap(Json row) {
    _keys.requestFocus();
    if (_more(row)) return;
    final String path = row['path'];
    final now = clock.now(), last = _last;
    _last = (path, now);
    if (last != null &&
        last.$1 == path &&
        now.difference(last.$2) < const Duration(milliseconds: 400)) {
      _last = null;
      studio.look(true);
      _open(row);
    } else {
      _pick(path);
    }
  }

  /// How git sees a file, null when it is as in the last commit.
  String? _changed(String path) {
    for (final Json f in studio.git?['files'] ?? const []) {
      if (f['path'] == path) return f['status'];
    }
    return null;
  }

  Widget _drag(Json row, Carried what, Widget child, Widget shown) {
    if (what.kind == 'file' && !_movable(row)) return child;
    return Draggable<Carried>(
      data: what,
      // A tree in a narrow panel still scrolls.
      affinity: widget.single ? Axis.horizontal : null,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: FractionalTranslation(
        translation: const Offset(-.5, -.5),
        child: Opacity(opacity: .8, child: shown),
      ),
      child: child,
    );
  }

  /// The files that land in [folder]: the dragged one, or all that are picked with it.
  List<String> _going(Carried what, String folder) {
    final path = what.path;
    if (path == null || !studio.canAdd) return const [];
    final all = studio.marked(path)
        ? [for (final e in _picked) e['path'] as String]
        : [path];
    return all.any(
          (p) => _kept.contains(p) || p == folder || folder.startsWith('$p/'),
        )
        ? const []
        : [
            for (final p in all)
              if (_parent(p) != folder) p,
          ];
  }

  /// A folder takes files that are dragged onto it.
  Widget _landing(String folder, Widget child) => DragTarget<Carried>(
    onWillAcceptWithDetails: (d) => _going(d.data, folder).isNotEmpty,
    onAcceptWithDetails: (d) => studio.moveEntries({
      for (final path in _going(d.data, folder))
        path: folder.isEmpty
            ? projectName(path)
            : '$folder/${projectName(path)}',
    }),
    builder: (context, over, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: over.isEmpty ? null : Border.all(color: context.c.mint),
      ),
      child: child,
    ),
  );

  Widget _place(Json row, bool searching) {
    final what = _carried(row);
    final made = _drag(
      row,
      what,
      _row(row, searching),
      Material(
        color: context.c.raised,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            projectName(row['path']),
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
    );
    return row['kind'] == 'folder' ? _landing(row['path'], made) : made;
  }

  Widget _row(Json row, bool searching) {
    final c = context.c;
    final String path = row['path'];
    final parts = path.split('/');
    final folder = row['kind'] == 'folder', on = studio.marked(path);
    final start = row['kind'] == 'scene' && row['id'] == studio.files?['start'];
    return Material(
      color: on ? c.raised : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onSecondaryTapUp: (d) => _menu(row, d.globalPosition),
        onTap: () {
          if (!widget.single) return _tap(row);
          _keys.requestFocus();
          if (_more(row)) return;
          if (folder && !searching && (on || _closed.contains(path))) {
            setState(
              () => _closed.contains(path)
                  ? _closed.remove(path)
                  : _closed.add(path),
            );
          }
          studio.look(true);
          folder ? studio.select(path) : studio.openEntry(path);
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

  List<Widget> _tools() {
    Widget icon(IconData icon, String tip, VoidCallback? press) => IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      onPressed: press,
      icon: Icon(icon, size: 18),
    );
    return [
      if (_picked case final all when all.isNotEmpty && !widget.single)
        PopupMenuButton<void>(
          tooltip: context.t('entryActions', [
            all.length == 1 ? projectName(all.single['path']) : all.length,
          ]),
          icon: const Icon(Icons.more_vert, size: 18),
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          enabled: all.length == 1 || all.every(_movable),
          itemBuilder: (_) => _actions(all),
        ),
      // A game of scenes has the same button over the scene.
      if (studio.undos > 0 && studio.files?['scenes'] != true)
        icon(
          Icons.undo,
          context.t('undo'),
          studio.canAdd ? () => studio.step('undo') : null,
        ),
      icon(
        Icons.refresh,
        context.t('refresh'),
        studio.busy ? null : studio.refreshFiles,
      ),
      PopupMenuButton<String>(
        enabled: studio.canAdd && studio.files != null,
        tooltip: context.t('add'),
        icon: widget.single ? const Icon(Icons.add, size: 18) : null,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        onSelected: _add,
        itemBuilder: (_) => _additions(),
        child: widget.single
            ? null
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Icon(Icons.add, size: 18, color: context.c.mint),
                    const SizedBox(width: 5),
                    Text(
                      context.t('add'),
                      style: TextStyle(fontSize: 13, color: context.c.mint),
                    ),
                  ],
                ),
              ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.c.panel,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 0),
            child: Focus(
              focusNode: _keys,
              onKeyEvent: _key,
              child: widget.single ? _tree() : _browser(),
            ),
          ),
          if (_dropping)
            Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.c.panel.withValues(alpha: .92),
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

/// The file of a tab: its text, or the asset it is.
class FileTab extends StatelessWidget {
  final Studio studio;
  final String path;
  const FileTab(this.studio, this.path, {super.key});

  @override
  Widget build(BuildContext context) {
    final doc = studio.docs[path], c = context.c;
    if (doc == null) return const SizedBox();
    final image = path.toLowerCase().endsWith('.png');
    final body = image
        ? ProjectImage('${studio.path}/$path')
        : doc.text.isEmpty && doc.readOnly
        ? const SizedBox()
        : CodeEditor(studio, path, key: ValueKey('code $path'));
    // A game of scenes has the settings of an asset in the Inspector.
    final asset = studio.features['scenes'] == true ? null : studio.asset;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 36,
          child: Row(
            children: [
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  path,
                  overflow: TextOverflow.ellipsis,
                  style: context.small,
                ),
              ),
              if (studio.drafts.containsKey(path)) ...[
                TextButton(
                  onPressed: () => studio.revert(path),
                  child: Text(context.t('revert')),
                ),
                TextButton(
                  onPressed: studio.save,
                  child: Text(context.t('save')),
                ),
              ] else if (studio.outdated)
                TextButton(
                  onPressed: studio.restart,
                  child: Text(context.t('restart')),
                ),
              IconButton(
                tooltip: context.t('openOutside'),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.open_in_new, size: 16, color: c.muted),
                onPressed: () => openOutside('${studio.path}/$path'),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
        if (studio.clashes.containsKey(path)) _clash(context),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: asset?['path'] == path
                ? AssetView(studio, asset!, body, key: ValueKey(path))
                : body,
          ),
        ),
      ],
    );
  }

  /// The file changed on the disk under unsaved text: the person chooses.
  Widget _clash(BuildContext context) {
    final theirs = studio.clashes[path];
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.c.rose),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.t(theirs == null ? 'codeGone' : 'codeConflict', [path])),
          Wrap(
            children: [
              if (theirs != null)
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: Text(path),
                      content: SizedBox(
                        width: 640,
                        child: SingleChildScrollView(
                          child: SelectableText(theirs, style: ctx.mono),
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(studio.t('close')),
                        ),
                      ],
                    ),
                  ),
                  child: Text(context.t('clashShow')),
                ),
              TextButton(
                onPressed: () => studio.revert(path),
                child: Text(
                  context.t(theirs == null ? 'clashClose' : 'clashTheirs'),
                ),
              ),
              TextButton(
                onPressed: () => studio.keepMine(path),
                child: Text(
                  context.t(theirs == null ? 'clashAgain' : 'clashMine'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A picture of the project as it is on the disk.
class ProjectImage extends StatelessWidget {
  final String path;
  const ProjectImage(this.path, {super.key});
  @override
  Widget build(BuildContext context) {
    final file = File(path);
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
}

/// Asks before a file leaves the game, and tells what still needs it.
class DeleteEntry extends StatefulWidget {
  final Studio studio;
  final List<Json> entries;
  const DeleteEntry(this.studio, this.entries, {super.key});
  @override
  State<DeleteEntry> createState() => _DeleteEntryState();
}

class _DeleteEntryState extends State<DeleteEntry> {
  String? _error;
  bool _working = false;

  Future<void> _remove() async {
    setState(() => _working = true);
    final done = await widget.studio.removeEntries([
      for (final e in widget.entries) e['path'],
    ]);
    if (!mounted) return;
    if (done) return Navigator.pop(context);
    setState(() {
      _working = false;
      _error = widget.studio.lastError ?? context.t('loading');
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.entries.length == 1
          ? context.t('deleteTitle', [widget.entries.single['path']])
          : context.t('deleteMany', [widget.entries.length]),
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.entries.length > 1) ...[
            Text(
              [
                for (final e in widget.entries.take(8)) projectName(e['path']),
                if (widget.entries.length > 8) '…',
              ].join(', '),
            ),
            const SizedBox(height: 8),
          ],
          if (widget.entries.any((e) => e['kind'] == 'prefab')) ...[
            Text(context.t('deletePrefab')),
            const SizedBox(height: 8),
          ],
          Text(context.t('deleteText')),
          if (_error case final String error) ...[
            const SizedBox(height: 12),
            SelectableText(
              '${context.t('notDeleted')}\n$error',
              style: TextStyle(color: context.c.rose),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _working ? null : () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        autofocus: true,
        onPressed: _working ? null : _remove,
        child: Text(context.t('deleteEntry')),
      ),
    ],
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
    final done = await widget.studio.moveEntries({
      widget.path: _to.text.trim(),
    });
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
