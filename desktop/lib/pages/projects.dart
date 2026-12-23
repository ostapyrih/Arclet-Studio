import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'github.dart';

Future<void> openProject(Studio studio) async {
  final folder = await getDirectoryPath();
  if (folder != null) await studio.edit(folder);
}

Future<void> newProject(
  BuildContext context,
  Studio studio, [
  String template = '2d',
]) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => Language(
    code: studio.prefs.code,
    child: NewGame(studio, template: template),
  ),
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
          onPressed: studio.busy
              ? null
              : () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => Language(
                    code: studio.prefs.code,
                    child: CloneGame(studio),
                  ),
                ),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: Text(context.t('clone')),
        ),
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
          ? _Start(studio)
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

/// The manager without projects yet: what a game can begin with.
class _Start extends StatelessWidget {
  final Studio studio;
  const _Start(this.studio);

  static const _icons = {
    '2d': Icons.image_outlined,
    'platformer': Icons.directions_run_rounded,
    '3d': Icons.view_in_ar_outlined,
    'code': Icons.code_rounded,
  };

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.t('startWith'), style: context.heading),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final MapEntry(key: name, value: icon) in _icons.entries)
              SizedBox(
                width: 250,
                height: 150,
                child: Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: studio.busy
                        ? null
                        : () => newProject(context, studio, name),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, size: 28, color: context.c.mint),
                          const SizedBox(height: 10),
                          Text(
                            context.t('template_$name'),
                            style: context.heading,
                          ),
                          const SizedBox(height: 4),
                          Expanded(
                            child: Text(
                              context.t('template_${name}_hint'),
                              overflow: TextOverflow.fade,
                              style: context.small,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(context.t('openHint'), style: context.small),
      ],
    ),
  );
}

/// The folder new projects go to: beside the last one.
String projectsHome(Studio studio) {
  final recent = studio.prefs.recent;
  final env = Platform.environment;
  return recent.isNotEmpty
      ? Directory(recent.first).parent.path
      : env['HOME'] ?? env['USERPROFILE'] ?? '';
}

/// Copies a game from a git server.
class CloneGame extends StatefulWidget {
  final Studio studio;
  const CloneGame(this.studio, {super.key});
  @override
  State<CloneGame> createState() => _CloneGameState();
}

class _CloneGameState extends State<CloneGame> {
  final url = TextEditingController();
  late final folder = TextEditingController(text: projectsHome(widget.studio));
  bool working = false;
  String? error;

  String get name => url.text
      .trim()
      .split(RegExp(r'[/\\:]'))
      .lastWhere((part) => part.isNotEmpty, orElse: () => '')
      .replaceFirst(RegExp(r'\.git$'), '');

  Future<void> start() async {
    if (working || name.isEmpty) return;
    setState(() {
      working = true;
      error = null;
    });
    final done = await widget.studio.clone(
      url.text.trim(),
      '${folder.text.trim()}${Platform.pathSeparator}$name',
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
    url.dispose();
    folder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('clone')),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GitHubPicker(
            widget.studio,
            chosen: url.text,
            pick: (r) => setState(() => url.text = r['url']),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: url,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => start(),
            decoration: InputDecoration(
              labelText: context.t('gitUrl'),
              hintText: 'https://github.com/…',
              helperText: context.t('gitSignIn'),
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: folder,
            decoration: InputDecoration(
              labelText: context.t('folder'),
              suffixIcon: IconButton(
                tooltip: context.t('choose'),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                onPressed: () async {
                  final chosen = await getDirectoryPath();
                  if (chosen != null && mounted) folder.text = chosen;
                },
              ),
            ),
          ),
          if (working)
            const Padding(
              padding: EdgeInsets.only(top: 14),
              child: LinearProgressIndicator(),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                style: context.small.copyWith(color: context.c.rose),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: working
            ? () => widget.studio.cancelJob()
            : () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        onPressed: working || name.isEmpty ? null : start,
        child: Text(context.t('gitClone')),
      ),
    ],
  );
}

class NewGame extends StatefulWidget {
  final Studio studio;
  final String template;
  const NewGame(this.studio, {super.key, this.template = '2d'});
  @override
  State<NewGame> createState() => _NewGameState();
}

class _NewGameState extends State<NewGame> {
  final id = TextEditingController(), title = TextEditingController();
  late final folder = TextEditingController(text: projectsHome(widget.studio));
  String? sdk, error;
  bool working = false, repository = true;
  late String template = widget.template;
  final displays = {'color', 'mono'};

  /// SDKs this game can start on, the newest first; a missing one is downloaded.
  Map<String, bool> get offered => {
    for (final row in widget.studio.catalog)
      if (row['compatible'] && (row['installed'] || row['published']))
        row['version']: row['installed'],
  };

  bool get valid =>
      RegExp(r'^[a-z0-9_-]{1,27}$').hasMatch(id.text) &&
      folder.text.trim().isNotEmpty &&
      offered.isNotEmpty &&
      displays.isNotEmpty;

  String get chosen {
    final all = offered;
    return all.containsKey(sdk)
        ? sdk!
        : all.keys.firstWhere((v) => all[v]!, orElse: () => all.keys.first);
  }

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
      display: [if (template == '3d') 'color' else ...displays],
      repository: repository,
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.studio,
    builder: (context, _) => _dialog(context),
  );

  Widget _dialog(BuildContext context) => AlertDialog(
    title: Text(context.t('newGame')),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final MapEntry(key: made, value: names) in const {
              'scenes': ['2d', 'platformer', '3d'],
              'code': ['code'],
            }.entries) ...[
              Text(context.t('made_$made'), style: context.heading),
              Text(context.t('made_${made}_hint'), style: context.small),
              const SizedBox(height: 6),
              for (final name in names)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _option(name),
                ),
              const SizedBox(height: 10),
            ],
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
                    selected: template == '3d'
                        ? name == 'color'
                        : displays.contains(name),
                    onSelected: template == '3d'
                        ? null
                        : (on) => setState(
                            () =>
                                on ? displays.add(name) : displays.remove(name),
                          ),
                  ),
              ],
            ),
            CheckboxListTile(
              value: repository,
              onChanged: (on) => setState(() => repository = on!),
              title: Text(context.t('gitNew'), style: context.small),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
            if (offered.isEmpty)
              Text(
                context.t('needSdk'),
                style: context.small.copyWith(color: context.c.rose),
              )
            else
              DropdownButton<String>(
                isExpanded: true,
                value: chosen,
                items: [
                  for (final MapEntry(key: version, value: installed)
                      in offered.entries)
                    DropdownMenuItem(
                      value: version,
                      child: Text(
                        installed
                            ? 'SDK $version'
                            : 'SDK $version  ·  ${context.t('willDownload')}',
                      ),
                    ),
                ],
                onChanged: working
                    ? null
                    : (value) => setState(() => sdk = value),
              ),
            if (working)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: LinearProgressIndicator(),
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
