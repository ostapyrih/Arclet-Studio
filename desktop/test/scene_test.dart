import 'package:arclet_studio_ui/canvas.dart';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/editor.dart';
import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/pages/scene.dart';
import 'package:arclet_studio_ui/prefs.dart';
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
  testWidgets('objects are picked, moved and edited in one window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Studio(), editor = studio.editor as _Editor;
    await tester.pumpWidget(StudioApp(studio));
    await tester.pump();
    expect(find.byType(ScenePage), findsOneWidget);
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
    expect(find.text('Script: Hero'), findsOneWidget);
    expect(find.text('Position'), findsOneWidget); // only the one it has
    await tester.tap(find.text('Transition'));
    await tester.pumpAndSettle();
    expect(editor.asked.single['value'], containsPair('button', 'a'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });
}
