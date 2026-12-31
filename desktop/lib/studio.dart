import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'canvas.dart' show runningAt;
import 'core.dart';
import 'editor.dart';
import 'prefs.dart';
import 'reasons.dart';
import 'strings.dart';
import 'updates.dart';
import 'windows.dart';

/// One simulated console. Its frames come from Core through shared memory.
class Screen {
  final int player;
  final Video video;
  final image = ValueNotifier<ui.Image?>(null);
  final intervals = <int>[], ages = <int>[];
  int seq = 0, lastMs = 0, lost = 0, drawn = 0, buttons = 0;
  (int, int)? touch;
  bool _decoding = false, _closed = false;
  Screen(this.player, this.video);

  /// Decodes a new frame, if any, and reports when it reaches the screen.
  bool tick(int now, VoidCallback shown, {bool loud = false}) {
    if (_closed || _decoding || !video.update(loud: loud)) return false;
    if (seq != 0) {
      intervals.add(video.time - lastMs);
      if (intervals.length > 100) intervals.removeAt(0);
      lost += video.sequence - seq - 1;
    }
    seq = video.sequence;
    lastMs = video.time;
    ages.add(now);
    ages.removeWhere((value) => now - value >= 1000);
    _decoding = true;
    ui.decodeImageFromPixels(
      video.pixels,
      video.width,
      video.height,
      ui.PixelFormat.rgba8888,
      (frame) {
        _decoding = false;
        if (_closed) {
          frame.dispose();
          video.dispose();
          return;
        }
        _replace(frame);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_closed || image.value != frame) return;
          drawn++;
          shown();
        });
      },
    );
    return true;
  }

  void _replace(ui.Image? value) {
    final previous = image.value;
    image.value = value;
    if (previous == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _replace(null);
    if (!_decoding) video.dispose();
  }
}

/// A line of the console, and the place in the game it speaks about.
class Line {
  final String text;
  final String? file;
  final int row;

  /// It tells what went wrong.
  final bool bad;
  const Line(this.text, [this.file, this.row = 0, this.bad = false]);
  @override
  String toString() => text;
}

/// A file being edited: what is on the disk, and what the author has now.
class Draft {
  final String base;
  String text;

  /// The file was deleted, and the author wants it back with this text.
  final bool gone;
  Draft(this.base, this.text, [this.gone = false]);
}

/// A file open in a tab: its text on the disk.
class Doc {
  final String text;

  /// Not UTF-8, so writing it back would spoil it, or a file the editors of
  /// scenes and assets change.
  final bool readOnly;
  const Doc(this.text, this.readOnly);
}

/// One window and its Core: what the window is for, its project if it has one,
/// the session and everything Core reported.
class Studio extends ChangeNotifier {
  final Prefs prefs;
  final Installation install;
  final Windows? windows;
  final String? folder;
  final Role role;
  late final Updates updates = Updates(install, t);
  final time = Stopwatch()..start();
  final telemetry = ValueNotifier<int>(0);
  Json performance = const {};
  final lines = <Line>[];

  Core? core;
  int _generation = 0;
  String status = 'connecting';
  String coreVersion = '';
  Json? project, tools;
  Json features = const {};
  List<Json> catalog = const [];

  /// Arclet ID: the sign-in, the nick once the server told it, the account's
  /// projects for the manager and this game on the server for an editor.
  Json account = const {};
  String? nick;
  List<Json>? cloud;

  /// The account's consoles in developer mode.
  List<Json> cloudConsoles = const [];
  String? cloudError;
  String cloudPage = '';
  Json? release;

  /// What the server is asked to do now: create, sync, upload, rebuild, submit.
  String? sending;

  /// What a sync would change, until it is sent or the page changes again.
  List<Json>? differences;

  /// The side the author chose for each field in conflict.
  final sides = <String, String>{};

  /// The Store page as game.json has it.
  Json? listing;

  /// Agents working in this project over MCP, and whether they may.
  List<String> agents = const [];
  bool agentsAllowed = true;
  Timer? _stale;

  /// Set by the window: a person answers what an agent may not do alone.
  Future<bool> Function(Json question)? confirmAgent;

  /// Set by the window: a question nobody answered in time goes away.
  void Function(int question)? withdraw;
  final requests = <int, Json>{};

  /// The Project tree, the path selected in it and what that file holds.
  Json? files;

  /// The selected file as an asset of the game, when it is or can be one.
  Json? asset;
  String? selected;

  /// Other entries picked together with [selected].
  Set<String> also = const {};

  /// The files open in tabs, and the tab on the screen: `scene`, `game`, `diff`
  /// or the path of a file.
  final docs = <String, Doc>{};
  String tab = '';

  /// Unsaved code by path, with the line ends the editor uses.
  final drafts = <String, Draft>{};

  /// What the last build said about files of the game, and what to suggest.
  List<Json> problems = const [];
  Json hints = const {};

  /// Counts requests to show [jumpLine] of the file on the screen.
  int jump = 0;
  int? jumpLine;

  /// The running game in Play Mode: paused, its scene, objects and values.
  Json? play;
  List<Json> changes = const [];
  bool _reading = false;

  /// Code or scenes were saved after the running game was built.
  bool outdated = false;
  int _looking = 0;

  /// Counts what may have changed the pictures of the game.
  int artRevision = 0;
  late SceneEditor editor = SceneEditor(this);

  /// Local keeps the services on this computer; Development uses the game's
  /// test services on Arclet Network, from a console by USB.
  String environment = 'Local';
  bool get local => environment == 'Local';

  /// The services of the game, the one whose page is open and what it holds.
  List<Json> services = const [];
  String? service;
  Json? contents;
  String? contentsError;
  int _serving = 0;

  /// The service a Development run reaches, when the game uses both.
  String cloudService = 'database';
  Completer<Json>? _fetching;
  List<int> players = const [1];
  int player = 1;
  bool paired = false;

  /// The second console of a run, named as [target] is, or null for one console.
  String? pair;

  /// Every console that can join the chosen one, with its name. The test players of
  /// Development play on virtual consoles only.
  Map<String, String> get partners => {
    if (target.isNotEmpty && (local || target.startsWith('device:'))) ...{
      for (final d in consoles) 'device:${d['id']}': '${d['name']}',
      if (local)
        for (final p in ports)
          if (p['name'] != null)
            'usb:${p['port']}': '${p['name']} · ${p['port']}',
    },
  }..remove(target);

  List<Screen> screens = const [];
  int focused = 0;
  int? operation;
  String? lastError;
  String? installing;
  bool loading = false, switching = false, closed = false;
  Timer? _ticker, _pulse;
  int _started = 0;
  final _waiting = <int, Completer<Json>>{};
  final _ended = <int, Json>{};

  /// Set by the window: asks before a download.
  Future<bool> Function(String pin)? confirmSdk;
  Future<bool> Function(String name)? confirmTool;

  /// Set by the benchmark to observe each new and each displayed frame.
  void Function(Screen screen, int now)? onFrame;
  void Function(Screen screen)? onShown;
  void Function(Object error)? onFailure;

  /// Projects open in editors, as the manager last saw them.
  List<String> editors = const [];
  bool get manager => role == Role.manager;
  bool get editing => role == Role.editor;

