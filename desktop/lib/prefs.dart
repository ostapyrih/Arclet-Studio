import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

import 'core.dart';

/// Preferences of this computer. Never project or account data.
///
/// Several windows share them: what is common is read again before each change,
/// and the editor layout is a file of its own that the last editor to change wins.
class Prefs extends ChangeNotifier {
  final File? file;
  String language = 'system';
  ThemeMode theme = ThemeMode.system;
  List<String> recent = [];

  /// The page of this window; it is not kept.
  String page = '';

  String display = 'color';

  /// Where the game runs: '' is the simulator, or 'device:ID' or 'usb:PORT'.
  String target = '';
  bool sound = true;

  /// Whether each run records what the server code of the game does.
  bool record = true;

  /// How games run here: their language, and the open scene or all of the game.
  String gameLanguage = 'en';
  bool oneScene = false, space = false;

  /// The panels around the scene and the code: what each side shows, whether it
  /// is there at all, and its size.
  String leftPanel = 'hierarchy', bottomPanel = 'project';
  bool left = true, right = true, bottom = true;
  double leftWidth = 230, rightWidth = 290, bottomHeight = 220;

  /// The game stands next to the scene or the code instead of in a tab.
  bool beside = false;

  /// The scene view: its grid step in pixels, and whether objects stick to it.
  int grid = 8;
  bool snap = false, showGrid = true;

  /// The files of a folder as pictures, or as a list.
  bool tiles = true;
  late String _layout;

  Prefs(this.file) {
    _shared();
    final data = _read(_layoutFile);
    T read<T>(String key, T fallback) =>
        data[key] is T ? data[key] as T : fallback;
    display = read('display', display) == 'mono' ? 'mono' : 'color';
    target = read('target', target);
    sound = read('sound', sound);
    record = read('record', record);
    gameLanguage = read('gameLanguage', gameLanguage) == 'uk' ? 'uk' : 'en';
    oneScene = read('oneScene', oneScene);
    space = read('space', space);
    leftPanel = read('leftPanel', leftPanel);
    bottomPanel = read('bottomPanel', bottomPanel);
    left = read('left', left);
    right = read('right', right);
    bottom = read('bottom', bottom);
    beside = read('beside', beside);
    leftWidth = read<num>('leftWidth', leftWidth).toDouble().clamp(180, 600);
    rightWidth = read<num>('rightWidth', rightWidth).toDouble().clamp(240, 600);
    bottomHeight = read<num>(
      'bottomHeight',
      bottomHeight,
    ).toDouble().clamp(110, 900);
    grid = read('grid', grid).clamp(1, 64);
    snap = read('snap', snap);
    showGrid = read('showGrid', showGrid);
    tiles = read('tiles', tiles);
    _layout = _encodeLayout();
  }

  File? get _layoutFile =>
      file == null ? null : File('${file!.parent.path}/editor.json');

  static Json _read(File? file) {
    try {
      if (file?.existsSync() == true) {
        return jsonDecode(file!.readAsStringSync());
      }
    } catch (_) {
      // A damaged preferences file only costs what it kept.
    }
    return {};
  }

  void _shared() {
    if (file?.existsSync() != true) return;
    final data = _read(file);
    final Object? code = data['language'], paths = data['recent'];
    language = code is String ? code : language;
    theme = ThemeMode.values.asNameMap()[data['theme']] ?? theme;
    recent = paths is List
        ? paths.whereType<String>().take(12).toList()
        : recent;
  }

  /// Takes what the other windows changed.
  void reload() {
    final before = _encodeShared();
    _shared();
    if (_encodeShared() != before) notifyListeners();
  }

  static File path() {
    final env = Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? '.';
    return File('${env['ARCLET_HOME'] ?? '$home/.arclet'}/studio/desktop.json');
  }

  String get code {
    if (language != 'system') return language;
    return Platform.localeName.toLowerCase().startsWith('uk') ? 'uk' : 'en';
  }

  void remember(String path) =>
      change(() => recent = [path, ...recent.where((p) => p != path).take(11)]);

  void change(void Function() edit) {
    _shared();
    edit();
    notifyListeners();
    save();
  }

  String _encodeShared() =>
      jsonEncode({'language': language, 'theme': theme.name, 'recent': recent});

  String _encodeLayout() => jsonEncode({
    'display': display,
    'target': target,
    'sound': sound,
    'record': record,
    'gameLanguage': gameLanguage,
    'oneScene': oneScene,
    'space': space,
    'leftPanel': leftPanel,
    'bottomPanel': bottomPanel,
    'left': left,
    'right': right,
    'bottom': bottom,
    'beside': beside,
    'leftWidth': leftWidth,
    'rightWidth': rightWidth,
    'bottomHeight': bottomHeight,
    'grid': grid,
    'snap': snap,
    'showGrid': showGrid,
    'tiles': tiles,
  });

  void save() {
    if (file == null) return;
    _write(file!, _encodeShared());
    final layout = _encodeLayout();
    if (layout != _layout) _write(_layoutFile!, layout);
    _layout = layout;
  }

  static void _write(File target, String text) {
    try {
      target.parent.createSync(recursive: true);
      File('${target.path}.$pid')
        ..writeAsStringSync(text, flush: true)
        ..renameSync(target.path);
    } on FileSystemException {
      // A read-only profile must not stop the editor.
    }
  }
}
