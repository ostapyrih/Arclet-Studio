import 'dart:convert';
import 'dart:io';
import 'package:arclet_studio_ui/canvas.dart';
import 'package:arclet_studio_ui/code.dart';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/editor.dart';
import 'package:arclet_studio_ui/inspector.dart';
import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/workspace.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/sheet.dart';
import 'package:arclet_studio_ui/space.dart';
import 'space_test.dart' show square;
import 'package:arclet_studio_ui/space_view.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Json spot(String id, int x, int y) => {
  'id': id,
  'type': 'Position2D',
  'x': x,
  'y': y,
};

/// Records the edits instead of asking Core for them.
class _Editor extends SceneEditor {
  final asked = <Json>[];
  _Editor(super.studio) {
    catalog = jsonDecode(File('test/catalog.json').readAsStringSync());
    files = {
      'studio.json': {
        'start': 'main',
        'assets': <String, dynamic>{},
        'runtime': {
          'scripts': {
            'scripts/hero.cpp': {
              'type': 'Hero',
              'fields': {'speed': 'int', 'fast': 'bool'},
            },
          },
        },
      },
      'scenes/main.scene.json': {
        'id': 'main',
        'name': 'Main',
        'objects': [
          {
            'id': 'hero',
            'name': 'Hero',
            'components': [
              spot('hero_at', 40, 40),
              {
                'id': 'hero_run',
                'type': 'Script',
                'source': 'scripts/hero.cpp',
                'values': {'speed': 2, 'fast': false},
              },
            ],
          },
          {
            'id': 'hat',
            'name': 'Hat',
            'parent': 'hero',
            'components': [spot('hat_at', 0, -20)],
          },
        ],
      },
    };
    id = 'main';
    layout = {
      'objects': [
        {'id': 'hero', 'x': 40, 'y': 40, 'visible': true, 'sprites': []},
        {'id': 'hat', 'x': 40, 'y': 20, 'visible': true, 'sprites': []},
      ],
    };
  }
  @override
  Future<bool> load() async => true;
  @override
  Future<bool> apply(changes, {then, follow = false}) async {
    asked.addAll(changes);
    return true;
  }

  @override
  Future<bool> settle(places) async {
    asked.add({for (final e in places.entries) e.key: e.value.list});
    return true;
  }

  @override
  Future<bool> resize(by) async {
    asked.add({'resize': by});
    return true;
  }

  @override
  Future<bool> nudge(id, dx, dy) async {
    asked.add({'nudge': id, 'by': (dx, dy)});
    return true;
  }
}

class _Studio extends Studio {
  _Studio()
    : super(
        Prefs(null)..language = 'en',
        Installation('/does-not-exist', false)..version = '0.1.0',
        folder: '/game',
      ) {
    project = {'path': '/game', 'id': 'game', 'sdk': '0.2.2'};
    features = {'scenes': true};
    editor = _Editor(this);
  }
}

