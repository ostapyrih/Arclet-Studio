import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

Future<void> openProject(Studio studio) async {
  final folder = await getDirectoryPath();
  if (folder != null) await studio.edit(folder);
}

Future<void> newProject(BuildContext context, Studio studio) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Language(code: studio.prefs.code, child: NewGame(studio)),
    );

class ProjectsPage extends StatelessWidget {
  final Studio studio;
  const ProjectsPage(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final recent = studio.prefs.recent;
    return PageFrame(
      title: context.t('projects'),
      actions: [
        OutlinedButton.icon(
          onPressed: () => openProject(studio),
          icon: const Icon(Icons.folder_open_rounded, size: 18),
          label: Text(context.t('openProject')),
        ),
        FilledButton.icon(
          onPressed: studio.busy ? null : () => newProject(context, studio),
          icon: const Icon(Icons.add, size: 18),
          label: Text(context.t('newGame')),
        ),
      ],
      child: recent.isEmpty
          ? Center(child: Text(context.t('openHint'), style: context.small))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Text(context.t('recent'), style: context.small),
                const SizedBox(height: 10),
                for (final folder in recent)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Builder(
                      builder: (context) {
                        final exists = File('$folder/game.json').existsSync();
                        final active = studio.editors.contains(folder);
                        return Card(
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            enabled: exists,
                            onTap: () => studio.edit(folder),
                            leading: Icon(
                              Icons.videogame_asset_outlined,
                              color: active ? c.mint : c.muted,
                            ),
                            title: Text(projectName(folder)),
                            subtitle: Text(
                              exists ? folder : context.t('missingFolder'),
                              style: context.small,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: active
                                ? Tag(context.t('openNow'), c.mint)
                                : IconButton(
                                    tooltip: context.t('forget'),
                                    icon: const Icon(Icons.close, size: 17),
                                    onPressed: () => studio.prefs.change(
                                      () => studio.prefs.recent = [
                                        ...studio.prefs.recent.where(
                                          (p) => p != folder,
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}

class NewGame extends StatefulWidget {
  final Studio studio;
  const NewGame(this.studio, {super.key});
  @override
  State<NewGame> createState() => _NewGameState();
}

class _NewGameState extends State<NewGame> {
  final id = TextEditingController(), title = TextEditingController();
  late final folder = TextEditingController(text: home);
  String? sdk, error;
  bool working = false;
  String template = '2d';
  final displays = {'color', 'mono'};

  /// The folder of the last project is where the next one usually goes.
  String get home {
    final recent = widget.studio.prefs.recent;
    final env = Platform.environment;
    return recent.isNotEmpty
        ? Directory(recent.first).parent.path
        : env['HOME'] ?? env['USERPROFILE'] ?? '';
  }

  List<String> get ready => [
    for (final row in widget.studio.catalog)
      if (row['installed'] && row['compatible']) row['version'],
  ];

  bool get valid =>
      RegExp(r'^[a-z0-9_-]{1,27}$').hasMatch(id.text) &&
      folder.text.trim().isNotEmpty &&
      ready.isNotEmpty &&
      displays.isNotEmpty &&
      (template == 'code' || scenes);

  String get chosen => sdk ?? ready.first;
  bool get scenes => widget.studio.catalog.any(
    (row) => row['version'] == chosen && row['scenes'] == true,
  );

  Future<void> create() async {
    if (!valid || working) return;
    setState(() {
      working = true;
      error = null;
    });
    final done = await widget.studio.create(
      '${folder.text.trim()}${Platform.pathSeparator}${id.text}',
      title.text.trim(),
      chosen,
      template: template,
      display: [...displays],
    );
    if (!mounted) return;
    if (done) {
      Navigator.pop(context);
    } else {
      setState(() {
        working = false;
        error = widget.studio.lastError;
      });
    }
  }

  @override
  void dispose() {
    id.dispose();
    title.dispose();
    folder.dispose();
    super.dispose();
  }

  Widget _option(String name) {
    final c = context.c, on = template == name;
    return Material(
      color: on ? c.mint.withValues(alpha: .1) : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: on ? c.mint : c.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: working ? null : () => setState(() => template = name),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.t('template_$name'),
                      style: TextStyle(color: c.text, fontSize: 14),
                    ),
                    Text(
                      context.t('template_${name}_hint'),
                      style: context.small,
                    ),
                  ],
                ),
              ),
              if (on) Icon(Icons.check_rounded, size: 18, color: c.mint),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('newGame')),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.t('template'), style: context.small),
            const SizedBox(height: 6),
            for (final name in const ['2d', 'platformer', 'code'])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _option(name),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: id,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => create(),
              decoration: InputDecoration(
                labelText: context.t('gameId'),
                helperText: context.t('gameIdHint'),
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: title,
              onSubmitted: (_) => create(),
              decoration: InputDecoration(labelText: context.t('title')),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: folder,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(labelText: context.t('folder')),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: () async {
                    final chosen = await getDirectoryPath();
                    if (chosen != null && mounted) {
                      setState(() => folder.text = chosen);
                    }
                  },
                  child: Text(context.t('choose')),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(context.t('displays'), style: context.small),
                for (final name in const ['color', 'mono'])
                  FilterChip(
                    label: Text(context.t('display_$name')),
                    selected: displays.contains(name),
                    onSelected: (on) => setState(
                      () => on ? displays.add(name) : displays.remove(name),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (ready.isEmpty)
              Text(
                context.t('needSdk'),
                style: context.small.copyWith(color: context.c.rose),
              )
            else
              DropdownButton<String>(
                value: chosen,
                items: [
                  for (final version in ready)
                    DropdownMenuItem(
                      value: version,
                      child: Text('SDK $version'),
                    ),
                ],
                onChanged: (value) => setState(() => sdk = value),
              ),
            if (ready.isNotEmpty && template != 'code' && !scenes)
              Text(
                context.t('templateSdk', [chosen]),
                style: context.small.copyWith(color: context.c.rose),
              ),
            if (error != null)
              Text(
                error!,
                style: context.small.copyWith(color: context.c.rose),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: working ? null : () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        onPressed: valid && !working ? create : null,
        child: Text(context.t('create')),
      ),
    ],
  );
}
