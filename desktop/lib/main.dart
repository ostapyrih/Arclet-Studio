import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'benchmark.dart';
import 'agent.dart';
import 'pages/account.dart';
import 'pages/devices.dart';
import 'pages/projects.dart';
import 'pages/settings.dart';
import 'prefs.dart';
import 'smoke.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';
import 'updates.dart';
import 'windows.dart';
import 'workspace.dart';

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
  final role = args.contains('--devices')
      ? Role.devices
      : args.contains('--settings')
      ? Role.settings
      : null;
  final section = args.where((a) => a.startsWith('--section=')).firstOrNull;
  final file = Prefs.path();
  final prefs = Prefs(benchmark ? null : file);
  if (args.contains('--mono')) prefs.display = 'mono';
  if (section != null) prefs.page = section.substring(10);
  Windows? windows;
  if (!benchmark) {
    windows = Windows(Directory('${file.parent.path}/windows'), install);
    try {
      if (!await windows.claim(folder, role: role)) exit(0);
    } on FileSystemException {
      windows = null; // A read-only profile: this window works on its own.
    }
  }
  final studio = Studio(
    prefs,
    install,
    windows: windows,
    folder: folder,
    role: role,
  );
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
      title: [
        if (studio.folder case final String folder) projectName(folder),
        if (const {Role.devices, Role.settings}.contains(studio.role))
          translate(studio.prefs.code, studio.role.name),
        'Arclet Studio',
      ].join(' — '),
      debugShowCheckedModeBanner: false,
      theme: studioTheme(Brightness.light),
      darkTheme: studioTheme(Brightness.dark),
      themeMode: studio.prefs.theme,
      builder: (_, child) => Language(code: studio.prefs.code, child: child!),
      home: Shell(studio),
    ),
  );
}

class Shell extends StatefulWidget {
  final Studio studio;
  const Shell(this.studio, {super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  Studio get studio => widget.studio;
  Prefs get prefs => studio.prefs;
  Timer? _updates, _editors, _devices, _disk;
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
      if (studio.role != Role.settings &&
          (studio.role == Role.devices || !studio.busy)) {
        studio.refreshDevices();
      }
    });
    if (studio.folder != null) {
      _disk = Timer.periodic(
        const Duration(seconds: 2),
        (_) => studio.lookAtDisk(),
      );
    }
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
    if (const {Role.manager, Role.settings}.contains(studio.role) &&
        studio.updates.enabled) {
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
    _disk?.cancel();
    studio.shutdown();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      prefs.reload();
      studio.lookAtDisk();
      if (studio.editing) studio.refreshGit();
      if (studio.role == Role.settings) studio.refreshSdk();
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

  /// Runs the game; a running one is built again and starts over.
  void run() {
    if (!studio.editing || studio.loading || studio.switching) return;
    studio.show('game');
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
          ? !studio.editing
                ? null
                : (keys.isShiftPressed ? studio.stop : run)
          : !command
          ? null
          : studio.editing && digit >= 0 && digit < studio.tabs.length
          ? () => studio.show(studio.tabs[digit])
          : studio.manager
          ? {
              LogicalKeyboardKey.keyO: () => openProject(studio),
              LogicalKeyboardKey.keyN: () {
                if (!studio.busy) newProject(context, studio);
              },
            }[key]
          : !studio.editing
          ? null
          : {
              LogicalKeyboardKey.keyR: run,
              LogicalKeyboardKey.keyS: studio.save,
              LogicalKeyboardKey.keyM: () => studio.showManager(),
              LogicalKeyboardKey.keyB: () =>
                  prefs.change(() => prefs.left = !prefs.left),
              LogicalKeyboardKey.keyJ: () =>
                  prefs.change(() => prefs.bottom = !prefs.bottom),
              LogicalKeyboardKey.keyI: () =>
                  prefs.change(() => prefs.right = !prefs.right),
              LogicalKeyboardKey.keyW: () {
                if (!const {'scene', 'game', ''}.contains(studio.at)) {
                  closeTab(studio, studio.at);
                }
              },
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
    final playing = studio.editing ? studio.playing : studio.live;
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

  /// The bar of the windows around the editor.
  Widget _bar(double width) {
    final c = context.c;
    return Container(
      height: 56,
      color: c.panel,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          const Logo(),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Arclet Studio',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          ListenableBuilder(
            listenable: studio.updates,
            builder: (context, _) => studio.updates.available.isEmpty
                ? const SizedBox()
                : TextButton.icon(
                    onPressed: () => studio.showSettings('updates'),
                    icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                    label: Text(context.t('updateReady')),
                  ),
          ),
          AccountChip(
            studio,
            wide: width > 900,
            open: () => studio.showSettings('account'),
          ),
          IconButton(
            tooltip: context.t('devices'),
            onPressed: studio.showDevices,
            icon: const Icon(Icons.devices_other_outlined, size: 20),
          ),
          IconButton(
            tooltip: context.t('settings'),
            onPressed: () => studio.showSettings('sdk'),
            icon: const Icon(Icons.settings_outlined, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _status() {
    final c = context.c;
    return Container(
      height: 27,
      padding: const EdgeInsets.symmetric(horizontal: 14),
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
          // Only the editor has a console, so a problem is named here.
          Expanded(
            child: Text(
              !studio.editing && studio.status == 'error'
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
              if (studio.editing) studio.environment,
              if (studio.project?['sdk'] != null)
                'SDK ${studio.project!['sdk']}',
              if (studio.coreVersion.isNotEmpty) 'Core ${studio.coreVersion}',
            ].join('   ·   '),
            style: context.small,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio,
    builder: (context, _) => Scaffold(
      body: Column(
        children: [
          if (studio.manager) ...[
            _bar(MediaQuery.sizeOf(context).width),
            const Divider(),
          ],
          Expanded(
            child: switch (studio.role) {
              Role.manager => ProjectsPage(studio),
              Role.editor => Workspace(studio, run: run),
              Role.devices => DevicesPage(studio),
              Role.settings => SettingsWindow(studio),
            },
          ),
          _status(),
        ],
      ),
    ),
  );
}
