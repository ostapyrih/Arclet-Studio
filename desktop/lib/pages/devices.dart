import 'package:flutter/material.dart';

import '../core.dart';
import '../panels.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

String consoleAbout(BuildContext context, Json d) => [
  '${d['title']}',
  '${d['width']} × ${d['height']}',
  if (d['audio'] == true) context.t('withSound'),
].join('  ·  ');

/// Every console a game can run on: virtual ones and those on a USB cable.
class DevicesPage extends StatelessWidget {
  final Studio studio;

  const DevicesPage(this.studio, {super.key});

  Future<void> _reset(BuildContext context, Json d) async {
    if (await confirm(
      context,
      title: context.t('resetDeviceTitle', [d['name']]),
      text: context.t('resetDeviceText'),
      action: context.t('resetDevice'),
      cancel: context.t('cancel'),
    )) {
      await studio.changeDevice('reset', {'id': d['id']});
    }
  }

  Future<void> _remove(BuildContext context, Json d) async {
    if (await confirm(
      context,
      title: context.t('removeDeviceTitle', [d['name']]),
      text: context.t('removeDeviceText'),
      action: context.t('removeDevice'),
      cancel: context.t('cancel'),
    )) {
      await studio.changeDevice('remove', {'id': d['id']});
    }
  }

