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

  /// Shows the console that has just been turned on; the manager shows it here.
  final VoidCallback? shown;
  const DevicesPage(this.studio, {super.key, this.shown});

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

  /// The mark of the console the Run button uses, or the button that sets it.
  Widget _choice(BuildContext context, String target) {
    if (studio.manager) return const SizedBox();
    if (studio.target == target) {
      return Text(
        context.t('chosen'),
        style: TextStyle(color: context.c.mint, fontSize: 13),
      );
    }
    return TextButton(
      onPressed: studio.busy ? null : () => studio.aim(target),
      child: Text(context.t('runHere')),
    );
  }

  Widget _console(BuildContext context, Json d) {
    final on = d['running'] == true, own = studio.ran?['device'] == d['id'];
    return ListTile(
      leading: Icon(
        Icons.videogame_asset_outlined,
        color: on ? context.c.mint : context.c.muted,
      ),
      title: Text(d['name']),
      subtitle: Text(
        [
          consoleAbout(context, d),
          on
              ? context.t('isRunning')
              : d['system'] == null
              ? context.t('neverStarted')
              : 'Arclet OS ${d['system']}',
          context.t(d['account'] == 'own' ? 'playsOwn' : 'playsTest'),
        ].join('  ·  '),
        style: context.small,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _choice(context, 'device:${d['id']}'),
          const SizedBox(width: 6),
          if (own)
            OutlinedButton(
              onPressed: studio.stop,
              child: Text(context.t('turnOff')),
            )
          else
            OutlinedButton(
              onPressed: studio.busy || on
                  ? null
                  : () {
                      studio.boot(d['id']);
                      shown?.call();
                    },
              child: Text(context.t('turnOn')),
            ),
          PopupMenuButton<VoidCallback>(
            enabled: !on,
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => showDialog<void>(
                  context: context,
                  builder: (_) => EditDevice(studio, device: d),
                ),
                child: Text(context.t('renameDevice')),
              ),
              PopupMenuItem(
                value: () => studio.changeDevice('account', {
                  'id': d['id'],
                  'account': d['account'] == 'own' ? 'test' : 'own',
                }),
                child: Text(
                  context.t(d['account'] == 'own' ? 'useTest' : 'useOwn'),
                ),
              ),
              PopupMenuItem(
                value: () => _reset(context, d),
                child: Text(context.t('resetDevice')),
              ),
              PopupMenuItem(
                value: () => _remove(context, d),
                child: Text(context.t('removeDevice')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final consoles = studio.consoles, ports = studio.ports;
    Widget card(List<Widget> rows) => Card(
      child: Column(
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const Divider(),
            row,
          ],
        ],
      ),
    );
    final list = ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Text(context.t('devicesNote'), style: context.small),
        const SizedBox(height: 20),
        Text(context.t('virtual'), style: context.heading),
        const SizedBox(height: 8),
        if (consoles.isEmpty)
          Text(context.t('noVirtual'), style: context.small)
        else
          card([for (final d in consoles) _console(context, d)]),
        const SizedBox(height: 26),
        Text(context.t('usbConsoles'), style: context.heading),
        const SizedBox(height: 8),
        if (ports.isEmpty)
          Text(context.t('noUsb'), style: context.small)
        else
          card([
            for (final p in ports)
              ListTile(
                leading: Icon(Icons.usb_rounded, color: context.c.muted),
                title: Text('${p['name'] ?? context.t('usbUnknown')}'),
                subtitle: Text(
                  p['name'] == null
                      ? context.t('usbCheckHint', [p['port']])
                      : '${p['port']}',
                  style: context.small,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (p['name'] != null) ...[
                      _choice(context, 'usb:${p['port']}'),
                      const SizedBox(width: 6),
                    ],
                    OutlinedButton(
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
              ),
          ]),
        if (studio.cloudConsoles.isNotEmpty) ...[
          const SizedBox(height: 26),
          Text(context.t('developerConsoles'), style: context.heading),
          const SizedBox(height: 8),
          card([
            for (final d in studio.cloudConsoles)
              ListTile(
                leading: Icon(
                  Icons.developer_mode_rounded,
                  color: d['online'] == true ? context.c.mint : context.c.muted,
                ),
                title: Text('${d['name']}  #${d['number']}'),
                subtitle: Text(
                  [
                    context.t(
                      d['online'] == true ? 'consoleOnline' : 'consoleOffline',
                    ),
                    if (d['allowed'] != true) context.t('developmentRevoked'),
                  ].join('  ·  '),
                  style: context.small,
                ),
              ),
          ]),
          const SizedBox(height: 6),
          Text(context.t('developerConsolesHint'), style: context.small),
        ],
        const SizedBox(height: 26),
        Text(context.t('tools'), style: context.heading),
        const SizedBox(height: 8),
        ToolRows(studio),
      ],
    );
    return PageFrame(
      title: context.t('devices'),
      actions: [
        FilledButton.icon(
          onPressed: studio.core == null
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (_) => EditDevice(studio),
                ),
          icon: const Icon(Icons.add, size: 18),
          label: Text(context.t('newDevice')),
        ),
      ],
      // The manager has no page for a game, so the console is on this one.
      child: studio.manager && studio.live
          ? Column(
              children: [
                Expanded(flex: 3, child: Stage(studio)),
                const SizedBox(height: 14),
                Expanded(flex: 2, child: list),
              ],
            )
          : list,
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
          if (!studio.manager)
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
  const ToolRows(this.studio, {super.key});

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

    return Column(children: [for (final item in rows) row(item)]);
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
