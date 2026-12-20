import 'dart:ui' as ui;
import 'package:flutter/material.dart';

const base = Color(0xff101318),
    panel = Color(0xff191e26),
    line = Color(0xff303641),
    muted = Color(0xff96a3b6),
    mint = Color(0xff59e1be),
    rose = Color(0xffff8890),
    blue = Color(0xff98aeff);
const small = TextStyle(color: muted, fontSize: 12),
    heading = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
const mono = TextStyle(
  fontFamily: 'DejaVu Sans Mono',
  color: muted,
  fontSize: 12,
);

class Logo extends StatelessWidget {
  const Logo({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      color: mint,
      borderRadius: BorderRadius.circular(8),
    ),
    child: const Icon(Icons.change_history_rounded, color: base, size: 23),
  );
}

class Tag extends StatelessWidget {
  final String label;
  final Color color;
  const Tag(this.label, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      color: color.withValues(alpha: .10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, color: color, size: 7),
        const SizedBox(width: 7),
        Text(
          label,
          style: small.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}

class DividerHandle extends StatelessWidget {
  final bool vertical;
  final ValueChanged<double> resize;
  const DividerHandle(this.resize, {super.key, this.vertical = true});
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: vertical
        ? SystemMouseCursors.resizeColumn
        : SystemMouseCursors.resizeRow,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: vertical ? (d) => resize(d.delta.dx) : null,
      onVerticalDragUpdate: vertical ? null : (d) => resize(d.delta.dy),
      child: Container(
        color: base,
        width: vertical ? 5 : null,
        height: vertical ? null : 5,
        child: Center(
          child: Container(
            width: vertical ? 2 : 34,
            height: vertical ? 34 : 2,
            color: line,
          ),
        ),
      ),
    ),
  );
}

class Stage extends StatelessWidget {
  final ValueNotifier<ui.Image?> image;
  final String mode, status;
  final VoidCallback? onOpen;
  const Stage({
    super.key,
    required this.image,
    required this.mode,
    required this.status,
    this.onOpen,
  });
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Container(
        height: 44,
        color: panel,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            const Icon(Icons.videogame_asset_outlined, size: 20, color: mint),
            const SizedBox(width: 10),
            const Text('Game view', style: heading),
            const Spacer(),
            Text(mode == 'mono' ? '128 × 64' : '320 × 240', style: mono),
            const SizedBox(width: 20),
            const Text('RGB565', style: mono),
          ],
        ),
      ),
      Expanded(
        child: CustomPaint(
          painter: Dots(),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ValueListenableBuilder(
                valueListenable: image,
                builder: (ctx, frame, _) {
                  if (frame == null) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (onOpen == null)
                          const CircularProgressIndicator(
                            strokeWidth: 2,
                            color: mint,
                          )
                        else
                          TextButton.icon(
                            onPressed: onOpen,
                            icon: const Icon(Icons.folder_open),
                            label: const Text('Open project'),
                          ),
                        const SizedBox(height: 14),
                        Text(status, style: small),
                      ],
                    );
                  }
                  return AspectRatio(
                    aspectRatio: frame.width / frame.height,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .46),
                            blurRadius: 28,
                            offset: const Offset(0, 8),
                          ),
                        ],
                        border: Border.all(color: line, width: 2),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: RepaintBoundary(
                          child: RawImage(
                            image: frame,
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.none,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
      const SizedBox(
        height: 38,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [Text('←  →   Move       Z   A       X   B', style: mono)],
        ),
      ),
    ],
  );
}

class Dots extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..color = const Color(0xff252c36);
    for (double x = 10; x < size.width; x += 20) {
      for (double y = 10; y < size.height; y += 20) {
        canvas.drawCircle(Offset(x, y), .9, pen);
      }
    }
  }

  @override
  bool shouldRepaint(Dots oldDelegate) => false;
}

