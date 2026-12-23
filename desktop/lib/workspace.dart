import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'agent.dart';
import 'core.dart';
import 'inspector.dart';
import 'pages/account.dart';
import 'pages/asset.dart';
import 'pages/devices.dart';
import 'pages/files.dart';
import 'pages/git.dart';
import 'pages/scene.dart';
import 'pages/services.dart';
import 'panels.dart';
import 'play.dart';
import 'prefs.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';

/// The editor of one game: the scene, the running game and open files in tabs
/// in the middle, with panels around them.
class Workspace extends StatefulWidget {
  final Studio studio;
  final VoidCallback run;
  const Workspace(this.studio, {super.key, required this.run});
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  Studio get studio => widget.studio;
  Prefs get prefs => studio.prefs;
  late final scene = SceneDesk(this, studio);
  late final git = GitDesk(this, studio);
  late int _failures = studio.failures;
  String? _message;
  Timer? _gone;
  bool get scenes => studio.features['scenes'] == true;

  @override
  void initState() {
    super.initState();
    studio.addListener(_news);
  }

  @override
  void dispose() {
    studio.removeListener(_news);
    _gone?.cancel();
    scene.dispose();
    git.dispose();
    super.dispose();
  }

  /// What failed is told over the panels, which stay as they were.
  void _news() {
    if (studio.failures == _failures) return;
    _failures = studio.failures;
    // A dialog tells its own failure.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    _gone?.cancel();
    _message = studio.lastError;
    _gone = Timer(const Duration(seconds: 12), _forget);
    // An error may come while the window is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _forget() {
    _gone?.cancel();
    if (mounted) setState(() => _message = null);
  }

  Widget _failure(String text) {
    final c = context.c;
    return Material(
      color: c.raised,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: c.rose),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: c.rose),
              const SizedBox(width: 10),
              Flexible(
                child: Text(text, maxLines: 4, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 8),
              if (prefs.bottomPanel != 'console' || !prefs.bottom)
                TextButton(
                  onPressed: () {
                    _forget();
                    _bottomPanel('console');
                  },
                  child: Text(context.t('console')),
                ),
              IconButton(
                tooltip: context.t('close'),
                visualDensity: VisualDensity.compact,
                onPressed: _forget,
                icon: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _bottomPanel(String name) => prefs.change(() {
    prefs.bottomPanel = name;
    prefs.bottom = true;
  });

  // The bar

  Widget _choice<T>({
    required T value,
    required Map<T, Widget> items,
    required ValueChanged<T> set,
  }) => DropdownButtonHideUnderline(
    child: DropdownButton<T>(
      isDense: true,
      value: value,
      style: TextStyle(fontSize: 13, color: context.c.text),
      items: [
        for (final e in items.entries)
          DropdownMenuItem(value: e.key, child: e.value),
      ],
      onChanged: studio.busy ? null : (next) => set(next as T),
    ),
  );

  Widget _short(String text, double width) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: width),
    child: Text(text, overflow: TextOverflow.ellipsis),
  );

