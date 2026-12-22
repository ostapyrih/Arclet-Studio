import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core.dart';
import '../strings.dart';
import '../studio.dart';
import '../theme.dart';

String _ms(num us) => '${(us / 1000).toStringAsFixed(us < 10000 ? 2 : 1)} ms';
String _bytes(num n) =>
    n < 1024 ? '${n.round()} B' : '${(n / 1024).toStringAsFixed(1)} KiB';
String _count(num n) => '${n.round()}';

/// What the server code of the game did in a run: every call and tick by time,
/// the totals of the chosen part, and the same totals of another run beside it.
class ServerProfile extends StatefulWidget {
  final Studio studio;
  final void Function(int requestId) onRequest;
  const ServerProfile(this.studio, {required this.onRequest, super.key});
  @override
  State<ServerProfile> createState() => _ServerProfileState();
}

class _ServerProfileState extends State<ServerProfile> {
  Studio get studio => widget.studio;
  Timer? timer;
  bool reading = false;
  int turn = 0;

  /// The chosen run; null follows the last one.
  int? run;
  int? other, instance;
  String? rpc;
  (int, int)? range;

  /// The whole run for the time line, and the chosen part of it.
  Json? whole, part, compared;
  Json? picked;

  @override
  void initState() {
    super.initState();
    read();
    timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_live) read();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Json? get _entry => run == null
      ? studio.profiles.lastOrNull
      : studio.profiles.where((r) => r['run'] == run).firstOrNull;

  bool get _live =>
      studio.operation != null ||
      whole != null && whole!['stopped'] != true ||
      _entry != null && _entry!['run'] != whole?['run'];

  Future<void> read({bool force = false}) async {
    if (reading && !force) return;
    reading = true;
    final mine = ++turn;
    try {
      await studio.readProfiles();
      final entry = _entry;
      Json? all, some, versus;
      if (entry != null) {
        final core = studio.core!;
        final filter = {
          if (instance != null) 'instance': instance,
          if (rpc != null) 'rpc': rpc,
          if (range != null) ...{'startMs': range!.$1, 'endMs': range!.$2},
        };
        all = await core.call('profile.read', {'run': entry['run']});
        some = filter.isEmpty
            ? all
            : await core.call('profile.read', {'run': entry['run'], ...filter});
        if (other != null &&
            other != entry['run'] &&
            studio.profiles.any((r) => r['run'] == other)) {
          versus = await core.call('profile.compare', {
            'before': other,
            'after': entry['run'],
            ...filter,
          });
        }
      }
      if (!mounted || mine != turn) return;
      setState(() {
        whole = all;
        part = some;
        compared = versus;
      });
    } catch (e) {
      if (mounted && mine == turn) studio.failure(e);
    } finally {
      if (mine == turn) reading = false;
    }
  }

  void choose(void Function() change) {
    setState(change);
    read(force: true);
  }

  Future<void> export() async {
    final place = await getSaveLocation(
      suggestedName: 'profile-${whole!['buildVersion']}-${whole!['run']}.json',
    );
    if (place == null) return;
    try {
      final data = await studio.core!.call('profile.export', {
        'run': whole!['run'],
      });
      await File(
        place.path,
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(data));
      studio.note(studio.t('exported', [place.path]), 'ready');
    } catch (e) {
      studio.failure(e);
    }
  }

  String _name(Json r) => [
    context.t('captureOf', [r['run']]),
    r['buildVersion'],
    if (r['stopped'] != true)
      context.t(r['paused'] == true ? 'capturePaused' : 'captureLive'),
  ].join(' · ');

  Widget _menu<T>(T? value, Map<T?, String> items, void Function(T?) set) =>
      DropdownButtonHideUnderline(
        child: DropdownButton<T?>(
          value: items.containsKey(value) ? value : items.keys.first,
          isDense: true,
          style: TextStyle(color: context.c.text, fontSize: 13),
          items: [
            for (final item in items.entries)
              DropdownMenuItem(value: item.key, child: Text(item.value)),
          ],
          onChanged: set,
        ),
      );

