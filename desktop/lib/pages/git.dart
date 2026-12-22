import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'account.dart';
import 'github.dart';

/// The history of the game: what changed, commits, branches and the server.
class GitPage extends StatefulWidget {
  final Studio studio;
  const GitPage(this.studio, {super.key});
  @override
  State<GitPage> createState() => _GitPageState();
}

class _GitPageState extends State<GitPage> {
  Studio get studio => widget.studio;
  Json get git => studio.git ?? const {};
  final message = TextEditingController();

  /// Files left out of the next commit: a new change is in it by itself.
  final left = <String>{};
  bool history = false, lines = false;
  String? commit;

  /// The history of one file instead of the whole game.
  String? only;
  List<Json> past = const [];
  List<Json> changed = const [];
  Json? file, difference;
  List<Json>? parts;
  List<String?> picks = const [];
  String? problem;
  int _request = 0;
  Json? _seen;

  List<Json> get files => List<Json>.from(git['files'] ?? const []);
  bool get merging => git['busy'] == 'merge';
  bool get conflicts => files.any((f) => f['status'] == 'conflict');
  List<String> get chosen => [
    for (final f in files)
      if (!left.contains(f['path'])) f['path'],
  ];

  @override
  void initState() {
    super.initState();
    studio.addListener(_news);
    studio.refreshGit();
  }

  @override
  void dispose() {
    studio.removeListener(_news);
    message.dispose();
    super.dispose();
  }

  /// Another state of the repository: what is open may be different now.
  void _news() {
    if (identical(_seen, studio.git)) return;
    _seen = studio.git;
    if (commit != null) return;
    final now = files.where((f) => f['path'] == file?['path']).firstOrNull;
    if (now != null) {
      _open(now);
    } else if (mounted) {
      setState(() => file = difference = parts = null);
    }
  }

  Future<void> _open(Json row) async {
    final request = ++_request, solving = row['status'] == 'conflict';
    setState(() {
      if (file?['path'] != row['path']) difference = parts = null;
      file = row;
      problem = null;
    });
    try {
      final Json answer = await studio
          .gitRead(solving ? 'conflict' : 'compare', {
            'path': row['path'],
            if (!solving) 'commit': ?commit,
            if (!solving) 'old': ?row['old'],
          });
      if (!mounted || request != _request) return;
      setState(() {
        difference = solving ? null : answer;
        parts = solving ? List<Json>.from(answer['parts']) : null;
        picks = List.filled(parts?.length ?? 0, null);
      });
    } catch (e) {
      if (mounted && request == _request) {
        setState(() => problem = errorText(e));
      }
    }
  }