  Widget _icon(
    IconData icon,
    String tip,
    VoidCallback? press, {
    Color? color,
  }) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    onPressed: press,
    icon: Icon(icon, size: 20, color: color),
  );

  /// The console that runs the game.
  Widget _target(double room) => _choice(
    value: studio.target.isEmpty ? prefs.display : studio.target,
    items: {
      for (final (value, icon, text) in [
        ('color', Icons.computer, '320 × 240'),
        ('mono', Icons.computer, 'Mono 128 × 64'),
        for (final d in studio.consoles)
          ('device:${d['id']}', Icons.videogame_asset_outlined, '${d['name']}'),
        for (final p in studio.ports)
          if (p['name'] != null || studio.target == 'usb:${p['port']}')
            (
              'usb:${p['port']}',
              Icons.usb_rounded,
              '${p['name'] ?? context.t('usbUnknown')} · ${p['port']}',
            ),
        ('', Icons.tune_rounded, context.t('manageDevices')),
      ])
        value: Row(
          children: [
            Icon(icon, size: 16, color: context.c.muted),
            const SizedBox(width: 8),
            _short(text, room),
          ],
        ),
    },
    set: (value) => value == '' ? studio.showDevices() : studio.aim(value),
  );

  /// The whole game from its start, or the scene on the screen at once.
  Widget _what(double room) => Tooltip(
    message: context.t('runWhat'),
    child: _choice(
      value: prefs.oneScene,
      items: {
        false: Text(context.t('wholeGame')),
        true: ListenableBuilder(
          listenable: studio.editor,
          builder: (context, _) => _short(
            context.t('thisScene', [studio.editor.doc?['name'] ?? '']),
            room,
          ),
        ),
      },
      set: (value) => prefs.change(() => prefs.oneScene = value),
    ),
  );

  Widget? _second(double room) {
    if (studio.partners.isNotEmpty) {
      return _choice(
        value: studio.partners.containsKey(studio.pair) ? studio.pair! : '',
        items: {
          '': Text(context.t('oneConsole')),
          for (final d in studio.partners.entries)
            d.key: _short('+ ${d.value}', room),
        },
        set: (value) => setState(() => studio.pair = value),
      );
    }
    if (studio.features['pair'] != true) return null;
    return _choice(
      value: studio.paired,
      items: {
        false: Text(context.t('onePlayer')),
        true: Text(context.t('twoPlayers')),
      },
      set: (value) => setState(() => studio.paired = value),
    );
  }

  Widget _bar(double width) {
    final c = context.c, wide = width > 1150;
    final running = studio.operation != null, paused = studio.paused;
    final clock = studio.live && studio.simulated;
    final room = wide ? 170.0 : 100.0;
    PopupMenuItem<VoidCallback> toggle(
      String name,
      bool on,
      VoidCallback flip,
    ) => CheckedPopupMenuItem(
      value: flip,
      checked: on,
      child: Text(studio.t(name)),
    );
    return Container(
      height: 52,
      color: c.panel,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: LayoutBuilder(
        // In a small window the bar scrolls sideways.
        builder: (_, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  spacing: wide ? 12 : 8,
                  children: [
                    Tooltip(
                      message: context.t('manager'),
                      child: InkWell(
                        onTap: studio.showManager,
                        child: const Logo(),
                      ),
                    ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _short(
                          studio.project?['id'] ?? projectName(studio.folder!),
                          wide ? 200 : 110,
                        ),
                        if (studio.features['scenes'] case final bool scenes)
                          Text(
                            context.t(scenes ? 'made_scenes' : 'made_code'),
                            style: context.small,
                          ),
                      ],
                    ),
                    Tooltip(
                      message: context.t('environmentTip'),
                      child: _choice(
                        value: studio.environment,
                        items: const {
                          'Local': Text('Local'),
                          'Development': Text('Development'),
                        },
                        set: studio.setEnvironment,
                      ),
                    ),
                  ],
                ),
                Row(
                  spacing: 4,
                  children: [
                    if (scenes) _what(room),
                    ?_second(room),
                    _target(room),
                    if (studio.target.startsWith('usb:'))
                      _icon(
                        Icons.install_desktop_rounded,
                        context.t('boardInstall'),
                        studio.busy
                            ? null
                            : () => showDialog<void>(
                                context: context,
                                builder: (_) => Language(
                                  code: prefs.code,
                                  child: BoardDialog(
                                    studio,
                                    studio.target.substring(4),
                                  ),
                                ),
                              ),
                      ),
                    const SizedBox(width: 4),
                    if (running)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.rose.withValues(alpha: .16),
                          foregroundColor: c.rose,
                        ),
                        onPressed: studio.stop,
                        icon: const Icon(Icons.stop_rounded, size: 19),
                        label: Text(context.t('stop')),
                      )
                    else if (studio.waiting || studio.stuck)
                      OutlinedButton.icon(
                        onPressed: studio.cancelJob,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        label: Text(
                          context.t(studio.stuck ? 'restartCore' : 'cancel'),
                        ),
                      )
                    else
                      FilledButton.icon(
                        onPressed: studio.busy ? null : widget.run,
                        icon: const Icon(Icons.play_arrow_rounded, size: 19),
                        label: Text(context.t('run')),
                      ),
                    _icon(
                      paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      context.t(paused ? 'resume' : 'pause'),
                      clock
                          ? () => studio.control(paused ? 'resume' : 'pause')
                          : null,
                    ),
                    _icon(
                      Icons.skip_next_rounded,
                      context.t('stepFrame'),
                      clock && paused ? () => studio.control('step') : null,
                    ),
                  ],
                ),
                Row(
                  children: [
                    PopupMenuButton<VoidCallback>(
                      tooltip: context.t('viewMenu'),
                      onSelected: prefs.change,
                      itemBuilder: (_) => [
                        toggle(
                          'viewBeside',
                          prefs.beside,
                          () => prefs.beside = !prefs.beside,
                        ),
                        toggle(
                          'toggleLeft',
                          prefs.left,
                          () => prefs.left = !prefs.left,
                        ),
                        toggle(
                          'toggleBottom',
                          prefs.bottom,
                          () => prefs.bottom = !prefs.bottom,
                        ),
                        if (scenes)
                          toggle(
                            'toggleRight',
                            prefs.right,
                            () => prefs.right = !prefs.right,
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Text(context.t('viewMenu')),
                            const Icon(Icons.arrow_drop_down, size: 18),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    AgentChip(
                      studio,
                      wide: wide,
                      setup: () => studio.showSettings('agents'),
                    ),
                    _icon(
                      Icons.devices_other_outlined,
                      context.t('devices'),
                      studio.showDevices,
                    ),
                    _icon(
                      Icons.storefront_outlined,
                      context.t('store'),
                      () => studio.showSettings('store'),
                    ),
                    _icon(
                      Icons.settings_outlined,
                      context.t('settings'),
                      () => studio.showSettings('game'),
                    ),
                    AccountChip(
                      studio,
                      wide: wide,
                      open: () => studio.showSettings('account'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // The panels

  Widget _strip(List<Widget> tabs) => Container(
    height: 35,
    alignment: Alignment.centerLeft,
    color: context.c.panel,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: tabs),
    ),
  );

  Widget _left() {
    final first = scenes ? 'hierarchy' : 'files';
    final open = prefs.leftPanel == 'git' ? 'git' : first;
    final c = context.c;
    final changes = (studio.git?['files'] as List?)?.length ?? 0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 40,
          color: c.panel,
          child: Column(
            children: [
              const SizedBox(height: 6),
              for (final (name, icon) in [
                (
                  first,
                  scenes ? Icons.account_tree_outlined : Icons.folder_outlined,
                ),
                ('git', Icons.commit_rounded),
              ])
                IconButton(
                  tooltip: context.t(name),
                  onPressed: () => prefs.change(() => prefs.leftPanel = name),
                  icon: Badge(
                    isLabelVisible: name == 'git' && changes > 0,
                    backgroundColor: c.mint,
                    smallSize: 7,
                    child: Icon(
                      icon,
                      size: 20,
                      color: open == name ? c.mint : c.muted,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const VerticalDivider(),
        Expanded(
          child: open == 'git'
              ? git.panel()
              : scenes
              ? scene.hierarchy()
              : FilesPanel(studio, single: true),
        ),
      ],
    );
  }

  static const _tabIcons = {
    'scene': Icons.landscape_outlined,
    'game': Icons.videogame_asset_outlined,
    'diff': Icons.compare_arrows_rounded,
  };

  Widget _game() => Column(
    children: [
      PlayBar(studio),
      const Divider(),
      Expanded(child: Stage(studio)),
    ],
  );

  Widget _content(String at) => switch (at) {
    'scene' => scene.view(),
    'game' => _game(),
    'diff' => git.detail(),
    '' => Center(child: Text(context.t('nothingOpen'), style: context.small)),
    _ => FileTab(studio, at, key: ValueKey(at)),
  };

  Widget _middle() {
    final at = studio.at, c = context.c;
    final work = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _strip([
          for (final name in studio.tabs)
            Tooltip(
              message: _tabIcons.containsKey(name) ? '' : name,
              waitDuration: const Duration(milliseconds: 600),
              child: PanelTab(
                name == 'diff'
                    ? context.t('comparison')
                    : _tabIcons.containsKey(name)
                    ? context.t(name)
                    : projectName(name),
                icon: _tabIcons[name] ?? kindIcon(name),
                on: name == at,
                dot: name == 'scene'
                    ? studio.editor.dirty.isNotEmpty
                    : studio.drafts.containsKey(name),
                press: () => studio.show(name),
                close: const {'scene', 'game'}.contains(name)
                    ? null
                    : () => closeTab(studio, name),
              ),
            ),
        ]),
        const Divider(),
        Expanded(child: _content(at)),
      ],
    );
    if (!prefs.beside) return work;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Listener(
            onPointerDown: (_) => studio.take(false),
            child: work,
          ),
        ),
        const VerticalDivider(),
        Expanded(
          child: Listener(
            onPointerDown: (_) => studio.take(true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _strip([
                  PanelTab(
                    context.t('game'),
                    icon: _tabIcons['game'],
                    on: studio.hands,
                    press: () => studio.take(true),
                  ),
                ]),
                Divider(color: studio.playing ? c.mint : null),
                Expanded(child: _game()),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _right() {
    final asset = studio.aside ? studio.asset : null;
    return ColoredBox(
      color: context.c.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _strip([
            for (final (label, values) in [
              ('inspector', false),
              ('playValues', true),
            ])
              PanelTab(
                context.t(label),
                on: studio.watching == values,
                press: () => setState(() => studio.watching = values),
              ),
          ]),
          const Divider(),
          Expanded(
            child: studio.watching
                ? PlayPanel(studio)
                : asset != null
                ? _asset(asset)
                : Material(
                    color: context.c.panel,
                    child: ListenableBuilder(
                      listenable: studio.editor,
                      builder: (_, _) =>
                          Inspector(studio, openFile: studio.openEntry),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _asset(Json asset) {
    final String path = asset['path'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            projectName(path),
            overflow: TextOverflow.ellipsis,
            style: context.heading,
          ),
          const SizedBox(height: 10),
          Expanded(
            child: AssetView(
              studio,
              asset,
              path.toLowerCase().endsWith('.png')
                  ? ProjectImage('${studio.path}/$path')
                  : Center(
                      child: Icon(
                        kindIcon(path),
                        size: 34,
                        color: context.c.muted,
                      ),
                    ),
              key: ValueKey(path),
            ),
          ),
        ],
      ),
    );
  }

  Widget _profiler() => ValueListenableBuilder(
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
      );
    },
  );

  Widget _bottom() {
    final all = [if (scenes) 'project', 'console', 'services', 'profiler'];
    final open = all.contains(prefs.bottomPanel)
        ? prefs.bottomPanel
        : all.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _strip([
          for (final name in all)
            PanelTab(
              context.t(name),
              on: name == open,
              press: () => _bottomPanel(name),
            ),
        ]),
        const Divider(),
        Expanded(
          child: switch (open) {
            'project' => FilesPanel(studio),
            'services' => ServicesPanel(
              studio,
              key: ValueKey('${studio.coreVersion} ${studio.path}'),
            ),
            'profiler' => _profiler(),
            _ => LogView(
              studio.lines,
              () => setState(studio.lines.clear),
              open: studio.openAt,
            ),
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final left = math.min(prefs.leftWidth, box.maxWidth * .32);
      final right = math.min(prefs.rightWidth, box.maxWidth * .36);
      final bottom = math.min(prefs.bottomHeight, box.maxHeight * .6);
      final side = scenes && prefs.right;
      return Column(
        children: [
          _bar(box.maxWidth),
          const Divider(),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Column(
                    children: [
                      Expanded(
                        // The shortcuts of the scene work in the tree, on the
                        // canvas and in the Inspector.
                        child: Focus(
                          focusNode: scene.focus,
                          onKeyEvent: (node, event) => studio.at == 'scene'
                              ? scene.key(node, event)
                              : KeyEventResult.ignored,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (prefs.left) ...[
                                SizedBox(width: left, child: _left()),
                                DividerHandle(
                                  (d) => setState(
                                    () => prefs.leftWidth = (left + d).clamp(
                                      180,
                                      600,
                                    ),
                                  ),
                                  done: prefs.save,
                                ),
                              ],
                              Expanded(child: _middle()),
                              if (side) ...[
                                DividerHandle(
                                  (d) => setState(
                                    () => prefs.rightWidth = (right - d).clamp(
                                      240,
                                      600,
                                    ),
                                  ),
                                  done: prefs.save,
                                ),
                                SizedBox(width: right, child: _right()),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (prefs.bottom) ...[
                        DividerHandle(
                          (d) => setState(
                            () => prefs.bottomHeight = (bottom - d).clamp(
                              110,
                              900,
                            ),
                          ),
                          vertical: false,
                          done: prefs.save,
                        ),
                        SizedBox(height: bottom, child: _bottom()),
                      ],
                    ],
                  ),
                ),
                if (_message case final String text)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 14,
                    child: Center(child: _failure(text)),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// Closes a tab. A file with unsaved text is saved first, as nothing asks for
/// it any more.
Future<void> closeTab(Studio studio, String name) async {
  if (studio.drafts.containsKey(name)) {
    await studio.save();
    if (studio.drafts.containsKey(name)) return;
  }
  studio.close(name);
}