  Widget _bar() {
    final runs = studio.profiles.reversed.toList();
    final entry = _entry;
    final active = runs.where((r) => r['stopped'] != true).firstOrNull;
    final samples = List<Json>.from(whole?['samples'] ?? const []);
    final instances = {for (final s in samples) s['instance'] as int}.toList()
      ..sort();
    final names = (whole?['methods'] as Map? ?? const {}).keys.toList()..sort();
    return Wrap(
      spacing: 18,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (entry != null) ...[
          _menu<int>(
            entry['run'],
            {for (final r in runs) r['run'] as int: _name(r)},
            (v) {
              choose(() {
                run = v == runs.first['run'] ? null : v;
                range = null;
                instance = null;
                rpc = null;
                picked = null;
              });
            },
          ),
          _menu<int>(instance, {
            null: context.t('allInstances'),
            for (final i in instances) i: context.t('instance', [i]),
          }, (v) => choose(() => instance = v)),
          _menu<String>(rpc, {
            null: context.t('allMethods'),
            for (final n in names) n as String: n,
          }, (v) => choose(() => rpc = v)),
          if (runs.length > 1)
            _menu<int>(other, {
              null: context.t('compareWith'),
              for (final r in runs)
                if (r['run'] != entry['run'])
                  r['run'] as int: context.t('compareRun', [r['run']]),
            }, (v) => choose(() => other = v)),
        ],
        if (active != null) ...[
          IconButton(
            tooltip: context.t(
              active['paused'] == true ? 'recordResume' : 'recordPause',
            ),
            onPressed: () => studio
                .record(active['paused'] == true ? 'resume' : 'pause')
                .then((_) => read(force: true)),
            icon: Icon(
              active['paused'] == true
                  ? Icons.play_arrow_rounded
                  : Icons.pause_rounded,
              size: 20,
            ),
          ),
          if (!studio.local)
            IconButton(
              tooltip: context.t('recordStop'),
              onPressed: () =>
                  studio.record('stop').then((_) => read(force: true)),
              icon: const Icon(Icons.stop_rounded, size: 20),
            ),
        ] else if (!studio.local)
          OutlinedButton.icon(
            onPressed: studio.busy
                ? null
                : () => studio.record('start').then((_) => read(force: true)),
            icon: const Icon(Icons.fiber_manual_record, size: 14),
            label: Text(context.t('recordStart')),
          ),
        if (samples.isNotEmpty)
          Tooltip(
            message: context.t('exportAbout'),
            child: TextButton.icon(
              onPressed: export,
              icon: const Icon(Icons.download_rounded, size: 16),
              label: Text(context.t('exportProfile')),
            ),
          ),
        if (studio.local)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.t('recordRuns'), style: context.small),
              Transform.scale(
                scale: .75,
                child: Switch(
                  value: studio.prefs.record,
                  onChanged: (on) => setState(
                    () => studio.prefs.change(() => studio.prefs.record = on),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _cell(String text, {double? width, Color? color, bool right = true}) {
    final child = Text(
      text,
      textAlign: right ? TextAlign.right : TextAlign.left,
      overflow: TextOverflow.ellipsis,
      style: context.mono.copyWith(color: color ?? context.c.text),
    );
    return width == null
        ? Expanded(child: child)
        : SizedBox(width: width, child: child);
  }

  Widget _totals() {
    final Json now = part!['summary'];
    final Json? before = compared?['before'], delta = compared?['delta'];
    Widget line(
      String name,
      String key,
      String Function(num) text, [
      String? inner,
    ]) {
      num? of(Json? m) {
        final Object? value = m == null ? null : m[key];
        return (value is Map ? value[inner] : value) as num?;
      }

      final change = of(delta);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(context.t(name), style: context.small)),
            _cell(of(now) == null ? '—' : text(of(now)!), width: 82),
            if (compared != null) ...[
              _cell(
                of(before) == null ? '—' : text(of(before)!),
                width: 82,
                color: context.c.muted,
              ),
              _cell(
                change == null
                    ? '—'
                    : change == 0
                    ? '='
                    : '${change > 0 ? '+' : '−'}${text(change.abs())}',
                width: 88,
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (compared != null)
          Row(
            children: [
              const Spacer(),
              for (final (n, w) in [(_entry!['run'], 82.0), (other, 82.0)])
                SizedBox(
                  width: w,
                  child: Text(
                    context.t('captureOf', [n]),
                    textAlign: TextAlign.right,
                    style: context.small,
                  ),
                ),
              SizedBox(
                width: 88,
                child: Text(
                  '±',
                  textAlign: TextAlign.right,
                  style: context.small,
                ),
              ),
            ],
          ),
        line('callsTotal', 'calls', _count),
        line('callErrors', 'errors', _count),
        line('runP95', 'serverUs', _ms, 'p95'),
        line('runMax', 'serverUs', _ms, 'max'),
        line('queueP95', 'queueUs', _ms, 'p95'),
        line('clientP95', 'clientUs', _ms, 'p95'),
        line('tickMax', 'tickUs', _ms),
        line('ticksOver', 'overBudget', _count),
        line('peakMemory', 'peakBytes', _bytes),
        line('trafficIn', 'inBytes', _bytes),
        line('trafficOut', 'outBytes', _bytes),
      ],
    );
  }

  Widget _slow() {
    final calls = [
      for (final Json s in part!['samples'])
        if (s['action'] == 'rpc') s,
    ]..sort((a, b) => (b['serverUs'] ?? 0).compareTo(a['serverUs'] ?? 0));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in calls.take(12))
          InkWell(
            onTap: () => setState(() => picked = s),
            child: Container(
              color: _same(s, picked) ? context.c.raised : null,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  _cell(
                    s['method'],
                    right: false,
                    color: s['failed'] == true ? context.c.rose : null,
                  ),
                  Text(_seat(s), style: context.small),
                  _cell(
                    s['serverUs'] == null ? '—' : _ms(s['serverUs']),
                    width: 82,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  static bool _same(Json a, Json? b) =>
      b != null &&
      a['atMs'] == b['atMs'] &&
      a['action'] == b['action'] &&
      a['instance'] == b['instance'] &&
      a['requestId'] == b['requestId'];

  String _seat(Json s) => [
    context.t('instance', [s['instance']]),
    if (s['player'] != null) context.t('player', [s['player']]),
  ].join(' · ');

  Widget _call(Json s) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Wrap(
      spacing: 18,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${s['method'] ?? context.t('legendTicks')}',
          style: context.heading,
        ),
        Text(_seat(s), style: context.small),
        for (final (name, key) in const [
          ('runMax', 'serverUs'),
          ('queueP95', 'queueUs'),
          ('clientP95', 'clientUs'),
        ])
          if (s[key] != null)
            Text(
              '${context.t(name).split(',').first}: ${_ms(s[key])}',
              style: context.mono,
            ),
        if (s['failed'] == true)
          Text(
            context.t('legendFailed'),
            style: TextStyle(color: context.c.rose),
          ),
        if (studio.requests.containsKey(s['requestId']))
          TextButton(
            onPressed: () => widget.onRequest(s['requestId']),
            child: Text(context.t('openRequest')),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final samples = [
      for (final Json s in whole?['samples'] ?? const [])
        if ((instance == null || s['instance'] == instance) &&
            (rpc == null || s['method'] == rpc))
          s,
    ];
    final entry = _entry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _bar(),
        const SizedBox(height: 12),
        Expanded(
          child: whole == null || (whole!['samples'] as List).isEmpty
              ? Card(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        context.t(
                          entry != null && entry['stopped'] != true
                              ? 'profileWaiting'
                              : studio.local
                              ? 'profileNone'
                              : 'profileNoneOnline',
                        ),
                        textAlign: TextAlign.center,
                        style: context.small,
                      ),
                    ),
                  ),
                )
              : ListView(
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Text(
                                  context.t('serverTime'),
                                  style: context.heading,
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Text(
                                    context.t('serverTimeTip'),
                                    overflow: TextOverflow.ellipsis,
                                    style: context.small,
                                  ),
                                ),
                                if (range != null)
                                  TextButton(
                                    onPressed: () => choose(() => range = null),
                                    child: Text(context.t('wholeRun')),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TimeLine(
                              samples: samples,
                              range: range,
                              picked: picked,
                              onRange: (r) => choose(() => range = r),
                              onPick: (s) => setState(() => picked = s),
                            ),
                            if (whole!['lost'] > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  context.t('profileLost', [whole!['lost']]),
                                  style: context.small,
                                ),
                              ),
                            if (picked != null) _call(picked!),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: compared == null ? 4 : 6,
                              child: _totals(),
                            ),
                            const SizedBox(width: 28),
                            Expanded(
                              flex: 5,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    context.t('slowCalls'),
                                    style: context.heading,
                                  ),
                                  const SizedBox(height: 6),
                                  _slow(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Calls as dots and ticks as bars, by the time the server code took.
class TimeLine extends StatefulWidget {
  final List<Json> samples;
  final (int, int)? range;
  final Json? picked;
  final void Function((int, int)) onRange;
  final void Function(Json) onPick;
  const TimeLine({
    required this.samples,
    required this.onRange,
    required this.onPick,
    this.range,
    this.picked,
    super.key,
  });
  @override
  State<TimeLine> createState() => _TimeLineState();
}

const _left = 46.0, _bottom = 18.0, _height = 190.0;

class _TimeLineState extends State<TimeLine> {
  double? from, to;
  Json? near;

  List<Json> get timed => [
    for (final s in widget.samples)
      if ((s['action'] == 'rpc' || s['action'] == 'tick') &&
          s['serverUs'] != null)
        s,
  ];

  @override
  Widget build(BuildContext context) {
    final rows = timed;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final calls = dark ? const Color(0xff1fae8c) : const Color(0xff00886a);
    final ticks = dark ? const Color(0xff7b8ff0) : const Color(0xff4a63d0);
    final end = rows.fold(1000, (m, s) => max(m, s['atMs'] as int)) * 1.02;
    final top = rows.fold(5500, (m, s) => max(m, s['serverUs'] as int)) * 1.08;
    Widget key(Widget mark, String name) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(width: 6),
        Text(context.t(name), style: context.small),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth - _left, plot = _height - _bottom;
            Offset at(Json s) => Offset(
              _left + width * s['atMs'] / end,
              plot * (1 - s['serverUs'] / top),
            );
            int time(double x) =>
                (((x - _left) / width).clamp(0, 1) * end).round();
            Json? closest(Offset p) {
              Json? best;
              var distance = 20.0;
              for (final s in rows) {
                final spot = at(s);
                // A tick is a bar: anywhere along it counts.
                final d = s['action'] == 'tick' && p.dy > spot.dy
                    ? (p.dx - spot.dx).abs() + 4
                    : (p - spot).distance;
                if (d < distance) {
                  distance = d;
                  best = s;
                }
              }
              return best;
            }

            final spot = near == null ? null : at(near!);
            return SizedBox(
              height: _height,
              child: MouseRegion(
                onHover: (e) => setState(() => near = closest(e.localPosition)),
                onExit: (_) => setState(() => near = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: (e) {
                    final s = closest(e.localPosition);
                    if (s != null) widget.onPick(s);
                  },
                  onHorizontalDragStart: (e) =>
                      setState(() => from = to = e.localPosition.dx),
                  onHorizontalDragUpdate: (e) =>
                      setState(() => to = e.localPosition.dx),
                  onHorizontalDragEnd: (_) {
                    final a = time(min(from!, to!)), b = time(max(from!, to!));
                    setState(() => from = to = null);
                    if (b > a) widget.onRange((a, b));
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _TimePainter(
                            rows,
                            at,
                            end.toDouble(),
                            top.toDouble(),
                            context.c,
                            calls,
                            ticks,
                            near ?? widget.picked,
                            from != null
                                ? (min(from!, to!), max(from!, to!))
                                : widget.range == null
                                ? null
                                : (
                                    _left + width * widget.range!.$1 / end,
                                    _left + width * widget.range!.$2 / end,
                                  ),
                          ),
                        ),
                      ),
                      if (spot != null)
                        Positioned(
                          left: spot.dx < box.maxWidth - 200
                              ? spot.dx + 14
                              : null,
                          right: spot.dx < box.maxWidth - 200
                              ? null
                              : box.maxWidth - spot.dx + 14,
                          top: min(spot.dy, plot - 50),
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: context.c.raised,
                                border: Border.all(color: context.c.line),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _ms(near!['serverUs']),
                                    style: context.heading,
                                  ),
                                  Text(
                                    '${near!['method'] ?? context.t('legendTicks')} · '
                                    '${context.t('instance', [near!['instance']])} · '
                                    '${(near!['atMs'] / 1000).toStringAsFixed(2)} s',
                                    style: context.small,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 20,
          children: [
            key(Icon(Icons.circle, size: 9, color: calls), 'legendCalls'),
            key(Container(width: 3, height: 11, color: ticks), 'legendTicks'),
            key(
              Icon(Icons.close_rounded, size: 13, color: context.c.rose),
              'legendFailed',
            ),
            key(
              Container(width: 14, height: 1.5, color: context.c.muted),
              'tickBudget',
            ),
          ],
        ),
      ],
    );
  }
}

class _TimePainter extends CustomPainter {
  final List<Json> rows;
  final Offset Function(Json) at;
  final double end, top;
  final Palette palette;
  final Color calls, ticks;
  final Json? marked;
  final (double, double)? span;
  _TimePainter(
    this.rows,
    this.at,
    this.end,
    this.top,
    this.palette,
    this.calls,
    this.ticks,
    this.marked,
    this.span,
  );

  static double _step(double most, int parts) {
    final rough = most / parts;
    final unit = pow(10, (log(rough) / ln10).floor()).toDouble();
    return unit *
        [1, 2, 5, 10].firstWhere((n) => n * unit >= rough, orElse: () => 10);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - _left, plot = size.height - _bottom;
    void text(String s, double x, double y, {bool right = false}) {
      final p = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(color: palette.muted, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(canvas, Offset(right ? x - p.width : x - p.width / 2, y));
    }

    if (span case (final a, final b)) {
      canvas.drawRect(
        Rect.fromLTRB(a, 0, b, plot),
        Paint()..color = palette.muted.withValues(alpha: .16),
      );
    }
    final rise = _step(top, 4);
    for (var v = 0.0; v <= top; v += rise) {
      final y = plot * (1 - v / top);
      canvas.drawLine(
        Offset(_left, y),
        Offset(size.width, y),
        Paint()..color = palette.line,
      );
      text(
        '${(v / 1000).toStringAsFixed(rise < 1000 ? 1 : 0)} ms',
        _left - 8,
        y - 6,
        right: true,
      );
    }
    final pace = _step(end, 6);
    for (var v = 0.0; v <= end; v += pace) {
      text(
        '${(v / 1000).toStringAsFixed(pace < 1000 ? 1 : 0)} s',
        _left + width * v / end,
        plot + 5,
      );
    }
    final budget = plot * (1 - 5000 / top);
    for (var x = _left; x < size.width; x += 9) {
      canvas.drawLine(
        Offset(x, budget),
        Offset(min(x + 5, size.width), budget),
        Paint()..color = palette.muted,
      );
    }
    for (final s in rows.where((s) => s['action'] == 'tick')) {
      final p = at(s);
      canvas.drawLine(
        p,
        Offset(p.dx, plot),
        Paint()
          ..color = s['failed'] == true ? palette.rose : ticks
          ..strokeWidth = 1.5,
      );
    }
    for (final s in rows.where((s) => s['action'] == 'rpc')) {
      final p = at(s);
      if (s['failed'] == true) {
        final paint = Paint()
          ..color = palette.rose
          ..strokeWidth = 2;
        canvas.drawLine(p - const Offset(4, 4), p + const Offset(4, 4), paint);
        canvas.drawLine(
          p - const Offset(4, -4),
          p + const Offset(4, -4),
          paint,
        );
      } else {
        canvas.drawCircle(p, 5.5, Paint()..color = palette.panel);
        canvas.drawCircle(p, 4, Paint()..color = calls);
      }
    }
    if (marked != null && marked!['serverUs'] != null) {
      canvas.drawCircle(
        at(marked!),
        8,
        Paint()
          ..color = palette.text
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_TimePainter oldDelegate) => true;
}
