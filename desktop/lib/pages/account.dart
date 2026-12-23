import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';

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

/// Whose Arclet ID this window works with.
class AccountChip extends StatelessWidget {
  final Studio studio;
  final bool wide;
  final VoidCallback open;
  const AccountChip(
    this.studio, {
    super.key,
    required this.wide,
    required this.open,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.c, inside = studio.account['signedIn'] == true;
    final label = inside ? studio.nick ?? 'Arclet ID' : context.t('signIn');
    final icon = Icon(
      inside ? Icons.account_circle : Icons.account_circle_outlined,
      size: 20,
      color: inside ? c.mint : c.muted,
    );
    if (!wide) {
      return IconButton(
        tooltip: label,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        onPressed: open,
        icon: icon,
      );
    }
    return TextButton.icon(
      onPressed: open,
      icon: icon,
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 170),
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: c.text),
        ),
      ),
    );
  }
}

/// The browser sign-in, until the account is in.
class SignIn extends StatelessWidget {
  final Studio studio;
  const SignIn(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final account = studio.account;
    final String? stopped = account['unavailable'] ?? account['reason'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
        ] else ...[
          Text(context.t('accountHint'), style: context.small),
          const SizedBox(height: 12),
          if (account['unavailable'] == null)
            FilledButton(
              onPressed: studio.signIn,
              child: Text(context.t('signIn')),
            ),
        ],
        if (stopped != null) Problem(stopped),
      ],
    );
  }
}

class Problem extends StatelessWidget {
  final String text;
  const Problem(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: SelectableText(
      text,
      style: context.small.copyWith(color: context.c.rose),
    ),
  );
}

/// The account in the manager: who is in, and the projects on the server.
class AccountPage extends StatefulWidget {
  final Studio studio;
  const AccountPage(this.studio, {super.key});
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  Studio get studio => widget.studio;

  @override
  void initState() {
    super.initState();
    studio.refreshAccount();
  }

  /// The folder of a recent project with this Game ID.
  String? _folder(String game) {
    for (final folder in studio.prefs.recent) {
      if (gameId(folder) == game) return folder;
    }
    return null;
  }

  Widget _project(Json row) {
    final String game = row['game'];
    final folder = _folder(game);
    final String? review = row['review_status'];
    return Card(
      child: ListTile(
        leading: Icon(Icons.cloud_outlined, color: context.c.muted),
        title: Text(row['title']),
        subtitle: Text(game, style: context.small),
        trailing: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (row['owned'] != true)
              Tag(context.t('tester'), context.c.muted)
            else if (review != null)
              Tag(context.t('r_$review'), context.c.mint),
            if (folder != null)
              OutlinedButton(
                onPressed: () => studio.edit(folder),
                child: Text(context.t('openHere')),
              ),
            IconButton(
              tooltip: context.t('openConsole'),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              onPressed: () => browse('${studio.cloudPage}games/$game/'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inside = studio.account['signedIn'] == true;
    final cloud = studio.cloud;
    return PageFrame(
      title: context.t('account'),
      actions: [
        if (inside) ...[
          OutlinedButton(
            onPressed: studio.refreshAccount,
            child: Text(context.t('refresh')),
          ),
          OutlinedButton(
            onPressed: studio.signOut,
            child: Text(context.t('signOut')),
          ),
        ],
      ],
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (!inside)
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: SignIn(studio),
              ),
            )
          else ...[
            Text(studio.nick ?? 'Arclet ID', style: context.heading),
            const SizedBox(height: 22),
            Text(context.t('cloudProjects'), style: context.small),
            const SizedBox(height: 10),
            if (cloud == null && studio.cloudError == null)
              const LinearProgressIndicator()
            else if (cloud != null && cloud.isEmpty)
              Text(context.t('cloudEmpty')),
            for (final row in cloud ?? const <Json>[])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _project(row),
              ),
            if (studio.cloudError case final String text) Problem(text),
          ],
        ],
      ),
    );
  }
}

/// macOS shows its own window for this and downloads them itself.
Future<void> installAppleTools() => Process.start('/usr/bin/xcode-select', [
  '--install',
], mode: ProcessStartMode.detached);
