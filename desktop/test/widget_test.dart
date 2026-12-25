import 'package:arclet_studio_ui/panels.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Telemetry reports samples', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: Telemetry(
              intervals: const [33, 34, 32],
              seq: 100,
              lost: 1,
              fps: 30,
              buttons: 16,
            ),
          ),
        ),
      ),
    );
    expect(find.text('33.0 ms'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
  });

  testWidgets('Telemetry of a console tells what it cannot measure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: Telemetry(
              performance: const {
                'source': 'usb',
                'missing': {'heapUsed': 'system'},
                'tasks': [
                  {'name': 'network', 'cpu': 31.8, 'heap': 42976},
                  {'name': 'emac_rx', 'cpu': 0.1},
                ],
                'samples': [
                  {
                    'second': 1,
                    'fps': 29.7,
                    'frameUs': 33600,
                    'busy': 95.0,
                    'workUs': 31900,
                    'ramFree': 51200,
                    'stackFree': 300,
                  },
                ],
              },
            ),
          ),
        ),
      ),
    );
    for (final text in ['30', '33.6 ms', '95%', '31.9 ms', '50.0 KiB']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('300 B'), findsOneWidget);
    expect(find.text('Services of the console'), findsOneWidget);
    expect(find.text('Arclet Network'), findsOneWidget);
    expect(find.text('31.8%  ·  42.0 KiB'), findsOneWidget);
    expect(find.text('emac_rx'), findsOneWidget);
    expect(find.byTooltip('Needs a newer Arclet OS'), findsOneWidget);
    expect(find.text('Frame interval'), findsNothing);
  });

  testWidgets('Compact console shows newest lines and full history', (
    tester,
  ) async {
    final lines = List.generate(10, (i) => Line('event $i'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(height: 110, child: LogView(lines, lines.clear)),
        ),
      ),
    );
    expect(find.textContaining('event 9'), findsOneWidget);
    expect(find.textContaining('event 0'), findsNothing);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      },
    );
    await tester.tap(find.byTooltip('Copy the console'));
    expect(copied, startsWith('event 0\nevent 1\n'));
    final from = tester.getTopLeft(find.textContaining('event 8'));
    final to = tester.getBottomRight(find.textContaining('event 9'));
    final drag = await tester.startGesture(
      from + const Offset(1, 4),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(to - const Offset(1, 4));
    await tester.pump();
    await drag.up();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied!.trim(), 'event 8\nevent 9');
    await tester.tap(find.byTooltip('Show full console'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear console'));
    expect(lines, isEmpty);
  });
}
