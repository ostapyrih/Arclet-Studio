import 'dart:async';
import 'dart:io';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/pages/needs.dart';
import 'package:arclet_studio_ui/pages/services.dart';
import 'package:arclet_studio_ui/pages/store.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/reasons.dart';
import 'package:arclet_studio_ui/strings.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/theme.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Core that answers as each test needs and remembers what it was asked.
class _Core implements Core {
  final sent = <String>[];
  final answers = <String, dynamic Function(Json)>{};
  bool killed = false;
  @override
  Future<dynamic> call(String method, [Json params = const {}]) async {
    sent.add(method);
    return answers[method]?.call(params) ?? <String, dynamic>{};
  }

  @override
  void kill() => killed = true;
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A window whose next Core is given by the test.
class _Studio extends Studio {
  final _Core next;
  _Studio(this.next, {super.folder})
    : super(
        Prefs(null)..language = 'en',
        Installation('/does-not-exist', false)..version = '0.1.0',
      );
  @override
  Future<void> attach(String? python, [String token = '']) async => core = next;
}

void main() {
  test('a refused Store field stops the step on the server', () async {
    final core = _Core(), studio = _Studio(core)..core = core;
    addTearDown(studio.shutdown);
    var bad = true;
    core.answers['listing.write'] = (_) => bad
        ? throw StateError('name.en: longer than 48 bytes')
        : <String, dynamic>{};
    unawaited(
      studio.writeListing({
        'name': {'en': 'Too long'},
      }),
    );
    await studio.ask('submit');
    expect(core.sent, isNot(contains('release.submit')));
    expect(studio.sending, isNull);
    expect(studio.lastError, contains('longer than'));
    // Another field that is saved does not hide the first one.
    core.answers['listing.write'] = (p) =>
        (p['values'] as Json).containsKey('name')
        ? (bad ? throw StateError('name.en: longer') : <String, dynamic>{})
        : <String, dynamic>{};
    expect(await studio.writeListing({'author': 'Me'}), isTrue);
    await studio.ask('submit');
    expect(core.sent, isNot(contains('release.submit')));
    expect(
      studio.refused({
        'name': {'en': ''},
      }),
      'Too long',
    );
    bad = false;
    await studio.ask('submit');
    expect(core.sent.last, 'release.submit');
    expect(studio.unsaved, isEmpty);
  });

  testWidgets('the game settings go to Core one by one', (tester) async {
    final core = _Core(), studio = _Studio(core)..core = core;
    final sent = <Json>[];
    core.answers['settings.read'] = (_) => <String, dynamic>{
      'display': ['mono'],
      'features': {'audio': 'no', 'net': 'no'},
      'buttons': {'x': 'no'},
      'hosts': <String>[],
      'ram': 0,
      'ram_wanted': 0,
      'sessions': null,
      'server': null,
      'achievements': <Json>[],
    };
    core.answers['settings.write'] = (p) {
      sent.add(p['values']);
      return core.answers['settings.read']!({});
    };
    studio.project = {'id': 'game', 'sdk': '0.2.11'};
    await tester.pumpWidget(
      MaterialApp(
        theme: studioTheme(Brightness.light),
        home: Language(
          code: 'en',
          child: Material(
            child: SingleChildScrollView(child: GameNeeds(studio)),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Black and white')); // the last one stays
    await tester.tap(find.text('Color'));
    await tester.pump();
    await tester.ensureVisible(find.text('The game has online rooms'));
    await tester.tap(find.text('The game has online rooms'));
    await tester.pump();
    expect(sent.first, {
      'display': ['mono', 'color'],
    });
    expect((sent.last['sessions'] as Json)['relay'], isTrue);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  testWidgets('a refused text stays in its field', (tester) async {
    var saved = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: studioTheme(Brightness.light),
        home: Language(
          code: 'en',
          child: Material(
            child: Field(label: 'Name', text: 'Old', save: (_) async => saved),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'New');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Not saved'), findsOneWidget);
    saved = true;
    await tester.enterText(find.byType(TextField), 'Newer');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Not saved'), findsNothing);
  });

  testWidgets('closing the window saves the field being typed in', (
    tester,
  ) async {
    final core = _Core(), studio = _Studio(core)..core = core;
    final written = <dynamic>[];
    core.answers['listing.write'] = (p) {
      written.add(p['values']);
      return <String, dynamic>{};
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: studioTheme(Brightness.light),
        home: Language(
          code: 'en',
          child: Material(
            child: Field(
              label: 'Description',
              text: '',
              save: (text) => studio.writeListing({'description': text}),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'A hero walks');
    expect(written, isEmpty);
    final settled = studio.settle();
    await tester.pumpAndSettle();
    expect(await settled, isTrue);
    expect(written, [
      {'description': 'A hero walks'},
    ]);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  // Looks at the real disk, so it runs in real time.
  test('closing the window saves open code or asks about it', () async {
    final core = _Core(), studio = _Studio(core)..core = core;
    final written = <String>[];
    core.answers['file.write'] = (p) {
      written.add(p['text']);
      return <String, dynamic>{};
    };
    studio
      ..docs['a.cpp'] = const Doc('int a;', false)
      ..edited('a.cpp', 'int b;');
    expect(await studio.settle(), isTrue);
    expect(written, ['int b;']);
    expect(studio.drafts, isEmpty);
    // Changed on the disk meanwhile: the window stays until the author chooses.
    studio
      ..edited('a.cpp', 'int c;')
      ..clashes['a.cpp'] = 'int d;';
    core.answers['file.write'] = (_) => throw StateError('changed');
    expect(await studio.settle(), isFalse);
    expect(studio.drafts['a.cpp']?.text, 'int c;');
    await studio.shutdown();
  });

  testWidgets('matchmaking of Development is turned on from Services', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = _Core(), studio = _Studio(core)..core = core;
    final asked = <Json>[];
    core.answers['release.queue'] = (p) {
      asked.add(p);
      return <String, dynamic>{};
    };
    core.answers['services.read'] = (_) => <String, dynamic>{
      'services': [
        {
          'service': 'matchmaking',
          'declared': true,
          'environments': ['Local', 'Development'],
        },
      ],
    };
    studio
      ..project = {'path': '/game'}
      ..environment = 'Development'
      ..service = 'matchmaking';
    await tester.pumpWidget(
      MaterialApp(
        theme: studioTheme(Brightness.light),
        home: Language(
          code: 'en',
          child: Material(child: ServicesPanel(studio)),
        ),
      ),
    );
    await studio.readServices();
    await tester.pumpWidget(
      MaterialApp(
        theme: studioTheme(Brightness.light),
        home: Language(
          code: 'en',
          child: Material(child: ServicesPanel(studio, key: UniqueKey())),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Turn matchmaking on'));
    await tester.pump();
    expect(asked, [
      {'enabled': true},
    ]);
    expect(studio.sending, 'queue');
    studio.event({
      'event': 'release',
      'path': '/game',
      'game': 'game',
      'version': '0.1.0',
      'action': 'queue',
      'done': true,
      'queue': true,
    });
    expect(studio.sending, isNull);
    expect(studio.lines.last.text, contains('Players are matched'));
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  group('Development after Core stopped', () {
    late _Core core;
    late _Studio studio;
    var refuse = false, environment = 'Local';
    setUp(() {
      core = _Core();
      studio = _Studio(core, folder: '/game')..core = core;
      refuse = false;
      environment = 'Local';
      Json state([_]) => {
        'environment': environment,
        'players': environment == 'Local' ? [1] : <int>[],
        'player': null,
      };
      core.answers.addAll({
        'agent.listen': (_) => {'agents': <String>[], 'enabled': true},
        'sdk.catalog': (_) => <dynamic>[],
        'session.start': (_) => {'operation': 9},
        'project.open': (_) => {
          'path': '/game',
          'id': 'game',
          'features': <String, dynamic>{'services': <String>[]},
        },
        'core.state': state,
        'environment.set': (p) {
          if (refuse) throw StateError('no network');
          environment = p['name'];
          return state();
        },
      });
    });
    tearDown(() => studio.shutdown());

    test('comes back before the next run', () async {
      await studio.setEnvironment('Development');
      studio.event({'event': 'disconnected'});
      expect(studio.environment, 'Development');
      environment = 'Local';
      core.sent.clear();
      await studio.start();
      final set = core.sent.indexOf('environment.set');
      expect(set, greaterThan(core.sent.indexOf('project.open')));
      expect(studio.environment, 'Development');
      expect(core.sent, isNot(contains('project.build')));
    });

    test('blocks the run until it is back or replaced', () async {
      await studio.setEnvironment('Development');
      studio.event({'event': 'disconnected'});
      environment = 'Local';
      refuse = true;
      for (var i = 0; i < 2; i++) {
        core.sent.clear();
        await studio.start();
        expect(core.sent, isNot(contains('project.validate')));
        expect(core.sent, isNot(contains('session.start')));
      }
      expect(studio.lastError, contains('Development'));
      refuse = false;
      await studio.setEnvironment('Local');
      core.sent.clear();
      await studio.start();
      expect(core.sent, contains('session.start'), reason: studio.lastError);
    });
  });

  group('a file changed under unsaved text', () {
    late Directory dir;
    late File file;
    late _Core core;
    late _Studio studio;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('clash');
      file = File('${dir.path}/main.cpp')..writeAsStringSync('old\n');
      core = _Core();
      studio = _Studio(core)
        ..core = core
        ..project = {'path': dir.path};
      // As Core does: tests/test_files.py checks the real one.
      core.answers['file.write'] = (p) {
        final there = file.existsSync();
        if (p['create'] == true ? there : !there) throw StateError('refused');
        if (there && file.readAsStringSync() != p['was']) {
          throw StateError('refused');
        }
        file.writeAsStringSync(p['text']);
        return {};
      };
      await studio.openText('main.cpp');
      studio.edited('main.cpp', 'mine\n');
    });
    tearDown(() async {
      await studio.shutdown();
      dir.deleteSync(recursive: true);
    });

    test('by an agent: both stay until one is chosen', () async {
      file.writeAsStringSync('agent\n');
      await studio.save();
      expect(file.readAsStringSync(), 'agent\n');
      expect(studio.codeOf('main.cpp'), 'mine\n');
      expect(studio.clashes, {'main.cpp': 'agent\n'});
      // It changed once more before the choice: nothing unseen is replaced.
      file.writeAsStringSync('agent 2\n');
      await studio.keepMine('main.cpp');
      expect(file.readAsStringSync(), 'agent 2\n');
      expect(studio.clashes, {'main.cpp': 'agent 2\n'});
      await studio.keepMine('main.cpp');
      expect(file.readAsStringSync(), 'mine\n');
      expect(studio.clashes, isEmpty);
      expect(studio.drafts, isEmpty);
    });

    test('deleted: a save does not bring it back by itself', () async {
      file.deleteSync();
      await studio.save();
      expect(file.existsSync(), isFalse);
      expect(studio.codeOf('main.cpp'), 'mine\n');
      expect(studio.clashes, {'main.cpp': null});
      await studio.keepMine('main.cpp');
      expect(file.readAsStringSync(), 'mine\n');
      expect(studio.drafts, isEmpty);
    });

    test('discarding a deleted file closes its tab', () async {
      file.deleteSync();
      await studio.save();
      await studio.revert('main.cpp');
      expect(studio.docs, isEmpty);
      expect(studio.drafts, isEmpty);
    });
  });

  group('a long operation', () {
    late _Core core;
    late _Studio studio;
    int? running = 7;
    setUp(() {
      running = 7;
      core = _Core();
      studio = _Studio(core)..core = core;
      core.answers['sdk.install'] = (_) => {'operation': 7};
      core.answers['core.state'] = (_) => {'operation': running};
    });
    tearDown(() => studio.shutdown());

    test('is left alone while it runs, and is over when it is lost', () async {
      final done = studio.installSdk('0.2.9');
      await pumpEventQueue();
      expect(studio.waiting, isTrue);
      for (var i = 0; i < 100; i++) {
        await studio.checkJobs();
      }
      expect(studio.busy, isTrue);
      running = null;
      await studio.checkJobs();
      await done;
      expect(studio.busy, isFalse);
      expect(studio.waiting, isFalse);
      expect(studio.lastError, contains('without a result'));
    });

    test('can be stopped', () async {
      final done = studio.installSdk('0.2.9');
      await pumpEventQueue();
      core.answers['operation.cancel'] = (p) {
        studio.event({'event': 'cancelled', 'operation': p['operation']});
        return {};
      };
      await studio.cancelJob();
      await done;
      expect(studio.busy, isFalse);
    });

    test('of a Core that is stuck ends with a new Core', () async {
      final done = studio.installSdk('0.2.9');
      await pumpEventQueue();
      core.answers['core.state'] = (_) => throw TimeoutException('core.state');
      await studio.checkJobs();
      expect(studio.stuck, isFalse);
      await studio.checkJobs();
      expect(studio.stuck, isTrue);
      expect(core.killed, isFalse);
      await studio.cancelJob();
      expect(core.killed, isTrue);
      studio.event({'event': 'disconnected'});
      await done;
      expect(studio.busy, isFalse);
      expect(studio.stuck, isFalse);
    });
  });

  test('reasons of Core are told in Ukrainian', () {
    expect(
      explain('hero.png: used by Hero in Level 1', 'uk'),
      'hero.png: це ще потрібно: Hero у Level 1',
    );
    expect(explain('path: no such file', 'uk'), 'такого файлу немає');
    expect(explain('something new', 'uk'), 'something new');
    expect(explain('path: no such file', 'en'), 'path: no such file');
  });
}
