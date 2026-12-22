import 'package:arclet_studio_ui/panels.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Telemetry reports samples and offers docking', (tester) async {
    bool swapped = false;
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
              left: false,
              onSwap: () => swapped = true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('33.0 ms'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    await tester.tap(find.byTooltip('Dock left'));
    expect(swapped, isTrue);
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
              left: false,
              onSwap: () {},
            ),
          ),
        ),
      ),
    );
    for (final text in ['30', '33.6 ms', '95%', '31.9 ms', '50.0 KiB']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('300 B'), findsOneWidget);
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
    expect(find.text('event 9'), findsOneWidget);
    expect(find.text('event 0'), findsNothing);
    await tester.tap(find.byTooltip('Show full console'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear console'));
    expect(lines, isEmpty);
  });
}
