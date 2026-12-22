import 'dart:ui' as ui;
import 'package:flutter/material.dart';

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
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (studio.remote) ...[
                            Icon(
                              Icons.usb_rounded,
                              size: 40,
                              color: context.c.mint,
                            ),
                            const SizedBox(height: 14),
                            Text(context.t('remoteHint'), style: context.small),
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
                          Text(context.t(studio.status), style: context.small),
                        ],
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

class Telemetry extends StatelessWidget {
  final List<int> intervals;
  final int seq, lost, fps, buttons;
  final bool left;
  final VoidCallback onSwap;
  const Telemetry({
    super.key,
    this.intervals = const [],
    this.seq = 0,
    this.lost = 0,
    this.fps = 0,
    this.buttons = 0,
    required this.left,
    required this.onSwap,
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
    return ColoredBox(
      color: c.panel,
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                const SizedBox(width: 17),
                Icon(Icons.insights, size: 19, color: c.mint),
                const SizedBox(width: 10),
                Text(context.t('telemetry'), style: context.heading),
                const Spacer(),
                IconButton(
                  onPressed: onSwap,
                  tooltip: context.t(left ? 'dockRight' : 'dockLeft'),
                  icon: Icon(
                    left ? Icons.vertical_split : Icons.view_sidebar_outlined,
                    size: 19,
                    color: c.muted,
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(context.t('frameRate'), style: context.small),
                const SizedBox(height: 5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$fps',
                      style: TextStyle(
                        fontSize: 37,
                        color: c.mint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text('  FPS', style: context.mono),
                    const Spacer(),
                    Text(
                      '${mean.toStringAsFixed(1)} ms',
                      style: context.mono.copyWith(color: c.text),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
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
                const Divider(height: 36),
                Text(context.t('frameDelivery'), style: context.heading),
                const SizedBox(height: 10),
                row(context.t('latestFrame'), '$seq'),
                row(context.t('skipped'), '$lost'),
                const Divider(height: 36),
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
            ),
          ),
        ],
      ),
    );
  }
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

class LogView extends StatelessWidget {
  final List<Line> lines;
  final VoidCallback clear;
  final void Function(String file, int row)? open;
  const LogView(this.lines, this.clear, {super.key, this.open});
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ColoredBox(
      color: c.panel,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              Icon(Icons.terminal, size: 18, color: c.mint),
              const SizedBox(width: 10),
              Text(context.t('console'), style: context.heading),
              const SizedBox(width: 12),
              Text('${lines.length}', style: context.mono),
              const Spacer(),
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
            child: ListView.builder(
              reverse: true,
              itemExtent: 21,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
              itemCount: lines.length,
              itemBuilder: (_, i) {
                final line = lines[lines.length - 1 - i];
                final text = Text(
                  line.text.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.mono.copyWith(
                    color: line.file != null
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
                return line.file == null || open == null
                    ? text
                    : InkWell(
                        onTap: () => open!(line.file!, line.row),
                        child: text,
                      );
              },
            ),
          ),
        ],
      ),
    );
  }
}
