import 'package:flutter/material.dart';

import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

/// Requests of the Local environment. Core never sends bodies or credentials.
class ServicesPage extends StatefulWidget {
  final Studio studio;
  const ServicesPage(this.studio, {super.key});
  @override
  State<ServicesPage> createState() => _ServicesPageState();
}

class _ServicesPageState extends State<ServicesPage> {
  String? player, service;
  bool? ok;
  int? selected;

  static const names = {
    'project': 'Project',
    'database': 'Cloud Database',
    'storage': 'Cloud Files',
    'achievements': 'Achievements',
    'matchmaking': 'Matchmaking',
    'runtime': 'Server Runtime',
  };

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

  @override
  Widget build(BuildContext context) {
    final studio = widget.studio, c = context.c;
    final all = studio.requests.values.toList();
    final rows = [
      for (final row in all.reversed)
        if ((player == null || row['player'] == player) &&
            (service == null || row['service'] == service) &&
            (ok == null || row['ok'] == ok))
          row,
    ];
    final detail = studio.requests[selected];
    final declared =
        (studio.features['services'] as List? ?? []).isNotEmpty ||
        studio.features['achievements'] == true ||
        studio.features['runtime'] == true;
    String result(Map<String, dynamic> row) => row['phase'] != 'finished'
        ? context.t('pending')
        : '${row['code'] ?? (row['ok'] ? 'OK' : row['reason'])}';
    String duration(Map<String, dynamic> row) => row['durationUs'] == null
        ? ''
        : '${(row['durationUs'] / 1000).toStringAsFixed(1)} ms';
    Color color(Map<String, dynamic> row) => row['phase'] != 'finished'
        ? c.muted
        : row['ok']
        ? c.mint
        : c.rose;

    return PageFrame(
      title: context.t('services'),
      actions: [
        if (studio.project != null)
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: studio.player,
              style: TextStyle(color: c.text, fontSize: 13),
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
          onPressed: studio.busy || studio.project == null
              ? null
              : studio.addPlayer,
          child: Text(context.t('addPlayer')),
        ),
        OutlinedButton(
          onPressed: studio.busy || studio.project == null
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
      ],
      child: studio.project == null || all.isEmpty
          ? Center(
              child: Text(
                context.t(
                  studio.project == null
                      ? 'noProject'
                      : declared
                      ? 'servicesEmpty'
                      : 'servicesNone',
                ),
                style: context.small,
              ),
            )
          : Column(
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
                    filter<String>(service, context.t('allServices'), {
                      for (final row in all)
                        row['service'] as String:
                            names[row['service']] ?? row['service'],
                    }, (v) => service = v),
                    filter<bool>(ok, context.t('allResults'), {
                      true: context.t('succeeded'),
                      false: context.t('failed'),
                    }, (v) => ok = v),
                  ],
                ),
                const SizedBox(height: 12),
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
                                    context.t('nothingFound'),
                                    style: context.small,
                                  ),
                                )
                              : ListView.builder(
                                  itemExtent: 36,
                                  itemCount: rows.length,
                                  itemBuilder: (context, i) {
                                    final row = rows[i];
                                    final int id = row['requestId'];
                                    return InkWell(
                                      onTap: () =>
                                          setState(() => selected = id),
                                      child: Container(
                                        color: id == selected ? c.raised : null,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                        ),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 76,
                                              child: Text(
                                                result(row),
                                                overflow: TextOverflow.ellipsis,
                                                style: context.mono.copyWith(
                                                  color: color(row),
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Text(
                                                '${names[row['service']] ?? row['service']} · ${row['action']}',
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            Text(
                                              row['player'],
                                              style: context.small,
                                            ),
                                            SizedBox(
                                              width: 82,
                                              child: Text(
                                                duration(row),
                                                textAlign: TextAlign.right,
                                                style: context.mono,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 3,
                        child: Card(
                          child: detail == null
                              ? Center(
                                  child: Text(
                                    context.t('selectRequest'),
                                    style: context.small,
                                  ),
                                )
                              : ListView(
                                  padding: const EdgeInsets.all(16),
                                  children: [
                                    Text(
                                      context.t('details'),
                                      style: context.heading,
                                    ),
                                    const SizedBox(height: 10),
                                    for (final field in detail.entries)
                                      if (field.key != 'event' &&
                                          field.value != null)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                          ),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              SizedBox(
                                                width: 104,
                                                child: Text(
                                                  field.key,
                                                  style: context.small,
                                                ),
                                              ),
                                              Expanded(
                                                child: SelectableText(
                                                  '${field.value}',
                                                  style: context.mono.copyWith(
                                                    color: c.text,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
    );
  }
}