  Widget _icon(
    IconData icon,
    String tip,
    VoidCallback? press, [
    Color? color,
  ]) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    onPressed: press,
    icon: Icon(icon, size: 19, color: press == null ? null : color),
  );

  Widget _row(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String about,
    bool on = false,
    List<Widget> actions = const [],
    String? tip,
  }) => SizedBox(
    height: 46,
    child: Padding(
      padding: const EdgeInsets.only(left: 14, right: 6),
      child: Row(
        children: [
          Badge(
            isLabelVisible: on,
            backgroundColor: context.c.mint,
            smallSize: 8,
            child: Icon(icon, size: 20, color: context.c.muted),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Tooltip(
              message: tip ?? '',
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: context.c.text),
                  ),
                  Text(
                    about,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
          ...actions,
        ],
      ),
    ),
  );

  Widget _console(BuildContext context, Json d) {
    final on = d['running'] == true, own = studio.ran?['device'] == d['id'];
    return _row(
      context,
      icon: Icons.videogame_asset_outlined,
      title: d['name'],
      about: [
        '${d['width']} × ${d['height']}',
        own && !studio.live
            ? context.t('starting')
            : on
            ? context.t('isRunning')
            : d['system'] == null
            ? context.t('neverStarted')
            : 'Arclet OS ${d['system']}',
        if (d['account'] == 'own') context.t('playsOwn'),
      ].join('  ·  '),
      tip: consoleAbout(context, d),
      on: on || own,
      actions: [
        if (own)
          _icon(
            Icons.stop_rounded,
            context.t('turnOff'),
            studio.stop,
            context.c.rose,
          )
        else
          _icon(
            Icons.play_arrow_rounded,
            context.t('turnOn'),
            studio.busy || on ? null : () => studio.boot(d['id']),
            context.c.mint,
          ),
        PopupMenuButton<VoidCallback>(
          enabled: !on && !own,
          tooltip: context.t('moreActions'),
          icon: const Icon(Icons.more_vert, size: 19),
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            for (final (icon, name, action)
                in <(IconData, String, VoidCallback)>[
                  (
                    Icons.edit_outlined,
                    'renameDevice',
                    () => showDialog<void>(
                      context: context,
                      builder: (_) => EditDevice(studio, device: d),
                    ),
                  ),
                  (
                    Icons.person_outline,
                    d['account'] == 'own' ? 'useTest' : 'useOwn',
                    () => studio.changeDevice('account', {
                      'id': d['id'],
                      'account': d['account'] == 'own' ? 'test' : 'own',
                    }),
                  ),
                  (
                    Icons.restart_alt_rounded,
                    'resetDevice',
                    () => _reset(context, d),
                  ),
                  (
                    Icons.delete_outline,
                    'removeDevice',
                    () => _remove(context, d),
                  ),
                ])
              PopupMenuItem(
                value: action,
                height: 38,
                child: Row(
                  children: [
                    Icon(icon, size: 17, color: context.c.muted),
                    const SizedBox(width: 10),
                    Text(context.t(name)),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _title(BuildContext context, String name, [String? tip]) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
    child: Row(
      children: [
        Flexible(
          child: Text(
            context.t(name),
            overflow: TextOverflow.ellipsis,
            style: context.small.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        if (tip != null) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: context.t(tip),
            child: Icon(Icons.info_outline, size: 14, color: context.c.muted),
          ),
        ],
      ],
    ),
  );

  Widget _hint(BuildContext context, String name) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
    child: Text(context.t(name), style: context.small),
  );

  /// The running console with what one does to it at the side.
  Widget _screen(BuildContext context) {
    final prefs = studio.prefs;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: Stage(studio)),
        const VerticalDivider(),
        Column(
          children: [
            const SizedBox(height: 4),
            _icon(
              Icons.power_settings_new_rounded,
              context.t('turnOff'),
              studio.stop,
              context.c.rose,
            ),
            _icon(Icons.home_outlined, context.t('homeButton'), studio.home),
            _icon(
              prefs.sound ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              context.t(prefs.sound ? 'soundOn' : 'soundOff'),
              () => prefs.change(() => prefs.sound = !prefs.sound),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final consoles = studio.consoles, ports = studio.ports;
    final missing = [
      for (final Json row in studio.tools?['packages'] ?? const [])
        if (row['name'] == 'emulator' &&
            (row['ready'] != true || row['outdated'] == true))
          row['name'] as String,
    ];
    return Material(
      color: context.c.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 42,
            child: Row(
              children: [
                const SizedBox(width: 14),
                Expanded(
                  child: Text(context.t('devices'), style: context.heading),
                ),
                TextButton.icon(
                  onPressed: studio.core == null
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => EditDevice(studio),
                        ),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(context.t('newDevice')),
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
          const Divider(),
          if (studio.live) ...[
            Expanded(flex: 3, child: _screen(context)),
            const Divider(),
          ],
          Expanded(
            flex: 2,
            child: ListView(
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                if (missing.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: context.c.raised,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ToolRows(studio, only: missing),
                  ),
                _title(context, 'virtual', 'devicesNote'),
                if (consoles.isEmpty) _hint(context, 'noVirtual'),
                for (final d in consoles) _console(context, d),
                _title(context, 'usbConsoles'),
                if (ports.isEmpty) _hint(context, 'noUsb'),
                for (final p in ports)
                  _row(
                    context,
                    icon: Icons.usb_rounded,
                    title: '${p['name'] ?? context.t('usbUnknown')}',
                    about: '${p['port']}',
                    tip: p['name'] == null
                        ? context.t('usbCheckHint', [p['port']])
                        : null,
                    on: p['name'] != null,
                    actions: [
                      TextButton(
                        onPressed: studio.busy
                            ? null
                            : () => showDialog<void>(
                                context: context,
                                builder: (_) => BoardDialog(studio, p['port']),
                              ),
                        child: Text(
                          context.t(
                            p['name'] == null ? 'usbCheck' : 'boardGames',
                          ),
                        ),
                      ),
                    ],
                  ),
                if (studio.cloudConsoles.isNotEmpty) ...[
                  _title(context, 'developerConsoles', 'developerConsolesHint'),
                  for (final d in studio.cloudConsoles)
                    _row(
                      context,
                      icon: Icons.developer_mode_rounded,
                      title: '${d['name']}  #${d['number']}',
                      about: [
                        context.t(
                          d['online'] == true
                              ? 'consoleOnline'
                              : 'consoleOffline',
                        ),
                        if (d['allowed'] != true)
                          context.t('developmentRevoked'),
                      ].join('  ·  '),
                      on: d['online'] == true,
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The games a developer keeps on a real console.
class BoardDialog extends StatefulWidget {
  final Studio studio;
  final String port;
  const BoardDialog(this.studio, this.port, {super.key});
  @override
  State<BoardDialog> createState() => _BoardDialogState();
}

class _BoardDialogState extends State<BoardDialog> {
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _do('games'));
  }

  Future<void> _do(String action, [String? id]) async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    await widget.studio.readBoard(widget.port, action, id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = widget.studio.board == null ? widget.studio.lastError : null;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.studio,
    builder: (context, _) {
      final studio = widget.studio;
      final games = List<Json>.from(studio.board?['games'] ?? const []);
      return AlertDialog(
        title: Text(context.t('boardTitle', [widget.port])),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.t('boardAbout'), style: context.small),
              const SizedBox(height: 14),
              if (_busy) ...[
                Text(context.t('boardWait')),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: studio.progress > 0 && studio.progress < 1
                      ? studio.progress
                      : null,
                ),
              ] else if (_error != null)
                Text(_error!, style: TextStyle(color: context.c.rose))
              else if (games.isEmpty)
                Text(context.t('boardEmpty'))
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final g in games)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${g['game']} ${g['version']}'),
                          subtitle: Text(
                            context.t('boardRow', [
                              (g['bytes'] / 1024).ceil(),
                              g['saves'],
                            ]),
                            style: context.small,
                          ),
                          trailing: IconButton(
                            tooltip: context.t('boardRemove'),
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: () async {
                              if (await confirm(
                                context,
                                title: context.t('boardRemove'),
                                text: context.t('boardRemoveText', [g['game']]),
                                action: context.t('remove'),
                                cancel: context.t('cancel'),
                              )) {
                                await _do('remove', g['id']);
                              }
                            },
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.t('done')),
          ),
          if (studio.editing)
            FilledButton(
              onPressed: _busy ? null : () => _do('install'),
              child: Text(context.t('boardInstall')),
            ),
        ],
      );
    },
  );
}

/// The programs that virtual and real consoles need, with a button for each.
class ToolRows extends StatelessWidget {
  final Studio studio;

  /// The names to show, or null for all of them.
  final List<String>? only;
  const ToolRows(this.studio, {super.key, this.only});

  Future<void> _remove(BuildContext context, Json row) async {
    final String name = row['name'];
    if (await confirm(
      context,
      title: context.t('removeToolTitle', [context.t('tool.$name')]),
      text: context.t('removeToolText', [megabytes(row['bytes'])]),
      action: context.t('remove'),
      cancel: context.t('cancel'),
    )) {
      await studio.removeTool(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final rows = List<Json>.from(studio.tools?['packages'] ?? const []);
    Widget row(Json row) {
      final String name = row['name'];
      final ready = row['ready'] == true, stored = (row['bytes'] ?? 0) > 0;
      final old = row['outdated'] == true;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(
              ready ? Icons.check_circle_outline : Icons.download_outlined,
              size: 18,
              color: ready ? c.mint : c.muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.t('tool.$name')),
                  Text(
                    [
                      context.t('toolAbout.$name'),
                      if (stored)
                        context.t('toolDisk', [megabytes(row['bytes'])])
                      else if (ready)
                        context.t('toolSystem'),
                      if (old) context.t('toolOld'),
                    ].join('  ·  '),
                    style: context.small,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (studio.installing == name)
              SizedBox(
                width: 150,
                child: LinearProgressIndicator(
                  value: studio.progress > 0 && studio.progress < 1
                      ? studio.progress
                      : null,
                ),
              )
            else ...[
              if (!ready || old)
                row['available'] == true
                    ? OutlinedButton(
                        onPressed: studio.busy
                            ? null
                            : () => studio.installTool(name),
                        child: Text(
                          '${context.t(old ? 'updateTool' : 'install')}  ·  ${megabytes(row['download'])} MB',
                        ),
                      )
                    : Text(context.t('toolNone'), style: context.small),
              if (stored)
                IconButton(
                  tooltip: context.t('removeTool', [context.t('tool.$name')]),
                  onPressed: studio.busy ? null : () => _remove(context, row),
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
            ],
          ],
        ),
      );
    }

    return Column(
      children: [
        for (final item in rows)
          if (only?.contains(item['name']) ?? true) row(item),
      ],
    );
  }
}

int megabytes(int bytes) => (bytes / 1e6).round();

/// Creates a virtual console, or gives one another name.
class EditDevice extends StatefulWidget {
  final Studio studio;
  final Json? device;
  const EditDevice(this.studio, {super.key, this.device});
  @override
  State<EditDevice> createState() => _EditDeviceState();
}

class _EditDeviceState extends State<EditDevice> {
  late final name = TextEditingController(text: widget.device?['name']);
  late final kinds = List<Json>.from(
    widget.studio.devices['hardware'] ?? const [],
  );
  late String? hardware = kinds.firstOrNull?['id'];
  bool _busy = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    if (_busy) return;
    setState(() => _busy = true);
    final text = name.text.trim();
    final ok = widget.device == null
        ? await widget.studio.changeDevice('create', {
            'hardware': hardware,
            if (text.isNotEmpty) 'name': text,
          })
        : await widget.studio.changeDevice('rename', {
            'id': widget.device!['id'],
            'name': text,
          });
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      context.t(widget.device == null ? 'newDevice' : 'renameDevice'),
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.device == null) ...[
            for (final kind in kinds)
              RadioListTile<String>(
                value: kind['id'],
                groupValue: hardware,
                onChanged: (value) => setState(() => hardware = value),
                title: Text(kind['title']),
                subtitle: Text(
                  [
                    '${kind['width']} × ${kind['height']}',
                    if (kind['audio'] == true) context.t('withSound'),
                  ].join('  ·  '),
                  style: context.small,
                ),
              ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: name,
            autofocus: true,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: context.t('deviceName'),
              hintText: kinds
                  .where((k) => k['id'] == hardware)
                  .firstOrNull?['title'],
            ),
            onSubmitted: (_) => _done(),
          ),
          if (widget.studio.lastError != null)
            Text(
              widget.studio.lastError!,
              style: context.small.copyWith(color: context.c.rose),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        onPressed: _busy ? null : _done,
        child: Text(context.t(widget.device == null ? 'create' : 'save')),
      ),
    ],
  );
}
