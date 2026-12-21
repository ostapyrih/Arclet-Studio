import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

Future<void> openProject(Studio studio) async {
  final folder = await getDirectoryPath();
  if (folder != null) await studio.open(folder);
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
          onPressed: studio.busy ? null : () => openProject(studio),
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
                        final active = studio.path == folder;
                        return Card(
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            enabled: exists && !studio.busy,
                            onTap: () => studio.open(folder),
                            leading: Icon(
                              Icons.videogame_asset_outlined,
                              color: active ? c.mint : c.muted,
                            ),
                            title: Text(
                              folder
                                  .split(RegExp(r'[/\\]'))
                                  .lastWhere(
                                    (part) => part.isNotEmpty,
                                    orElse: () => folder,
                                  ),
                            ),
                            subtitle: Text(
                              exists ? folder : context.t('missingFolder'),
                              style: context.small,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              tooltip: context.t('forget'),
                              icon: const Icon(Icons.close, size: 17),
                              onPressed: () => studio.prefs.change(
                                () => studio.prefs.recent = [
                                  ...recent.where((p) => p != folder),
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
      ready.isNotEmpty;

  Future<void> create() async {
    if (!valid || working) return;
    setState(() {
      working = true;
      error = null;
    });
    final done = await widget.studio.create(
      '${folder.text.trim()}${Platform.pathSeparator}${id.text}',
      title.text.trim(),
      sdk ?? ready.first,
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
            const SizedBox(height: 18),
            if (ready.isEmpty)
              Text(
                context.t('needSdk'),
                style: context.small.copyWith(color: context.c.rose),
              )
            else
              DropdownButton<String>(
                value: sdk ?? ready.first,
                items: [
                  for (final version in ready)
                    DropdownMenuItem(
                      value: version,
                      child: Text('SDK $version'),
                    ),
                ],
                onChanged: (value) => setState(() => sdk = value),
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
