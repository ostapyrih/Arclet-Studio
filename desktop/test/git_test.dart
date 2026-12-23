import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/workspace.dart';
import 'package:arclet_studio_ui/pages/github.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'studio_test.dart' show NoCore, fake;

class GitCore extends NoCore {
  Map<String, dynamic> state;
  final Map<String, dynamic> answers;
  GitCore(this.state, [this.answers = const {}]);
  @override
  Future<Map<String, dynamic>> call(String method, [Object? params]) async {
    sent.add((method, params));
    return switch (method) {
      'git.state' => state,
      'git.log' => {'commits': [], 'more': false},
      'git.branches' => {
        'local': ['main', 'side'],
        'remote': [],
      },
      _ => answers[method] ?? {},
    };
  }
}

Map<String, dynamic> repository(
  List<Map<String, dynamic>> files, {
  String? busy,
}) => {
  'installed': true,
  'repository': true,
  'branch': 'main',
  'upstream': null,
  'ahead': 0,
  'behind': 0,
  'commits': true,
  'files': files,
  'outside': 0,
  'busy': busy,
  'identity': {'name': 'A', 'email': 'a@example.com'},
  'remote': null,
};

void main() {
  Future<GitCore> show(WidgetTester tester, GitCore core, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game'}
      ..features = {'scenes': true}
      ..prefs.leftPanel = 'git'
      ..core = core;
    await tester.pumpWidget(StudioApp(studio));
    await studio.refreshGit();
    await tester.pumpAndSettle();
    expect(find.byType(Workspace), findsOneWidget);
    return core;
  }

  testWidgets('only chosen files are committed', (tester) async {
    final core = await show(
      tester,
      GitCore(
        repository([
          {'path': 'scenes/main.scene.json', 'status': 'changed'},
          {'path': 'a.cpp', 'status': 'added'},
        ]),
        {
          'git.compare': {
            'path': 'scenes/main.scene.json',
            'kind': 'text',
            'sizes': [1, 1],
            'rows': [
              ['+', null, 1, 'line'],
            ],
            'changes': [
              {
                'where': ['Hero', 'Position2D', 'x'],
                'change': 'changed',
                'before': '1',
                'after': '7',
              },
            ],
          },
        },
      ),
      const Size(1100, 760),
    );
    await tester.ensureVisible(find.textContaining('main.scene.json').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('main.scene.json').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Hero › Position2D › x'), findsOneWidget);
    await tester.tap(find.text('By lines'));
    await tester.pump();
    expect(find.text('line'), findsOneWidget);
    expect(find.byTooltip('History of this file'), findsOneWidget);
    await tester.tap(find.byType(Checkbox).last);
    await tester.enterText(
      find.widgetWithText(TextField, 'What changed'),
      'Hero moves',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Commit'));
    await tester.pumpAndSettle();
    final sent = core.sent.firstWhere((c) => c.$1 == 'git.commit').$2;
    expect(sent, {
      'message': 'Hero moves',
      'paths': ['scenes/main.scene.json'],
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a conflict needs an answer for every part', (tester) async {
    final core = await show(
      tester,
      GitCore(
        repository([
          {'path': 'main.scene.json', 'status': 'conflict'},
        ], busy: 'merge'),
        {
          'git.conflict': {
            'path': 'main.scene.json',
            'parts': [
              {
                'where': ['Hero', 'x'],
                'mine': '7',
                'theirs': '8',
                'both': false,
              },
            ],
          },
        },
      ),
      const Size(760, 560),
    );
    await tester.ensureVisible(find.textContaining('main.scene.json').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('main.scene.json').first);
    await tester.pumpAndSettle();
    // The low window showed no overflow; the rest needs the whole answer.
    tester.view.physicalSize = const Size(1100, 760);
    await tester.pumpAndSettle();
    final done = find.widgetWithText(FilledButton, 'Done');
    expect(tester.widget<FilledButton>(done).onPressed, isNull);
    await tester.tap(find.text('Theirs'));
    await tester.pump();
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(core.sent.firstWhere((c) => c.$1 == 'git.resolve').$2, {
      'path': 'main.scene.json',
      'picks': ['theirs'],
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a game without history offers one', (tester) async {
    final core = await show(
      tester,
      GitCore({'installed': true, 'repository': false}),
      const Size(760, 560),
    );
    await tester.ensureVisible(find.text('Start the history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start the history'));
    await tester.pumpAndSettle();
    expect(core.sent.map((c) => c.$1), contains('git.init'));
    await tester.pumpWidget(const SizedBox());
  });

  const hub = {
    'event': 'github',
    'login': 'Ada',
    'owners': ['Ada', 'Team'],
    'identity': {'name': 'Ada', 'email': '7+Ada@users.noreply.github.com'},
    'repositories': [
      {
        'name': 'Ada/old',
        'url': 'https://github.com/Ada/old.git',
        'private': true,
        'description': '',
      },
      {
        'name': 'Ada/other',
        'url': 'https://github.com/Ada/other.git',
        'private': false,
        'description': 'Words',
      },
    ],
  };

  testWidgets('a game goes to a new repository after the sign-in', (t) async {
    final core = await show(
      t,
      GitCore({'installed': true, 'repository': false}),
      const Size(1100, 760),
    );
    final studio = t.widget<Workspace>(find.byType(Workspace)).studio;
    await t.tap(find.text('Put it on GitHub'));
    await t.pump(const Duration(milliseconds: 400));
    expect(core.sent.last.$2, {'signIn': false});
    studio.event({'event': 'github', 'reason': 'x', 'code': 'github'});
    await t.pumpAndSettle();
    await t.tap(find.text('Sign in to GitHub'));
    expect(core.sent.last.$2, {'signIn': true});
    studio.event({...hub});
    await t.pumpAndSettle();
    await t.tap(find.text('Create and push'));
    await t.pump();
    await t.pump();
    final (method, params) = core.sent.firstWhere((s) => s.$1 == 'git.publish');
    expect(method, 'git.publish');
    expect(params, {'name': 'game', 'private': true, 'description': ''});
  });

  testWidgets('a lost sign-in brings the button back', (t) async {
    final core = await show(
      t,
      GitCore(
        {'installed': true, 'repository': false},
        {
          'git.publish': {'operation': 1},
        },
      ),
      const Size(1100, 760),
    );
    final studio = t.widget<Workspace>(find.byType(Workspace)).studio;
    await t.tap(find.text('Put it on GitHub'));
    await t.pump(const Duration(milliseconds: 400));
    studio.event({...hub});
    await t.pumpAndSettle();
    await t.tap(find.text('Create and push'));
    await t.pump();
    await t.pump();
    studio.event({
      'event': 'failed',
      'operation': 1,
      'reason': 'x',
      'code': 'github',
    });
    await t.pump(const Duration(milliseconds: 400));
    // The dialog opens again, looks at GitHub anew and offers the sign-in.
    expect(core.sent.last.$2, {'signIn': false});
    studio.event({'event': 'github', 'reason': 'x', 'code': 'github'});
    await t.pumpAndSettle();
    expect(find.text('Sign in to GitHub'), findsOneWidget);
  });

  testWidgets('a game is linked to a repository found by its words', (t) async {
    final core = await show(t, GitCore(repository([])), const Size(1100, 760));
    final studio = t.widget<Workspace>(find.byType(Workspace)).studio;
    await t.tap(find.text('Push'));
    await t.pump(const Duration(milliseconds: 400));
    studio.event({...hub});
    await t.pumpAndSettle();
    await t.tap(find.text('Existing'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField).at(find.byType(TextField).evaluate().length - 2),
      'words',
    );
    await t.pumpAndSettle();
    expect(find.text('Ada/old'), findsNothing);
    await t.tap(find.text('Ada/other'));
    await t.pumpAndSettle();
    await t.tap(find.text('Link'));
    await t.pump();
    await t.pump();
    expect(core.sent.firstWhere((s) => s.$1 == 'git.link').$2, {
      'url': 'https://github.com/Ada/other.git',
    });
  });

  test('only GitHub addresses have a page', () {
    for (final url in [
      'https://github.com/Ada/old.git',
      'git@github.com:Ada/old.git',
      'ssh://git@github.com/Ada/old',
    ]) {
      expect(webPage(url), 'https://github.com/Ada/old');
    }
    expect(webPage('https://github.com.evil.example/Ada/old'), null);
    expect(webPage('/srv/old.git'), null);
  });
}
