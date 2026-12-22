import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'benchmark.dart';
import 'agent.dart';
import 'pages/account.dart';
import 'pages/devices.dart';
import 'pages/files.dart';
import 'pages/git.dart';
import 'pages/project.dart';
import 'pages/projects.dart';
import 'pages/scene.dart';
import 'pages/sdk.dart';
import 'pages/services.dart';
import 'pages/settings.dart';
import 'pages/store.dart';
import 'panels.dart';
import 'play.dart';
import 'prefs.dart';
import 'smoke.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';
import 'updates.dart';
import 'windows.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length == 1 && args.single.startsWith('--smoke-')) {
    try {
      if (args.single == '--smoke-windows') {
        await smokeWindows().timeout(const Duration(minutes: 2));
      } else if (args.single == '--smoke-game') {
        await smokeGame().timeout(const Duration(minutes: 5));
      } else {
        await smoke().timeout(const Duration(seconds: 40));
      }
      exit(0);
    } catch (error) {
      stderr.writeln(error);
      await stderr.flush();
      exit(1);
    }
  }
  final install = Installation(
    Platform.environment['ARCLET_STUDIO_BASE'] ??
        File(Platform.resolvedExecutable).parent.path,
    args.contains('--local-core'),
  );
  await install.start(args);
  final benchmark = args.contains('--benchmark');
  final named = args.where((a) => !a.startsWith('--')).lastOrNull;
  final folder = named == null ? null : Windows.canonical(named);
  final file = Prefs.path();
  final prefs = Prefs(benchmark ? null : file);
  if (args.contains('--mono')) prefs.display = 'mono';
  Windows? windows;
  if (!benchmark) {
    windows = Windows(Directory('${file.parent.path}/windows'), install);
    try {
      if (!await windows.claim(folder)) exit(0);
    } on FileSystemException {
      windows = null; // A read-only profile: this window works on its own.
    }
  }
  final studio = Studio(prefs, install, windows: windows, folder: folder);
  if (benchmark) Benchmark(studio);
  runApp(StudioApp(studio));
  unawaited(
    WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
      (_) => windows?.ready = true,
    ),
  );
  await launch(studio);
  if (benchmark && studio.project != null) await studio.start();
}

Future<void> launch(Studio studio) async {
  final install = studio.install;
  try {
    await studio.attach(
      install.interpreter,
      install.managed ? install.trial : '',
    );
  } catch (error) {
    if (install.managed && install.trial.isNotEmpty) exit(1);
    studio.failure(error);
    return;
  }
  if (studio.folder case final String folder) await studio.open(folder);
  await studio.refreshAccount();
}

class StudioApp extends StatelessWidget {
  final Studio studio;
  const StudioApp(this.studio, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio.prefs,
    builder: (context, _) => MaterialApp(
      title: studio.manager
          ? 'Arclet Studio'
          : '${projectName(studio.folder!)} — Arclet Studio',
      debugShowCheckedModeBanner: false,
      theme: studioTheme(Brightness.light),
      darkTheme: studioTheme(Brightness.dark),
      themeMode: studio.prefs.theme,
      builder: (_, child) => Language(code: studio.prefs.code, child: child!),
      home: Shell(studio),
    ),
  );
}

const managerPages = {
  'projects': Icons.folder_copy_outlined,
  'sdk': Icons.inventory_2_outlined,
  'devices': Icons.devices_other_outlined,
  'account': Icons.account_circle_outlined,
  'settings': Icons.settings_outlined,
};
const editorPages = {
  'scene': Icons.dashboard_customize_outlined,
  'files': Icons.folder_outlined,
  'game': Icons.videogame_asset_outlined,
  'devices': Icons.devices_other_outlined,
  'services': Icons.cloud_queue_rounded,
  'git': Icons.commit_rounded,
  'store': Icons.storefront_outlined,
  'project': Icons.tune_rounded,
};

