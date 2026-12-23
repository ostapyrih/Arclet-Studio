import 'dart:io';
import 'package:flutter/material.dart';

import '../strings.dart';
import 'account.dart';
import 'devices.dart';
import '../studio.dart';
import '../theme.dart';

class SdkPage extends StatelessWidget {
  final Studio studio;
  const SdkPage(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final tools = studio.tools;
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

    String names(Map<String, dynamic> row) => [
      for (final path in row['projects'] as List? ?? const [])
        projectName(path),
    ].join(', ');

    Future<void> remove(Map<String, dynamic> row) async {
      final String version = row['version'];
      if (await confirm(
        context,
        title: context.t('removeSdkTitle', [version]),
        text: [
          if (names(row).isNotEmpty) context.t('removeSdkUsed', [names(row)]),
          context.t(row['published'] ? 'removeSdkText' : 'removeSdkLocal'),
        ].join('\n\n'),
        action: context.t('remove'),
        cancel: context.t('cancel'),
      )) {
        await studio.removeSdk(version);
      }
    }

    String about(Map<String, dynamic> row) => [
      context.t(
        !row['compatible']
            ? 'incompatible'
            : row['installed']
            ? 'installed'
            : 'available',
      ),
      if (row['installed'])
        '${((row['bytes'] ?? 0) / (1 << 20)).toStringAsFixed(1)} MB',
      if (names(row).isNotEmpty) names(row),
    ].join('  ·  ');

    Widget action(Map<String, dynamic> row) {
      final String version = row['version'];
      if (studio.installing == version) return Text(context.t('installing'));
      if (!row['installed']) {
        return OutlinedButton(
          onPressed: studio.busy ? null : () => studio.installSdk(version),
          child: Text(context.t('install')),
        );
      }
      return IconButton(
        tooltip: context.t('removeSdk', [version]),
        onPressed: studio.busy ? null : () => remove(row),
        icon: const Icon(Icons.delete_outline, size: 20),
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
                      about(row),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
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
                    Platform.isWindows
                        ? 'compilerWindows'
                        : Platform.isMacOS
                        ? 'compilerMac'
                        : 'compilerLinux',
                  ),
                  style: context.small,
                ),
              ),
            if (tools['compiler'] != true && Platform.isMacOS)
              Padding(
                padding: const EdgeInsets.only(left: 28, bottom: 8),
                child: OutlinedButton(
                  onPressed: installAppleTools,
                  child: Text(context.t('compilerInstall')),
                ),
              ),
            ToolRows(studio),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Icon(Icons.bolt_outlined, size: 18, color: context.c.muted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(context.t('cache')),
                        Text(
                          '${context.t('cacheAbout')}  ·  ${context.t('toolDisk', [megabytes(tools['cache'] ?? 0)])}',
                          style: context.small,
                        ),
                      ],
                    ),
                  ),
                  if ((tools['cache'] ?? 0) > 0)
                    IconButton(
                      tooltip: context.t('clearCache'),
                      onPressed: studio.busy ? null : studio.clearCache,
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
