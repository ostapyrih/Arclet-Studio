import 'dart:ui' as ui;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';

import 'strings.dart';
import 'studio.dart';
import 'theme.dart';

class Stage extends StatelessWidget {
  final Studio studio;
  const Stage(this.studio, {super.key});

  Widget console(BuildContext context, int index) {
    final item = studio.screens[index];
    final many = studio.screens.length > 1;
    final active = many && index == studio.focused;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: GestureDetector(
            onTap: () => studio.focus(index),
            child: AspectRatio(
              aspectRatio: item.video.width / item.video.height,
              child: _Pointed(
                (at) => studio.watchAt(at),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: Colors.black,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .3),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                    border: Border.all(
                      color: active ? context.c.mint : context.c.line,
                      width: 2,
                    ),
                  ),
                  child: _Finger(
                    studio,
                    item,
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<ui.Image?>(
                        valueListenable: item.image,
                        builder: (_, frame, _) => RawImage(
                          image: frame,
                          fit: BoxFit.fill,
                          filterQuality: FilterQuality.none,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (many)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              context.t('player', [item.player]),
              style: context.small.copyWith(
                color: active ? context.c.mint : null,
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: SizedBox.expand(
          child: CustomPaint(
            painter: Dots(context.c.dots),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: studio.live
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < studio.screens.length; i++) ...[
                            if (i > 0) const SizedBox(width: 24),
                            Flexible(child: console(context, i)),
                          ],
                        ],
                      )
                    : SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (studio.remote) ...[
                              Icon(
                                Icons.usb_rounded,
                                size: 40,
                                color: context.c.mint,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                context.t('remoteHint'),
                                style: context.small,
                              ),
                              const SizedBox(height: 14),
                              OutlinedButton(
                                onPressed: studio.home,
                                child: Text(context.t('homeButton')),
                              ),
                            ] else if (studio.installing != null)
                              SizedBox(
                                width: 220,
                                child: LinearProgressIndicator(
                                  value:
                                      studio.progress > 0 && studio.progress < 1
                                      ? studio.progress
                                      : null,
                                ),
                              )
                            else if (studio.busy)
                              const CircularProgressIndicator(strokeWidth: 2)
                            else if (studio.project != null)
                              FilledButton.icon(
                                onPressed: studio.start,
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text(context.t('run')),
                              )
                            else
                              Text(context.t('openHint'), style: context.small),
                            const SizedBox(height: 14),
                            Text(
                              context.t(studio.status),
                              style: context.small,
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
      SizedBox(
        height: 36,
        child: Center(
          child: Text(
            context.t(studio.simulated ? 'controls' : 'controlsDevice'),
            style: context.mono,
          ),
        ),
      ),
    ],
  );
}

/// The mouse is a finger on the panel of a simulated color console.
class _Finger extends StatelessWidget {
  final Studio studio;
  final Screen screen;
  final Widget child;
  const _Finger(this.studio, this.screen, {required this.child});

  @override
  Widget build(BuildContext context) {
    final width = screen.video.width, height = screen.video.height;
    if (!studio.simulated || width < 200) return child;
    void at(PointerEvent e) {
      final size = context.size!;
      studio.touch(screen, (
        (e.localPosition.dx * width / size.width).floor().clamp(0, width - 1),
        (e.localPosition.dy * height / size.height).floor().clamp(
          0,
          height - 1,
        ),
      ));
    }

    return Listener(
      onPointerDown: (e) {
        if (e.buttons == kPrimaryButton) at(e);
      },
      onPointerMove: (e) {
        if (screen.touch != null) at(e);
      },
      onPointerUp: (_) => studio.touch(screen, null),
      onPointerCancel: (_) => studio.touch(screen, null),
      child: child,
    );
  }
}

/// Tells which part of its width and height was clicked.
class _Pointed extends StatelessWidget {
  final void Function(Offset at) press;
  final Widget child;
  const _Pointed(this.press, {required this.child});
  @override
  Widget build(BuildContext context) => Listener(
    onPointerUp: (e) {
      final size = context.size!;
      press(
        Offset(
          e.localPosition.dx / size.width,
          e.localPosition.dy / size.height,
        ),
      );
    },
    child: child,
  );
}

class Dots extends CustomPainter {
  final Color color;
  const Dots(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = color;
    for (double x = 10; x < size.width; x += 20) {
      for (double y = 10; y < size.height; y += 20) {
        canvas.drawCircle(Offset(x, y), .9, pen);
      }
    }
  }

  @override
  bool shouldRepaint(Dots oldDelegate) => oldDelegate.color != color;
}

/// The tasks of Arclet OS with a name a person knows; others keep their own.
const _tasks = {'network', 'wifi', 'tcpip', 'loop', 'game', 'display', 'audio'};

class Telemetry extends StatelessWidget {
  final Map<String, dynamic> performance;
  final List<int> intervals;
  final int seq, lost, fps, buttons;
  const Telemetry({
    super.key,
    this.performance = const {},
    this.intervals = const [],
    this.seq = 0,
    this.lost = 0,
    this.fps = 0,
    this.buttons = 0,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final mean = intervals.isEmpty
        ? 0.0
        : intervals.reduce((a, b) => a + b) / intervals.length;
    Widget row(String name, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(child: Text(name, style: context.small)),
          Text(value, style: context.mono.copyWith(color: c.text)),
        ],
      ),
    );
    final samples = List<Map<String, dynamic>>.from(
      performance['samples'] ?? const [],
    );
    final tasks = List<Map<String, dynamic>>.from(
      performance['tasks'] ?? const [],
    );
    final missing = performance['missing'] ?? const {};
    final last = samples.lastOrNull ?? const {};
    // A console on USB has no picture here, so its own numbers are all there is.
    final remote = samples.isNotEmpty && performance['source'] != 'host';
    final rate = remote ? (last['fps'] as num).round() : fps;
    final frame = remote ? (last['frameUs'] ?? 0) / 1000 : mean;
    final busy = last['busy'] as num?;
    String ms(num us) =>
        '${(us / 1000).toStringAsFixed(us < 10000 ? 2 : 1)} ms';
    String size(num bytes) =>
        bytes < 1024 ? '$bytes B' : '${(bytes / 1024).toStringAsFixed(1)} KiB';
    Widget value(
      String name,
      String key,
      String Function(num) text, {
      bool Function(num)? low,
    }) {
      final now = last[key] as num?;
      final reason = missing[key];
      final style = context.mono.copyWith(
        color: now == null
            ? c.muted
            : low?.call(now) == true
            ? c.rose
            : c.text,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(child: Text(context.t(name), style: context.small)),
            const SizedBox(width: 8),
            if (now == null && reason != null)
              Tooltip(
                message: context.t(switch (reason) {
                  'simulator' => 'missingSimulator',
                  'frames' => 'missingFrames',
                  _ => 'missingSystem',
                }),
                child: Text('—', style: style),
              )
            else
              Text(now == null ? '' : text(now), style: style),
          ],
        ),
      );
    }

    final parts = <List<Widget>>[
      [
        Text(context.t('frameRate'), style: context.small),
        const SizedBox(height: 5),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '$rate',
              style: TextStyle(
                fontSize: 37,
                color: c.mint,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text('  FPS', style: context.mono),
            const Spacer(),
            Text(
              '${frame.toStringAsFixed(1)} ms',
              style: context.mono.copyWith(color: c.text),
            ),
          ],
        ),
        if (samples.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            context.t(switch (performance['source']) {
              'host' => 'measuredHere',
              'qemu' => 'measuredEmulator',
              _ => 'measuredConsole',
            }),
            style: context.small,
          ),
          const Divider(height: 32),
          Row(
            children: [
              Expanded(
                child: Text(context.t('gameWork'), style: context.heading),
              ),
              if (busy != null)
                Text(
                  '${busy.toStringAsFixed(busy < 10 ? 1 : 0)}%',
                  style: context.mono.copyWith(
                    color: busy >= 90 ? c.rose : c.text,
                  ),
                ),
            ],
          ),
          if (busy != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              child: CustomPaint(
                size: Size.infinite,
                painter: Load([
                  for (final s in samples) (s['busy'] ?? 0) as num,
                ], c),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(context.t('lastMinute'), style: context.small),
                Text(context.t('now'), style: context.small),
              ],
            ),
          ],
          const SizedBox(height: 6),
          value('workFrame', 'workUs', ms),
          value('longestWork', 'longestUs', ms),
          value('drawTime', 'drawUs', ms),
          for (final core in (last['cores'] as Map? ?? const {}).entries)
            row(context.t('coreLoad', [core.key]), '${core.value}%'),
        ],
      ],
      if (samples.isNotEmpty)
        [
          Text(context.t('memory'), style: context.heading),
          const SizedBox(height: 6),
          value('heapNow', 'heapUsed', size),
          value('heapPeak', 'heapPeak', size),
          value('heapLimit', 'heapLimit', size),
          value('ramFree', 'ramFree', size),
          value('ramBlock', 'ramBlock', size),
          value('stackFree', 'stackFree', size, low: (n) => n < 512),
        ],
      if (tasks.isNotEmpty)
        [
          Text(context.t('consoleTasks'), style: context.heading),
          const SizedBox(height: 6),
          Text(context.t('consoleTasksAbout'), style: context.small),
          const SizedBox(height: 6),
          for (final task in tasks)
            row(
              _tasks.contains(task['name'])
                  ? context.t('task.${task['name']}')
                  : task['name'],
              [
                if (task['cpu'] != null) '${task['cpu']}%',
                if (task['heap'] != null) size(task['heap']),
              ].join('  ·  '),
            ),
        ],
      if (samples.isEmpty || intervals.isNotEmpty)
        [
          Text(context.t('frameInterval'), style: context.heading),
          const SizedBox(height: 16),
          SizedBox(
            height: 126,
            child: CustomPaint(painter: Plot(List.of(intervals), c)),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(context.t('hundredFrames'), style: context.small),
              Text(context.t('now'), style: context.small),
            ],
          ),
        ],
      [
        if (samples.isEmpty || intervals.isNotEmpty) ...[
          Text(context.t('frameDelivery'), style: context.heading),
          const SizedBox(height: 10),
          row(context.t('latestFrame'), '$seq'),
          row(context.t('skipped'), '$lost'),

          const SizedBox(height: 16),
        ],
        Text(context.t('input'), style: context.heading),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final pair in const {
              1: '↑',
              2: '↓',
              4: '←',
              8: '→',
              16: 'A',
              32: 'B',
            }.entries)
              Container(
                width: 31,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: buttons & pair.key == 0 ? c.base : c.mint,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  pair.value,
                  style: context.mono.copyWith(
                    fontSize: 15,
                    color: buttons & pair.key == 0 ? c.muted : c.panel,
                  ),
                ),
              ),
          ],
        ),
      ],
    ];
    Widget part(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return ColoredBox(
      color: c.panel,
      child: LayoutBuilder(
        builder: (_, box) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: box.maxWidth < 620
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, children) in parts.indexed) ...[
                      if (i > 0) const Divider(height: 32),
                      part(children),
                    ],
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, children) in parts.indexed) ...[
                      if (i > 0) const SizedBox(width: 28),
                      Expanded(child: part(children)),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

/// How busy the game was in each of the last sixty seconds.
class Load extends CustomPainter {
  final List<num> values;
  final Palette palette;
  Load(this.values, this.palette);
  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / 60;
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      Paint()..color = palette.line,
    );
    for (var i = 0; i < values.length; i++) {
      final h = size.height * (values[i] / 100).clamp(.02, 1);
      canvas.drawRect(
        Rect.fromLTWH(
          size.width - (values.length - i) * step,
          size.height - h,
          step - 1,
          h,
        ),
        Paint()..color = values[i] >= 90 ? palette.rose : palette.mint,
      );
    }
  }

  @override
  bool shouldRepaint(Load oldDelegate) => true;
}

