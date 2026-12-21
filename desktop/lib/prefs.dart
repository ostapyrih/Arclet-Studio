import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

import 'core.dart';

/// Window layout and preferences of this computer. Never project or account data.
class Prefs extends ChangeNotifier {
  final File? file;
  String language = 'system', page = 'projects', display = 'color';
  ThemeMode theme = ThemeMode.system;
  List<String> recent = [];
  bool telemetryLeft = false, console = true, telemetry = true;
  double panelWidth = 312, logHeight = 152;

  Prefs(this.file) {
    try {
      if (file?.existsSync() != true) return;
      final Json data = jsonDecode(file!.readAsStringSync());
      T read<T>(String key, T fallback) =>
          data[key] is T ? data[key] as T : fallback;
      language = read('language', language);
      page = read('page', page);
      display = read('display', display) == 'mono' ? 'mono' : 'color';
      theme = ThemeMode.values.asNameMap()[data['theme']] ?? theme;
      recent = read<List>('recent', []).whereType<String>().take(12).toList();
      telemetryLeft = read('telemetryLeft', telemetryLeft);
      console = read('console', console);
      telemetry = read('telemetry', telemetry);
      panelWidth = read<num>(
        'panelWidth',
        panelWidth,
      ).toDouble().clamp(260, 480);
      logHeight = read<num>('logHeight', logHeight).toDouble().clamp(90, 340);
    } catch (_) {
      // A damaged preferences file only costs the saved layout.
    }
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
    edit();
    notifyListeners();
    save();
  }

  void save() {
    final target = file;
    if (target == null) return;
    try {
      target.parent.createSync(recursive: true);
      final temporary = File('${target.path}.new')
        ..writeAsStringSync(
          jsonEncode({
            'language': language,
            'page': page,
            'display': display,
            'theme': theme.name,
            'recent': recent,
            'telemetryLeft': telemetryLeft,
            'console': console,
            'telemetry': telemetry,
            'panelWidth': panelWidth,
            'logHeight': logHeight,
          }),
          flush: true,
        );
      temporary.renameSync(target.path);
    } on FileSystemException {
      // A read-only profile must not stop the editor.
    }
  }
}