  Studio(this.prefs, this.install, {this.windows, this.folder, Role? role})
    : role = role ?? (folder == null ? Role.manager : Role.editor) {
    windows?.answer = _asked;
    prefs.addListener(notifyListeners);
    _pulse = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (live) {
        telemetry.value++;
        readPlay();
      }
      if (++_beats % 40 == 0) unawaited(checkJobs());
    });
  }

  String t(String key, [List<Object> args = const []]) =>
      translate(prefs.code, key, args);
  bool get live => screens.isNotEmpty;
  bool get busy =>
      operation != null || loading || switching || installing != null;
  Screen? get screen =>
      screens.isEmpty ? null : screens[focused.clamp(0, screens.length - 1)];
  String? get path => project?['path'];

  void note(String text, [String? state, Json? place, bool bad = false]) {
    if (closed) return;
    status = state ?? status;
    lines.add(
      Line(
        '${(time.elapsedMilliseconds / 1000).toStringAsFixed(2).padLeft(7)}  $text',
        place?['file'],
        place?['line'] ?? 0,
        bad || place != null || const {'error', 'failed'}.contains(state),
      ),
    );
    if (lines.length > 500) lines.removeAt(0);
    notifyListeners();
  }

  /// Counts failures, so the window can tell each one once.
  int failures = 0;

  /// What [error] says, in the person's language.
  String say(Object error) => explain(errorText(error), prefs.code);

  void failure(Object error) {
    final text = say(error);
    lastError = text;
    failures++;
    note(text, 'error');
    onFailure?.call(error);
  }

  /// An edit that was refused. The game and the project are as they were.
  void refuse(String text) {
    lastError = text;
    failures++;
    note(text, null, null, true);
  }

  // Connection

  Future<void> attach(String? python, [String token = '']) async {
    final session = ++_generation;
    final c = await Core.connect(
      (data) {
        if (session == _generation) event(data);
      },
      interpreter: python,
      local: install.local,
    );
    try {
      final Json info = await c.call('core.info');
      await Core.checkCompatibility(info);
      final String version = info['version'] ?? 'unknown';
      if (token.isNotEmpty) {
        await WidgetsBinding.instance.endOfFrame;
        await install.confirm(token, version);
        unawaited(updates.check());
      }
      await c.call('inspector.subscribe');
      if (!install.local) {
        try {
          await c.call('agent.connect', {'python': install.stable});
        } on StateError {
          // A read-only profile only costs the connection of agents.
        }
      }
      core = c;
      coreVersion = updates.coreVersion = version;
      requests.clear();
      note(t('logConnected', [version]), 'ready');
      await refreshSdk();
      await refreshDevices();
    } catch (_) {
      ++_generation;
      await c.close();
      rethrow;
    }
  }

  /// Core keeps no state between processes, so the project is opened again.
  Future<void> _reconnect() async {
    if (core == null) {
      // A new Core starts in Local, but the person may have chosen Development.
      _chosen ??= environment;
      await attach(install.interpreter);
      if (path ?? folder case final String current) await _open(current);
    }
    if (_chosen case final String chosen) {
      if (chosen != environment && project != null) {
        // Nothing runs until the choice is back: the other one has other data.
        try {
          _state(await core!.call('environment.set', {'name': chosen}));
        } catch (e) {
          throw StateError(t('environmentLost', [chosen, say(e)]));
        }
      }
      _chosen = null;
    }
  }

  /// What was chosen before Core stopped, until the new one has it too.
  String? _chosen;

  /// Files can be added while a game runs: it has its own copy.
  bool get canAdd => !busy || live && !loading && !switching;

  Future<void> _guard(
    Future<void> Function() work, {
    bool running = false,
  }) async {
    if (!(running ? canAdd : !busy) || closed) return;
    loading = true;
    notifyListeners();
    try {
      await _reconnect();
      await work();
    } catch (e) {
      failure(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  int? _running;
  int _beats = 0, _silent = 0;
  bool _checking = false;

  /// Whether an operation runs that can be stopped before it ends.
  bool get waiting => _running != null;

  /// Core has not answered for about a minute while something runs.
  bool get stuck => _silent > 1;

  /// Asks Core whether what this window waits for still runs. A long build is
  /// left alone; one that has ended without a word is over.
  Future<void> checkJobs() async {
    final asked = core, job = _running, session = operation;
    if (_checking || asked == null || job == null && session == null) return;
    _checking = true;
    try {
      final Json now = await asked.call('core.state');
      if (asked != core) return;
      if (_silent > 0) {
        _silent = 0;
        notifyListeners();
      }
      // Core tells of an end before it forgets the operation.
      for (final id in {job, session}) {
        if (id == null || now['operation'] == id) continue;
        if (_running == id || operation == id) {
          event({'event': 'failed', 'operation': id, 'reason': t('jobLost')});
        }
      }
    } on TimeoutException {
      if (asked == core && ++_silent == 2) refuse(t('coreStuck'));
    } catch (_) {
      // Core has just stopped; its own event follows.
    } finally {
      _checking = false;
    }
  }

  /// Stops the build, clone or another operation someone waits for.
  Future<void> cancelJob() async {
    if (stuck) return core?.kill();
    if (_running == null) return;
    try {
      await core!.call('operation.cancel', {'operation': _running});
    } catch (_) {
      // It ended by itself, or the next check tells that Core is stuck.
    }
  }

  /// Waits for the event that ends an operation.
  Future<Json> _ending(int id) async {
    if (_ended.remove(id) case final Json early) return early;
    final end = _waiting[id] = Completer<Json>();
    _running = id;
    notifyListeners();
    try {
      return await end.future;
    } finally {
      if (_running == id) _running = null;
    }
  }

  /// Runs an asynchronous Core operation to its terminal event.
  /// The code of the last operation that failed, when Core gave one.
  String? lastCode;

  Future<Json> _job(String method, Json params) async {
    lastCode = null;
    final int id = (await core!.call(method, params))['operation'];
    final result = await _ending(id);
    if (result['event'] != 'finished') {
      lastCode = result['code'];
      if (lastCode == 'github') {
        // The sign-in is gone: the next look at GitHub offers it again.
        github = null;
        githubError = result;
      }
      throw StateError(_why(result) ?? 'Operation cancelled');
    }
    return result;
  }

  /// Why an operation failed, in the person's language when Core gave a code.
  String? _why(Json e) => strings.containsKey('board.${e['code']}')
      ? t('board.${e['code']}')
      : strings.containsKey('git.${e['code']}')
      ? t('git.${e['code']}')
      : e['reason'];

  // Project and SDK

  Future<void> _open(String folder) async {
    final Json result = await core!.call('project.open', {'path': folder});
    if (project?['path'] != result['path']) {
      requests.clear();
      paired = false;
    }
    project = result;
    features = result['features'];
    if (features['pair'] != true) paired = false;
    _state(await core!.call('core.state'));
    prefs.remember(result['path']);
    if (editing) _agents(await _listen());
    await _files();
  }

  // Agents

  Future<Json> _listen() async =>
      await core!.call('agent.listen', {'enabled': agentsAllowed});

  void _agents(Json state) {
    agents = List<String>.from(state['agents']);
    agentsAllowed = state['enabled'];
    notifyListeners();
  }

  /// Lets agents into this project, or sends them away.
  Future<void> allowAgents(bool allowed) async {
    agentsAllowed = allowed;
    try {
      _agents(await _listen());
    } catch (e) {
      failure(e);
    }
  }

  Future<List<String>> agentGuide() async {
    final Json made = await core!.call('agents.guide');
    await _files();
    notifyListeners();
    return List<String>.from(made['created']);
  }

  /// How an agent joins this project: the command and the configuration.
  Future<Json> agentSetup() async => await core!.call('agent.connect', {
    if (!install.local) 'python': install.stable,
  });

  Future<void> _question(Json e) async {
    final int number = e['question'];
    if (e['expired'] == true) {
      withdraw?.call(number);
      return;
    }
    final allow = await confirmAgent?.call(e) ?? false;
    try {
      await core?.call('agent.answer', {'question': number, 'allow': allow});
    } on StateError {
      // The time to answer is over, or the agent has left.
    }
  }

  /// Shows what an agent changed. Several changes in a row are read once.
  void _changed(String method) {
    final part = method.split('.').first;
    note(t('logAgent', [method]));
    _stale?.cancel();
    _stale = Timer(const Duration(milliseconds: 120), () async {
      if (closed || core == null || project == null) return;
      try {
        if (part == 'git') await _readGit();
        if (part == 'sdk' || part == 'git') {
          await refreshSdk();
          project = await core!.call('project.open', {'path': path});
        }
        _state(await core!.call('core.state'));
        await _files();
        if (part == 'listing' || part == 'file') await readListing();
      } catch (e) {
        failure(e);
      }
    });
  }

  void _state(Json state) {
    players = List<int>.from(state['players']);
    player = state['player'] ?? 1;
    if (environment != state['environment']) {
      environment = state['environment'];
      requests.clear();
      contents = null;
    }
    notifyListeners();
  }

  Future<void> open(String folder) => _guard(() async {
    await _open(folder);
    if (editing) {
      await _lastTabs();
      unawaited(refreshGit());
    }
    note(t('logOpened', [project!['id'], project!['sdk'] ?? '—']), 'ready');
  });

  Future<bool> create(
    String folder,
    String title,
    String sdk, {
    String template = 'code',
    List<String> display = const ['color', 'mono'],
    bool repository = false,
  }) async {
    String? made;
    await _guard(() async {
      await refreshSdk();
      if (!catalog.any((r) => r['version'] == sdk && r['installed'])) {
        await _install(sdk);
      }
      final Json result = await core!.call('project.create', {
        'path': folder,
        'title': title,
        'sdk': sdk,
        'template': template,
        'display': display,
        'repository': repository,
      });
      made = result['path'];
    });
    if (made == null) return false;
    prefs.remember(made!);
    await edit(made!);
    return true;
  }

  // Files and scenes

  Json? get entry {
    for (final Json row in files?['entries'] ?? const []) {
      if (row['path'] == selected) return row;
    }
    return null;
  }

  /// Reads the tree again. The start scene is what an editor shows first.
  String? _problem;
  Future<void> _files() async {
    final Json tree = await core!.call('project.files');
    files = tree;
    artRevision++;
    if (editing && tree['scenes'] == true && tree['problem'] == null) {
      await editor.load();
    }
    if (tree['problem'] case final String text when text != _problem) {
      note(t('sceneProblem', [text]), 'failed');
    }
    _problem = tree['problem'];
    if (entry == null) selected = null;
    also = {
      for (final row in picked)
        if (row['path'] != selected) row['path'],
    };
    for (final name in [...docs.keys]) {
      final doc = await _read(name);
      if (doc != null) {
        docs[name] = doc;
      } else if (!drafts.containsKey(name)) {
        close(name);
      }
    }
    await _look();
  }

  // Tabs

  /// The comparison picked in the git panel has a tab.
  bool diff = false;

  /// The game is beside the scene, and has the keys: it was clicked last.
  bool hands = false;

  /// The side shows the values of the running game, not the Inspector.
  bool watching = false;

  /// The Inspector shows the asset picked in the project, not the scene.
  bool aside = false;

  List<String> get tabs => [
    if (features['scenes'] == true) 'scene',
    if (!prefs.beside) 'game',
    ...docs.keys,
    if (diff) 'diff',
  ];

  /// The tab on the screen.
  String get at => tabs.contains(tab) ? tab : tabs.firstOrNull ?? '';
  bool get playing => live && (prefs.beside ? hands : at == 'game');

  void look(bool asset) {
    if (aside == asset) return;
    aside = asset;
    // One thing is picked at a time: a file, or objects of the scene.
    if (asset) editor.select(null);
    notifyListeners();
  }

  /// Everything picked in the project, in the order of the tree.
  List<Json> get picked => [
    for (final Json row in files?['entries'] ?? const [])
      if (row['path'] == selected || also.contains(row['path'])) row,
  ];

  /// Whether the project shows this entry as picked.
  bool marked(String path) =>
      (aside || features['scenes'] != true) &&
      (path == selected || also.contains(path));

  /// Picks one more entry, or lets it go.
  Future<void> mark(String path) async {
    if (!aside && features['scenes'] == true || selected == null) {
      look(true);
      return select(path);
    }
    final all = {selected!, ...also};
    if (!all.remove(path)) {
      also = all;
      selected = path;
    } else if (all.isEmpty) {
      return;
    } else {
      selected = all.last;
      also = all..remove(selected);
    }
    notifyListeners();
    await _look();
  }

  /// Picks these entries; the first one is what the Inspector shows.
  Future<void> markAll(List<String> paths) async {
    if (paths.isEmpty) return;
    look(true);
    await select(paths.first);
    also = paths.skip(1).toSet();
    notifyListeners();
  }

  void take(bool keys) {
    if (hands == keys) return;
    hands = keys;
    if (!keys) send(0);
    notifyListeners();
  }

  void show(String next) {
    hands = next == 'game';
    if (!hands) send(0);
    if (next == 'diff') diff = true;
    if (!hands || !prefs.beside) tab = next;
    watching = hands;
    _keepTabs();
    notifyListeners();
    if (docs.containsKey(next) && selected != next) unawaited(select(next));
  }

  /// The tabs come back when the project is opened again.
  /// They are the person's own, so they stay out of the project and of git.
  File? get _places => windows == null || path == null
      ? null
      : File(
          '${windows!.folder.parent.path}/workspaces/${Windows.key(path)}.json',
        );

  void _keepTabs() {
    final file = _places;
    if (core == null || file == null) return;
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode({
          'tabs': [...docs.keys],
          'tab': tab,
        }),
      );
    } on FileSystemException {
      // A read-only folder: the tabs are just not remembered.
    }
  }

  Future<void> _lastTabs() async {
    try {
      final Json saved = jsonDecode(await _places!.readAsString());
      final known = {
        for (final Json row in files?['entries'] ?? const []) row['path'],
      };
      for (final name in (saved['tabs'] as List).whereType<String>()) {
        if (!known.contains(name)) continue;
        if (await _read(name) case final Doc doc) docs[name] = doc;
      }
      if (saved['tab'] case final String last) tab = last;
      if (docs.containsKey(tab)) await select(tab);
      notifyListeners();
    } catch (_) {
      // Opened for the first time: a game from code starts with its code.
      final known = [
        for (final Json row in files?['entries'] ?? const [])
          if (row['kind'] == 'script') row['path'] as String,
      ];
      if (features['scenes'] == true || known.isEmpty || docs.isNotEmpty) {
        return;
      }
      final main = known.where((p) => projectName(p) == 'main.cpp');
      await openText(main.firstOrNull ?? known.first);
      if (docs.containsKey(selected)) await select(selected!);
    }
  }

  /// The text of a file, or null when it is not there or too long to edit.
  Future<Doc?> _read(String name) async {
    try {
      final file = File('$path/$name');
      final low = name.toLowerCase();
      if (low.endsWith('.png') || low.endsWith('.wav')) {
        return await file.exists() ? const Doc('', true) : null;
      }
      if (await file.length() > 256 << 10) return null;
      final data = await file.readAsBytes();
      final fixed =
          name.endsWith('.scene.json') ||
          name.endsWith('.prefab.json') ||
          const {'game.json', 'studio.json', 'assets.json'}.contains(name);
      try {
        return Doc(utf8.decode(data), fixed);
      } on FormatException {
        return Doc(utf8.decode(data, allowMalformed: true), true);
      }
    } on FileSystemException {
      return null;
    }
  }

  /// Opens an entry of the project where it is edited: a scene on the canvas,
  /// an asset beside it, and a text in a tab.
  Future<void> openEntry(String name) async {
    await select(name);
    final row = entry;
    switch (row?['kind']) {
      case 'scene' || 'prefab' when row!['id'] != null:
        await editor.show(row['id']);
        show('scene');
      case 'script' || 'text':
        await openText(name);
      case 'image' || 'sound':
        // A game of scenes has the asset at the side already.
        if (features['scenes'] != true ||
            row!['kind'] == 'sound' && !name.toLowerCase().endsWith('.wav')) {
          await openText(name);
        } else {
          aside = true;
          prefs.change(() => prefs.right = true);
        }
      default:
    }
  }

  Future<void> openText(String name) async {
    final doc = await _read(name);
    if (doc == null || closed) return;
    docs[name] = doc;
    show(name);
  }

  /// Takes a tab away. The one next to it comes on the screen.
  void close(String name) {
    if (name == 'diff') diff = false;
    final at = docs.keys.toList().indexOf(name);
    docs.remove(name);
    if (tab == name) {
      final left = docs.keys.toList();
      tab = left.isEmpty ? '' : left[at.clamp(0, left.length - 1)];
    }
    _keepTabs();
    notifyListeners();
  }

  // Changes on the disk

  bool _walking = false;
  Map<String, Object>? _seen;
  static const _unseen = {
    'build',
    'dist',
    'studio',
    'node_modules',
    '__pycache__',
  };

  /// Reads the project again when another window, a program or an agent changed
  /// its files.
  Future<void> lookAtDisk() async {
    if (_walking || busy || files == null || closed) return;
    _walking = true;
    try {
      final now = <String, Object>{};
      Future<void> walk(Directory folder) async {
        await for (final entry in folder.list(followLinks: false)) {
          final name = projectName(entry.path);
          if (name.startsWith('.') || _unseen.contains(name)) continue;
          if (entry is Directory) {
            now[entry.path] = 0;
            await walk(entry);
          } else if (entry is File) {
            final stat = await entry.stat();
            now[entry.path] = (stat.size, stat.modified);
          }
          if (now.length > 5000) return;
        }
      }

      await walk(Directory(path!));
      final before = _seen;
      _seen = now;
      if (before == null || mapEquals(before, now) || busy || closed) return;
      final meta = now.keys.where((p) => projectName(p) == 'game.json');
      if (meta.any((p) => before[p] != now[p])) {
        final Json next = await core!.call('project.open', {'path': path});
        project = next;
        features = next['features'];
        await refreshSdk();
        if (role == Role.settings) await readListing();
      }
      await refreshFiles();
      if (editing) await refreshGit();
    } on FileSystemException {
      // A file went away meanwhile; the next look sees the rest.
    } catch (e) {
      if (core != null) failure(e);
    } finally {
      _walking = false;
    }
  }

  Future<void> refreshFiles() async {
    if (core == null || project == null || busy) return;
    try {
      await _files();
    } catch (e) {
      failure(e);
    }
  }

  Future<void> select(String path) async {
    selected = path;
    also = const {};
    notifyListeners();
    try {
      await _look();
    } catch (e) {
      failure(e);
    }
  }

  /// Loads the selected file. Only the latest request reaches the screen.
  Future<void> _look() async {
    final request = ++_looking;
    final row = entry;
    Json? found;
    try {
      if (const {'image', 'model', 'sound', 'text'}.contains(row?['kind'])) {
        found = await core!.call('asset.inspect', {'path': row!['path']});
        if (found!['assets'].isEmpty && found['types'].isEmpty) found = null;
      }
    } finally {
      if (request == _looking && !closed) {
        asset = found;
        notifyListeners();
      }
    }
  }

  /// Core works on the saved game, so the scene edits go there first.
  Future<void> _saveScenes() async {
    await _editorSaves();
    if (editor.dirty.isNotEmpty && !await editor.save()) {
      throw StateError(editor.error ?? t('sceneConflict'));
    }
    await _saveCode();
  }

  // Code

  /// The text of an open file as its editor shows it.
  String codeOf(String path) =>
      drafts[path]?.text ?? (docs[path]?.text ?? '').replaceAll('\r\n', '\n');

  void edited(String path, String text) {
    final draft = drafts[path] ??= Draft(docs[path]?.text ?? '', '');
    draft.text = text;
    if (!draft.gone && text == draft.base.replaceAll('\r\n', '\n')) {
      drafts.remove(path);
      clashes.remove(path);
    }
    notifyListeners();
  }

  Future<void> _saveCode() async {
    for (final MapEntry(key: name, value: draft) in [...drafts.entries]) {
      final text = draft.text;
      final body = draft.base.contains('\r\n')
          ? text.replaceAll('\n', '\r\n')
          : text;
      try {
        // Core compares and writes in one step, so nothing slips in between.
        await core!.call('file.write', {
          'path': name,
          'text': body,
          if (draft.gone) 'create': true else 'was': draft.base,
        });
      } on StateError {
        final there = await File('$path/$name').exists();
        final now = there ? (await _read(name))?.text ?? '' : null;
        if (draft.gone ? !there : now == draft.base) rethrow;
        clashes[name] = now;
        notifyListeners();
        throw StateError(t(there ? 'codeConflict' : 'codeGone', [name]));
      }
      clashes.remove(name);
      outdated = live;
      if (docs.containsKey(name)) docs[name] = Doc(body, false);
      // What was typed meanwhile is still unsaved.
      drafts.remove(name);
      if (draft.text != text) drafts[name] = Draft(body, draft.text);
    }
    notifyListeners();
  }

  /// Saves the scenes and the code.
  Future<void> save() async {
    lastError = null;
    if (core == null || closed) return;
    try {
      if (editor.dirty.isNotEmpty) outdated = live;
      await _saveScenes();
    } catch (e) {
      failure(e);
    }
  }

  /// Files that changed on the disk under unsaved text: what is there now, or
  /// null when the file is gone. Both versions stay until the person chooses.
  final clashes = <String, String?>{};

  /// Writes the author's text over the version of the disk they have seen.
  Future<void> keepMine(String path) async {
    final draft = drafts[path], theirs = clashes[path];
    if (draft == null || !clashes.containsKey(path)) return;
    drafts[path] = Draft(theirs ?? draft.base, draft.text, theirs == null);
    await save();
  }

  /// Forgets the unsaved text of a file and takes what is on the disk.
  Future<void> revert(String path) async {
    drafts.remove(path);
    clashes.remove(path);
    lastError = null;
    if (await _read(path) case final Doc doc) {
      docs[path] = doc;
      notifyListeners();
    } else {
      close(path);
    }
  }

  Future<void> loadHints() async {
    try {
      hints = await core!.call('script.hints');
      notifyListeners();
    } catch (_) {
      // Without the SDK the editor still edits; the build says what is wrong.
    }
  }

  /// Shows a line of a file, as an error in the console names it.
  Future<void> openAt(String path, int line) async {
    jumpLine = line;
    jump++;
    await select(path);
    await openText(path);
    notifyListeners();
  }

  Future<bool> add(
    String kind,
    String folder,
    String name,
    String? from, {
    String? object,
  }) async {
    var done = false;
    lastError = null;
    await _guard(() async {
      await _saveScenes();
      final Json made = await core!.call('project.add', {
        'kind': kind,
        'folder': folder,
        'name': name,
        'source': ?from,
        'object': ?object,
      });
      done = true;
      selected = made['path'];
      outdated = live;
      await _files();
    }, running: true);
    return done;
  }

  /// Renames or moves entries of the tree; Core changes the scenes with them.
  Future<bool> moveEntries(Map<String, String> ways) => _entryChange(
    () => core!.call('file.move', {
      'path': [...ways.keys],
      'to': [...ways.values],
    }),
    () => _moved(ways),
  );

  /// The tabs and what is picked follow the files.
  void _moved(Map<String, String> ways) {
    String moved(String path) {
      for (final MapEntry(key: from, value: to) in ways.entries) {
        if (path == from || path.startsWith('$from/')) {
          return to + path.substring(from.length);
        }
      }
      return path;
    }

    if (selected case final String path) selected = moved(path);
    also = {for (final path in also) moved(path)};
    tab = moved(tab);
    final open = {...docs};
    docs.clear();
    for (final e in open.entries) {
      docs[moved(e.key)] = e.value;
    }
  }

  Future<bool> removeEntries(List<String> paths) => _entryChange(
    () => core!.call('file.remove', {'path': paths}),
    () => note(t('deletedNote', [paths.join(', ')]), 'ready'),
  );

  Future<bool> duplicateEntries(List<String> paths) async {
    var made = const <String>[];
    return _entryChange(() async {
      final Json done = await core!.call('file.duplicate', {'path': paths});
      made = List<String>.from(done['path']);
    }, () => _pickMade(made));
  }

  void _pickMade(List<String> paths) {
    aside = true;
    selected = paths.first;
    also = paths.skip(1).toSet();
  }

  /// How many changes of the scenes and files can be taken back, or made again.
  int get undos => features['scenes'] == true && files?['problem'] == null
      ? editor.undos
      : files?['undo'] ?? 0;
  int get redos => features['scenes'] == true && files?['problem'] == null
      ? editor.redos
      : files?['redo'] ?? 0;

  /// Takes back the last change, of a scene or of files, or makes it again.
  Future<void> step(String way) async {
    if ((way == 'undo' ? undos : redos) == 0) return;
    if (features['scenes'] == true && files?['problem'] == null) {
      // Quick presses wait for each other there.
      if (await editor.step(way) case final Json file) await _stepped(file);
      return;
    }
    Json? file;
    await _guard(() async {
      await _saveCode();
      file = (await core!.call('editor.$way'))['file'];
    }, running: true);
    if (file != null) await _stepped(file!);
  }

  /// Follows the files that undo or redo has moved, returned or taken away.
  Future<void> _stepped(Json file) async {
    try {
      final all = [file['path']].expand((p) => p is List ? p : [p]);
      final paths = List<String>.from(all);
      if (file['action'] == 'move') {
        final from = [file['from']].expand((p) => p is List ? p : [p]);
        _moved({for (final (i, p) in from.indexed) p as String: paths[i]});
      } else if (file['action'] == 'restore') {
        _pickMade(paths);
      }
      note(t('did_${file['action']}', [paths.join(', ')]));
      outdated = live;
      await _files();
    } catch (e) {
      failure(e);
    }
  }

  /// Makes the object a prefab. Its file is there at once, and picked.
  Future<void> makePrefab(Json object) async {
    lastError = null;
    if (!await editor.extract(object)) return;
    await _guard(() async {
      await _saveScenes();
      final made = editor.files.keys
          .where(
            (p) => p.endsWith('/${editor.selected?['prefab']}.prefab.json'),
          )
          .firstOrNull;
      if (made != null) selected = made;
      outdated = live;
      await _files();
    }, running: true);
  }

  Future<Json> searchText(String text) async =>
      await core!.call('project.search', {'text': text});

  Future<bool> _entryChange(
    Future<dynamic> Function() change,
    void Function() then,
  ) async {
    var done = false;
    lastError = null;
    await _guard(() async {
      await _saveScenes();
      await change();
      done = true;
      then();
      outdated = live;
      await _files();
    }, running: true);
    return done;
  }

  /// Files dropped on the window or picked together. Pictures and samples come
  /// first: maps and songs are made of them.
  /// Lets the game have objects in 3D.
  Future<bool> enableSpace() async {
    var done = false;
    await _guard(() async {
      await _saveScenes();
      features = await core!.call('scene.space');
      done = true;
      await _files();
    }, running: true);
    return done;
  }

  Future<void> importFiles(List<String> sources, String folder) async {
    lastError = null;
    String? failed;
    int order(String path) =>
        RegExp(r'\.(csv|song)$', caseSensitive: false).hasMatch(path)
        ? 1
        : RegExp(r'\.obj$', caseSensitive: false).hasMatch(path)
        ? -1
        : 0;
    // A model brings its materials and pictures itself.
    final models = sources.any((path) => order(path) == -1);
    sources = [
      for (final path in sources)
        if (!path.toLowerCase().endsWith('.mtl')) path,
    ];
    await _guard(() async {
      await _saveScenes();
      for (final source in [
        ...sources.where((path) => order(path) == -1),
        ...sources.where((path) => order(path) == 0),
        ...sources.where((path) => order(path) == 1),
      ]) {
        final name = source.split(RegExp(r'[/\\]')).last;
        if (models &&
            order(source) == 0 &&
            File('$path/$folder/$name').existsSync()) {
          continue;
        }
        try {
          final Json made = await core!.call('project.add', {
            'kind': 'asset',
            'folder': folder,
            'source': source,
          });
          selected = made['path'];
        } catch (e) {
          failed = '${source.split(RegExp(r'[/\\]')).last}: ${say(e)}';
          note(failed!, 'error');
        }
      }
      outdated = live;
      await _files();
    }, running: true);
    if (failed != null) {
      lastError = failed;
      failures++;
      notifyListeners();
    }
  }

  Future<Json> assetPreview(Json entry, String? name) async =>
      await core!.call('asset.preview', {'entry': entry, 'name': ?name});

  Future<(Json?, String?)> assetPropose(String path) async {
    try {
      final entry = await core!.call('asset.propose', {'path': path});
      return (entry as Json?, null);
    } catch (e) {
      return (null, say(e));
    }
  }

  /// Saves a change of the assets and shows it. Returns what went wrong.
  /// The sound that plays now, or is being made, named by what asked for it.
  String? hearing;
  Timer? _heard;

  Future<String?> hear(String key, Json params) async {
    final stop = hearing == key;
    _heard?.cancel();
    if (hearing != null) hearFile(null);
    hearing = stop ? null : key;
    notifyListeners();
    if (stop) return null;
    try {
      final String path = await core!.call('asset.listen', params);
      final wav = await File(path).readAsBytes();
      if (hearing != key || closed) return null;
      _heard = Timer(hearFile(wav), () {
        hearing = null;
        notifyListeners();
      });
      return null;
    } catch (e) {
      if (hearing == key) hearing = null;
      notifyListeners();
      return say(e);
    }
  }

  Future<String?> assetChange(String method, Json params) async {
    if (busy || closed) return t('loading');
    try {
      await _saveScenes();
      await core!.call(method, params);
      await _files();
      return null;
    } catch (e) {
      return say(e);
    }
  }

  // Git

  /// The repository as git.state gives it; null until it was read.
  Json? git;
  String? get remoteUrl => (git?['remote'] as Map?)?['url'];
  List<Json> commits = const [];
  bool moreCommits = false;
  Json branches = const {};

  Future<void> _readGit() async {
    final Json state = await core!.call('git.state');
    git = state;
    if (state['repository'] == true) {
      final Json log = await core!.call('git.log');
      commits = List<Json>.from(log['commits']);
      moreCommits = log['more'];
      branches = await core!.call('git.branches');
    } else {
      commits = const [];
      branches = const {};
    }
    notifyListeners();
  }

  /// GitHub as git is signed in to it: `login`, `owners`, `repositories` and `identity`.
  Json? github, githubError;
  bool githubReading = false;

  /// With [signIn] the helper of git may open the browser.
  Future<void> readGitHub({bool signIn = false}) async {
    if (core == null || githubReading) return;
    githubReading = true;
    githubError = null;
    notifyListeners();
    try {
      await core!.call('github.read', {'signIn': signIn});
    } catch (e) {
      githubReading = false;
      githubError = {'reason': say(e)};
      notifyListeners();
    }
  }

  Future<void> refreshGit() async {
    if (core == null || project == null || closed) return;
    try {
      await _readGit();
    } catch (e) {
      failure(e);
    }
  }

  Future<void> olderCommits() async {
    try {
      final Json log = await core!.call('git.log', {'skip': commits.length});
      commits = [...commits, ...List<Json>.from(log['commits'])];
      moreCommits = log['more'];
      notifyListeners();
    } catch (e) {
      failure(e);
    }
  }

  Future<Json> gitRead(String action, Json params) async =>
      await core!.call('git.$action', params);

  static const _online = {'fetch', 'pull', 'push', 'publish', 'link'};

  /// A change of the repository. What is unsaved is saved first: git sees only
  /// files. Then everything the window shows is read again.
  Future<bool> gitChange(String action, [Json params = const {}]) async {
    var done = false;
    lastError = null;
    await _guard(() async {
      await _saveScenes();
      try {
        if (_online.contains(action)) {
          await _job('git.$action', params);
        } else {
          await core!.call('git.$action', params);
        }
        done = true;
      } finally {
        if (!closed && core != null) {
          await _readGit();
          if (File('$path/game.json').existsSync()) {
            final Json now = await core!.call('project.open', {'path': path});
            project = now;
            features = now['features'];
          }
          outdated = live;
          await _files();
        }
      }
    }, running: !_online.contains(action));
    return done;
  }

  /// Copies a repository to this computer and opens the game in it.
  Future<bool> clone(String url, String folder) async {
    var done = false;
    lastError = null;
    await _guard(() async {
      await _job('git.clone', {'url': url, 'path': folder});
      if (!File('$folder/game.json').existsSync()) {
        throw StateError(t('cloneNoGame', [folder]));
      }
      done = true;
    });
    if (done) await edit(folder);
    return done;
  }

  // Windows

  /// How the manager leaves the screen, replaced in tests.
  void Function() leave = () => exit(0);

  /// Opens [folder] in its own editor window, or shows the one it already has.
  /// Then the manager closes, unless it still has work: a running console,
  /// a download or an update. The editor has a button that opens it again.
  Future<void> edit(String folder) => _window(() async {
    if (!File('$folder/game.json').existsSync()) {
      throw StateError(t('notProject', [folder]));
    }
    final path = Windows.canonical(folder);
    await windows!.open(path);
    prefs.remember(path);
    if (!await windows!.visible(path)) return;
    if (!manager || closed || busy || live || updates.applying) return;
    await shutdown();
    leave();
  });

  Future<void> showManager() => _window(() => windows!.open(null));

  Future<void> showDevices() =>
      _window(() => windows!.open(null, role: Role.devices));

  /// Opens a section: of the manager, or of the settings of this project.
  Future<void> showSettings(String section) async => manager
      ? prefs.change(() => prefs.page = section)
      : _window(
          () => windows!.open(
            folder,
            role: folder == null ? null : Role.settings,
            section: section,
          ),
        );

  /// What another window asks this one for.
  Future<bool> _asked(String word, String argument) async {
    if (closed) return false;
    if (word == 'open') {
      prefs.change(() => prefs.page = argument);
      return true;
    }
    if (!editing) return false;
    if (word == 'capture') return live && await capture();
    await save();
    return editor.dirty.isEmpty && drafts.isEmpty;
  }

  /// The files are what this window works on: the editor puts its changes there.
  Future<void> _editorSaves() async {
    if (role != Role.settings || folder == null) return;
    if (await windows?.request(folder!, 'save') == false) {
      throw StateError(t('editorUnsaved'));
    }
  }

  Future<void> _window(Future<void> Function() work) async {
    if (switching || closed || windows == null) return;
    lastError = null;
    try {
      await work();
    } catch (error) {
      failure(error);
    }
  }

  Future<void> watchEditors() async {
    final found = await windows?.editors() ?? const [];
    if (closed || listEquals(found, editors)) return;
    editors = found;
    notifyListeners();
  }

  Future<void> refreshSdk() async {
    final rows = await core!.call('sdk.catalog', {
      if (manager || role == Role.settings) 'projects': prefs.recent,
    });
    catalog = List<Json>.from(rows);
    tools = await core!.call('tools.check');
    notifyListeners();
  }

  /// Another window may have installed or removed one meanwhile.
  Future<void> lookAtSdk() async {
    if (core == null || busy || closed) return;
    try {
      await refreshSdk();
    } catch (e) {
      if (core != null) failure(e);
    }
  }

  // Devices and the tools they need

  Json devices = const {};
  double progress = 0;
  bool _asking = false;

  List<Json> get consoles => List<Json>.from(devices['consoles'] ?? const []);

  /// Boards on USB cables. The name is null until Studio has talked to one.
  List<Json> get ports => List<Json>.from(devices['ports'] ?? const []);

  /// Where the next run goes: '' is the simulator, also when the chosen
  /// console is gone.
  String get target {
    final chosen = prefs.target;
    return consoles.any((d) => 'device:${d['id']}' == chosen) ||
            ports.any((p) => 'usb:${p['port']}' == chosen)
        ? chosen
        : '';
  }

  /// The simulator can pause and show the scene; a console only runs.
  bool get simulated => ran?['device'] == null && !remote;

  /// The game runs on a console by USB: its picture is there.
  bool get remote => ran != null && screens.isEmpty;
  Json? ran;

  /// Chooses where the Run button runs the game.
  void aim(String next) {
    if (busy) return;
    prefs.change(() {
      if (next == 'color' || next == 'mono') {
        prefs.target = '';
        prefs.display = next;
      } else {
        prefs.target = next;
        // The editor shows the scene as this console will.
        for (final d in consoles) {
          if ('device:${d['id']}' == next) prefs.display = d['display'];
        }
      }
    });
    notifyListeners();
    refreshFiles();
  }

  Future<void> refreshDevices() async {
    if (_asking || core == null || closed) return;
    _asking = true;
    try {
      final Json next = await core!.call('devices.list');
      if (jsonEncode(next) != jsonEncode(devices)) {
        devices = next;
        notifyListeners();
      }
    } catch (_) {
      // Core has stopped; its own event says so.
    } finally {
      _asking = false;
    }
  }

  Future<bool> changeDevice(String method, Json params) async {
    lastError = null;
    try {
      final result = await core!.call('devices.$method', params);
      if (method == 'create') {
        prefs.change(() => prefs.target = 'device:${result['id']}');
      }
      await refreshDevices();
      return true;
    } catch (e) {
      failure(e);
      return false;
    }
  }

  /// The developer's games on the console at a USB port; null until it answered.
  Json? board;

  Future<void> readBoard(
    String port, [
    String action = 'games',
    String? id,
  ]) async {
    board = null;
    await _guard(() async {
      if (action == 'install') {
        await _saveScenes();
        await _need('device');
        await _build();
      }
      progress = 0;
      final result = await _job('console.$action', {
        'port': port,
        if (id != null) 'id': id,
      });
      board = result['console'];
    });
    await refreshDevices(); // the console has told its name
  }

  bool hasTool(String name) => List<Json>.from(
    tools?['packages'] ?? const [],
  ).any((r) => r['name'] == name && r['ready'] == true);

  Future<void> _installTool(String name) async {
    installing = name;
    progress = 0;
    note(t('logInstallingTool', [t('tool.$name')]), 'preparing');
    try {
      await _job('tools.install', {'name': name});
      tools = await core!.call('tools.check');
      note(t('logInstalledTool', [t('tool.$name')]), 'ready');
    } finally {
      installing = null;
    }
  }

  Future<void> installTool(String name) => _guard(() => _installTool(name));

  Future<void> removeTool(String name) => _guard(() async {
    await core!.call('tools.remove', {'name': name});
    tools = await core!.call('tools.check');
    note(t('logRemovedTool', [t('tool.$name')]), 'ready');
  });

  Future<void> clearCache() => _guard(() async {
    await core!.call('cache.clear');
    tools = await core!.call('tools.check');
  });

  /// Asks for what a console run needs and is not on this computer yet.
  Future<void> _need(String name) async {
    tools = await core!.call('tools.check'); // another window may have it now
    if (hasTool(name)) return;
    if (await confirmTool?.call(name) != true) {
      throw StateError(t('toolRequired', [t('tool.$name')]));
    }
    await _installTool(name);
  }

  /// Turns a virtual console on without a game, at its home screen.
  Future<void> boot(String id) => _guard(() async {
    await _need('emulator');
    note(t('logBooting'), 'preparing');
    final result = await core!.call('session.start', {
      'target': 'qemu',
      'device': id,
      'home': true,
    });
    final int number = result['operation'];
    if (_ended.remove(number) == null) operation = number;
  });

  /// HOME of the console: leaves the game.
  void home() {
    if (operation == null || simulated) return;
    core!
        .call('session.input', {'operation': operation, 'key': 'Q'})
        .catchError((Object e) {
          if (ran != null) failure(e);
        });
  }

  Future<void> _install(String version) async {
    installing = version;
    note(t('logInstalling', [version]), 'preparing');
    try {
      await _job('sdk.install', {'version': version});
      await refreshSdk();
      note(t('logInstalled', [version]), 'ready');
    } finally {
      installing = null;
    }
  }

  Future<void> installSdk(String version) => _guard(() => _install(version));
  Future<void> checkTools() => _guard(refreshSdk);

  Future<void> removeSdk(String version) => _guard(() async {
    await core!.call('sdk.remove', {'version': version});
    await refreshSdk();
    note(t('logRemoved', [version]), 'ready');
  });

  /// The newest SDK this game can move to, when there is one.
  Json? get newerSdk {
    final String? pin = project?['sdk'];
    // The catalog is newest first and ends the search at the pinned version.
    for (final row in catalog) {
      if (pin == null || row['version'] == pin) return null;
      if (row['compatible'] && catalog.any((r) => r['version'] == pin)) {
        return row;
      }
    }
    return null;
  }

  /// Moves the game to [version], downloading it when it is not here yet.
  Future<void> selectSdk(String version) => _guard(() async {
    await _saveScenes();
    if (!catalog.any((r) => r['version'] == version && r['installed'])) {
      await _install(version);
    }
    await core!.call('sdk.select', {'version': version});
    await _open(path!);
    note(t('logOpened', [project!['id'], version]), 'ready');
  });

  // Session

  /// Runs the game from its start, or only the scene open in the editor.
  Future<void> start() => _guard(() async {
    note(path ?? folder!, 'preparing');
    await _open(path ?? folder!);
    await _saveScenes();
    await refreshSdk();
    if (project!['sdk'] case final String pin
        when !catalog.any((r) => r['version'] == pin && r['installed'])) {
      if (await confirmSdk?.call(pin) != true) {
        throw StateError(t('sdkRequired', [pin]));
      }
      await _install(pin);
    }
    await core!.call('project.validate');
    final place = target;
    if (!local) {
      problems = const [];
      return _development(place);
    }
    note(
      t('logBuilding', [place.isEmpty ? prefs.display : t('consoleBuild')]),
      'compiling',
    );
    problems = const [];
    changes = const [];
    outdated = false;
    watched = null;
    _layouts.clear();
    if (place.isNotEmpty) {
      if ([
        place,
        if (partners.containsKey(pair)) pair!,
      ].any((p) => p.startsWith('device:'))) {
        await _need('emulator');
      }
      await _need('device');
      if (features['runtime'] == true) await _need('server');
      await _build();
      note(t('logBooting'), 'preparing');
      final result = await core!.call('session.start', {
        'target': place.startsWith('usb:') ? 'usb' : 'qemu',
        if (place.startsWith('usb:'))
          'port': place.substring(4)
        else
          'device': place.substring(7),
        ..._partner(),
      });
      final int id = result['operation'];
      if (_ended.remove(id) == null) operation = id;
      return;
    }
    if (features['runtime'] == true) {
      await _need('server');
      if (prefs.record) await _record();
    }
    final one = prefs.oneScene && features['scenes'] == true && editor.isScene;
    final result = await core!.call(one ? 'editor.run' : 'session.start', {
      'display': prefs.display,
      'language': prefs.gameLanguage,
      if (one) 'scene': editor.id,
      if (!one) ..._company(),
    });
    final int id = result['operation'];
    if (_ended.remove(id) == null) operation = id;
  });

  /// Starts a capture for the next run, unless one waits for it already.
  Future<void> _record() async {
    await readProfiles();
    if (profiles.lastOrNull case final last? when last['stopped'] != true) {
      return;
    }
    await core!.call('profile.start');
  }

  /// Runs the version on the server, byte for byte, with its test services.
  Future<void> _development(String place) async {
    if (place.isEmpty) throw StateError(t('developmentConsole'));
    final usb = place.startsWith('usb:');
    if (!usb) await _need('emulator');
    note(t('logFetching'), 'preparing');
    final waiting = _fetching = Completer<Json>();
    try {
      await core!.call('release.fetch', {'target': usb ? 'usb' : 'qemu'});
      final answer = await waiting.future;
      if (answer['done'] != true) throw StateError('${answer['reason']}');
      if (answer['changed'] == true) note(t('developmentChanged'));
    } finally {
      _fetching = null;
    }
    final Json result = await core!.call('session.start', {
      'target': usb ? 'usb' : 'qemu',
      if (usb) 'port': place.substring(4) else 'device': place.substring(7),
      if (!usb) ..._partner(),
      if (features['services'].length > 1) 'service': cloudService,
    });
    final int id = result['operation'];
    if (_ended.remove(id) == null) operation = id;
  }

  /// The package for a console, from the sources as they are now.
  Future<Json> _build() async {
    final int id = (await core!.call('project.build'))['operation'];
    final result = await _ending(id);
    if (result['event'] != 'finished') {
      _failed(result);
      throw StateError(result['reason'] ?? t('stopping'));
    }
    return result;
  }

  /// The package of the last local build, for the person's own consoles.
  String? package;

  Future<void> buildLocally() async {
    package = null;
    problems = const [];
    await _guard(() async {
      await _saveScenes();
      await _need('device');
      if (features['runtime'] == true) await _need('server');
      package = (await _build())['package'];
    });
  }

  /// Shows what the compiler said about each file.
  void _failed(Json e) {
    problems = [
      for (final Json p in e['problems'] ?? const [])
        if (p['project'] == true) p,
    ];
    for (final line in e['output'] as List? ?? const []) {
      note(line);
    }
    for (final p in problems) {
      note('${p['file']}:${p['line']}: ${p['message']}', null, p);
    }
  }

  Json _company() => {
    if (features['runtime'] == true) 'service': 'runtime',
    if (paired) 'players': players.take(2).toList(),
  };

  Json _partner() => {
    if (partners.containsKey(pair))
      'pair': pair!.substring(pair!.indexOf(':') + 1),
  };

  /// Builds the game again with what was saved, and runs it from the start.
  Future<void> restart() async {
    if (operation != null) {
      await stop();
      for (var i = 0; i < 200 && operation != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    if (operation == null) await start();
  }

  // Play Mode

  bool get paused => play?['paused'] == true;
  Json get _target => {
    'operation': operation,
    if (screens.length > 1) 'player': screen?.player,
  };

  /// The last minute of the running or last game, as Core measured it.
  Future<void> readPerformance() async {
    try {
      performance = await core!.call('performance.read', {
        'last': 60,
        if (screens.length > 1) 'player': screen?.player,
      });
      telemetry.value++;
    } catch (_) {
      // The project was closed or another player has no values yet.
    }
  }

  /// Reads the running scene. A game without scenes can still be paused.
  Future<void> readPlay() async {
    if (_reading || !live || !simulated || operation == null || core == null) {
      return;
    }
    _reading = true;
    try {
      final Json state = await core!.call('play.state', _target);
      if (live) {
        play = state;
        telemetry.value++;
      }
    } catch (_) {
      // The game has just ended; its own event says how.
    } finally {
      _reading = false;
    }
  }

  /// The slot of the running object whose values are open.
  int? watched;
  final _layouts = <String, Json>{};

  Future<Json?> _layoutOf(String id) async {
    try {
      return _layouts[id] ??= await core!.call('scene.layout', {'id': id});
    } catch (_) {
      return null; // The scene has changed since the game was built.
    }
  }

  /// Opens the live values of what is under a point of the game's screen.
  /// [at] is a part of its width and height.
  Future<void> watchAt(Offset at) async {
    if (!simulated || features['scenes'] != true || core == null) return;
    await readPlay();
    final now = play;
    if (now == null) return;
    final layout = await _layoutOf('${now['scene']}');
    final prefabs = <String, Json>{};
    if ((now['objects'] as List).any((o) => o['copy'] == true)) {
      for (final p in editor.prefabs) {
        if (await _layoutOf(p['id']) case final Json made) {
          prefabs[p['id']] = made;
        }
      }
    }
    final screen = prefs.display == 'mono'
        ? const Size(128, 64)
        : const Size(160, 120);
    final live = runningAt(
      editor,
      now,
      layout,
      prefabs,
      Offset(at.dx * screen.width, at.dy * screen.height),
      screen,
      prefs.gameLanguage,
    );
    if (live == null || closed) return;
    watched = live['slot'];
    watching = true;
    prefs.change(() => prefs.right = true);
    notifyListeners();
  }

  Future<void> control(String action) async {
    if (!live || !simulated) return;
    try {
      await core!.call('play.control', {
        'operation': operation,
        'action': action,
      });
      await readPlay();
      notifyListeners();
    } catch (e) {
      failure(e);
    }
  }

  Future<void> change(int slot, String field, Object value) async {
    try {
      await core!.call('play.change', {
        ..._target,
        'slot': slot,
        'field': field,
        'value': value,
      });
      await _changes();
    } catch (e) {
      failure(e);
    }
  }

  Future<void> _changes() async {
    changes = List<Json>.from(await core!.call('play.changes'));
    notifyListeners();
  }

  /// Carries values changed in the running game over to the scene.
  Future<void> keep(List<int>? numbers) async {
    lastError = null;
    try {
      await core!.call('play.keep', {'changes': numbers});
      await editor.load();
      await _changes();
    } catch (e) {
      failure(e);
    }
  }

  Future<void> stop() async {
    final id = operation;
    if (id == null || status == 'stopping') return;
    note(t('stopping'), 'stopping');
    try {
      await core!.call('session.stop', {'operation': id});
    } catch (e) {
      failure(e);
    }
  }

  void press(int bit, bool down) =>
      send(down ? screen!.buttons | bit : screen!.buttons & ~bit);

  void send(int mask) {
    final target = screen;
    if (target == null || target.buttons == mask) return;
    target.buttons = mask;
    _input(target);
  }

  /// A finger at this pixel of a color simulator's panel; null lifts it.
  void touch(Screen target, (int, int)? at) {
    if (target.touch == at || !screens.contains(target)) return;
    target.touch = at;
    _input(target);
  }

  void _input(Screen target) {
    core!
        .call('session.input', {
          'operation': operation,
          'buttons': target.buttons,
          if (target.touch case (final x, final y)) 'touch': [x, y],
          if (screens.length > 1) 'player': target.player,
        })
        .catchError((Object e) {
          if (live) failure(e);
        });
  }

  void focus(int index) {
    if (index == focused || index >= screens.length) return;
    send(0);
    focused = index;
    notifyListeners();
  }

  // Arclet ID and server builds

  Future<void> _ask(String method) async {
    try {
      await _reconnect();
      await core!.call(method);
    } catch (e) {
      failure(e);
    }
  }

  Future<void> signIn() => _ask('account.login');
  Future<void> cancelSignIn() => _ask('account.cancel');
  Future<void> signOut() => _ask('account.logout');

  /// Reads the sign-in, then what the server holds for this window.
  Future<void> refreshAccount() async {
    if (core == null) return;
    try {
      final Json state = await core!.call('account.state');
      // The code of a sign-in in progress came earlier with its event.
      account = {if (state['waiting'] == true) ...account, ...state};
      if (state['signedIn'] != true) {
        nick = release = cloud = null;
        cloudConsoles = const [];
      } else {
        if (project != null) await core!.call('release.status');
        await core!.call('account.projects');
      }
      notifyListeners();
    } catch (e) {
      if (core != null) failure(e);
    }
  }

  static bool _working(Object? target) =>
      const {'queued', 'building'}.contains((target as Map)['status']);

  /// When a target of the server build came to its present step.
  final Map<String, DateTime> buildSince = {};
  Timer? _builds;

  bool get serverBuilding =>
      List.of(release?['targets'] ?? const []).any(_working);

  /// Tells how the builds on the server go, whatever page is open.
  void _follow(Json? before, Json now) {
    final same =
        before?['game'] == now['game'] && before?['version'] == now['version'];
    final was = {
      if (same)
        for (final t in before!['targets'] ?? const []) t['target']: t,
    };
    for (final t in List.of(now['targets'] ?? const [])) {
      final String name = t['target'];
      final old = was[name];
      if (_working(t)) {
        if (t['waited'] case final int seconds) {
          buildSince[name] = DateTime.now().subtract(
            Duration(seconds: seconds),
          );
        } else if (old?['status'] != t['status']) {
          buildSince[name] = DateTime.now();
        }
      } else if (old != null && _working(old)) {
        note(
          t['status'] == 'built'
              ? this.t('logBuilt', [now['version'], name, t['bytes']])
              : this.t('logBuildFailed', [now['version'], name]),
        );
      }
    }
    _builds?.cancel();
    if (List.of(now['targets'] ?? const []).any(_working)) {
      _builds = Timer(const Duration(seconds: 5), () {
        if (closed || core == null || sending != null) return;
        core!
            .call('release.status')
            .catchError((Object _) => <String, dynamic>{});
      });
    }
  }

  /// Another window may have signed in or out while this one was behind.
  Future<void> noticeAccount() async {
    if (core == null || account['waiting'] == true) return;
    try {
      final Json state = await core!.call('account.state');
      if (state['signedIn'] != account['signedIn']) await refreshAccount();
    } catch (_) {
      // The page itself says why, when it is open.
    }
  }

  /// Asks the server for one step of publishing; a `release` event answers.
  Future<void> ask(String action, [Json params = const {}]) async {
    if (sending != null || core == null) return;
    sending = action;
    notifyListeners();
    try {
      if (!await _paged()) {
        sending = null;
        notifyListeners();
        return;
      }
      await _saveScenes();
      await core!.call('release.$action', params);
    } catch (e) {
      sending = null;
      failure(e);
    }
  }

  /// The open game has another Game ID now.
  Future<void> _linked(String game) => _guard(() async {
    await _open(path!);
    await refreshFiles();
    note(t('linked', [game]), 'ready');
  });

  // What the game needs of a console and of the server

  Future<Json?> readSettings() async {
    try {
      return await core!.call('settings.read');
    } catch (e) {
      if (core != null) failure(e);
      return null;
    }
  }

  /// The settings after the change, or null when Core refused it.
  Future<Json?> writeSettings(Json values) async {
    Json? next;
    await _guard(() async {
      await _saveScenes();
      next = await core!.call('settings.write', {'values': values});
      await refreshFiles();
    });
    return next;
  }

  // The Store page

  Future<void> readListing() async {
    try {
      listing = await core!.call('listing.read');
      notifyListeners();
    } catch (e) {
      if (core != null) failure(e);
    }
  }

  /// The change of the page on its way to game.json. A step on the server waits
  /// for it: leaving a field by pressing a button saves the field.
  Future<bool>? _paging;

  /// What the author typed and game.json has refused, by field and language.
  final unsaved = <(String, String?), dynamic>{};

  static Map<(String, String?), dynamic> _fields(Json values) => {
    for (final MapEntry(:key, :value) in values.entries)
      if (value is Map)
        for (final e in value.entries) (key, e.key as String): e.value
      else
        (key, null): value,
  };

  /// The refused text of a field, given as [writeListing] takes it.
  String? refused(Json field) => unsaved[_fields(field).keys.single];

  /// Whether game.json has all that is on the page. The server never gets an
  /// older page than the author sees.
  Future<bool> _paged() async {
    final last = _paging;
    final done = await last ?? true;
    if (unsaved.isNotEmpty) {
      final again = <String, dynamic>{};
      for (final MapEntry(key: (name, language), :value) in unsaved.entries) {
        language == null
            ? again[name] = value
            : (again[name] ??= <String, dynamic>{})[language] = value;
      }
      return writeListing(again);
    }
    // A picture that was refused is not on the page, so it stops one step only.
    if (!done && identical(_paging, last)) _paging = null;
    return done;
  }

  Future<bool> _page(String method, Json params) =>
      _paging = _change(method, params, _paging);

  Future<bool> _change(String method, Json params, Future<bool>? last) async {
    await last;
    try {
      await _saveScenes(); // game.json may be open with unsaved text
      listing = await core!.call(method, params);
      differences = null;
      await refreshFiles();
      notifyListeners();
      return true;
    } catch (e) {
      failure(e);
      await readListing();
      return false;
    }
  }

  Future<bool> writeListing(Json values) async {
    final done = await _page('listing.write', {'values': values});
    for (final e in _fields(values).entries) {
      done ? unsaved.remove(e.key) : unsaved[e.key] = e.value;
    }
    return done;
  }

  Future<bool> addPicture(String slot, String source) =>
      _page('listing.image', {'slot': slot, 'source': source});

  /// Makes a screenshot of the running game. The game runs in the editor.
  Future<bool> capture() async {
    if (editing) return _page('listing.capture', _target);
    if (await windows?.request(folder!, 'capture') != true) {
      failure(StateError(t('takeShotHint')));
      return false;
    }
    await readListing();
    return true;
  }

  // Services

  Future<void> setEnvironment(String name) {
    _chosen = null; // a new choice replaces the one that waits
    if (core == null) environment = name;
    return _guard(() async {
      _state(await core!.call('environment.set', {'name': name}));
      note(t('logEnvironment', [name]), 'ready');
      await readServices();
    });
  }

  /// Opens the page of a service; null is the list of every request.
  Future<void> showService(String? name) {
    service = name;
    contents = contentsError = null;
    notifyListeners();
    return readServices();
  }

  /// Reads the services and what the open one holds in Local.
  Future<void> readServices() async {
    if (core == null || project == null) return;
    final request = ++_serving;
    List<Json> rows = services;
    Json? held;
    String? problem;
    try {
      final Json all = await core!.call('services.read');
      rows = List<Json>.from(all['services']);
      final open = rows.where((r) => r['service'] == service).firstOrNull;
      if (local && open?['declared'] == true) {
        held = await core!.call('services.read', {'service': service});
      }
    } catch (e) {
      problem = say(e);
    }
    if (request != _serving || closed) return;
    services = rows;
    contents = held;
    contentsError = problem;
    notifyListeners();
  }

  Timer? _served;

  /// The game asked a service: what it holds may be different now.
  void _touched(Json e) {
    if (e['phase'] != 'finished' || e['service'] != service) return;
    _served ??= Timer(const Duration(milliseconds: 300), () {
      _served = null;
      readServices();
    });
  }

  /// Local achievements: takes the player off or on the network.
  Future<void> connect(bool online) async {
    try {
      await core!.call('achievements.connection', {'online': online});
      await readServices();
    } catch (e) {
      failure(e);
    }
  }

  // Captures of the server code

  bool profiling = false; // the page of the server code shows its profiler
  List<Json> profiles = const [];

  Future<void> readProfiles() async {
    if (core == null) return;
    final Json all = await core!.call('profile.list');
    profiles = List<Json>.from(all['runs']);
    notifyListeners();
  }

  /// `start`, `pause`, `resume` or `stop` of the capture in progress.
  Future<void> record(String action) async {
    try {
      await core!.call('profile.$action');
      await readProfiles();
    } catch (e) {
      failure(e);
    }
  }

  // Test players and data

  Future<void> addPlayer() =>
      _guard(() async => _state(await core!.call('player.add')));
  Future<void> selectPlayer(int number) => _guard(() async {
    _state(await core!.call('player.select', {'player': number}));
    await readServices();
  });
  Future<void> resetPlayers() =>
      _guard(() async => core!.call('players.reset'));
  Future<void> resetData() => _guard(() async {
    _state(await core!.call('data.reset'));
    requests.clear();
    note(t('logReset'), 'ready');
    await readServices();
  });

  // Events

  void event(Json e) {
    if (closed) return;
    final kind = e['event'];
    if (kind == 'inspector') {
      requests[e['requestId']] = e;
      if (requests.length > 256) requests.remove(requests.keys.first);
      _touched(e);
      notifyListeners();
      return;
    }
    if (kind == 'account') {
      account = e;
      if (e['signedIn'] == true) {
        nick = e['account'] ?? nick;
        refreshAccount();
      } else {
        nick = release = cloud = null;
        cloudConsoles = const [];
      }
      notifyListeners();
      return;
    }
    if (kind == 'github') {
      githubReading = false;
      if (e['reason'] == null) {
        github = e;
        githubError = null;
      } else {
        github = null;
        githubError = e;
      }
      notifyListeners();
      return;
    }
    if (kind == 'release') {
      if (e['path'] != path) return;
      final String? action = e['action'];
      if (action == 'fetch') {
        if (_fetching?.isCompleted == false) _fetching!.complete(e);
      } else if (action != null) {
        sending = null;
        final done = e['done'] == true;
        if (action != 'compare' || !done) {
          note(
            !done
                ? t('didNot', ['${e['reason']}'])
                : action == 'queue'
                ? t(e['queue'] ? 'queueIsOn' : 'queueIsOff')
                : t('did.$action'),
          );
        }
        // The website's texts may have come into game.json.
        if (action == 'sync' || action == 'link') readListing();
        if (action == 'compare' && done) {
          differences = List<Json>.from(e['differences']);
          sides.clear();
        } else if (done) {
          differences = null;
        }
        if (action == 'link' && done) _linked(e['game']);
      }
      _follow(release, e);
      release = e;
      nick = e['nick'] ?? nick;
      if (e['signedOut'] == true) account = const {'signedIn': false};
      notifyListeners();
      return;
    }
    if (kind == 'projects') {
      cloudError = e['reason'];
      cloudPage = e['page'];
      if (cloudError == null) {
        nick = e['nick'];
        cloud = List<Json>.from(e['projects']);
        cloudConsoles = List<Json>.from(e['consoles']);
      }
      if (e['signedOut'] == true) account = const {'signedIn': false};
      notifyListeners();
      return;
    }
    if (kind == 'players') {
      final reason = e['reason'];
      note(reason ?? t('playersReset'), reason == null ? 'ready' : 'error');
      return;
    }
    if (kind == 'devices') {
      refreshDevices();
      return;
    }
    if (kind == 'progress') {
      progress = e['done'] / e['total'];
      notifyListeners();
      return;
    }
    if (kind == 'agent') {
      _agents(e);
      return;
    }
    if (kind == 'confirm') {
      _question(e);
      return;
    }
    if (kind == 'play') {
      if (e['action'] == 'change') {
        _changes().catchError((Object _) {});
      } else {
        readPlay().then((_) => notifyListeners());
      }
      return;
    }
    if (kind == 'profile') {
      readPerformance();
      return;
    }
    if (kind == 'changed') {
      _changed(e['method']);
      return;
    }
    if (kind == 'log') {
      final lead = screens.length > 1 ? '${t('player', [e['player']])}: ' : '';
      note('$lead${e['text']}');
      return;
    }
    if (kind == 'disconnected') {
      agents = const [];
      account = const {};
      _silent = 0;
      if (_fetching?.isCompleted == false) {
        _fetching!.complete({'reason': t('offline')});
      }
      sending = null;
      core = null;
      _release();
      for (final waiting in _waiting.values) {
        waiting.complete({'event': 'failed', 'reason': t('offline')});
      }
      _waiting.clear();
      _ended.clear();
      note(t('logDisconnected'), 'offline');
      return;
    }
    final int? id = e['operation'];
    final terminal = const ['finished', 'failed', 'cancelled'].contains(kind);
    if (terminal && _waiting.containsKey(id)) {
      _waiting.remove(id)!.complete(e);
      return;
    }
    // A fast operation can end before the reply that names it.
    if (terminal && operation != id && loading) {
      _ended[id!] = e;
      if (installing != null) return;
    } else if (operation != null && operation != id) {
      return;
    }
    if (kind == 'running') {
      performance = const {};
      operation = id;
      ran = e;
      _run(e);
    } else if (terminal) {
      _release();
      if (kind == 'failed') {
        _failed(e);
        failure(_why(e) ?? 'Session failed');
      } else {
        note(t('logClosed'), 'ready');
      }
    }
  }

  String _named(String? device, String? port) {
    for (final d in consoles) {
      if (device != null && d['id'] == device) return d['name'];
    }
    for (final p in ports) {
      if (port != null && p['port'] == port && p['name'] != null) {
        return p['name'];
      }
    }
    return device ?? port ?? '';
  }

  void _run(Json e) {
    final List all = e['clients'] ?? [e];
    // A console on USB has its own screen.
    final clients = all.where((c) => c['media'] != null);
    if (all.any((c) => c['port'] != null) || clients.isEmpty) {
      note(t('logRemote'), 'running');
    }
    if (e['clients'] != null && !simulated) {
      note(
        [
          for (final c in all)
            '${t('player', [c['player']])}: ${_named(c['device'], c['port'])}',
        ].join(', '),
      );
    }
    if (clients.isEmpty) return;
    try {
      final opened = <Screen>[];
      screens = opened;
      for (final client in clients) {
        opened.add(
          Screen(
            client['player'] ?? 1,
            Video(
              client['media'],
              client['width'] ?? e['width'],
              client['height'] ?? e['height'],
            ),
          ),
        );
      }
      focused = 0;
      _started = time.elapsedMilliseconds;
      _ticker = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = time.elapsedMilliseconds - _started;
        for (final item in screens) {
          if (item.tick(
            now,
            () => onShown?.call(item),
            loud: prefs.sound && item == screen,
          )) {
            onFrame?.call(item, now);
          }
        }
      });
      note(t('logStarted', [e['operation']]), 'running');
    } catch (error) {
      stop();
      failure(error);
    }
  }

  void _release() {
    _ticker?.cancel();
    final old = screens;
    screens = const [];
    ran = null;
    operation = null;
    play = null;
    outdated = false;
    for (final item in old) {
      item.close();
    }
  }

  // Updates

  Future<void> update(Json choices) async {
    if (updates.applying) return;
    updates.applying = true;
    updates.report('updDownloading');
    try {
      final staged = await install.invoke('prepare', {'choices': choices});
      // A window may hold a running game or unsaved work, so it closes itself.
      String? shown;
      while (true) {
        final open = await windows?.others() ?? const [];
        if (closed) return;
        if (open.isEmpty && !busy) break;
        final names = {
          for (final (role, project) in open)
            project == null ? t(role.name) : projectName(project),
        }.join(', ');
        if (names != shown) {
          updates.report(names.isEmpty ? 'updBusy' : 'updWaiting', names);
        }
        shown = names;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      switching = true;
      notifyListeners();
      final previous = install.interpreter;
      ++_generation;
      await core?.close();
      core = null;
      try {
        if (choices.containsKey('desktop')) {
          windows?.release(); // the new version takes this window over
          await install.restart(staged['token'], {});
          exit(0);
        }
        await attach(staged['python'], staged['token']);
      } catch (_) {
        await windows?.claim(folder, role: role);
        await attach(previous);
        rethrow;
      }
      updates.available.remove('studio');
      updates.report('updDone');
    } catch (e) {
      updates.report('updFailed', '$e');
    } finally {
      updates.applying = false;
      updates.refresh();
      switching = false;
      notifyListeners();
    }
  }

  /// Writes what the author typed before the window closes: a field saves when
  /// it loses the focus, and open code saves as it does when its tab closes.
  /// False while the author has to choose between two versions of a file.
  Future<bool> settle() async {
    if (closed || core == null) return true;
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(Duration.zero); // now the field has heard it
    await _paging;
    for (var i = 0; busy && !live && i < 100; ++i) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    try {
      await _saveCode();
    } catch (e) {
      failure(e);
    }
    return clashes.isEmpty;
  }

  Future<void> shutdown() async {
    if (closed) return;
    closed = true;
    _ticker?.cancel();
    _heard?.cancel();
    if (hearing != null) hearFile(null);
    _pulse?.cancel();
    _stale?.cancel();
    _served?.cancel();
    _builds?.cancel();
    windows?.release();
    editor.dispose();
    await core?.close();
  }
}

/// The folder name, which New game also makes the game ID.
String projectName(String folder) => folder
    .split(RegExp(r'[/\\]'))
    .lastWhere((part) => part.isNotEmpty, orElse: () => folder);

/// The Game ID in a folder of a game, null without a readable game.json.
String? gameId(String folder) {
  try {
    final Json meta = jsonDecode(File('$folder/game.json').readAsStringSync());
    return meta['id'];
  } catch (_) {
    return null;
  }
}

String errorText(Object error) =>
    error is StateError ? error.message : error.toString();