class Inspector extends StatelessWidget {
  final List<int> intervals;
  final int seq, lost, fps, buttons;
  final bool left;
  final VoidCallback onSwap;
  const Inspector({
    super.key,
    required this.intervals,
    required this.seq,
    required this.lost,
    required this.fps,
    required this.buttons,
    required this.left,
    required this.onSwap,
  });
  Widget row(String name, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Text(name, style: small),
        const Spacer(),
        Text(value, style: mono.copyWith(color: Colors.white)),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final mean = intervals.isEmpty
        ? 0.0
        : intervals.reduce((a, b) => a + b) / intervals.length;
    return ColoredBox(
      color: panel,
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                const SizedBox(width: 17),
                const Icon(Icons.insights, size: 19, color: mint),
                const SizedBox(width: 10),
                const Text('Telemetry', style: heading),
                const Spacer(),
                IconButton(
                  onPressed: onSwap,
                  tooltip: left ? 'Dock right' : 'Dock left',
                  icon: Icon(
                    left ? Icons.vertical_split : Icons.view_sidebar_outlined,
                    size: 19,
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: line),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text('Frame rate', style: small),
                const SizedBox(height: 5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$fps',
                      style: const TextStyle(
                        fontSize: 37,
                        color: mint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Text('  FPS', style: mono),
                    const Spacer(),
                    Text(
                      '${mean.toStringAsFixed(1)} ms',
                      style: mono.copyWith(color: Colors.white),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('Frame interval', style: heading),
                const SizedBox(height: 16),
                SizedBox(
                  height: 126,
                  child: CustomPaint(painter: Plot(List.of(intervals))),
                ),
                const SizedBox(height: 10),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('100 frames', style: small),
                    Text('Now', style: small),
                  ],
                ),
                const Divider(height: 36, color: line),
                const Text('Frame delivery', style: heading),
                const SizedBox(height: 10),
                row('Latest frame', '$seq'),
                row('Skipped by viewer', '$lost'),
                row('Buffer', 'Double'),
                const Divider(height: 36, color: line),
                const Text('Input', style: heading),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final pair in {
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
                          color: buttons & pair.key == 0 ? base : mint,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          pair.value,
                          style: mono.copyWith(
                            fontSize: 15,
                            color: buttons & pair.key == 0 ? muted : base,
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
  Plot(this.values);
  @override
  void paint(Canvas c, Size s) {
    final w = s.width - 40, h = s.height - 12;
    for (final ms in [0, 16, 32, 48]) {
      final y = 6 + h * (1 - ms / 48);
      c.drawLine(Offset(0, y), Offset(w, y), Paint()..color = line);
      (TextPainter(
        text: TextSpan(text: '$ms ms', style: small.copyWith(fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout()).paint(c, Offset(w + 7, y - 6));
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
    c.drawPath(
      path,
      Paint()
        ..color = mint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
    path
      ..lineTo(w, h + 6)
      ..lineTo(start, h + 6)
      ..close();
    c.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x5559e1be), Color(0x0059e1be)],
        ).createShader(Offset.zero & s),
    );
  }

  @override
  bool shouldRepaint(Plot oldDelegate) => true;
}

class LogView extends StatelessWidget {
  final List<String> lines;
  final VoidCallback clear;
  const LogView(this.lines, this.clear, {super.key});
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: panel,
    child: Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 16),
            const Icon(Icons.terminal, size: 18, color: mint),
            const SizedBox(width: 10),
            const Text('Console', style: heading),
            const SizedBox(width: 12),
            Text('${lines.length}', style: mono),
            const Spacer(),
            IconButton(
              tooltip: 'Show full console',
              icon: const Icon(Icons.open_in_full, size: 16, color: muted),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Console'),
                  content: SingleChildScrollView(
                    child: SelectableText(lines.join('\n'), style: mono),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              onPressed: clear,
              tooltip: 'Clear console',
              icon: const Icon(Icons.delete_outline, size: 18, color: muted),
            ),
          ],
        ),
        const Divider(height: 1, color: line),
        Expanded(
          child: LayoutBuilder(
            builder: (ctx, bounds) {
              final count = ((bounds.maxHeight - 8) / 21).floor().clamp(
                0,
                lines.length,
              );
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int i = lines.length - count; i < lines.length; i++)
                      SizedBox(
                        height: 21,
                        child: Text(
                          lines[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mono.copyWith(
                            color: i == lines.length - 1 ? mint : muted,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}
