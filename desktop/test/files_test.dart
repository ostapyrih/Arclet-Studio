import 'dart:convert';
import 'dart:ui' as ui;
import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/pages/files.dart';
import 'package:arclet_studio_ui/pages/projects.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/scene.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Studio fake({String? folder}) => Studio(
  Prefs(null)..language = 'en',
  Installation('/does-not-exist', false)..version = '0.1.0',
  folder: folder,
);

void main() {
  testWidgets('sprites decode both depths and transparency', (tester) async {
    Future<List<int>> pixels(Map<String, dynamic> variant, List? palette) =>
        tester
            .runAsync(() async {
              final image = await decodeSprite(variant, palette);
              final data = await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              image.dispose();
              return data!.buffer.asUint8List().toList();
            })
            .then((v) => v!);
    // Three pixels wide: the fourth nibble only fills the byte.
    expect(
      await pixels({
        'width': 3,
        'height': 1,
        'bpp': 4,
        'transparent': 0,
        'data': base64Encode([0x07, 0x8f]),
      }, null),
      [0, 0, 0, 0, 255, 242, 238, 255, 255, 0, 74, 255],
    );
    expect(
      await pixels(
        {
          'width': 2,
          'height': 1,
          'bpp': 8,
          'transparent': 9,
          'data': base64Encode([1, 9]),
        },
        [0, 0xf800],
      ),
      [255, 0, 0, 255, 0, 0, 0, 0],
    );
    expect(defaultPalette.length, 256);
  });

  testWidgets('tree folds, searches and shows the start scene', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake(folder: '/game')
      ..project = {'path': '/game', 'id': 'game'}
      ..features = {'scenes': true}
      ..files = {
        'scenes': true,
        'start': 'main',
        'entries': [
          {'path': 'scenes', 'kind': 'folder'},
          {'path': 'scenes/main.scene.json', 'kind': 'scene', 'id': 'main'},
          {'path': 'scripts', 'kind': 'folder'},
          {'path': 'scripts/hero.cpp', 'kind': 'script'},
        ],
      }
      ..selected = 'scenes/main.scene.json'
      ..scene = {
        'id': 'main',
        'objects': [
          {
            'id': 'hero',
            'name': 'Hero',
            'depth': 0,
            'prefab': null,
            'scripts': ['scripts/hero.cpp'],
            'sprites': [],
          },
        ],
      };
    await tester.pumpWidget(StudioApp(studio));
    expect(find.byType(FilesPage), findsOneWidget);
    expect(find.text('Objects: 1'), findsOneWidget);
    expect(find.text('start'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'HERO');
    await tester.pump();
    expect(find.text('hero.cpp'), findsOneWidget);
    expect(find.text('main.scene.json'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('All types'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scenes').last);
    await tester.pumpAndSettle();
    expect(find.text('hero.cpp'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('templates with scenes need a matching SDK', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake()
      ..catalog = [
        {
          'version': '0.2.0',
          'installed': true,
          'published': true,
          'compatible': true,
          'scenes': false,
        },
      ];
    await tester.pumpWidget(
      MaterialApp(home: Material(child: NewGame(studio))),
    );
    await tester.enterText(find.byType(TextField).first, 'my-game');
    await tester.enterText(find.byType(TextField).last, '/games');
    await tester.pump();
    final create = find.widgetWithText(FilledButton, 'Create');
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    expect(find.textContaining('has no scenes'), findsOneWidget);
    await tester.tap(find.text('My own code'));
    await tester.pump();
    expect(tester.widget<FilledButton>(create).onPressed, isNotNull);
    await tester.tap(find.text('Color'));
    await tester.tap(find.text('Mono'));
    await tester.pump();
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });
}