class Plot extends CustomPainter {
  final List<int> values;
  final Palette palette;
  Plot(this.values, this.palette);
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - 40, h = size.height - 12;
    for (final ms in [0, 16, 32, 48]) {
      final y = 6 + h * (1 - ms / 48);
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()..color = palette.line,
      );
      (TextPainter(
        text: TextSpan(
          text: '$ms ms',
          style: TextStyle(color: palette.muted, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout()).paint(canvas, Offset(w + 7, y - 6));
    }
    if (values.isEmpty) return;
    final path = Path();
    final start = w * (100 - values.length) / 99;
    for (int i = 0; i < values.length; i++) {
      final x = start + w * i / 99,
          y = 6 + h * (1 - values[i].clamp(0, 48) / 48);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = palette.mint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(Plot oldDelegate) => true;
}

class LogView extends StatefulWidget {
  final List<Line> lines;
  final VoidCallback clear;
  final void Function(String file, int row)? open;
  const LogView(this.lines, this.clear, {super.key, this.open});
  @override
  State<LogView> createState() => _LogViewState();
}

class _LogViewState extends State<LogView> {
  bool _bad = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c, clear = widget.clear, open = widget.open;
    final bad = widget.lines.where((l) => l.bad).length;
    final lines = _bad
        ? [
            for (final l in widget.lines)
              if (l.bad) l,
          ]
        : widget.lines;
    return ColoredBox(
      color: c.panel,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              Text(
                context.t('logLines', [widget.lines.length]),
                style: context.small,
              ),
              const SizedBox(width: 12),
              FilterChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                selected: _bad,
                showCheckmark: false,
                onSelected: (on) => setState(() => _bad = on),
                label: Text(
                  context.t('logErrors', [bad]),
                  style: context.small.copyWith(color: bad > 0 ? c.rose : null),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: context.t('copyConsole'),
                icon: Icon(Icons.copy_rounded, size: 16, color: c.muted),
                onPressed: lines.isEmpty
                    ? null
                    : () => Clipboard.setData(
                        ClipboardData(text: lines.join('\n')),
                      ),
              ),
              IconButton(
                tooltip: context.t('fullConsole'),
                icon: Icon(Icons.open_in_full, size: 16, color: c.muted),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(context.t('console')),
                    content: SingleChildScrollView(
                      child: SelectableText(
                        lines.join('\n'),
                        style: context.mono,
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(context.t('close')),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                onPressed: clear,
                tooltip: context.t('clearConsole'),
                icon: Icon(Icons.delete_outline, size: 18, color: c.muted),
              ),
            ],
          ),
          const Divider(),
          Expanded(
            child: SelectionArea(
              child: ListView.builder(
                reverse: true,
                itemExtent: 21,
                // New lines push the others up; a selection stays on its own.
                findChildIndexCallback: (key) {
                  final at = lines.indexOf((key as ObjectKey).value as Line);
                  return at < 0 ? null : lines.length - 1 - at;
                },
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 4,
                ),
                itemCount: lines.length,
                itemBuilder: (_, i) {
                  final line = lines[lines.length - 1 - i];
                  final text = Text(
                    line.text.replaceAll('\n', ' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.mono.copyWith(
                      color: line.bad
                          ? c.rose
                          : i == 0
                          ? c.mint
                          : null,
                      decoration: line.file == null
                          ? null
                          : TextDecoration.underline,
                      decorationColor: c.rose,
                    ),
                  );
                  return KeyedSubtree(
                    key: ObjectKey(line),
                    child: _CopiedLine(
                      child: line.file == null || open == null
                          ? text
                          : InkWell(
                              onTap: () => open(line.file!, line.row),
                              child: text,
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps every line on its own when several are copied.
class _CopiedLine extends StatefulWidget {
  final Widget child;
  const _CopiedLine({required this.child});
  @override
  State<_CopiedLine> createState() => _CopiedLineState();
}

class _CopiedLineState extends State<_CopiedLine> {
  final _delegate = _LineDelegate();
  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

class _LineDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    return content == null
        ? null
        : SelectedContent(plainText: '${content.plainText}\n');
  }
}