  Future<void> _commit(String id) async {
    setState(() {
      commit = id;
      changed = const [];
      file = difference = parts = null;
    });
    try {
      final Json answer = await studio.gitRead('show', {'commit': id});
      if (!mounted || commit != id) return;
      setState(() => changed = List<Json>.from(answer['files']));
      if (changed.isNotEmpty) {
        await _open(
          changed.firstWhere(
            (f) => f['path'] == only,
            orElse: () => changed.first,
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => problem = errorText(e));
    }
  }

  void _side(bool history) => setState(() {
    this.history = history;
    only = null;
    commit = null;
    changed = const [];
    file = difference = parts = null;
    problem = null;
  });

  Future<void> _fileHistory(String path) async {
    try {
      final Json log = await studio.gitRead('log', {
        'path': path,
        'count': 200,
      });
      if (!mounted) return;
      _side(true);
      setState(() {
        only = path;
        past = List<Json>.from(log['commits']);
      });
    } catch (e) {
      if (mounted) setState(() => problem = errorText(e));
    }
  }

  /// One or two lines of text. Null when the person changed their mind.
  Future<List<String>?> _ask(
    String title,
    String hint,
    List<String> labels, {
    String action = 'done',
    List<String> values = const [],
  }) => showDialog<List<String>>(
    context: context,
    builder: (_) => Language(
      code: studio.prefs.code,
      child: _Ask(title, hint, labels, action, values),
    ),
  );

  Future<bool> _author() async {
    if (git['identity'] != null) return true;
    final Json? known = studio.github?['identity'];
    final who = await _ask(
      'gitWho',
      'gitWhoHint',
      ['gitName', 'gitEmail'],
      values: [
        if (known != null) ...[known['name'], known['email']],
      ],
    );
    return who != null &&
        await studio.gitChange('identity', {'name': who[0], 'email': who[1]});
  }

  Future<void> _save() async {
    final text = message.text.trim();
    if (text.isEmpty && !merging || !await _author() || !mounted) return;
    final done = await studio.gitChange('commit', {
      'message': text.isEmpty ? context.t('gitMergeMessage') : text,
      if (!merging) 'paths': chosen,
    });
    if (done && mounted) {
      message.clear();
      setState(left.clear);
    }
  }

  Future<void> _push() async {
    if (git['remote'] == null) return _server();
    await studio.gitChange('push');
  }

  /// Where the game is kept: a new repository on GitHub or one that exists.
  Future<void> _server() async {
    final (String, Json)? choice = await showDialog(
      context: context,
      builder: (_) => Language(code: studio.prefs.code, child: Server(studio)),
    );
    if (choice == null || !mounted) return;
    final (action, params) = choice;
    if (await studio.gitChange(action, params)) return;
    if (studio.lastCode == 'identity' && await _author()) {
      if (await studio.gitChange(action, params)) return;
    }
    if (studio.lastCode == 'unrelated' &&
        mounted &&
        await confirm(
          context,
          title: context.t('gitJoin'),
          text: context.t('gitJoinText'),
          action: context.t('gitJoin'),
          cancel: context.t('cancel'),
        )) {
      await studio.gitChange(action, {...params, 'join': true});
    }
  }

  Future<void> _discard(List<String> paths) async {
    if (await confirm(
      context,
      title: context.t('gitDiscard'),
      text: context.t('gitDiscardText', [
        paths.take(12).join(', ') + (paths.length > 12 ? '…' : ''),
      ]),
      action: context.t('gitDiscard'),
      cancel: context.t('cancel'),
    )) {
      await studio.gitChange('discard', {'paths': paths});
    }
  }

  Future<void> _branch(String choice) async {
    if (choice == '+') {
      final name = await _ask('gitNewBranch', '', ['gitBranchName']);
      if (name != null) {
        await studio.gitChange('switch', {'name': name.single, 'create': true});
      }
      return;
    }
    if (choice[0] == '*') {
      if (await _author()) {
        _side(false);
        await studio.gitChange('merge', {'name': choice.substring(1)});
      }
    } else {
      await studio.gitChange('switch', {'name': choice.substring(1)});
    }
  }

  Widget _branches() {
    final here = git['branch'];
    final local = List<String>.from(studio.branches['local'] ?? const []);
    final all = [
      ...local,
      ...List<String>.from(studio.branches['remote'] ?? const []),
    ].where((name) => name != here);
    return PopupMenuButton<String>(
      enabled: !studio.busy && git['busy'] == null,
      onSelected: _branch,
      itemBuilder: (_) => [
        for (final name in all)
          PopupMenuItem(value: '=$name', child: Text(name)),
        const PopupMenuDivider(),
        PopupMenuItem(value: '+', child: Text(context.t('gitNewBranch'))),
        for (final name in all)
          PopupMenuItem(
            value: '*$name',
            child: Text('${context.t('gitMerge')}: $name'),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.call_split_rounded, size: 18, color: context.c.mint),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                here ?? context.t('gitDetached'),
                overflow: TextOverflow.ellipsis,
                style: context.heading,
              ),
            ),
            Icon(Icons.arrow_drop_down, color: context.c.muted),
          ],
        ),
      ),
    );
  }

  static const _marks = {
    'added': '+',
    'deleted': '−',
    'changed': '•',
    'renamed': '→',
    'conflict': '!',
  };

  Color _color(Object? status) => switch (status) {
    'added' => context.c.mint,
    'deleted' || 'conflict' => context.c.rose,
    _ => context.c.blue,
  };

  Widget _row(Json f, {bool pick = false}) {
    final String path = f['path'];
    final slash = path.lastIndexOf('/');
    return InkWell(
      onTap: () => _open(f),
      child: Container(
        color: file?['path'] == path
            ? context.c.mint.withValues(alpha: .1)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: Row(
          children: [
            if (pick)
              SizedBox(
                width: 30,
                height: 26,
                child: Checkbox(
                  value: !left.contains(path),
                  onChanged: (on) =>
                      setState(() => on! ? left.remove(path) : left.add(path)),
                ),
              ),
            SizedBox(
              width: 18,
              child: Text(
                _marks[f['status']] ?? '•',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _color(f['status']),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Tooltip(
                message: f['old'] == null ? path : '${f['old']} → $path',
                child: Text.rich(
                  TextSpan(
                    text: path.substring(slash + 1),
                    children: [
                      if (slash > 0)
                        TextSpan(
                          text: '  ${path.substring(0, slash)}',
                          style: context.small,
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.c.text, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _changes() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: files.isEmpty
            ? Center(child: Text(context.t('gitClean'), style: context.small))
            : ListView.builder(
                itemCount: files.length,
                itemBuilder: (_, i) => _row(files[i], pick: !merging),
              ),
      ),
      if ((git['outside'] ?? 0) > 0)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            context.t('gitOutside', [git['outside']]),
            style: context.small,
          ),
        ),
      if (files.isNotEmpty || merging) ...[
        const SizedBox(height: 8),
        TextField(
          controller: message,
          minLines: 1,
          maxLines: 4,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: context.t('gitMessage')),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed:
                  !studio.canAdd ||
                      conflicts ||
                      !merging &&
                          (message.text.trim().isEmpty || chosen.isEmpty)
                  ? null
                  : _save,
              child: Text(context.t('gitCommit')),
            ),
            if (!merging)
              TextButton(
                onPressed: studio.canAdd && chosen.isNotEmpty
                    ? () => _discard(chosen)
                    : null,
                child: Text(context.t('gitDiscard')),
              )
            else
              TextButton(
                onPressed: studio.canAdd
                    ? () => studio.gitChange('abort')
                    : null,
                child: Text(context.t('gitAbort')),
              ),
          ],
        ),
      ],
      const SizedBox(height: 16),
    ],
  );

  Widget _history() {
    String when(int seconds) {
      final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      String two(int n) => '$n'.padLeft(2, '0');
      return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
    }

    return ListView(
      children: [
        if (only != null)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 8),
            title: Text(only!, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: context.t('gitHistory'),
              icon: const Icon(Icons.close, size: 17),
              onPressed: () => _side(true),
            ),
          ),
        for (final c in only == null ? studio.commits : past) ...[
          InkWell(
            onTap: () => _commit(c['id']),
            child: Container(
              color: commit == c['id']
                  ? context.c.mint.withValues(alpha: .1)
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c['subject'],
                    style: TextStyle(color: context.c.text, fontSize: 13),
                  ),
                  Text(
                    [
                      c['author'],
                      when(c['time']),
                      (c['id'] as String).substring(0, 7),
                      ...c['names'] as List,
                    ].join(' · '),
                    style: context.small,
                  ),
                ],
              ),
            ),
          ),
          if (commit == c['id'])
            Padding(
              padding: const EdgeInsets.only(left: 14, bottom: 6),
              child: Column(children: [for (final f in changed) _row(f)]),
            ),
        ],
        if (only == null && studio.moreCommits)
          TextButton(
            onPressed: studio.olderCommits,
            child: Text(context.t('gitOlder')),
          ),
      ],
    );
  }

  Widget _parts() => ListView(
    children: [
      Text(context.t('gitConflict'), style: context.heading),
      const SizedBox(height: 12),
      for (final (i, part) in parts!.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if ((part['where'] as List).isNotEmpty)
                Text((part['where'] as List).join(' › '), style: context.small),
              for (final side in [
                'mine',
                'theirs',
                if (part['both'] == true) 'both',
              ])
                InkWell(
                  onTap: () => setState(() => picks = [...picks]..[i] = side),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          picks[i] == side
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          size: 18,
                          color: picks[i] == side
                              ? context.c.mint
                              : context.c.muted,
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 64,
                          child: Text(
                            context.t(
                              'git${side[0].toUpperCase()}${side.substring(1)}',
                            ),
                          ),
                        ),
                        if (side != 'both')
                          Expanded(
                            child: Text(
                              part[side] ?? context.t('gitGone'),
                              maxLines: 14,
                              overflow: TextOverflow.ellipsis,
                              style: context.mono.copyWith(
                                color: context.c.text,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
          onPressed: studio.canAdd && !picks.contains(null)
              ? () => studio.gitChange('resolve', {
                  'path': file!['path'],
                  'picks': picks,
                })
              : null,
          child: Text(context.t('gitSolve')),
        ),
      ),
    ],
  );

  Widget _fields(List<Json> changes) => ListView(
    children: [
      for (final c in changes)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 18,
                child: Text(
                  _marks[c['change'] == 'removed' ? 'deleted' : c['change']] ??
                      '•',
                  style: TextStyle(
                    color: _color(
                      c['change'] == 'removed' ? 'deleted' : c['change'],
                    ),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: (c['where'] as List).join(' › '),
                    children: [
                      if (c['change'] == 'order')
                        TextSpan(text: ': ${context.t('gitOrder')}'),
                      if (c['before'] != null)
                        TextSpan(
                          text: '  ${c['before']}',
                          style: context.mono.copyWith(color: context.c.rose),
                        ),
                      if (c['before'] != null && c['after'] != null)
                        const TextSpan(text: '  →'),
                      if (c['after'] != null)
                        TextSpan(
                          text: '  ${c['after']}',
                          style: context.mono.copyWith(color: context.c.mint),
                        ),
                    ],
                  ),
                  style: TextStyle(color: context.c.text, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _lines(List rows) => SelectionArea(
    child: ListView.builder(
      itemCount: rows.length,
      itemBuilder: (_, i) {
        final List row = rows[i];
        if (row[0] == '~') return Text('⋯', style: context.mono);
        final color = switch (row[0]) {
          '+' => context.c.mint,
          '-' => context.c.rose,
          _ => null,
        };
        return Container(
          color: color?.withValues(alpha: .1),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectionContainer.disabled(
                child: SizedBox(
                  width: 58,
                  child: Text(
                    '${row[2] ?? row[1]} ${row[0]} ',
                    textAlign: TextAlign.right,
                    style: context.mono.copyWith(color: color),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  row[3],
                  style: context.mono.copyWith(color: context.c.text),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _images(List images) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (i, data) in images.indexed)
        Expanded(
          child: Column(
            children: [
              Text(
                context.t(i == 0 ? 'gitBefore' : 'gitAfter'),
                style: context.small,
              ),
              const SizedBox(height: 10),
              Expanded(
                child: data == null
                    ? Text('—', style: context.small)
                    : Image.memory(
                        base64Decode(data),
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.none,
                        gaplessPlayback: true,
                      ),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _detail() {
    if (problem != null) {
      return Center(
        child: Text(
          problem!,
          style: context.small.copyWith(color: context.c.rose),
        ),
      );
    }
    if (file == null) {
      return Center(
        child: Text(
          context.t(history ? 'gitPickCommit' : 'gitPick'),
          style: context.small,
        ),
      );
    }
    if (parts != null) return _parts();
    final found = difference;
    if (found == null) return const SizedBox();
    final changes = List<Json>.from(found['changes'] ?? const []);
    final text = found['kind'] == 'text';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                file!['path'],
                overflow: TextOverflow.ellipsis,
                style: context.heading,
              ),
            ),
            if (changes.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => lines = !lines),
                child: Text(context.t(lines ? 'gitFields' : 'gitLines')),
              ),
            if (only == null && file!['status'] != 'added')
              IconButton(
                tooltip: context.t('gitFileHistory'),
                icon: const Icon(Icons.history_rounded, size: 19),
                onPressed: () => _fileHistory(file!['path']),
              ),
            if (commit != null && file!['status'] != 'deleted')
              TextButton(
                onPressed: studio.canAdd && git['busy'] == null
                    ? () => studio.gitChange('restore', {
                        'path': file!['path'],
                        'commit': commit,
                      })
                    : null,
                child: Text(context.t('gitRestore')),
              )
            else if (commit == null && !merging)
              TextButton(
                onPressed: studio.canAdd
                    ? () => _discard([file!['path']])
                    : null,
                child: Text(context.t('gitDiscard')),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: found['kind'] == 'image'
              ? _images(found['images'])
              : changes.isNotEmpty && !lines
              ? _fields(changes)
              : text && (found['rows'] as List).isNotEmpty
              ? _lines(found['rows'])
              : Center(
                  child: Text(
                    text
                        ? context.t('gitSame')
                        : context.t('gitBinary', [
                            for (final size in found['sizes']) size ?? 0,
                          ]),
                    style: context.small,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _nothing(
    String text,
    String label,
    VoidCallback? action, {
    bool server = false,
  }) => Center(
    child: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(context.t(text), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: action, child: Text(context.t(label))),
          if (server) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: action == null ? null : _server,
              icon: const Icon(Icons.cloud_upload_outlined, size: 17),
              label: Text(context.t('ghStart')),
            ),
            if (studio.lastError case final String error)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: SelectableText(
                  error,
                  style: TextStyle(color: context.c.rose, fontSize: 13),
                ),
              ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (studio.git == null) return const SizedBox();
    if (git['installed'] != true) {
      return _nothing(
        'gitNone',
        'gitGet',
        () => browse('https://git-scm.com/downloads'),
      );
    }
    if (git['repository'] != true) {
      return _nothing(
        'gitStart',
        'gitInit',
        studio.canAdd ? () => studio.gitChange('init') : null,
        server: true,
      );
    }
    final free = !studio.busy && git['busy'] == null;
    final int behind = git['behind'], ahead = git['ahead'];
    return PageFrame(
      title: context.t('git'),
      actions: [
        _branches(),
        if (git['remote'] != null)
          IconButton(
            tooltip: '${context.t('gitFetch')}\n${git['remote']['url']}',
            onPressed: free ? () => studio.gitChange('fetch') : null,
            icon: const Icon(Icons.refresh_rounded, size: 19),
          ),
        if (git['remote']?['url'] case final String url
            when webPage(url) != null)
          IconButton(
            tooltip: context.t('ghOpen'),
            onPressed: () => browse(webPage(url)!),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
          ),
        IconButton(
          tooltip: context.t('gitRemote'),
          onPressed: free ? _server : null,
          icon: const Icon(Icons.cloud_outlined, size: 19),
        ),
        if (git['upstream'] != null)
          OutlinedButton.icon(
            onPressed: free
                ? () async {
                    if (!await _author()) return;
                    _side(false);
                    await studio.gitChange('pull');
                  }
                : null,
            icon: const Icon(Icons.arrow_downward_rounded, size: 17),
            label: Text(
              context.t('gitPull') + (behind > 0 ? ' ($behind)' : ''),
            ),
          ),
        OutlinedButton.icon(
          onPressed:
              free &&
                  git['branch'] != null &&
                  git['commits'] == true &&
                  (ahead > 0 || git['upstream'] == null)
              ? _push
              : null,
          icon: const Icon(Icons.arrow_upward_rounded, size: 17),
          label: Text(context.t('gitPush') + (ahead > 0 ? ' ($ahead)' : '')),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (git['busy'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                merging
                    ? context.t('gitMerging')
                    : context.t('gitTerminal', [git['busy']]),
                style: TextStyle(color: context.c.blue),
              ),
            ),
          if (studio.lastError case final String error)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SelectableText(
                error,
                style: TextStyle(color: context.c.rose, fontSize: 13),
              ),
            ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 330,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: false,
                            label: Text(
                              '${context.t('gitChanges')} (${files.length})',
                            ),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text(context.t('gitHistory')),
                          ),
                        ],
                        selected: {history},
                        onSelectionChanged: (s) => _side(s.first),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: LayoutBuilder(
                          // In a low window the list keeps some height.
                          builder: (_, box) => SingleChildScrollView(
                            child: SizedBox(
                              height: math.max(box.maxHeight, 240),
                              child: history ? _history() : _changes(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18),
                  child: VerticalDivider(),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _detail(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Ask extends StatefulWidget {
  final String title, hint, action;
  final List<String> labels, values;
  const _Ask(this.title, this.hint, this.labels, this.action, this.values);
  @override
  State<_Ask> createState() => _AskState();
}

class _AskState extends State<_Ask> {
  late final fields = [
    for (final (i, _) in widget.labels.indexed)
      TextEditingController(text: widget.values.elementAtOrNull(i)),
  ];
  bool get ready => fields.every((f) => f.text.trim().isNotEmpty);
  void done() {
    if (ready) Navigator.pop(context, [for (final f in fields) f.text.trim()]);
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t(widget.title)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.hint.isNotEmpty)
            Text(context.t(widget.hint), style: context.small),
          for (final (i, label) in widget.labels.indexed)
            TextField(
              controller: fields[i],
              autofocus: i == 0,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => done(),
              decoration: InputDecoration(labelText: context.t(label)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('cancel')),
      ),
      FilledButton(
        onPressed: ready ? done : null,
        child: Text(context.t(widget.action)),
      ),
    ],
  );
}
