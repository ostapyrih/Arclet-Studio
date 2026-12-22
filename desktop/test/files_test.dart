import 'dart:convert';
import 'dart:ui' as ui;
import 'package:arclet_studio_ui/main.dart';
import 'package:arclet_studio_ui/pages/files.dart';
import 'package:arclet_studio_ui/pages/projects.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/sheet.dart';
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
              final sheet = await Sheet.sprite(
                {...variant, 'frames': 1},
                palette,
                false,
              );
              final image = sheet.image;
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
      ..prefs.page = 'files'
      ..selected = 'scenes/main.scene.json'
      ..scene = {
        'id': 'main',
        'objects': [
          {
            'id': 'hero',
            'name': 'Hero',
            'depth': 0,
            'x': 0,
            'y': 0,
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

  test('Mono shows the engine pattern', () {
    int lit(int color) => [
      for (var y = 0; y < 4; y++)
        for (var x = 0; x < 4; x++)
          if (monoPixel(color, x, y)) 1,
    ].length;
    expect(lit(0), 0);
    expect(lit(0xffff), 16);
    expect(lit(defaultPalette[7]), 16);
    expect(lit(defaultPalette[8]), 4); // red
    expect(lit(defaultPalette[13]), 8); // grey-violet
  });

  testWidgets('asset settings, their mistakes and a changed original', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final result = {
      'warnings': ['hero.png: 1 colour(s) not in the palette'],
      'palette': null,
      'bytes': 64,
      'variants': {
        'color': {
          'width': 8,
          'height': 8,
          'bpp': 4,
          'transparent': 0,
          'frames': 2,
          'data': base64Encode(List.filled(64, 0x77)),
        },
      },
    };
    final studio = _Fake()
      ..project = {'path': '/game', 'id': 'game'}
      ..features = {'scenes': true}
      ..prefs.page = 'files'
      ..files = {
        'scenes': true,
        'entries': [
          {'path': 'hero.png', 'kind': 'image', 'changed': true},
        ],
      }
      ..selected = 'hero.png'
      ..asset = {
        'path': 'hero.png',
        'types': ['sprite', 'image', 'palette'],
        'size': [16, 8],
        'sprites': ['hero'],
        'original': {
          'source': '/art/hero.png',
          'missing': false,
          'changed': true,
          'edited': false,
        },
        'assets': [
          {
            'entry': {
              'type': 'sprite',
              'name': 'hero',
              'file': 'hero.png',
              'frame': [8, 8],
            },
            'id': null,
            'result': result,
          },
        ],
      };
    studio.result = result;
    await tester.runAsync(() async {
      await tester.pumpWidget(StudioApp(studio));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(find.text('8 × 8 · frames: 2 · 64 B in the game'), findsOneWidget);
    expect(find.textContaining('not in the palette'), findsOneWidget);
    expect(find.text('The original file changed.'), findsOneWidget);
    FilledButton apply() => tester.widget(
      find.ancestor(
        of: find.text('Apply'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(apply().onPressed, isNull);
    studio.error = '16x8 is not a whole number of 5x8 frames';
    await tester.enterText(find.widgetWithText(TextFormField, '8').first, '5');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(studio.asked!['frame'], [5, 8]);
    expect(find.text(studio.error!), findsOneWidget);
    expect(apply().onPressed, isNull);
    studio.error = null;
    await tester.enterText(find.widgetWithText(TextFormField, '5').first, '16');
    await tester.pump(const Duration(milliseconds: 300));
    // The Color and the Mono picture are decoded one after the other.
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(apply().onPressed, isNotNull);
    await tester.tap(find.text('Apply'));
    await tester.pump();
    expect(studio.saved!['entry']['frame'], [16, 8]);
    expect(studio.saved!['name'], 'hero');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });
}

class _Fake extends Studio {
  _Fake()
    : super(
        Prefs(null)..language = 'en',
        Installation('/does-not-exist', false)..version = '0.1.0',
        folder: '/game',
      );
  Map<String, dynamic>? asked, saved, result;
  String? error;

  @override
  Future<Map<String, dynamic>> assetPreview(entry, name) async {
    asked = entry;
    if (error != null) throw StateError(error!);
    return result!;
  }

  @override
  Future<String?> assetChange(method, params) async {
    saved = params;
    return null;
  }
}
