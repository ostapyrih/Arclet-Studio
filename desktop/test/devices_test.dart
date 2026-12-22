import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/pages/devices.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/strings.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const mono = {
  'id': 'aaaaaaaa',
  'name': 'Pocket',
  'hardware': 'breadboard-mono',
  'title': 'Breadboard Mono',
  'display': 'mono',
  'width': 128,
  'height': 64,
  'audio': false,
  'running': false,
  'system': '0.2.21',
};

Studio fake(String? folder) =>
    Studio(
        Prefs(null)..language = 'en',
        Installation('/does-not-exist', false)..version = '0.1.0',
        folder: folder,
      )
      ..devices = {
        'usb': true,
        'ports': [
          {
            'port': '/dev/ttyUSB0',
            'board': 'breadboard-mono',
            'name': 'Breadboard Mono',
          },
          {'port': 'COM7', 'board': null, 'name': null},
        ],
        'consoles': [mono],
        'hardware': [mono],
      }
      ..tools = {
        'packages': [
          {
            'name': 'emulator',
            'ready': true,
            'available': true,
            'download': 16000000,
            'disk': 80000000,
            'bytes': 76000000,
          },
          {
            'name': 'device',
            'ready': false,
            'available': true,
            'download': 175000000,
            'disk': 760000000,
            'bytes': 0,
          },
        ],
      };

void main() {
  test('a run goes to the chosen console while it exists', () {
    final studio = fake('/game');
    expect(studio.target, '');
    studio.aim('device:aaaaaaaa');
    expect(studio.target, 'device:aaaaaaaa');
    expect(studio.prefs.display, 'mono');
    studio.aim('usb:/dev/ttyUSB0');
    expect(studio.target, 'usb:/dev/ttyUSB0');
    studio.devices = {...studio.devices, 'ports': []};
    expect(studio.target, '', reason: 'the cable is out');
    studio.aim('color');
    expect(studio.prefs.target, '');
    expect(studio.hasTool('emulator'), isTrue);
    expect(studio.hasTool('device'), isFalse);
  });

  testWidgets('devices fit the smallest window and are chosen here', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(760, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final folder in [null, '/game']) {
      final studio = fake(folder)..prefs.page = 'devices';
      await tester.pumpWidget(StudioApp(studio, key: ValueKey(folder)));
      await tester.pumpAndSettle();
      final page = find.text('Devices');
      if (page.evaluate().isNotEmpty) await tester.tap(page.first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Pocket'), findsWidgets);
      expect(find.textContaining('Arclet OS 0.2.21'), findsOneWidget);
      if (folder == null) {
        expect(find.text('Run games here'), findsNothing);
      } else {
        // No Core connects here, so the window would stay busy.
        studio.loading = false;
        studio.notifyListeners();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Run games here').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Run games here').first);
        await tester.pumpAndSettle();
        expect(studio.target, 'device:aaaaaaaa');
        expect(find.text('Runs here'), findsOneWidget);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the games on a real console open in a dialog', (tester) async {
    final studio = fake('/game');
    await tester.pumpWidget(
      Language(
        code: 'en',
        child: MaterialApp(home: BoardDialog(studio, '/dev/ttyUSB0')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Install this game'), findsOneWidget);
    // What the person sees for the code Core sends.
    expect(studio.t('board.mode_off'), contains('five times'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });
}
