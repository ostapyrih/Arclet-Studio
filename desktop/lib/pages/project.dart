import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

/// What belongs to the open project itself: its folder and the SDK it pins.
class ProjectPage extends StatelessWidget {
  final Studio studio;
  const ProjectPage(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final pin = studio.project?['sdk'];
    final versions = {
      if (pin != null) pin as String,
      for (final row in studio.catalog)
        if (row['installed'] && row['compatible']) row['version'] as String,
    };

    Future<void> select(String? version) async {
      if (version == null || version == pin) return;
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

    return PageFrame(
      title: studio.project?['id'] ?? projectName(studio.folder!),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SelectableText(studio.folder!, style: context.small),
          const SizedBox(height: 26),
          Text(context.t('sdkVersion'), style: context.heading),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: DropdownButton<String>(
              value: pin,
              items: [
                for (final version in versions)
                  DropdownMenuItem(value: version, child: Text(version)),
              ],
              onChanged: studio.busy || studio.project == null ? null : select,
            ),
          ),
          Text(context.t('sdkMore'), style: context.small),
        ],
      ),
    );
  }
}
