import 'dart:io';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/pages/settings.dart';
import 'package:arclet_studio_ui/strings.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:arclet_studio_ui/windows.dart';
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

/// A game that has not drawn anything yet.
class NoVideo implements Video {
  @override
  int get width => 128;
  @override
  int get height => 64;
  @override
  bool update({bool loud = false}) => false;
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ColorVideo extends NoVideo {
  @override
  int get width => 320;
  @override
  int get height => 240;
}

class NoCore implements Core {
  final sent = [];
  @override
  Future<Map<String, dynamic>> call(String method, [Object? params]) async {
    sent.add((method, params));
    return {};
  }

  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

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
    ).writeAsStringSync('{"bottom": 5, "leftWidth": 9999}');
    expect(Prefs(file).leftWidth, 600);
  });

  test('windows share preferences without undoing each other', () {
    final dir = Directory.systemTemp.createTempSync('prefs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/desktop.json');
    final manager = Prefs(file), editor = Prefs(file);
    manager.change(() => manager.theme = ThemeMode.dark);
    editor.remember('/a');
    editor.change(() => editor.bottom = false);
    manager.remember('/b');
    editor.reload();
    expect(editor.recent, ['/b', '/a']);
    expect(editor.theme, ThemeMode.dark);
    expect(Prefs(file).bottom, isFalse);
  });

  Studio window(Role role, {String? folder}) => Studio(
    Prefs(null)..language = 'en',
    Installation('/does-not-exist', false)..version = '0.1.0',
    folder: folder,
    role: role,
  );

  testWidgets('settings switch sections, language and theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final manager = fake();
    await tester.pumpWidget(StudioApp(manager));
    expect(find.text('New game'), findsOneWidget);
    expect(find.text('Run'), findsNothing);
    expect(find.text('Services'), findsNothing);
    // The manager holds the sections of this computer itself.
    // Without a game there is nothing to set in it.
    expect(find.text('Store page'), findsNothing);
    for (final page in ['SDK', 'Software updates', 'Look and language']) {
      await tester.tap(find.text(page).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('Українська'));
    await tester.pumpAndSettle();
    expect(find.text('Вигляд і мова'), findsWidgets);
    await tester.tap(find.text('Світла'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Світла'))).brightness,
      Brightness.light,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tabs, panels and the game beside the scene', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game', 'sdk': '0.2.11'}
      ..features = {'scenes': true}
      ..docs['a.cpp'] = const Doc('int a;', false)
      ..docs['b.cpp'] = const Doc('int b;', false);
    await tester.pumpWidget(StudioApp(studio));
    expect(studio.tabs, ['scene', 'game', 'a.cpp', 'b.cpp']);
    expect(studio.at, 'scene');
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await press(LogicalKeyboardKey.digit3);
    expect(studio.at, 'a.cpp');
    await press(LogicalKeyboardKey.keyW);
    expect(studio.tabs, ['scene', 'game', 'b.cpp']);
    expect(studio.at, 'b.cpp');
    await press(LogicalKeyboardKey.keyJ);
    expect(find.text('Console'), findsNothing);
    await press(LogicalKeyboardKey.keyJ);
    await tester.tap(find.text('Console'));
    await tester.pump();
    expect(studio.prefs.bottomPanel, 'console');

    // Beside the scene the game has the keys only after a click on it.
    studio
      ..core = NoCore()
      ..screens = [Screen(1, NoVideo())];
    studio.prefs.change(() => studio.prefs.beside = true);
    await tester.pump();
    expect(studio.tabs, ['scene', 'b.cpp']);
    expect(studio.playing, isFalse);
    await tester.tap(find.text('Game'));
    await tester.pump();
    expect(studio.playing, isTrue);
    await tester.tap(find.text('Scene'));
    await tester.pump();
    expect(studio.playing, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('keys of a running game do nothing else in the window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game', 'sdk': '0.2.11'};
    await tester.pumpWidget(StudioApp(studio));
    studio.show('game');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus;
    final core = NoCore();
    studio
      ..core = core
      ..screens = [Screen(1, NoVideo())];
    studio.note('running', 'running');
    await tester.pump();
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.keyZ,
      LogicalKeyboardKey.keyX,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, focused, reason: '$key');
      expect(studio.at, 'game');
    }
    expect(core.sent.where((c) => c.$1 == 'session.input').length, 8);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the mouse is a finger on a color simulator', (tester) async {
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game', 'sdk': '0.2.11'};
    await tester.pumpWidget(StudioApp(studio));
    studio.show('game');
    final core = NoCore();
    final screen = Screen(1, ColorVideo());
    studio
      ..core = core
      ..screens = [screen];
    studio.note('running', 'running');
    await tester.pump();
    List touches() => [
      for (final c in core.sent)
        if (c.$1 == 'session.input') c.$2['touch'],
    ];
    final panel = find.byWidgetPredicate(
      (w) => w is RawImage && w.fit == BoxFit.fill,
    );
    final finger = await tester.startGesture(tester.getCenter(panel));
    expect(screen.touch, (160, 120));
    await finger.moveTo(tester.getTopLeft(panel) - const Offset(9, 9));
    expect(screen.touch, (0, 0));
    await finger.up();
    expect(touches(), [
      [160, 120],
      [0, 0],
      null,
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('smallest window keeps every page usable', (tester) async {
    tester.view.physicalSize = const Size(760, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (role, folder, scenes) in [
      (Role.manager, null, false),
      (Role.devices, null, false),
      (Role.settings, '/game', false),
      (Role.editor, '/game', false),
      (Role.editor, '/game', true),
    ]) {
      final studio = window(role, folder: folder)
        ..project = folder == null
            ? null
            : {'path': '/game', 'id': 'game', 'sdk': '0.2.0'}
        ..features = {
          'pair': true,
          'scenes': scenes,
          'services': ['database'],
        }
        ..tools = {'compiler': false, 'compilerName': 'g++'}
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
        Future<void> look(String what) async {
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: '$language $role $what',
          );
        }

        await look('start');
        if (role == Role.settings || role == Role.manager) {
          for (final page in sections.keys) {
            studio.prefs.change(() => studio.prefs.page = page);
            await look(page);
          }
        }
        if (role == Role.editor) {
          for (final side in ['hierarchy', 'git']) {
            studio.prefs.change(() => studio.prefs.leftPanel = side);
            await look(side);
          }
          for (final low in ['project', 'console', 'services', 'profiler']) {
            studio.prefs.change(() => studio.prefs.bottomPanel = low);
            await look(low);
          }
          for (final beside in [true, false]) {
            studio.prefs.change(() => studio.prefs.beside = beside);
            studio.show('game');
            await look('game $beside');
          }
        }
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  Json version(
    String name, {
    bool installed = true,
    List<String> projects = const [],
  }) => {
    'version': name,
    'installed': installed,
    'published': true,
    'compatible': true,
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
        {...version('0.2.3'), 'compatible': false},
        version('0.2.2', installed: false),
        version('0.2.1'),
        version('0.2.0'),
      ];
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
    studio.prefs
      ..bottomPanel = 'services'
      ..bottomHeight = 420;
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
    expect(find.text('Request'), findsOneWidget);
    expect(find.text('Response'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('services show their data in Local and none in Development', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game'}
      ..features = {
        'services': ['database', 'storage'],
      }
      ..services = [
        for (final name in const ['database', 'storage', 'runtime'])
          {
            'service': name,
            'declared': name != 'runtime',
            'environments': ['Local', if (name != 'runtime') 'Development'],
          },
      ];
    studio.prefs
      ..bottomPanel = 'services'
      ..bottomHeight = 420;
    studio.event(request(1, 'storage', 200));
    await tester.pumpWidget(StudioApp(studio));
    await tester.tap(find.text('Cloud Database'));
    await tester.pump();
    expect(find.text('Cloud Files · get'), findsNothing);
    studio.contents = {
      'service': 'database',
      'file': 'studio/database.json',
      'collections': [
        {
          'name': 'bag',
          'scope': 'private',
          'count': 1,
          'allowed': ['read'],
          'items': [
            {
              'key': 'wallet',
              'player': 1,
              'schema': 1,
              'revision': 3,
              'bytes': 12,
              'document': '{"coins": 5}',
            },
          ],
        },
      ],
    };
    studio.prefs.change(() {});
    await tester.pumpAndSettle();
    expect(find.text('{"coins": 5}'), findsOneWidget);
    expect(find.textContaining('Players may: read'), findsOneWidget);
    expect(find.text('Reset data'), findsOneWidget);
    await tester.tap(find.text('Server Runtime'));
    await tester.pump();
    expect(find.text('The game does not use this service.'), findsOneWidget);
    await tester.tap(find.text('Cloud Database'));
    studio.environment = 'Development';
    studio.prefs.change(() {});
    await tester.pumpAndSettle();
    expect(find.text('Reset data'), findsNothing);
    expect(find.text('+ Player'), findsNothing);
    expect(find.text('The run uses'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('store page goes from sign-in to a review', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = window(Role.settings, folder: '/game')
      ..project = {'path': '/game', 'id': 'game', 'sdk': '0.2.4'};
    Future<void> open(String section) async {
      studio.prefs.change(() => studio.prefs.page = section);
      await tester.pump();
    }

    studio.listing = {
      'game': 'game',
      'version': '1.2.0',
      'author': '',
      'genres': ['puzzle', 'other'],
      'genre': null,
      'name': {'en': 'Garden', 'uk': 'Сад'},
      'description': {'en': '', 'uk': ''},
      'icon': null,
      'cover': null,
      'screenshots': <String>[],
      'missing': ['genre', 'icon'],
    };
    studio.prefs.page = 'store';
    await tester.pumpWidget(StudioApp(studio));
    expect(find.text('Sign in to Arclet ID'), findsOneWidget);
    expect(find.text('Garden'), findsOneWidget);
    expect(find.text('Before a review: a category, an icon'), findsOneWidget);
    expect(find.text('Upload version 1.2.0'), findsNothing);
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
    Map<String, dynamic> state(Map<String, dynamic> more) => {
      'event': 'release',
      'path': '/game',
      'game': 'game',
      'version': '1.2.0',
      'page': 'https://example.test/',
      'nick': 'Dev',
      'targets': <dynamic>[],
      ...more,
    };
    studio.event(state({'project': null}));
    await tester.pump();
    expect(studio.nick, 'Dev');
    expect(find.text('Create the project'), findsOneWidget);
    final project = {
      'title': 'Garden',
      'owned': true,
      'published': null,
      'reviews': <dynamic>[],
    };
    studio.sending = 'create';
    studio.event(state({'project': project, 'action': 'create', 'done': true}));
    await tester.pump();
    expect(studio.sending, isNull);
    expect(studio.lines.last.text, contains('Project created'));
    await open('versions');
    expect(find.text('Upload version 1.2.0'), findsOneWidget);
    bool enabled(String label) => tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(FilledButton),
          ),
        )
        .enabled;
    expect(enabled('Upload version 1.2.0'), isTrue);
    expect(enabled('Send to review'), isFalse);

    studio.event(
      state({
        'project': project,
        'targets': [
          {'target': 'esp32', 'status': 'building', 'waited': 75},
          {'target': 'esp32s3', 'status': 'queued'},
        ],
      }),
    );
    await tester.pump();
    expect(find.text('Building · 1:15'), findsOneWidget);
    expect(find.text('Queued · 0:00'), findsOneWidget);
    expect(find.textContaining('compiles the game'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));

    studio.event(
      state({
        'project': project,
        'changed': true,
        'targets': [
          {'target': 'esp32', 'status': 'built', 'bytes': 16136},
          {'target': 'esp32s3', 'status': 'failed', 'error': 'main.cpp:3: no'},
        ],
      }),
    );
    await tester.pump();
    expect(find.text('Built, 16136 bytes'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      studio.lines.map((l) => l.text),
      containsAllInOrder([
        contains('1.2.0 for esp32: ready, 16136 bytes'),
        contains('1.2.0 for esp32s3 failed'),
      ]),
    );
    expect(find.text('main.cpp:3: no'), findsOneWidget);
    expect(find.textContaining('Raise the version'), findsOneWidget);
    expect(find.text('Raise to 1.2.1'), findsOneWidget);
    expect(find.text('Build the failed ones again'), findsOneWidget);
    expect(enabled('Send to review'), isFalse);

    studio.event(
      state({
        'project': project,
        'targets': [
          {'target': 'esp32', 'status': 'built', 'bytes': 16136},
        ],
      }),
    );
    await tester.pump();
    expect(enabled('Send to review'), isTrue);
    studio.event(
      state({
        'project': project,
        'action': 'sync',
        'reason': 'conflict on text.name.en; compare',
      }),
    );
    await open('store');
    expect(find.textContaining('choose what stays'), findsOneWidget);
    studio.event(
      state({
        'project': project,
        'action': 'compare',
        'done': true,
        'differences': [
          {
            'field': 'text.name.en',
            'change': 'conflict',
            'local': 'Garden',
            'remote': 'Orchard',
          },
          {
            'field': 'manifest.genre',
            'change': 'take',
            'local': null,
            'remote': 'puzzle',
          },
        ],
      }),
    );
    await tester.pump();
    expect(find.text('Orchard'), findsOneWidget);
    expect(find.text('Will come from the server'), findsOneWidget);
    expect(enabled('Send the page'), isFalse);
    await tester.tap(find.text('Take the website\'s'));
    await tester.pump();
    expect(studio.sides, {'text.name.en': 'remote'});
    expect(enabled('Send the page'), isTrue);
    studio.event(
      state({
        'project': {
          ...project,
          'reviews': [
            {
              'kind': 'build',
              'status': 'changes',
              'version': '1.2.0',
              'comment': 'Add a cover',
            },
          ],
        },
      }),
    );
    await open('versions');
    expect(find.text('Add a cover'), findsOneWidget);
    expect(find.text('Changes requested'), findsOneWidget);
    studio.event({'event': 'release', 'path': '/game', 'signedOut': true});
    await tester.pump();
    expect(find.text('Sign in to Arclet ID'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings show the account and its projects', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake()..account = {'signedIn': true};
    studio.prefs.page = 'account';
    await tester.pumpWidget(StudioApp(studio));
    studio.event({
      'event': 'projects',
      'page': 'https://example.test/developer/',
      'nick': 'Dev',
      'projects': [
        {
          'game': 'garden',
          'title': 'Garden',
          'owned': true,
          'review_status': 'review',
        },
        {'game': 'other', 'title': 'Other', 'owned': false},
      ],
      'consoles': [
        {'number': 7, 'name': 'Mono', 'online': true, 'allowed': false},
      ],
    });
    await tester.pump();
    expect(find.text('Dev'), findsWidgets);
    expect(find.text('In review'), findsOneWidget);
    expect(find.text('Tester'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final devices = window(Role.devices)
      ..account = studio.account
      ..cloudConsoles = studio.cloudConsoles;
    await tester.pumpWidget(StudioApp(devices));
    await tester.pump();
    expect(find.text('Mono  #7'), findsOneWidget);
    expect(find.text('online  ·  Development access revoked'), findsOneWidget);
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
