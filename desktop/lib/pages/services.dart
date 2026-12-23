import 'package:flutter/material.dart';

import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';
import 'account.dart';
import 'server_profile.dart';

const serviceNames = {
  'project': 'Project',
  'database': 'Cloud Database',
  'storage': 'Cloud Files',
  'achievements': 'Achievements',
  'matchmaking': 'Matchmaking',
  'runtime': 'Server Runtime',
};
const _icons = {
  'database': Icons.table_rows_outlined,
  'storage': Icons.insert_drive_file_outlined,
  'achievements': Icons.emoji_events_outlined,
  'matchmaking': Icons.groups_outlined,
  'runtime': Icons.memory_rounded,
};

/// The services of the game in the chosen environment: what each one holds and
/// what the game asked it. Core never sends bodies or credentials of requests.
class ServicesPanel extends StatefulWidget {
  final Studio studio;
  const ServicesPanel(this.studio, {super.key});
  @override
  State<ServicesPanel> createState() => _ServicesPanelState();
}

class _ServicesPanelState extends State<ServicesPanel> {
  String? player;
  bool? ok;
  int? selected;
  Studio get studio => widget.studio;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => studio.readServices());
  }

  Widget filter<T>(
    T? value,
    String all,
    Map<T, String> items,
    void Function(T?) set,
  ) => DropdownButtonHideUnderline(
    child: DropdownButton<T?>(
      value: items.containsKey(value) ? value : null,
      isDense: true,
      style: TextStyle(color: context.c.text, fontSize: 13),
      items: [
        DropdownMenuItem(value: null, child: Text(all)),
        for (final item in items.entries)
          DropdownMenuItem(value: item.key, child: Text(item.value)),
      ],
      onChanged: (next) => setState(() => set(next)),
    ),
  );

  List<Widget> _actions() {
    final free = !studio.busy && studio.project != null;
    return [
      if (studio.local) ...[
        if (studio.project != null)
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: studio.player,
              style: TextStyle(color: context.c.text, fontSize: 13),
              items: [
                for (final n in studio.players)
                  DropdownMenuItem(
                    value: n,
                    child: Text(context.t('player', [n])),
                  ),
              ],
              onChanged: studio.busy ? null : (n) => studio.selectPlayer(n!),
            ),
          ),
        OutlinedButton(
          onPressed: free ? studio.addPlayer : null,
          child: Text(context.t('addPlayer')),
        ),
        OutlinedButton(
          onPressed: !free
              ? null
              : () async {
                  if (await confirm(
                    context,
                    title: studio.t('resetTitle'),
                    text: studio.t('resetText'),
                    action: studio.t('resetData'),
                    cancel: studio.t('cancel'),
                  )) {
                    await studio.resetData();
                  }
                },
          child: Text(context.t('resetData')),
        ),
      ] else
        OutlinedButton(
          onPressed: !free
              ? null
              : () async {
                  if (await confirm(
                    context,
                    title: studio.t('resetPlayersTitle'),
                    text: studio.t('resetPlayersText'),
                    action: studio.t('resetPlayers'),
                    cancel: studio.t('cancel'),
                  )) {
                    await studio.resetPlayers();
                  }
                },
          child: Text(context.t('resetPlayers')),
        ),
    ];
  }

  Widget _item(String? name, {bool declared = true}) {
    final c = context.c, on = studio.service == name;
    final count = [
      for (final row in studio.requests.values)
        if (name == null || row['service'] == name) row,
    ].length;
    return InkWell(
      onTap: () => studio.showService(name),
      child: Container(
        color: on ? c.raised : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(
              _icons[name] ?? Icons.swap_vert_rounded,
              size: 18,
              color: on ? c.mint : c.muted,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                name == null ? context.t('allRequests') : serviceNames[name]!,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: declared ? c.text : c.muted),
              ),
            ),
            if (count > 0) Text('$count', style: context.small),
          ],
        ),
      ),
    );
  }

  // What a service holds

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.all(16),
    child: Text(text, style: context.small),
  );

  Widget _development(Json row) {
    final reach = (row['environments'] as List).contains('Development');
    final both = (studio.features['services'] as List? ?? const []).length > 1;
    final page = '${studio.release?['page'] ?? ''}';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(context.t(reach ? 'developmentAbout' : 'localOnly')),
        if (reach) ...[
          const SizedBox(height: 8),
          Text(context.t('developmentData'), style: context.small),
        ],
        if (row['service'] == 'matchmaking') ...[
          const SizedBox(height: 12),
          Text(context.t('queueAbout')),
          const SizedBox(height: 8),
          // The server says what a change did, not what the queue was before.
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final on in const [true, false])
                OutlinedButton(
                  onPressed: studio.sending != null || studio.busy
                      ? null
                      : () => studio.ask('queue', {'enabled': on}),
                  child: Text(context.t(on ? 'queueOn' : 'queueOff')),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 14,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (reach && both) ...[
              Text(context.t('serviceReach'), style: context.small),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final name in const ['database', 'storage'])
                    ButtonSegment(
                      value: name,
                      label: Text(serviceNames[name]!),
                    ),
                ],
                selected: {studio.cloudService},
                onSelectionChanged: studio.busy
                    ? null
                    : (names) =>
                          setState(() => studio.cloudService = names.single),
              ),
            ],
            if (page.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () =>
                    browse(page.replaceFirst('view=builds', 'view=services')),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(context.t('openServices')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _collection(Json row, bool files) {
    final List allowed = row['allowed'], items = row['items'];
    return ExpansionTile(
      key: PageStorageKey('${studio.service}/${row['name']}'),
      initiallyExpanded: true,
      shape: const Border(),
      dense: true,
      title: Text('${row['name']}  ·  ${row['count']}'),
      subtitle: Text(
        '${context.t('scope.${row['scope']}')}. '
        '${allowed.isEmpty ? context.t('mayNothing') : context.t('mayPlayers', [allowed.map((a) => context.t('action.$a')).join(', ')])}',
        style: context.small,
      ),
      children: [
        if (items.isEmpty) _note(context.t('collectionEmpty')),
        for (final Json item in items)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 5, 16, 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 190,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(item['key'], maxLines: 1),
                      Text(
                        [
                          if (item['player'] != null)
                            context.t('player', [item['player']]),
                          '${item['bytes']} B',
                          'rev ${item['revision']}',
                        ].join(' · '),
                        style: context.small,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (!files)
                  Expanded(
                    child: SelectableText(
                      item['document'],
                      style: context.mono.copyWith(color: context.c.text),
                    ),
                  ),
              ],
            ),
          ),
        if (row['count'] > items.length)
          _note(context.t('shownOf', [items.length, row['count']])),
      ],
    );
  }

  Widget _achievements(Json held) => ListView(
    children: [
      SwitchListTile(
        dense: true,
        value: held['online'],
        onChanged: studio.connect,
        title: Text(context.t('playerOnline')),
      ),
      for (final Json item in held['items'])
        ListTile(
          dense: true,
          leading: Icon(
            item['unlocked'] ? Icons.emoji_events : Icons.lock_outline,
            size: 19,
            color: item['unlocked'] ? context.c.mint : context.c.muted,
          ),
          title: Text('${item['title']}'),
          subtitle: Text(
            [
              item['id'],
              if (item['unlocked']) context.t('unlocked'),
              if (item['pending']) context.t('waitsNetwork'),
            ].join('  ·  '),
            style: context.small,
          ),
          trailing: Text(
            '${item['progress']} / ${item['goal']}',
            style: context.mono,
          ),
        ),
    ],
  );

  Widget _sessions(Json held) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(context.t('seats', [held['sessions']['max_players'] ?? 1])),
    ],
  );

  Widget _holds(Json row) {
    if (row['declared'] != true) return _note(context.t('notDeclared'));
    if (!studio.local) return _development(row);
    if (studio.contentsError case final String problem) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: SelectableText(problem, style: TextStyle(color: context.c.rose)),
      );
    }
    final held = studio.contents;
    if (held == null || held['service'] != row['service']) {
      return _note(context.t('loading'));
    }
    if (held['items'] != null) return _achievements(held);
    if (held['sessions'] != null) return _sessions(held);
    final List all = held['collections'];
    if (all.isEmpty) return _note(context.t('noCollections', [held['file']]));
    return ListView(
      children: [
        for (final Json c in all) _collection(c, row['service'] == 'storage'),
      ],
    );
  }

  // Requests

  String _result(Json row) => row['phase'] != 'finished'
      ? context.t('pending')
      : '${row['code'] ?? (row['ok'] ? 'OK' : row['reason'])}';

  String _time(Json row) => row['durationUs'] == null
      ? ''
      : '${(row['durationUs'] / 1000).toStringAsFixed(1)} ms';

  Color _color(Json row) => row['phase'] != 'finished'
      ? context.c.muted
      : row['ok']
      ? context.c.mint
      : context.c.rose;

  Widget _row(Json row) => InkWell(
    onTap: () => setState(() => selected = row['requestId']),
    child: Container(
      color: row['requestId'] == selected ? context.c.raised : null,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          SizedBox(
            width: 70,
            child: Text(
              _result(row),
              overflow: TextOverflow.ellipsis,
              style: context.mono.copyWith(color: _color(row)),
            ),
          ),
          Expanded(
            child: Text(
              '${serviceNames[row['service']] ?? row['service']} · ${row['action']}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(row['player'], style: context.small),
          SizedBox(
            width: 82,
            child: Text(
              _time(row),
              textAlign: TextAlign.right,
              style: context.mono,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _detail(Json row) {
    const request = [
      'requestId',
      'service',
      'action',
      'player',
      'environment',
      'build',
      'buildVersion',
      'startedAt',
      'sentBytes',
    ];
    const response = ['code', 'source', 'reason', 'state', 'receivedBytes'];
    Widget line(String key, Object value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              // Counters of one service keep the name Core gave them.
              request.contains(key) ||
                      response.contains(key) ||
                      key == 'durationUs'
                  ? context.t('field.$key')
                  : key,
              style: context.small,
            ),
          ),
          Expanded(
            child: SelectableText(
              '$value',
              style: context.mono.copyWith(color: context.c.text),
            ),
          ),
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(context.t('request'), style: context.heading),
        const SizedBox(height: 6),
        for (final key in request)
          if (row[key] != null)
            line(
              key,
              key == 'service'
                  ? serviceNames[row[key]] ?? row[key]
                  : key == 'startedAt'
                  ? '${DateTime.parse(row[key]).toLocal()}'
                  : row[key],
            ),
        const SizedBox(height: 14),
        Text(context.t('response'), style: context.heading),
        const SizedBox(height: 6),
        if (row['phase'] != 'finished')
          Text(context.t('pending'), style: context.small)
        else ...[
          for (final key in response)
            if (row[key] != null) line(key, row[key]),
          line('durationUs', _time(row)),
          for (final field in row.entries)
            if (!request.contains(field.key) &&
                !response.contains(field.key) &&
                !const [
                  'event',
                  'phase',
                  'ok',
                  'operation',
                  'durationUs',
                ].contains(field.key) &&
                field.value != null)
              line(field.key, field.value),
        ],
        const SizedBox(height: 14),
        Text(context.t('noBodies'), style: context.small),
      ],
    );
  }

  Widget _requests() {
    final all = [
      for (final row in studio.requests.values)
        if (studio.service == null || row['service'] == studio.service) row,
    ];
    final rows = [
      for (final row in all.reversed)
        if ((player == null || row['player'] == player) &&
            (ok == null || row['ok'] == ok))
          row,
    ];
    final detail = all.where((r) => r['requestId'] == selected).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 24,
          runSpacing: 8,
          children: [
            filter<String>(player, context.t('allPlayers'), {
              for (final row in all)
                row['player'] as String: row['player'] as String,
            }, (v) => player = v),
            filter<bool>(ok, context.t('allResults'), {
              true: context.t('succeeded'),
              false: context.t('failed'),
            }, (v) => ok = v),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: rows.isEmpty
                      ? Center(
                          child: Text(
                            context.t(
                              all.isNotEmpty
                                  ? 'nothingFound'
                                  : studio.live
                                  ? 'servicesQuiet'
                                  : 'servicesEmpty',
                            ),
                            textAlign: TextAlign.center,
                            style: context.small,
                          ),
                        )
                      : ListView.builder(
                          itemExtent: 36,
                          itemCount: rows.length,
                          itemBuilder: (context, i) => _row(rows[i]),
                        ),
                ),
              ),
              if (detail != null) ...[
                const SizedBox(width: 14),
                Expanded(flex: 4, child: Card(child: _detail(detail))),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = studio.services;
    final open = rows.where((r) => r['service'] == studio.service).firstOrNull;
    final profile =
        studio.profiling &&
        open?['service'] == 'runtime' &&
        open?['declared'] == true;
    return ColoredBox(
      color: context.c.panel,
      child: studio.project == null
          ? Center(child: Text(context.t('loading'), style: context.small))
          : Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 170,
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListView(
                        children: [
                          _item(null),
                          const Divider(),
                          for (final row in rows)
                            _item(row['service'], declared: row['declared']),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(spacing: 8, children: _actions()),
                        ),
                        const SizedBox(height: 8),
                        if (!studio.local && open == null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              context.t('developmentAbout'),
                              style: context.small,
                            ),
                          ),
                        if (open?['service'] == 'runtime' &&
                            open?['declared'] == true) ...[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: SegmentedButton<bool>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: false,
                                  label: Text(context.t('serverData')),
                                ),
                                ButtonSegment(
                                  value: true,
                                  label: Text(context.t('serverProfile')),
                                ),
                              ],
                              selected: {studio.profiling},
                              onSelectionChanged: (v) =>
                                  setState(() => studio.profiling = v.single),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (profile)
                          Expanded(
                            child: ServerProfile(
                              studio,
                              key: ValueKey(studio.environment),
                              onRequest: (id) => setState(() {
                                studio.profiling = false;
                                player = null;
                                ok = null;
                                selected = id;
                              }),
                            ),
                          )
                        else
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 10,
                              children: [
                                if (open != null)
                                  Expanded(child: Card(child: _holds(open))),
                                if (open == null || open['declared'] == true)
                                  Expanded(child: _requests()),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
