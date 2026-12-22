import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/pages/server_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('The time line picks a call and selects a part of the run', (
    tester,
  ) async {
    Json? picked;
    (int, int)? range;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 646,
            child: TimeLine(
              samples: const [
                {
                  'action': 'rpc',
                  'method': 'step',
                  'atMs': 5000,
                  'serverUs': 10000,
                  'instance': 1,
                },
                {
                  'action': 'tick',
                  'atMs': 10000,
                  'serverUs': 100,
                  'instance': 1,
                },
              ],
              onPick: (s) => picked = s,
              onRange: (r) => range = r,
            ),
          ),
        ),
      ),
    );
    // 600 pixels hold 10.2 seconds after 46 pixels of labels.
    await tester.tapAt(const Offset(46 + 600 * 5 / 10.2, 16));
    expect(picked?['method'], 'step');
    await tester.dragFrom(const Offset(146, 60), const Offset(300, 0));
    await tester.pump();
    expect(range, (1700, 6800));
  });
}