void main() {
  testWidgets(
    'the smallest window shows the scene, and a game of code has no such page',
    (tester) async {
      tester.view.physicalSize = const Size(760, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final studio = _Studio();
      await tester.pumpWidget(StudioApp(studio));
      await tester.pump();
      expect(find.byType(SceneCanvas), findsOneWidget);
      expect(tester.takeException(), isNull);
      studio.features = {'scenes': false};
      studio.prefs.change(() {});
      await tester.pump();
      expect(find.byType(SceneCanvas), findsNothing);
      expect(find.text('Scene'), findsNothing);
      expect(find.text('Made of code'), findsOneWidget);
    },
  );

  test('a click in the running 3D game finds what is drawn there', () {
    final editor = _Studio().editor..models = {'block': square(0xf800)};
    Json live(String id, int slot, int z, {bool visible = true}) => {
      'id': id,
      'slot': slot,
      'visible': visible,
      'x': 0,
      'y': 0,
      'z': z,
      'yaw': 0,
      'pitch': 0,
      'roll': 0,
    };
    Json thing(String id, int scale) => {
      'id': id,
      'place': [0, 0, 0, 0, 0, 0],
      'models': [
        {
          'asset': 'block',
          'place': [0, 0, 0, 0, 0, 0],
          'scale': scale,
          'shadow': false,
        },
      ],
    };
    final layout = {
      'cameras': [
        {'id': 'eye', 'space': true, 'first': true, 'horizon': 60},
      ],
      'objects': [thing('wall', 400), thing('robot', 100)],
    };
    String? at(double x, double y, {bool robot = true}) => runningAt(
      editor,
      {
        'eye': 'eye',
        'deep': true,
        'objects': [
          live('eye', 0, -96),
          live('wall', 1, 0),
          live('robot', 2, -40, visible: robot),
        ],
      },
      layout,
      const {},
      Offset(x, y),
      const Size(160, 120),
      'en',
    )?['id'];
    expect(at(80, 60), 'robot');
    // Near the middle of the robot, but on the wall.
    expect(at(40, 60), 'wall');
    expect(at(80, 60, robot: false), 'wall');
    expect(at(1, 1), isNull);
  });

  testWidgets('a world in 3D is looked around, moved, turned and sized', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio(), editor = studio.editor as _Editor;
    studio.features = {'scenes': true, 'space': true};
    editor.layout = {
      'objects': [
        {
          'id': 'hero',
          'x': 0,
          'y': 0,
          'visible': true,
          'place': [3, 0, 5, 0, 0, 0],
          'blocks': [
            {
              'width': 20,
              'height': 20,
              'depth': 20,
              'x': 0,
              'y': 0,
              'z': 0,
              'solid': true,
              'place': [3, 0, 5, 0, 0, 0],
            },
          ],
        },
      ],
    };
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    expect(find.byType(SpaceCanvas), findsNothing);
    await tester.tap(find.text('3D'));
    await tester.pump();
    await tester.pump();
    final canvas = find.byType(SpaceCanvas);
    expect(canvas, findsOneWidget);
    final SpaceCanvasState state = tester.state(canvas);
    Offset at(double x, double y, double z) =>
        tester.getTopLeft(canvas) + state.eye.project(Vec(x, y, z))!;
    Future<void> drag(Offset from, Offset to) async {
      final hand = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await hand.moveTo((from + to) / 2);
      await hand.moveTo(to);
      await hand.up();
      await tester.pump();
    }

    // The edge of the box picks it; a drag past it only turns the view.
    await tester.tapAt(at(-7, 10, -5));
    await tester.pump();
    expect(editor.object, 'hero');
    final yaw = state.yaw, corner = tester.getTopLeft(canvas);
    await drag(corner + const Offset(20, 20), corner + const Offset(70, 20));
    expect(state.yaw, isNot(yaw));
    expect(editor.object, 'hero');
    expect(editor.asked, isEmpty);

    // The upper arrow lifts it, by ten units of the world.
    final half = state.reach / 2;
    await drag(at(3, half, 5), at(3, half + 10, 5));
    final List lifted = editor.asked.removeLast()['hero'];
    expect([lifted[0], lifted[2]], [3, 5]);
    expect(lifted[1], closeTo(10, 1));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    studio.prefs.change(() => studio.prefs.snap = true);
    await tester.pump();
    // A quarter of the ring around the upper axis.
    final far = state.reach * .7071;
    await drag(at(3 + far, 0, 5 + far), at(3 + far, 0, 5 - far));
    expect(editor.asked.removeLast(), {
      'hero': [3, 0, 5, 90, 0, 0],
    });
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    await drag(
      at(3, 0, 5) + const Offset(46, -46),
      at(3, 0, 5) + const Offset(96, -96),
    );
    expect(editor.asked.removeLast(), {'resize': 2.0});
    expect(tester.takeException(), isNull);
  });

  testWidgets('objects are picked, moved and edited in one window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio(), editor = studio.editor as _Editor;
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    expect(find.byType(Workspace), findsOneWidget);
    expect(find.text('The game starts here.'), findsOneWidget);

    // The canvas: a click picks, a drag moves by whole game pixels.
    final canvas = find.byType(SceneCanvas);
    final SceneCanvasState state = tester.state(canvas);
    final box = tester.getRect(canvas), scale = state.scale;
    expect(scale, 3);
    final origin =
        box.topLeft +
        Offset(
          ((box.width - 160 * scale) / 2).roundToDouble(),
          ((box.height - 120 * scale) / 2).roundToDouble(),
        );
    Offset at(double x, double y) => origin + Offset(x, y) * scale;
    await tester.tapAt(at(40, 20));
    await tester.pump();
    expect(editor.object, 'hat');
    Future<void> drag(Offset from, Offset by) async {
      final hand = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await hand.moveBy(by / 2);
      await hand.moveBy(by / 2);
      await hand.up();
      await tester.pump();
    }

    await drag(at(40, 40), Offset(10 * scale + 1, 0));
    expect(editor.asked.removeLast(), {'nudge': 'hero', 'by': (10, 0)});
    studio.prefs.change(() => studio.prefs.snap = true);
    await tester.pump();
    await drag(at(40, 40), Offset(5 * scale, 2 * scale));
    expect(editor.asked.removeLast()['by'], (8, 0));

    // Keys work on the scene and stay in a text field.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(editor.asked.removeLast(), {'nudge': 'hero', 'by': (0, -1)});
    final speed = find.widgetWithText(ValueField, '2');
    await tester.ensureVisible(speed);
    await tester.pumpAndSettle();
    await tester.tap(speed);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(editor.asked, isEmpty);
    await tester.enterText(speed, '5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(editor.asked, [
      {'op': 'field', 'id': 'hero_run', 'field': 'speed', 'value': 5},
    ]);
    editor.asked.clear();

    // The tree: a drop inside makes a child, one at the end frees it.
    await tester.tap(find.text('Hat').first);
    await tester.pump();
    final hat = tester.getCenter(find.text('Hat').first);
    final hand = await tester.startGesture(hat);
    await hand.moveBy(const Offset(0, 20));
    await hand.moveTo(hat + const Offset(0, 28));
    await tester.pump();
    await hand.up();
    await tester.pump();
    expect(editor.asked.single, {'op': 'move', 'id': 'hat'});
    editor.asked.clear();
    for (final (dy, where) in [
      (0.0, {'parent': 'hero'}),
      (-11.0, {'parent': null, 'before': 'hero'}),
      (11.0, {'parent': null, 'after': 'hero'}),
    ]) {
      final row = tester.getCenter(find.text('Hero').first);
      final hand = await tester.startGesture(hat);
      await hand.moveTo(hat + const Offset(0, 25));
      await tester.pump();
      await hand.moveTo(row + Offset(0, dy));
      await tester.pump();
      await hand.up();
      await tester.pump();
      expect(editor.asked.removeLast(), {'op': 'move', 'id': 'hat', ...where});
    }
    await tester.ensureVisible(find.text('Add component'));
    await tester.pump();
    await tester.tap(find.text('Add component'));
    await tester.pumpAndSettle();
    expect(find.text('Position'), findsOneWidget); // only the one it has
    // What the game has no picture for says so and cannot be chosen.
    expect(find.text('First add a picture to the assets.'), findsWidgets);
    final search = find.widgetWithText(TextField, 'Search');
    await tester.enterText(search, 'something happens');
    await tester.pump();
    expect(find.text('Sprite'), findsNothing);
    expect(find.text('Event'), findsOneWidget);
    await tester.enterText(search, 'event');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(editor.asked.single['value'], containsPair('when', 'start'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  testWidgets('several objects are changed together', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio(), editor = studio.editor as _Editor;
    editor.files['scenes/other.scene.json'] = {
      'id': 'other',
      'name': 'Other',
      'objects': <Json>[],
    };
    (editor.files['scenes/main.scene.json']['objects'] as List).add({
      'id': 'star',
      'name': 'Star',
      'components': <Json>[],
    });
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    await tester.tap(find.text('Star').first);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('Hero').first);
    await tester.tap(find.text('Hat').first);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text('3 objects'), findsOneWidget);
    // The hat moves with its hero.
    expect(editor.roots, ['hero', 'star']);
    await editor.removeChosen();
    expect(editor.asked, [
      {'op': 'remove', 'id': 'hero'},
      {'op': 'remove', 'id': 'star'},
    ]);
    editor.asked.clear();
    editor.copy();
    await editor.paste();
    expect(editor.asked.removeLast()['op'], 'duplicate');
    editor.id = 'other';
    await editor.paste();
    expect(editor.asked.removeLast(), {
      'op': 'copy',
      'id': 'hero',
      'ids': ['star'],
      'scene': 'other',
    });
    editor.id = 'main';
    editor.select(null);
    await tester.pump();
    // The first number of the game comes with the component that needs it.
    await editor.attach('star', [
      {'type': 'Event', 'when': 'start', 'value': '', 'do': <Json>[]},
    ]);
    expect(editor.asked.first, SceneEditor.newValue('score'));
    expect(editor.asked.last['value'], containsPair('value', 'score'));
    editor.asked.clear();
    await tester.ensureVisible(find.text('Add a number'));
    await tester.tap(find.text('Add a number'));
    expect(editor.asked.single, SceneEditor.newValue('score'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  testWidgets('the new components have fields for every value', (tester) async {
    tester.view.physicalSize = const Size(1280, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio(), editor = studio.editor as _Editor;
    editor.files['studio.json']['runtime']['values'] = {
      'coins': {'start': 0, 'save': false},
    };
    final Json specs = editor.catalog['components'];
    Json fresh(String type) => {
      'id': 'star_$type',
      'type': type,
      for (final MapEntry(:key, :value)
          in (specs[type]['fields'] as Json).entries)
        if (!value.containsKey('usual')) key: value['new'],
    };
    (editor.files['scenes/main.scene.json']['objects'] as List).add({
      'id': 'star',
      'name': 'Star',
      'components': [
        for (final type in ['Box', 'Body', 'Camera']) fresh(type),
        {
          'id': 'star_event',
          'type': 'Event',
          'when': 'every',
          'do': [
            {'do': 'add', 'value': 'coins', 'amount': 2},
            {'do': 'hide', 'who': 'object', 'object': 'hero'},
          ],
        },
        for (final source in ['one', 'two'])
          {'id': source, 'type': 'Script', 'source': 'scripts/$source.cpp'},
      ],
    });
    editor.problems = [
      {
        'file': 'scenes/main.scene.json',
        'object': 'star',
        'component': 'star_event',
        'reason': 'a wall needs a Body',
      },
    ];
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    editor.select('star');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Movement'), findsOneWidget);
    expect(find.text('Script'), findsNWidgets(2));
    // The time belongs to this event, the tag and the button to others.
    expect(find.text('Time, ms'), findsOneWidget);
    expect(find.text('Only the tag'), findsNothing);
    expect(find.text('Another object'), findsOneWidget);
    expect(find.text('a wall needs a Body'), findsOneWidget);
    List<dynamic> acts() {
      final asked = editor.asked.removeLast();
      expect([asked['id'], asked['field']], ['star_event', 'do']);
      return asked['value'];
    }

    await tester.tap(find.byTooltip('Do it earlier'));
    expect([for (final a in acts()) a['do']], ['hide', 'add']);
    await tester.tap(find.byTooltip('Remove the action').first);
    expect(acts().single['do'], 'hide');
    await tester.tap(find.text('Add an action'));
    await tester.pumpAndSettle();
    // There is no sound to play yet.
    expect(
      find.text('First add a sound or a song to the assets.'),
      findsWidgets,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Search'),
      'switch off',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(acts().last, {'do': 'disable', 'component': 'Box'});
    await tester.tap(find.byTooltip(RegExp('^Works')).first);
    expect(editor.asked.removeLast(), containsPair('field', 'enabled'));
    expect(
      find.textContaining(RegExp(r'^([cfvk]|do|about)_')),
      findsNothing,
      reason: 'every name has words',
    );
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  testWidgets('tiles are painted in one stroke', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio(), editor = studio.editor as _Editor;
    editor.files['studio.json']['assets'] = {'ground': 'ground'};
    editor.files['assets.json'] = [
      {'name': 'ground', 'type': 'sprite'},
    ];
    (editor.files['scenes/main.scene.json']['objects'] as List).add({
      'id': 'level',
      'name': 'Level',
      'components': [
        {
          'id': 'level_tiles',
          'type': 'Tiles',
          'asset': 'ground',
          'rows': ['-1,2'],
          'solid': <int>[],
        },
      ],
    });
    (editor.layout!['objects'] as List).insert(0, {
      'id': 'level',
      'x': 0,
      'y': 0,
      'visible': true,
      'tiles': [
        {
          'asset': 'ground',
          'x': 0,
          'y': 0,
          'rows': [
            [-1, 2],
          ],
          'solid': <int>[],
        },
      ],
    });
    editor.art = {
      'ground': (await tester.runAsync(
        () => Sheet.make(8, 8, 4, false, (cell, x, y) => cell * 99),
      ))!,
    };
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    editor.select('level');
    await tester.pump();
    await tester.tap(find.byTooltip('Draw tiles'));
    await tester.pump();
    expect(editor.brush, Brush.draw);

    final box = tester.getRect(find.byType(SceneCanvas));
    final SceneCanvasState state = tester.state(find.byType(SceneCanvas));
    final scale = state.scale;
    final origin =
        box.topLeft +
        Offset(
          ((box.width - 160 * scale) / 2).roundToDouble(),
          ((box.height - 120 * scale) / 2).roundToDouble(),
        );
    Offset cell(int x, int y) => origin + Offset(x * 8 + 4, y * 8 + 4) * scale;
    editor.pick(3);
    await tester.pump();
    final hand = await tester.startGesture(cell(1, 2));
    await hand.moveTo(cell(4, 2));
    await hand.up();
    await tester.pump();
    expect(editor.asked.removeLast(), {
      'op': 'paint',
      'id': 'level_tiles',
      'cells': [
        for (var x = 1; x <= 4; x++) [x, 2, 3],
      ],
    });
    // A fill takes the whole area, the right button erases.
    editor.use(Brush.area);
    final area = await tester.startGesture(
      cell(0, 0),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await area.moveTo(cell(1, 1));
    await area.up();
    await tester.pump();
    expect(editor.asked.removeLast()['cells'], [
      [0, 0, -1],
      [1, 0, -1],
      [0, 1, -1],
      [1, 1, -1],
    ]);
    // Solid tiles are marked in the palette.
    await tester.tap(find.byTooltip('Mark solid tiles'));
    await tester.pump();
    await tester.tap(find.byType(CellView).at(1));
    expect(editor.asked.single, {
      'op': 'set',
      'id': 'level_tiles',
      'field': 'solid',
      'value': [1],
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  test('hints follow what is being written', () {
    const hints = Hints({
      'sdk': [
        {'name': 'move', 'kind': 'method', 'type': 'World', 'args': 'Actor &a'},
        {'name': 'x', 'kind': 'member', 'type': 'Actor'},
        {'name': 'held', 'kind': 'function', 'space': 'arc', 'args': 'int b'},
        {'name': 'ARC_BTN_A', 'kind': 'constant', 'space': ''},
      ],
      'game': [
        {'name': 'Coin', 'kind': 'script', 'space': 'game_scripts'},
      ],
      'fields': {
        'scripts/hero.cpp': {'speed': 'int', 'jump': 'sound'},
      },
    }, 'scripts/hero.cpp');
    List<Object?> names(String line) {
      final text = 'void update(World &w, Actor &a) {\n  $line';
      return [for (final r in hints.at(text, text.length).$1) r['name']];
    }

    expect(names('w.'), ['move']);
    expect(names('a.'), ['x']);
    expect(names('if (arc::he'), ['held']);
    expect(names('ARC_B'), ['ARC_BTN_A']);
    expect(names('other.is(game_scripts::'), ['Coin']);
    expect(names('a.integer("'), ['speed']);
    expect(names('a.sound("'), ['jump']);
    expect(names('// w.'), isEmpty);
    expect(
      Hints.insertion({'name': 'move', 'kind': 'method', 'args': 'int x'}),
      ('move()', -1),
    );
  });

  testWidgets('code is edited with marks, and stays unsaved until saved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio();
    studio
      ..selected = 'scripts/hero.cpp'
      ..docs['scripts/hero.cpp'] = const Doc('int a;\r\nint b;\r\n', false)
      ..tab = 'scripts/hero.cpp'
      ..files = {
        'scenes': true,
        'entries': [
          {'path': 'scripts/hero.cpp', 'kind': 'script'},
        ],
      }
      ..problems = [
        {
          'file': 'scripts/hero.cpp',
          'line': 2,
          'severity': 'error',
          'message': 'no b',
        },
      ];
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    expect(find.byTooltip('no b'), findsOneWidget);
    final CodeEditorState code = tester.state(find.byType(CodeEditor));
    expect(code.text.text, 'int a;\nint b;\n');
    code.focus.requestFocus();
    await tester.pump();
    code.text.selection = const TextSelection.collapsed(offset: 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(studio.drafts['scripts/hero.cpp']!.text, 'int a;\n\nint b;\n');
    expect(find.text('Discard'), findsOneWidget);
    code.text.text = 'int a;\nint b;\n';
    await tester.pump();
    expect(studio.drafts, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });
}
