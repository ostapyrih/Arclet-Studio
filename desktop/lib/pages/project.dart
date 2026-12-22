import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';

import '../agent.dart';
import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

/// Opens a page of Arclet Network in the browser.
Future<void> browse(String url) async {
  if (!url.startsWith('https://')) return;
  final (command, arguments) = Platform.isWindows
      ? ('rundll32', ['url.dll,FileProtocolHandler', url])
      : (Platform.isMacOS ? 'open' : 'xdg-open', [url]);
  try {
    await Process.start(command, arguments, mode: ProcessStartMode.detached);
  } on ProcessException {
    // The address stays on the screen.
  }
}

/// What belongs to the open project itself: its folder, the SDK it pins and
/// the builds of its version on the server.
class ProjectPage extends StatefulWidget {
  final Studio studio;
  const ProjectPage(this.studio, {super.key});
  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  Studio get studio => widget.studio;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    if (studio.core != null) studio.refreshBuilds();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      final List targets = studio.release?['targets'] ?? const [];
      if (targets.any(
        (t) => const {'queued', 'building'}.contains(t['status']),
      )) {
        studio.refreshBuilds();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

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

  Widget _target(Json row) {
    final c = context.c;
    final String status = row['status'];
    final String? error = row['error'];
    return ListTile(
      leading: Icon(
        const {
              'built': Icons.check_circle_outline,
              'failed': Icons.error_outline,
            }[status] ??
            Icons.hourglass_top_rounded,
        size: 20,
        color: status == 'built'
            ? c.mint
            : status == 'failed'
            ? c.rose
            : c.muted,
      ),
      title: Text(row['target']),
      subtitle: error == null
          ? null
          : SelectableText(error, maxLines: 12, style: context.mono),
      trailing: Text(
        context.t(status == 'failed' ? 'buildFailed' : status, [
          row['bytes'] ?? 0,
        ]),
      ),
    );
  }

  List<Widget> _builds() {
    final account = studio.account, release = studio.release;
    if (account['unavailable'] case final String text) {
      return [SelectableText(text, style: context.small)];
    }
    final String? reason = account['reason'] ?? release?['reason'];
    return [
      if (account['waiting'] == true) ...[
        if (account['code'] case final String code) ...[
          Text(context.t('enterCode')),
          const SizedBox(height: 6),
          SelectableText(
            code,
            style: context.mono.copyWith(fontSize: 26, color: context.c.mint),
          ),
          SelectableText(account['url'], style: context.small),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 10,
          children: [
            if (account['url'] case final String url)
              FilledButton(
                onPressed: () => browse(url),
                child: Text(context.t('openPage')),
              ),
            OutlinedButton(
              onPressed: studio.cancelSignIn,
              child: Text(context.t('cancel')),
            ),
          ],
        ),
      ] else if (account['signedIn'] != true) ...[
        Text(context.t('buildsSignIn'), style: context.small),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: studio.signIn,
          child: Text(context.t('signIn')),
        ),
      ] else ...[
        if (release?['targets'] case final List targets)
          if (targets.isEmpty)
            SelectableText(context.t('buildsNone', [release!['version']]))
          else ...[
            Text(
              context.t('buildsVersion', [release!['version']]),
              style: context.small,
            ),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  for (final (i, row) in targets.indexed) ...[
                    if (i > 0) const Divider(),
                    _target(row),
                  ],
                ],
              ),
            ),
            if (release['changed'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(context.t('buildsChanged'), style: context.small),
              ),
          ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: studio.refreshBuilds,
              child: Text(context.t('refresh')),
            ),
            if (release?['page'] case final String page)
              OutlinedButton(
                onPressed: () => browse(page),
                child: Text(context.t('openConsole')),
              ),
            TextButton(
              onPressed: studio.signOut,
              child: Text(context.t('signOut')),
            ),
          ],
        ),
      ],
      if (reason != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(
            reason,
            style: context.small.copyWith(color: context.c.rose),
          ),
        ),
    ];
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
                  const SizedBox(height: 26),
                  Text(context.t('agents'), style: context.heading),
                  const SizedBox(height: 8),
                  AgentSection(studio),
                  const SizedBox(height: 26),
                  Text(context.t('builds'), style: context.heading),
                  const SizedBox(height: 8),
                  ..._builds(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
