import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import '../updates.dart';

const shortcuts = {
  'Ctrl+N': 'newGame',
  'Ctrl+O': 'openProject',
  'Ctrl+1…4': 'switchPage',
  'F5 / Ctrl+R': 'run',
  'Shift+F5': 'stop',
  'Ctrl+M': 'showManager',
  'Ctrl+J': 'toggleConsole',
  'Ctrl+T': 'toggleTelemetry',
};

class SettingsPage extends StatelessWidget {
  final Studio studio;
  const SettingsPage(this.studio, {super.key});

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
      title: context.t('settings'),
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
                    'updates',
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: UpdatePanel(studio.updates, studio.update),
                      ),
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
                                  child: Text(entry.key, style: context.mono),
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
