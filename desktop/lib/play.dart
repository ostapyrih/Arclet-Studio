import 'package:flutter/material.dart';

import 'core.dart';
import 'inspector.dart';
import 'strings.dart';
import 'studio.dart';
import 'theme.dart';

/// What runs and how, and the hands on its clock.
class PlayBar extends StatelessWidget {
  final Studio studio;
  const PlayBar(this.studio, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c, prefs = studio.prefs;
    Widget choice<T>(T value, Map<T, String> options, ValueChanged<T> set) =>
        Padding(
          padding: const EdgeInsets.only(right: 14),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              isDense: true,
              value: value,
              style: TextStyle(fontSize: 13, color: c.text),
              items: [
                for (final e in options.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: studio.busy
                  ? null
                  : (next) => prefs.change(() => set(next as T)),
            ),
          ),
        );
    Widget press(IconData icon, String tip, String action, bool on) =>
        IconButton(
          tooltip: context.t(tip),
          visualDensity: VisualDensity.compact,
          onPressed: on ? () => studio.control(action) : null,
          icon: Icon(icon, size: 19),
        );
    final live = studio.live && studio.simulated, paused = studio.paused;
    return Container(
      color: c.panel,
      height: 40,
      width: double.infinity,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (studio.features['scenes'] == true)
              choice(prefs.oneScene, {
                false: context.t('wholeGame'),
                true: context.t('thisScene', [
                  studio.editor.doc?['name'] ?? '',
                ]),
              }, (v) => prefs.oneScene = v),
            choice(prefs.gameLanguage, const {
              'en': 'English',
              'uk': 'Українська',
            }, (v) => prefs.gameLanguage = v),
            paused
                ? press(Icons.play_arrow_rounded, 'resume', 'resume', live)
                : press(Icons.pause_rounded, 'pause', 'pause', live),
            press(Icons.skip_next_rounded, 'stepFrame', 'step', live && paused),
            IconButton(
              tooltip: context.t(prefs.sound ? 'soundOn' : 'soundOff'),
              visualDensity: VisualDensity.compact,
              onPressed: () => prefs.change(() => prefs.sound = !prefs.sound),
              icon: Icon(
                prefs.sound
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                size: 19,
              ),
            ),
            const SizedBox(width: 8),
            if (paused) Text(context.t('paused'), style: context.small),
            if (studio.outdated)
              TextButton(
                onPressed: studio.restart,
                child: Text(context.t('restart')),
              ),
          ],
        ),
      ),
    );
  }
}

/// The values of the running scene, next to the telemetry.
class PlayPanel extends StatefulWidget {
  final Studio studio;
  final Widget telemetry;
  const PlayPanel(this.studio, {super.key, required this.telemetry});
  @override
  State<PlayPanel> createState() => _PlayPanelState();
}

class _PlayPanelState extends State<PlayPanel> {
  bool _values = true;
  int? _open;
  Studio get studio => widget.studio;

  /// The name of a running object as the scene calls it.
  String _name(String id) {
    final head = id.split('.').first;
    for (final doc in studio.editor.scenes) {
      for (final Json o in doc['objects']) {
        if (o['id'] == head) {
          return id == head
              ? o['name']
              : '${o['name']} / ${id.split('.').last}';
        }
      }
    }
    return id;
  }

  Widget _value(int slot, String field, Object? now) => Pair(
    field,
    now is bool
        ? Align(
            alignment: Alignment.centerLeft,
            child: Checkbox(
              value: now,
              onChanged: (next) => studio.change(slot, field, next!),
            ),
          )
        : now is int
        ? ValueField(
            value: '$now',
            number: true,
            commit: (text) => studio.change(slot, field, int.parse(text)),
          )
        : Text('$now', style: context.small),
  );

  Widget _object(Json o) {
    final c = context.c;
    final int slot = o['slot'];
    final open = _open == slot;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _open = open ? null : slot),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Icon(
                  open ? Icons.expand_more : Icons.chevron_right,
                  size: 16,
                  color: c.muted,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${_name(o['id'])}${o['copy'] == true ? ' +' : ''}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: o['visible'] == false ? c.muted : c.text,
                    ),
                  ),
                ),
                Text('${o['x']}, ${o['y']}', style: context.mono),
              ],
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: 20, bottom: 8),
            child: Column(
              children: [
                for (final field in ['x', 'y', 'state', 'visible'])
                  _value(slot, field, o[field]),
                if (o['clip'] case final String clip)
                  Pair(
                    context.t('c_Animation'),
                    Text('$clip · ${o['frame']}', style: context.small),
                  ),
                for (final e in ((o['values'] ?? const {}) as Map).entries)
                  _value(slot, e.key, e.value),
              ],
            ),
          ),
      ],
    );
  }

  Widget _changes() {
    final rows = studio.changes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.t('playChanges'), style: context.heading),
        const SizedBox(height: 4),
        Text(context.t('playChangesHint'), style: context.small),
        const SizedBox(height: 6),
        for (final (i, row) in rows.indexed)
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_name(row['object'])}.${row['field']}: '
                  '${row['before']} → ${row['value']}',
                  style: context.small.copyWith(color: context.c.text),
                ),
              ),
              TextButton(
                onPressed: () => studio.keep([i]),
                child: Text(context.t('keep')),
              ),
            ],
          ),
        if (rows.length > 1)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => studio.keep(null),
              child: Text(context.t('keepAll')),
            ),
          ),
        if (studio.lastError case final String error)
          Text(error, style: context.small.copyWith(color: context.c.rose)),
        const Divider(height: 25),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget tab(String label, bool values) => InkWell(
      onTap: () => setState(() => _values = values),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: _values == values ? c.mint : Colors.transparent,
            ),
          ),
        ),
        child: Text(context.t(label), style: const TextStyle(fontSize: 13)),
      ),
    );
    return ColoredBox(
      color: c.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [tab('playValues', true), tab('telemetry', false)]),
          const Divider(),
          Expanded(
            child: !_values
                ? widget.telemetry
                : ValueListenableBuilder(
                    valueListenable: studio.telemetry,
                    builder: (context, _, _) {
                      final objects = List<Json>.from(
                        studio.play?['objects'] ?? const [],
                      );
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
                        children: [
                          if (studio.changes.isNotEmpty) _changes(),
                          if (objects.isEmpty)
                            Text(
                              context.t(
                                studio.simulated ? 'playEmpty' : 'playConsole',
                              ),
                              style: context.small,
                            )
                          else
                            Text(
                              '${studio.play!['scene']}',
                              style: context.small,
                            ),
                          for (final e
                              in ((studio.play?['numbers'] ?? const {}) as Map)
                                  .entries)
                            _value(-1, e.key, e.value),
                          for (final o in objects) _object(o),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
