import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import '../updates.dart';
import '../agent.dart';
import 'account.dart';
import 'project.dart';
import 'projects.dart';
import 'sdk.dart';
import 'store.dart';

const shortcuts = {
  'Ctrl+N': 'newGame',
  'Ctrl+O': 'openProject',
  'F5 / Ctrl+R': 'run',
  'Shift+F5': 'stop',
  'F6': 'pause',
  'F7': 'stepFrame',
  'Ctrl+1…9': 'switchTab',
  'Ctrl+W': 'closeTab',
  'Ctrl+B': 'toggleLeft',
  'Ctrl+J': 'toggleBottom',
  'Ctrl+I': 'toggleRight',
  'Ctrl+M': 'showManager',
};

/// How Studio looks and what its keys do.
class LookPage extends StatelessWidget {
  final Studio studio;
  const LookPage(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = studio.prefs;
    Widget section(String title, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.t(title), style: context.heading),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
    return PageFrame(
      title: context.t('look'),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  section(
                    'language',
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: 'system',
                          label: Text(context.t('system')),
                        ),
                        const ButtonSegment(
                          value: 'en',
                          label: Text('English'),
                        ),
                        const ButtonSegment(
                          value: 'uk',
                          label: Text('Українська'),
                        ),
                      ],
                      selected: {prefs.language},
                      onSelectionChanged: (value) =>
                          prefs.change(() => prefs.language = value.single),
                    ),
                  ),
                  section(
                    'theme',
                    SegmentedButton<ThemeMode>(
                      showSelectedIcon: false,
                      segments: [
                        for (final mode in ThemeMode.values)
                          ButtonSegment(
                            value: mode,
                            label: Text(context.t(mode.name)),
                          ),
                      ],
                      selected: {prefs.theme},
                      onSelectionChanged: (value) =>
                          prefs.change(() => prefs.theme = value.single),
                    ),
                  ),
                  section(
                    'shortcuts',
                    Column(
                      children: [
                        for (final entry in shortcuts.entries)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 130,
                                  child: Text(
                                    keys(entry.key),
                                    style: context.mono,
                                  ),
                                ),
                                Expanded(child: Text(context.t(entry.value))),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The sections of the manager and of the settings of a project.
const sections = {
  'projects': Icons.grid_view_rounded,
  'game': Icons.videogame_asset_outlined,
  'store': Icons.storefront_outlined,
  'versions': Icons.rocket_launch_outlined,
  'account': Icons.account_circle_outlined,
  'sdk': Icons.inventory_2_outlined,
  'agents': Icons.smart_toy_outlined,
  'updates': Icons.system_update_alt_rounded,
  'look': Icons.palette_outlined,
};

class SectionsPage extends StatelessWidget {
  final Studio studio;
  const SectionsPage(this.studio, {super.key});

  static Map<String, IconData> of(Studio studio) => {
    for (final e in sections.entries)
      if (studio.folder != null
          ? e.key != 'projects'
          : !const {'game', 'store', 'versions', 'agents'}.contains(e.key))
        e.key: e.value,
  };

  Widget _one(BuildContext context, String title, Widget child) => PageFrame(
    title: context.t(title),
    child: ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: child,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.c, prefs = studio.prefs, all = of(studio);
    final page = all.containsKey(prefs.page) ? prefs.page : all.keys.first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: c.panel,
          child: SizedBox(
            width: 210,
            child: ListenableBuilder(
              listenable: studio.updates,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.symmetric(vertical: 10),
                children: [
                  if (studio.folder case final String folder)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      child: Text(
                        studio.project?['id'] ?? projectName(folder),
                        overflow: TextOverflow.ellipsis,
                        style: context.heading,
                      ),
                    ),
                  for (final e in all.entries)
                    ListTile(
                      dense: true,
                      selected: e.key == page,
                      selectedColor: c.mint,
                      leading: Badge(
                        isLabelVisible:
                            e.key == 'updates' &&
                            studio.updates.available.isNotEmpty,
                        child: Icon(e.value, size: 20),
                      ),
                      title: Text(
                        context.t(e.key == 'store' ? 'storePage' : e.key),
                      ),
                      onTap: () => prefs.change(() => prefs.page = e.key),
                    ),
                ],
              ),
            ),
          ),
        ),
        const VerticalDivider(),
        Expanded(
          // A page reads what it shows when it opens, so it opens again once
          // Core and the project are there.
          key: ValueKey('${studio.coreVersion} ${studio.path}'),
          child: switch (page) {
            'game' ||
            'store' ||
            'versions' when studio.project == null => Center(
              child: Text(
                studio.lastError ?? context.t('loading'),
                style: context.small,
              ),
            ),
            'projects' => ProjectsPage(studio),
            'game' => ProjectPage(studio),
            'store' => StorePage(studio, key: const ValueKey('store')),
            'versions' => StorePage(
              studio,
              key: const ValueKey('versions'),
              versions: true,
            ),
            'account' => AccountPage(studio),
            'sdk' => SdkPage(studio),
            'agents' => _one(context, 'agents', AgentSection(studio)),
            'updates' => _one(
              context,
              'updates',
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: UpdatePanel(studio.updates, studio.update),
                ),
              ),
            ),
            _ => LookPage(studio),
          },
        ),
      ],
    );
  }
}
