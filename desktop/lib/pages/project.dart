import 'dart:io';

import 'package:flutter/material.dart';

import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'files.dart';
import 'needs.dart';

/// What belongs to the open project itself: its folder and the SDK it pins.
class ProjectPage extends StatefulWidget {
  final Studio studio;
  const ProjectPage(this.studio, {super.key});
  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  Studio get studio => widget.studio;

  Future<void> _select(String? version) async {
    if (version == null || version == studio.project?['sdk']) return;
    if (await confirm(
      context,
      title: studio.t('useSdkTitle', [version]),
      text: studio.t('useSdkText'),
      action: studio.t('switchSdk'),
      cancel: studio.t('cancel'),
    )) {
      await studio.selectSdk(version);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? pin = studio.project?['sdk'];
    final versions = {
      if (pin != null) pin,
      for (final row in studio.catalog)
        if (row['installed'] && row['compatible']) row['version'] as String,
    };
    return PageFrame(
      title: studio.project?['id'] ?? projectName(studio.folder!),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(studio.folder!, style: context.small),
                  const SizedBox(height: 26),
                  Text(context.t('sdkVersion'), style: context.heading),
                  const SizedBox(height: 8),
                  DropdownButton<String>(
                    value: pin,
                    items: [
                      for (final version in versions)
                        DropdownMenuItem(value: version, child: Text(version)),
                    ],
                    onChanged: studio.busy || studio.project == null
                        ? null
                        : _select,
                  ),
                  if (studio.newerSdk case final Json row)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: studio.installing != null
                          ? Text(context.t('installing'))
                          : FilledButton.tonalIcon(
                              onPressed: studio.busy
                                  ? null
                                  : () => _select(row['version']),
                              icon: const Icon(Icons.upgrade, size: 19),
                              label: Text(
                                context.t('moveSdk', [row['version']]),
                              ),
                            ),
                    ),
                  Text(context.t('sdkMore'), style: context.small),
                  GameNeeds(studio),
                  const SizedBox(height: 28),
                  Text(context.t('localBuild'), style: context.heading),
                  const SizedBox(height: 8),
                  Text(context.t('localBuildHint'), style: context.small),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: studio.busy || studio.project == null
                        ? null
                        : studio.buildLocally,
                    icon: const Icon(Icons.build_outlined, size: 18),
                    label: Text(
                      context.t(studio.loading ? 'compiling' : 'buildLocally'),
                    ),
                  ),
                  if (studio.package case final path?) ...[
                    const SizedBox(height: 12),
                    SelectableText(path),
                    TextButton(
                      onPressed: () => openOutside(File(path).parent.path),
                      child: Text(context.t('showInFolder')),
                    ),
                  ],
                  for (final p in studio.problems)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SelectableText(
                        '${p['file']}:${p['line']}: ${p['message']}',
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
