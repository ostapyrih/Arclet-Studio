import 'dart:io';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/strings.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Studio fake({String? folder}) => Studio(
  Prefs(null)..language = 'en',
  Installation('/does-not-exist', false)..version = '0.1.0',
  folder: folder,
);

Map<String, dynamic> request(int id, String service, int code) => {
  'event': 'inspector',
  'requestId': id,
  'player': 'Player 1',
  'service': service,
  'action': 'get',
  'phase': 'finished',
  'code': code,
  'ok': code == 200,
  'durationUs': 1500,
};

void main() {
  test('every string has both languages and the same arguments', () {
    final slot = RegExp(r'\{\d\}');
    for (final entry in strings.entries) {
      final (en, uk) = entry.value;
      expect(en.trim(), isNotEmpty, reason: entry.key);
      expect(uk.trim(), isNotEmpty, reason: entry.key);
      expect(
        slot.allMatches(uk).map((m) => m[0]).toSet(),
        slot.allMatches(en).map((m) => m[0]).toSet(),
        reason: entry.key,
      );
    }
  });

  test('preferences survive a restart and a damaged file', () {
    final dir = Directory.systemTemp.createTempSync('prefs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/studio/desktop.json');
    Prefs(file)
      ..remember('/a')
      ..remember('/b')
      ..remember('/a')
      ..change(() {})
      ..theme = ThemeMode.light
      ..language = 'uk'
      ..save();
    final again = Prefs(file);
    expect(again.recent, ['/a', '/b']);
    expect(again.theme, ThemeMode.light);
    expect(again.code, 'uk');
    file.writeAsStringSync('{"recent": 5, "page');
    expect(Prefs(file).recent, isEmpty);
    File(
      '${file.parent.path}/editor.json',
    ).writeAsStringSync('{"console": 5, "panelWidth": 9999}');
    expect(Prefs(file).panelWidth, 480);
  });

  test('windows share preferences without undoing each other', () {
    final dir = Directory.systemTemp.createTempSync('prefs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/desktop.json');
    final manager = Prefs(file), editor = Prefs(file);
    manager.change(() => manager.theme = ThemeMode.dark);
    editor.remember('/a');
    editor.change(() => editor.console = false);
    manager.remember('/b');
    editor.reload();
    expect(editor.recent, ['/b', '/a']);
    expect(editor.theme, ThemeMode.dark);
    expect(Prefs(file).console, isFalse);
  });

  testWidgets('manager switches pages, language and theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake();
    await tester.pumpWidget(StudioApp(studio));
    expect(find.text('New game'), findsOneWidget);
    expect(find.text('Run'), findsNothing);
    expect(find.text('Services'), findsNothing);
    for (final page in ['SDK', 'Settings']) {
      await tester.tap(find.text(page).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('Українська'));
    await tester.pumpAndSettle();
    expect(find.text('Налаштування'), findsWidgets);
    await tester.tap(find.text('Світла'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Світла'))).brightness,
      Brightness.light,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(studio.prefs.page, 'sdk');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('smallest window keeps every page usable', (tester) async {
    tester.view.physicalSize = const Size(760, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final folder in [null, '/game']) {
      final studio = fake(folder: folder)
        ..project = folder == null
            ? null
            : {'path': '/game', 'id': 'game', 'sdk': '0.2.0'}
        ..features = {
          'pair': true,
          'services': ['database'],
        }
        ..tools = {
          'compiler': false,
          'compilerName': 'g++',
          'runtime': {'node': false},
        }
        ..catalog = [
          {
            'version': '0.2.0',
            'installed': true,
            'published': true,
            'compatible': true,
          },
        ];
      studio.event(request(1, 'database', 200));
      for (final language in ['en', 'uk']) {
        studio.prefs.language = language;
        await tester.pumpWidget(StudioApp(studio));
        for (final page in (folder == null ? managerPages : editorPages).keys) {
          studio.prefs.change(() => studio.prefs.page = page);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$language $page');
        }
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  Json version(
    String name, {
    bool installed = true,
    bool scenes = true,
    List<String> projects = const [],
  }) => {
    'version': name,
    'installed': installed,
    'published': true,
    'compatible': true,
    'scenes': scenes,
    'bytes': installed ? 3 << 20 : 0,
    'projects': projects,
  };

  testWidgets('removing an SDK names the games that need it', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake()
      ..catalog = [
        version('0.2.2'),
        version('0.2.1', projects: ['/games/jumper']),
        version('0.2.0', installed: false),
      ];
    studio.prefs.page = 'sdk';
    await tester.pumpWidget(StudioApp(studio));
    expect(find.text('Installed  ·  3.0 MB  ·  jumper'), findsOneWidget);
    expect(find.byTooltip('Remove SDK 0.2.0'), findsNothing);
    await tester.tap(find.byTooltip('Remove SDK 0.2.1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('need it again: jumper'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove SDK 0.2.2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('need it again'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  test('offers only a newer SDK that this game can use', () {
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game', 'sdk': '0.2.1'}
      ..catalog = [
        version('0.2.3', scenes: false),
        version('0.2.2', installed: false),
        version('0.2.1'),
        version('0.2.0'),
      ];
    expect(studio.newerSdk?['version'], '0.2.3');
    studio.features = {'scenes': true};
    expect(studio.newerSdk?['version'], '0.2.2');
    studio.project = {...studio.project!, 'sdk': '0.2.3'};
    expect(studio.newerSdk, isNull);
    studio.project = {...studio.project!, 'sdk': '9.0.0'};
    expect(studio.newerSdk, isNull);
  });

  testWidgets('inspector filters by result and shows details', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game'};
    studio.prefs.page = 'services';
    studio
      ..event(request(1, 'database', 200))
      ..event(request(2, 'storage', 404));
    await tester.pumpWidget(StudioApp(studio));
    expect(find.text('Cloud Database · get'), findsOneWidget);
    await tester.tap(find.text('All results'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Failed').last);
    await tester.pumpAndSettle();
    expect(find.text('Cloud Database · get'), findsNothing);
    await tester.tap(find.text('Cloud Files · get'));
    await tester.pumpAndSettle();
    expect(find.text('requestId'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('project page shows sign-in and every build', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game', 'sdk': '0.2.1'};
    studio.prefs.page = 'project';
    await tester.pumpWidget(StudioApp(studio));
    expect(find.text('Sign in to Arclet ID'), findsOneWidget);
    studio.event({
      'event': 'account',
      'signedIn': false,
      'waiting': true,
      'url': 'https://example.test/cli/',
      'code': '12AB34CD',
    });
    await tester.pump();
    expect(find.text('12AB34CD'), findsOneWidget);
    studio.event({'event': 'account', 'signedIn': false, 'reason': 'expired'});
    await tester.pump();
    expect(find.text('expired'), findsOneWidget);
    studio.account = {'signedIn': true};
    studio.event({'event': 'release', 'path': '/other', 'targets': []});
    expect(studio.release, isNull);
    studio.event({
      'event': 'release',
      'path': '/game',
      'version': '1.2.0',
      'changed': true,
      'targets': [
        {'target': 'esp32', 'status': 'built', 'bytes': 16136},
        {'target': 'esp32s3', 'status': 'failed', 'error': 'main.cpp:3: no'},
      ],
    });
    await tester.pump();
    expect(find.text('Built, 16136 bytes'), findsOneWidget);
    expect(find.text('main.cpp:3: no'), findsOneWidget);
    expect(find.textContaining('Raise the version'), findsOneWidget);
    studio.event({'event': 'release', 'path': '/game', 'signedOut': true});
    await tester.pump();
    expect(find.text('Sign in to Arclet ID'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('losing Core ends the session and keeps the project', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game'}
      ..operation = 4;
    studio.event({'event': 'finished', 'operation': 3});
    expect(studio.operation, 4);
    studio.event({'event': 'disconnected'});
    expect(studio.operation, isNull);
    expect(studio.status, 'offline');
    expect(studio.path, '/game');
    expect(studio.busy, isFalse);
    await studio.shutdown();
  });
}