class Shell extends StatefulWidget {
  final Studio studio;
  const Shell(this.studio, {super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  Studio get studio => widget.studio;
  Prefs get prefs => studio.prefs;
  Timer? _updates, _editors, _devices;
  Map<String, IconData> get pages => studio.manager
      ? managerPages
      : {
          // A game of its own code has no scenes to edit.
          for (final e in editorPages.entries)
            if (e.key != 'scene' || studio.features['scenes'] == true)
              e.key: e.value,
        };
  String get page => pages.containsKey(prefs.page)
      ? prefs.page
      : studio.manager
      ? pages.keys.first
      : studio.features['scenes'] == true
      ? 'scene'
      : 'game';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Before the widgets: a key of the game must not also move through the window.
    FocusManager.instance.addEarlyKeyEventHandler(_early);
    studio.confirmSdk = (pin) async =>
        mounted &&
        await confirm(
          context,
          title: studio.t('installSdkTitle', [pin]),
          text: studio.t('installSdkText'),
          action: studio.t('installSdk'),
          cancel: studio.t('cancel'),
        );
    studio.confirmTool = (name) async {
      if (!mounted) return false;
      final row = List<Map<String, dynamic>>.from(
        studio.tools?['packages'] ?? const [],
      ).firstWhere((r) => r['name'] == name);
      return confirm(
        context,
        title: studio.t('toolTitle', [studio.t('tool.$name')]),
        text: studio.t('toolText', [
          studio.t('toolAbout.$name'),
          megabytes(row['download']),
          megabytes(row['disk']),
        ]),
        action: studio.t('install'),
        cancel: studio.t('cancel'),
      );
    };
    // A cable can come and go at any time.
    _devices = Timer.periodic(const Duration(seconds: 3), (_) {
      if (page == 'devices' || !studio.busy) studio.refreshDevices();
    });
    studio.confirmAgent = (question) async {
      if (!mounted) return false;
      if (studio.windows != null) showWindow();
      return askAgent(context, studio, question);
    };
    studio.withdraw = (question) {
      if (mounted) withdrawQuestion(context, question);
    };
    if (studio.manager) {
      studio.watchEditors();
      _editors = Timer.periodic(
        const Duration(seconds: 2),
        (_) => studio.watchEditors(),
      );
    }
    if (studio.manager && studio.updates.enabled) {
      studio.updates.check();
      _updates = Timer.periodic(
        const Duration(hours: 6),
        (_) => studio.updates.check(),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_early);
    _updates?.cancel();
    _editors?.cancel();
    _devices?.cancel();
    studio.shutdown();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      prefs.reload();
      studio.refreshFiles();
      if (page == 'git' || page == 'files') studio.refreshGit();
      studio.noticeAccount();
    } else {
      studio.send(0);
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await studio.shutdown();
    return AppExitResponse.exit;
  }

  void go(String page) {
    if (page != 'game' && page != 'devices') studio.send(0);
    setState(() => prefs.page = page);
  }

  void _file(String path) {
    go('files');
    studio.select(path);
  }

  void _place(String path, int row) {
    go('files');
    studio.openAt(path, row);
  }

  /// Runs the game; a running one is built again and starts over.
  void run() {
    if (studio.manager || studio.loading || studio.switching) return;
    go('game');
    studio.operation != null ? studio.restart() : studio.start();
  }

  static final _buttons = {
    LogicalKeyboardKey.arrowUp: 1,
    LogicalKeyboardKey.arrowDown: 2,
    LogicalKeyboardKey.arrowLeft: 4,
    LogicalKeyboardKey.arrowRight: 8,
    LogicalKeyboardKey.keyZ: 16,
    LogicalKeyboardKey.keyX: 32,
  };

  KeyEventResult _early(KeyEvent event) =>
      _key(event) ? KeyEventResult.handled : KeyEventResult.ignored;

  bool _key(KeyEvent event) {
    if (studio.onFrame != null || !mounted) return false;
    final bit = _buttons[event.logicalKey];
    // A release always reaches the game, even after a dialog has opened.
    if (event is KeyUpEvent) {
      if (bit == null || (studio.screen?.buttons ?? 0) & bit == 0) return false;
      studio.press(bit, false);
      return true;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final keys = HardwareKeyboard.instance;
    final command = keys.isControlPressed || keys.isMetaPressed;
    if (event is KeyDownEvent) {
      final key = event.logicalKey;
      final digit = key.keyId - LogicalKeyboardKey.digit1.keyId;
      final VoidCallback? action = studio.live && key == LogicalKeyboardKey.f6
          ? () => studio.control(studio.paused ? 'resume' : 'pause')
          : studio.live && key == LogicalKeyboardKey.f7
          ? () => studio.control(studio.paused ? 'step' : 'pause')
          : key == LogicalKeyboardKey.f5
          ? studio.manager
                ? null
                : (keys.isShiftPressed ? studio.stop : run)
          : !command
          ? null
          : digit >= 0 && digit < pages.length
          ? () => go(pages.keys.elementAt(digit))
          : studio.manager
          ? {
              LogicalKeyboardKey.keyO: () => openProject(studio),
              LogicalKeyboardKey.keyN: () {
                if (!studio.busy) newProject(context, studio);
              },
            }[key]
          : {
              LogicalKeyboardKey.keyR: run,
              LogicalKeyboardKey.keyS: studio.save,
              LogicalKeyboardKey.keyM: () => studio.showManager(),
              LogicalKeyboardKey.keyJ: () =>
                  prefs.change(() => prefs.console = !prefs.console),
              LogicalKeyboardKey.keyT: () =>
                  prefs.change(() => prefs.telemetry = !prefs.telemetry),
            }[key];
      if (action != null) {
        action();
        return true;
      }
    }
    final typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<EditableTextState>() !=
        null;
    final playing =
        studio.live && (page == 'game' || studio.manager && page == 'devices');
    if (command || typing || !playing) return false;
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.home &&
        !studio.simulated) {
      studio.home();
      return true;
    }
    if (bit == null) return false;
    studio.press(bit, true);
    return true;
  }

  Widget _telemetry() => ValueListenableBuilder(
    valueListenable: studio.telemetry,
    builder: (context, _, _) {
      final screen = studio.screen;
      return Telemetry(
        performance: studio.performance,
        intervals: screen?.intervals ?? const [],
        seq: screen?.seq ?? 0,
        lost: screen?.lost ?? 0,
        fps: screen?.ages.length ?? 0,
        buttons: screen?.buttons ?? 0,
        left: prefs.telemetryLeft,
        onSwap: () =>
            prefs.change(() => prefs.telemetryLeft = !prefs.telemetryLeft),
      );
    },
  );

  Widget _game(double width) {
    final left = prefs.telemetryLeft;
    final side = SizedBox(
      width: math.min(width * .38, prefs.panelWidth),
      child: studio.features['scenes'] == true
          ? PlayPanel(studio, telemetry: _telemetry())
          : _telemetry(),
    );
    final split = DividerHandle(
      (d) => setState(
        () => prefs.panelWidth = (prefs.panelWidth + (left ? d : -d)).clamp(
          260,
          480,
        ),
      ),
      done: prefs.save,
    );
    return Row(
      children: [
        if (prefs.telemetry && left) ...[side, split],
        Expanded(
          child: Column(
            children: [
              PlayBar(studio),
              const Divider(),
              Expanded(child: Stage(studio)),
            ],
          ),
        ),
        if (prefs.telemetry && !left) ...[split, side],
      ],
    );
  }

  Widget _bar(double width) {
    final c = context.c;
    final gap = width > 900 ? 15.0 : 6.0;
    final running = studio.operation != null;
    Widget toggle(IconData icon, String tip, bool on, VoidCallback flip) =>
        IconButton(
          tooltip: context.t(tip),
          onPressed: () => prefs.change(flip),
          icon: Icon(icon, size: 20, color: on ? c.mint : c.muted),
        );
    return Container(
      height: 60,
      color: c.panel,
      padding: EdgeInsets.symmetric(horizontal: width > 900 ? 18 : 12),
      child: Row(
        children: [
          const Logo(),
          const SizedBox(width: 12),
          if (width > 900)
            const Text(
              'Arclet Studio',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          SizedBox(width: gap),
          Expanded(
            child: studio.manager
                ? const SizedBox()
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        studio.project?['id'] ?? projectName(studio.folder!),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.muted, fontSize: 14),
                      ),
                      if (studio.features['scenes'] case final bool scenes)
                        Text(
                          context.t(scenes ? 'made_scenes' : 'made_code'),
                          overflow: TextOverflow.ellipsis,
                          style: context.small,
                        ),
                    ],
                  ),
          ),
          AccountChip(
            studio,
            wide: width > 900,
            open: () => go(studio.manager ? 'account' : 'store'),
          ),
          if (!studio.manager) ...[
            AgentChip(studio, wide: width > 900, setup: () => go('project')),
            if (studio.partners.isNotEmpty)
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: studio.partners.any((d) => d['id'] == studio.pair)
                      ? studio.pair
                      : '',
                  style: TextStyle(fontSize: 13, color: c.text),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(context.t('oneConsole')),
                    ),
                    for (final d in studio.partners)
                      DropdownMenuItem(
                        value: d['id'],
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: width > 1100 ? 170 : 110,
                          ),
                          child: Text(
                            '+ ${d['name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                  ],
                  onChanged: studio.busy
                      ? null
                      : (value) => setState(() => studio.pair = value),
                ),
              )
            else if (studio.features['pair'] == true)
              DropdownButtonHideUnderline(
                child: DropdownButton<bool>(
                  value: studio.paired,
                  style: TextStyle(fontSize: 13, color: c.text),
                  items: [
                    DropdownMenuItem(
                      value: false,
                      child: Text(context.t('onePlayer')),
                    ),
                    DropdownMenuItem(
                      value: true,
                      child: Text(context.t('twoPlayers')),
                    ),
                  ],
                  onChanged: studio.busy
                      ? null
                      : (value) => setState(() => studio.paired = value!),
                ),
              ),
            SizedBox(width: gap),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: studio.target.isEmpty ? prefs.display : studio.target,
                style: TextStyle(fontSize: 13, color: c.text),
                items: [
                  for (final (value, icon, text) in [
                    ('color', Icons.computer, '320 × 240'),
                    ('mono', Icons.computer, 'Mono 128 × 64'),
                    for (final d in studio.consoles)
                      (
                        'device:${d['id']}',
                        Icons.videogame_asset_outlined,
                        '${d['name']}',
                      ),
                    for (final p in studio.ports)
                      if (p['name'] != null ||
                          studio.target == 'usb:${p['port']}')
                        (
                          'usb:${p['port']}',
                          Icons.usb_rounded,
                          '${p['name'] ?? context.t('usbUnknown')} · ${p['port']}',
                        ),
                    ('', Icons.tune_rounded, context.t('manageDevices')),
                  ])
                    DropdownMenuItem(
                      value: value,
                      child: Row(
                        children: [
                          Icon(icon, size: 16, color: c.muted),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: width > 1100 ? 170 : 110,
                            ),
                            child: Text(text, overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: studio.busy
                    ? null
                    : (value) =>
                          value == '' ? go('devices') : studio.aim(value!),
              ),
            ),
            SizedBox(width: gap),
            FilledButton.icon(
              style: running
                  ? FilledButton.styleFrom(
                      backgroundColor: c.rose.withValues(alpha: .16),
                      foregroundColor: c.rose,
                    )
                  : null,
              onPressed: running
                  ? studio.stop
                  : studio.busy
                  ? null
                  : run,
              icon: Icon(
                running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                size: 19,
              ),
              label: Text(context.t(running ? 'stop' : 'run')),
            ),
            SizedBox(width: gap),
            toggle(
              Icons.terminal,
              'toggleConsole',
              prefs.console,
              () => prefs.console = !prefs.console,
            ),
            toggle(
              Icons.graphic_eq,
              'toggleTelemetry',
              prefs.telemetry,
              () => prefs.telemetry = !prefs.telemetry,
            ),
          ],
        ],
      ),
    );
  }

  bool _log = false;

  /// The console; next to a scene also the assets to build it from.
  Widget _bottom() {
    final scene = page == 'scene', c = context.c;
    final log = LogView(
      studio.lines,
      () => setState(studio.lines.clear),
      open: _place,
    );
    if (!scene) return log;
    Widget tab(String label, bool on, bool value) => InkWell(
      onTap: () => setState(() => _log = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: on ? c.mint : Colors.transparent,
            ),
          ),
        ),
        child: Text(
          context.t(label),
          style: TextStyle(fontSize: 13, color: on ? c.text : c.muted),
        ),
      ),
    );
    return ColoredBox(
      color: c.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [tab('assets', !_log, false), tab('console', _log, true)],
          ),
          const Divider(),
          Expanded(child: _log ? log : AssetStrip(studio, openFile: _file)),
        ],
      ),
    );
  }

  Widget _rail() => ListenableBuilder(
    listenable: studio.updates,
    builder: (context, _) => Container(
      width: 104,
      color: context.c.panel,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          for (final entry in pages.entries)
            _RailItem(
              icon: entry.value,
              label: context.t(entry.key),
              selected: page == entry.key,
              badge:
                  entry.key == 'settings' &&
                  studio.updates.available.isNotEmpty,
              onTap: () => go(entry.key),
            ),
          if (!studio.manager) ...[
            const Divider(height: 24, indent: 18, endIndent: 18),
            _RailItem(
              icon: Icons.grid_view_rounded,
              label: context.t('manager'),
              selected: false,
              badge: false,
              onTap: studio.showManager,
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio,
    builder: (context, _) {
      final size = MediaQuery.sizeOf(context), c = context.c;
      final content = switch (page) {
        'game' => _game(size.width - 104),
        'scene' => ScenePage(studio, openFile: _file),
        'files' => FilesPage(studio, editScene: () => go('scene')),
        'devices' => DevicesPage(
          studio,
          shown: studio.manager ? null : () => go('game'),
        ),
        'services' => ServicesPage(studio),
        'git' => GitPage(studio),
        'project' => ProjectPage(studio),
        'store' => StorePage(studio),
        'account' => AccountPage(studio),
        'sdk' => SdkPage(studio),
        'settings' => SettingsPage(studio),
        _ => ProjectsPage(studio),
      };
      return Scaffold(
        body: Column(
          children: [
            _bar(size.width),
            const Divider(),
            Expanded(
              child: Row(
                children: [
                  _rail(),
                  const VerticalDivider(),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(child: content),
                        if (!studio.manager && prefs.console) ...[
                          DividerHandle(
                            (d) => setState(
                              () => prefs.logHeight = (prefs.logHeight - d)
                                  .clamp(90, 340),
                            ),
                            vertical: false,
                            done: prefs.save,
                          ),
                          SizedBox(
                            height: math.min(
                              prefs.logHeight,
                              size.height * .33,
                            ),
                            child: _bottom(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              height: 29,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              color: c.raised,
              child: Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: studio.ran != null
                        ? c.mint
                        : const {'error', 'offline'}.contains(studio.status)
                        ? c.rose
                        : c.muted,
                  ),
                  const SizedBox(width: 9),
                  Text(context.t(studio.status), style: context.small),
                  const SizedBox(width: 14),
                  // The manager has no console, so a problem is named here.
                  Expanded(
                    child: Text(
                      studio.manager && studio.status == 'error'
                          ? studio.lastError ?? ''
                          : '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.small.copyWith(color: c.rose),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    [
                      if (!studio.manager) studio.environment,
                      if (studio.project?['sdk'] != null)
                        'SDK ${studio.project!['sdk']}',
                      if (studio.coreVersion.isNotEmpty)
                        'Core ${studio.coreVersion}',
                    ].join('   ·   '),
                    style: context.small,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _RailItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected, badge;
  final VoidCallback onTap;
  const _RailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.badge,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final color = selected ? context.c.mint : context.c.muted;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                width: 3,
                color: selected ? context.c.mint : Colors.transparent,
              ),
            ),
          ),
          child: Column(
            children: [
              Badge(
                isLabelVisible: badge,
                child: Icon(icon, color: color),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
