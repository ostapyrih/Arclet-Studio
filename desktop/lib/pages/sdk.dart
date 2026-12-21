import 'dart:io';
import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

class SdkPage extends StatelessWidget {
  final Studio studio;
  const SdkPage(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final tools = studio.tools;
    final pin = studio.project?['sdk'];
    final missing = [
      for (final entry in (tools?['runtime'] as Map? ?? {}).entries)
        if (entry.value != true) entry.key,
    ];
    // Old releases this Core cannot run are listed only when already installed.
    final rows = [
      for (final row in studio.catalog)
        if (row['compatible'] || row['installed']) row,
    ];
    Widget check(bool ok, bool required, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.error_outline,
            size: 18,
            color: ok
                ? c.mint
                : required
                ? c.rose
                : c.muted,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );

    Widget action(Map<String, dynamic> row) {
      final String version = row['version'];
      if (studio.installing == version) return Text(context.t('installing'));
      if (!row['installed']) {
        return OutlinedButton(
          onPressed: studio.busy ? null : () => studio.installSdk(version),
          child: Text(context.t('install')),
        );
      }
      if (version == pin) return Tag(context.t('inProject'), c.mint);
      if (studio.project == null || !row['compatible']) {
        return const SizedBox();
      }
      return OutlinedButton(
        onPressed: studio.busy
            ? null
            : () async {
                if (await confirm(
                  context,
                  title: studio.t('useSdkTitle', [version]),
                  text: studio.t('useSdkText'),
                  action: studio.t('switchSdk'),
                  cancel: studio.t('cancel'),
                )) {
                  await studio.selectSdk(version);
                }
              },
        child: Text(context.t('useInProject')),
      );
    }

    return PageFrame(
      title: context.t('sdk'),
      actions: [
        OutlinedButton.icon(
          onPressed: studio.busy ? null : studio.checkTools,
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(context.t('checkAgain')),
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Text(context.t('sdkShared'), style: context.small),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0) const Divider(),
                  ListTile(
                    title: Text(row['version']),
                    subtitle: Text(
                      context.t(
                        !row['compatible']
                            ? 'incompatible'
                            : row['installed']
                            ? 'installed'
                            : 'available',
                      ),
                      style: context.small,
                    ),
                    trailing: action(row),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 26),
          Text(context.t('tools'), style: context.heading),
          const SizedBox(height: 8),
          if (tools != null) ...[
            check(
              tools['compiler'],
              true,
              context.t(tools['compiler'] ? 'compilerOk' : 'compilerMissing', [
                tools['compilerName'],
              ]),
            ),
            if (tools['compiler'] != true)
              Padding(
                padding: const EdgeInsets.only(left: 28, bottom: 8),
                child: SelectableText(
                  context.t(
                    Platform.isWindows ? 'compilerWindows' : 'compilerLinux',
                  ),
                  style: context.small,
                ),
              ),
            check(
              missing.isEmpty,
              false,
              context.t(missing.isEmpty ? 'runtimeOk' : 'runtimeMissing', [
                missing.join(', '),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}
