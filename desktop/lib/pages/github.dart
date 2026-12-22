import 'package:flutter/material.dart';

import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'account.dart';

/// The page of a repository on GitHub, whatever way git reaches it.
String? webPage(String url) {
  final found = RegExp(
    r'^(?:https://(?:[^/@]*@)?github\.com/|(?:ssh://)?git@github\.com[:/])([\w.-]+/[\w.-]+?)(?:\.git)?/?$',
  ).firstMatch(url);
  return found == null ? null : 'https://github.com/${found[1]}';
}

/// Signs in when needed, then shows [child].
class GitHubGate extends StatefulWidget {
  final Studio studio;
  final Widget Function(BuildContext, Json) child;
  const GitHubGate(this.studio, {super.key, required this.child});
  @override
  State<GitHubGate> createState() => _GitHubGateState();
}

class _GitHubGateState extends State<GitHubGate> {
  Studio get studio => widget.studio;

  @override
  void initState() {
    super.initState();
    if (studio.github == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => studio.readGitHub());
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio,
    builder: (context, _) {
      if (studio.github case final Json found) {
        return widget.child(context, found);
      }
      final error = studio.githubError;
      if (error == null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.t('ghWaiting'), style: context.small),
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
        );
      }
      final out = error['code'] == 'github';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            strings.containsKey('git.${error['code']}')
                ? context.t('git.${error['code']}')
                : '${error['reason']}',
            style: context.small,
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: () => studio.readGitHub(signIn: out),
            icon: Icon(
              out ? Icons.login_rounded : Icons.refresh_rounded,
              size: 17,
            ),
            label: Text(context.t(out ? 'ghSignIn' : 'ghRetry')),
          ),
          if (out) ...[
            const SizedBox(height: 6),
            Text(context.t('ghSignInHint'), style: context.small),
          ],
        ],
      );
    },
  );
}

/// The person's repositories with a search.
class GitHubPicker extends StatefulWidget {
  final Studio studio;
  final String chosen;
  final ValueChanged<Json> pick;
  const GitHubPicker(
    this.studio, {
    super.key,
    required this.chosen,
    required this.pick,
  });
  @override
  State<GitHubPicker> createState() => _GitHubPickerState();
}

class _GitHubPickerState extends State<GitHubPicker> {
  String text = '';

  @override
  Widget build(BuildContext context) => GitHubGate(
    widget.studio,
    child: (context, found) {
      final rows = [
        for (final r in List<Json>.from(found['repositories']))
          if ('${r['name']} ${r['description']}'.toLowerCase().contains(
            text.trim().toLowerCase(),
          ))
            r,
      ];
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            autofocus: true,
            onChanged: (value) => setState(() => text = value),
            decoration: InputDecoration(
              labelText: context.t('ghFind'),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixText: context.t('ghAs', [found['login']]),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 210,
            child: rows.isEmpty
                ? Center(
                    child: Text(context.t('ghEmpty'), style: context.small),
                  )
                : Material(
                    type: MaterialType.transparency,
                    child: ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) => ListTile(
                        dense: true,
                        selected: rows[i]['url'] == widget.chosen,
                        leading: Icon(
                          rows[i]['private'] == true
                              ? Icons.lock_outline_rounded
                              : Icons.public_rounded,
                          size: 17,
                        ),
                        title: Text(
                          rows[i]['name'],
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: rows[i]['description'] == ''
                            ? null
                            : Text(
                                rows[i]['description'],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                        onTap: () => widget.pick(rows[i]),
                      ),
                    ),
                  ),
          ),
        ],
      );
    },
  );
}

/// Where the game is kept. Answers with the git action and its parameters.
class Server extends StatefulWidget {
  final Studio studio;
  const Server(this.studio, {super.key});
  @override
  State<Server> createState() => _ServerState();
}

class _ServerState extends State<Server> {
  Studio get studio => widget.studio;
  late final String? now = studio.remoteUrl;
  late final name = TextEditingController(text: studio.project?['id']);
  final about = TextEditingController(), url = TextEditingController();
  late bool existing = now != null;
  bool public = false;
  String? owner;

  bool get ready => existing
      ? url.text.trim().isNotEmpty
      : studio.github != null &&
            RegExp(r'^[A-Za-z0-9._-]{1,100}$').hasMatch(name.text.trim());

  @override
  void dispose() {
    name.dispose();
    about.dispose();
    url.dispose();
    super.dispose();
  }

  void done() {
    if (!ready) return;
    Navigator.pop<(String, Json)>(
      context,
      existing
          ? ('link', {'url': url.text.trim()})
          : (
              'publish',
              {
                'name': name.text.trim(),
                'private': !public,
                'description': about.text.trim(),
                if (owner != null) 'owner': owner,
              },
            ),
    );
  }

  Widget _new() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      TextField(
        controller: name,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => done(),
        decoration: InputDecoration(labelText: context.t('ghName')),
      ),
      const SizedBox(height: 14),
      GitHubGate(
        studio,
        child: (context, found) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              value: owner ?? found['login'],
              decoration: InputDecoration(labelText: context.t('ghOwner')),
              items: [
                for (final String o in found['owners'])
                  DropdownMenuItem(value: o, child: Text(o)),
              ],
              onChanged: (value) => setState(
                () => owner = value == found['login'] ? null : value,
              ),
            ),
            TextField(
              controller: about,
              maxLength: 350,
              decoration: InputDecoration(
                labelText: context.t('ghAbout'),
                counterText: '',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: public,
              onChanged: (value) => setState(() => public = value),
              title: Text(context.t('ghPublicSwitch')),
            ),
          ],
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () {
            browse(
              'https://github.com/new?name=${Uri.encodeQueryComponent(name.text.trim())}&visibility=private',
            );
            setState(() => existing = true);
          },
          child: Text(context.t('ghBrowser')),
        ),
      ),
    ],
  );

  Widget _old() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      GitHubPicker(
        studio,
        chosen: url.text,
        pick: (r) => setState(() => url.text = r['url']),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: url,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => done(),
        decoration: InputDecoration(
          labelText: context.t('gitUrl'),
          hintText: 'https://github.com/…',
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: studio,
    builder: (context, _) => AlertDialog(
      title: Text(context.t('gitRemote')),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (now != null)
                Text(context.t('ghNow', [now!]), style: context.small)
              else
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(context.t('ghNew')),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(context.t('ghExisting')),
                    ),
                  ],
                  selected: {existing},
                  onSelectionChanged: (s) => setState(() => existing = s.first),
                ),
              const SizedBox(height: 16),
              existing ? _old() : _new(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('cancel')),
        ),
        FilledButton(
          onPressed: ready ? done : null,
          child: Text(context.t(existing ? 'ghLink' : 'ghCreate')),
        ),
      ],
    ),
  );
}
