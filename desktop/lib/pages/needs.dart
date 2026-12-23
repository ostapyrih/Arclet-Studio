import 'package:flutter/material.dart';

import '../core.dart';
import '../inspector.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

/// What the game asks of a console and of the server. Core keeps it in game.json.
class GameNeeds extends StatefulWidget {
  final Studio studio;
  const GameNeeds(this.studio, {super.key});
  @override
  State<GameNeeds> createState() => _GameNeedsState();
}

class _GameNeedsState extends State<GameNeeds> {
  Studio get studio => widget.studio;
  Json? _now;
  Json? _read; // the project this page was read for

  @override
  void initState() {
    super.initState();
    studio.addListener(_look);
    _look();
  }

  @override
  void dispose() {
    studio.removeListener(_look);
    super.dispose();
  }

  /// Reads again when an agent or the Store page changed the game.
  Future<void> _look() async {
    if (identical(_read, studio.project) || studio.project == null) return;
    _read = studio.project;
    final next = await studio.readSettings();
    if (mounted && next != null) setState(() => _now = next);
  }

  Future<void> _set(Json values) async {
    final next = await studio.writeSettings(values);
    if (mounted) setState(() => _now = next ?? {...?_now});
  }

  Widget _title(String key, [String? hint]) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(context.t(key), style: context.heading),
        if (hint != null) Text(context.t(hint), style: context.small),
      ],
    ),
  );

  Widget _level(String group, String name, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        SizedBox(
          width: 210,
          child: Choice(
            _now![group][name],
            {
              for (final level in const ['no', 'uses', 'requires'])
                level: context.t('need_$level'),
            },
            (level) => _set({
              group: {name: level},
            }),
          ),
        ),
      ],
    ),
  );

  List<Widget> _online(Json now) {
    final Json? rooms = now['sessions'];
    final code = [
      for (final Json e in studio.files?['entries'] ?? const [])
        if ('${e['path']}'.startsWith('server/') &&
            '${e['path']}'.endsWith('.cpp'))
          e['path'] as String,
    ];
    final String? server = now['server'];
    return [
      _title('onlineRooms', 'onlineRoomsHint'),
      CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(context.t('hasRooms')),
        value: rooms != null,
        onChanged: (on) => _set({
          'sessions': on == true
              ? {
                  'max_players': 2,
                  'player_create': true,
                  'relay': server == null,
                  'wasm': server != null,
                }
              : null,
          if (on != true) 'server': null,
        }),
      ),
      if (rooms != null) ...[
        Pair(
          context.t('maxPlayers'),
          ValueField(
            value: '${rooms['max_players']}',
            number: true,
            commit: (text) => _set({
              'sessions': {...rooms, 'max_players': int.parse(text)},
            }),
          ),
        ),
        for (final key in const ['player_create', 'relay'])
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(context.t('rooms_$key')),
            value: rooms[key] == true,
            // Without server code the players talk through the relay.
            onChanged: key == 'relay' && server == null
                ? null
                : (on) => _set({
                    'sessions': {...rooms, key: on == true},
                  }),
          ),
        Pair(
          context.t('serverCode'),
          Choice(
            server,
            {
              null: context.t('noServerCode'),
              for (final path in {...code, ?server}) path: path,
            },
            (path) => _set({
              'server': path,
              'sessions': {
                ...rooms,
                'wasm': path != null,
                if (path == null) 'relay': true,
              },
            }),
          ),
        ),
        if (code.isEmpty) Text(context.t('serverHint'), style: context.small),
      ],
    ];
  }

  List<Widget> _awards(List<Json> list) {
    void put(int at, Json? value) => _set({
      'achievements': [
        for (final (i, item) in list.indexed)
          if (i != at) item else ?value,
        if (at == list.length) ?value,
      ],
    });
    String fresh() {
      final has = {for (final a in list) a['id']};
      var n = list.length + 1;
      while (has.contains('award_$n')) {
        n++;
      }
      return 'award_$n';
    }

    return [
      _title('achievements', 'achievementsHint'),
      for (final (i, item) in list.indexed)
        Row(
          key: ValueKey(item['id']),
          spacing: 8,
          children: [
            Expanded(
              flex: 2,
              child: ValueField(
                value: item['id'],
                commit: (text) => put(i, {...item, 'id': text}),
              ),
            ),
            Expanded(
              flex: 4,
              child: ValueField(
                value: item['title'],
                commit: (text) => put(i, {...item, 'title': text}),
              ),
            ),
            Expanded(
              child: Tooltip(
                message: context.t('achievementGoal'),
                child: ValueField(
                  value: '${item['goal'] ?? 1}',
                  number: true,
                  commit: (text) => put(i, {...item, 'goal': int.parse(text)}),
                ),
              ),
            ),
            IconButton(
              tooltip: context.t('remove'),
              onPressed: () => put(i, null),
              icon: Icon(Icons.close, size: 16, color: context.c.muted),
            ),
          ],
        ),
      TextButton.icon(
        onPressed: () => put(list.length, {
          'id': fresh(),
          'title': context.t('newAchievement'),
          'goal': 1,
        }),
        icon: const Icon(Icons.add, size: 17),
        label: Text(context.t('addAchievement')),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final now = _now;
    if (now == null) return const SizedBox();
    final shows = List<String>.from(now['display']);
    final hosts = List<String>.from(now['hosts']);
    return IgnorePointer(
      ignoring: studio.busy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title('gameScreens', 'gameScreensHint'),
          Wrap(
            spacing: 8,
            children: [
              for (final kind in const ['mono', 'color'])
                FilterChip(
                  label: Text(context.t('screen_$kind')),
                  selected: shows.contains(kind),
                  onSelected: (on) {
                    final next = [
                      for (final k in const ['mono', 'color'])
                        if (k == kind ? on : shows.contains(k)) k,
                    ];
                    if (next.isNotEmpty) _set({'display': next});
                  },
                ),
            ],
          ),
          _title('gameNeeds', 'gameNeedsHint'),
          for (final String name in (now['features'] as Map).keys)
            _level('features', name, context.t('need_$name')),
          if (now['features']['net'] != 'no') ...[
            Pair(
              context.t('sites'),
              ValueField(
                value: hosts.join(', '),
                empty: true,
                commit: (text) => _set({
                  'hosts': [
                    for (final host in text.split(','))
                      if (host.trim().isNotEmpty) host.trim(),
                  ],
                }),
              ),
            ),
            Text(context.t('sitesHint'), style: context.small),
          ],
          _title('moreButtons', 'moreButtonsHint'),
          for (final String name in (now['buttons'] as Map).keys)
            _level('buttons', name, name.toUpperCase()),
          _title('gameMemory', 'gameMemoryHint'),
          Pair(
            context.t('ramLeast'),
            ValueField(
              key: const ValueKey('ram'),
              value: '${now['ram']}',
              number: true,
              commit: (text) => _set({'ram': int.parse(text)}),
            ),
          ),
          Pair(
            context.t('ramWanted'),
            ValueField(
              key: const ValueKey('ram_wanted'),
              value: '${now['ram_wanted']}',
              number: true,
              commit: (text) => _set({'ram_wanted': int.parse(text)}),
            ),
          ),
          ..._online(now),
          ..._awards(List<Json>.from(now['achievements'])),
          const SizedBox(height: 20),
          Text(context.t('servicesElsewhere'), style: context.small),
        ],
      ),
    );
  }
}
