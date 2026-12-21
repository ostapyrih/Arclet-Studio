import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'benchmark.dart';
import 'pages/projects.dart';
import 'pages/sdk.dart';
import 'pages/services.dart';
import 'pages/settings.dart';
import 'panels.dart';
import 'prefs.dart';
import 'smoke.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';
import 'updates.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length == 1 && args.single.startsWith('--smoke-')) {
    try {
      if (args.single == '--smoke-game') {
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
  final prefs = Prefs(benchmark ? null : Prefs.path());
  if (args.contains('--mono')) prefs.display = 'mono';
  final studio = Studio(prefs, install);
  if (benchmark) {
    prefs.page = 'game';
    Benchmark(studio);
  }
  runApp(StudioApp(studio));
  final folder = args.where((a) => !a.startsWith('--')).firstOrNull;
  if (folder != null) prefs.change(() => prefs.page = 'game');
  await launch(studio, folder);
}

Future<void> launch(Studio studio, String? folder) async {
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
  final last = folder ?? studio.prefs.recent.firstOrNull;
  if (last == null) return;
  if (folder == null && !File('$last/game.json').existsSync()) return;
  await studio.open(last);
  if (folder != null && studio.project != null) await studio.start();
}

class StudioApp extends StatelessWidget {
  final Studio studio;
  const StudioApp(this.studio, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio.prefs,
    builder: (context, _) => MaterialApp(
      title: 'Arclet Studio',
      debugShowCheckedModeBanner: false,
      theme: studioTheme(Brightness.light),
      darkTheme: studioTheme(Brightness.dark),
      themeMode: studio.prefs.theme,
      builder: (_, child) => Language(code: studio.prefs.code, child: child!),
      home: Shell(studio),
    ),
  );
}

const pages = {
  'projects': Icons.folder_copy_outlined,
  'game': Icons.videogame_asset_outlined,
  'services': Icons.cloud_queue_rounded,
  'sdk': Icons.inventory_2_outlined,
  'settings': Icons.settings_outlined,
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
  Timer? _updates;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_key);
    studio.confirmSdk = (pin) async =>
        mounted &&
        await confirm(
          context,
          title: studio.t('installSdkTitle', [pin]),
          text: studio.t('installSdkText'),
          action: studio.t('installSdk'),
          cancel: studio.t('cancel'),
        );
    if (studio.updates.enabled) {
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
    HardwareKeyboard.instance.removeHandler(_key);
    _updates?.cancel();
    studio.shutdown();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) studio.send(0);
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await studio.shutdown();
    return AppExitResponse.exit;
  }

  void go(String page) {
    if (page != 'game') studio.send(0);
    prefs.change(() => prefs.page = page);
  }

  void run() {
    if (studio.project == null) {
      go('projects');
    } else if (!studio.busy) {
      go('game');
      studio.start();
    }
  }

  static final _buttons = {
    LogicalKeyboardKey.arrowUp: 1,
    LogicalKeyboardKey.arrowDown: 2,
    LogicalKeyboardKey.arrowLeft: 4,
    LogicalKeyboardKey.arrowRight: 8,
    LogicalKeyboardKey.keyZ: 16,
    LogicalKeyboardKey.keyX: 32,
  };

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
      final VoidCallback? action = key == LogicalKeyboardKey.f5
          ? (keys.isShiftPressed ? studio.stop : run)
          : !command
          ? null
          : {
              LogicalKeyboardKey.keyR: run,
              LogicalKeyboardKey.keyO: () {
                if (!studio.busy) openProject(studio);
              },
              LogicalKeyboardKey.keyN: () {
                if (!studio.busy) newProject(context, studio);
              },
              LogicalKeyboardKey.keyJ: () =>
                  prefs.change(() => prefs.console = !prefs.console),
              LogicalKeyboardKey.keyT: () =>
                  prefs.change(() => prefs.telemetry = !prefs.telemetry),
              LogicalKeyboardKey.digit1: () => go('projects'),
              LogicalKeyboardKey.digit2: () => go('game'),
              LogicalKeyboardKey.digit3: () => go('services'),
              LogicalKeyboardKey.digit4: () => go('sdk'),
              LogicalKeyboardKey.digit5: () => go('settings'),
            }[key];
      if (action != null) {
        action();
        return true;
      }
    }
    if (bit == null || command || !studio.live || prefs.page != 'game') {
      return false;
    }
    studio.press(bit, true);
    return true;
  }

  Widget _telemetry() => ValueListenableBuilder(
    valueListenable: studio.telemetry,
    builder: (context, _, _) {
      final screen = studio.screen;
      return Telemetry(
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
      child: _telemetry(),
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
        Expanded(child: Stage(studio)),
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
      padding: const EdgeInsets.symmetric(horizontal: 18),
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
            child: Text(
              studio.project?['id'] ?? context.t('noProject'),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.muted, fontSize: 14),
            ),
          ),
          if (studio.features['pair'] == true)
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
              value: prefs.display,
              style: TextStyle(fontSize: 13, color: c.text),
              items: const [
                DropdownMenuItem(value: 'color', child: Text('320 × 240')),
                DropdownMenuItem(value: 'mono', child: Text('Mono 128 × 64')),
              ],
              onChanged: studio.busy
                  ? null
                  : (value) => prefs.change(() => prefs.display = value!),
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
                : studio.busy || studio.project == null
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
              selected: prefs.page == entry.key,
              badge:
                  entry.key == 'settings' &&
                  studio.updates.available.isNotEmpty,
              onTap: () => go(entry.key),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio,
    builder: (context, _) {
      final size = MediaQuery.sizeOf(context), c = context.c;
      final page = switch (prefs.page) {
        'game' => _game(size.width - 104),
        'services' => ServicesPage(studio),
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
                        Expanded(child: page),
                        if (prefs.console) ...[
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
                            child: LogView(
                              studio.lines,
                              () => setState(studio.lines.clear),
                            ),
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
                    color: studio.live
                        ? c.mint
                        : const {'error', 'offline'}.contains(studio.status)
                        ? c.rose
                        : c.muted,
                  ),
                  const SizedBox(width: 9),
                  Text(context.t(studio.status), style: context.small),
                  const Spacer(),
                  Text(
                    [
                      'Local',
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
