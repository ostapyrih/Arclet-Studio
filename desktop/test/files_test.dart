import 'dart:convert';
import 'dart:ui' as ui;
import 'package:arclet_studio_ui/core.dart';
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

final _search = find.descendant(
  of: find.byType(FilesPanel),
  matching: find.byType(TextField),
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
      ..selected = 'scenes/main.scene.json';
    await tester.pumpWidget(StudioApp(studio));
    expect(find.byType(FilesPanel), findsOneWidget);
    expect(find.text('main · start'), findsOneWidget);
    // A double click goes into a folder, and the path leads back out.
    await tester.tap(find.text('Project').last);
    await tester.pump();
    expect(find.text('main · start'), findsNothing);
    final folder = find.descendant(
      of: find.byType(GridView),
      matching: find.text('scripts'),
    );
    await tester.tap(folder);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(folder);
    await tester.pumpAndSettle();
    expect(find.text('hero.cpp'), findsOneWidget);
    await tester.enterText(_search, 'HERO');
    await tester.pump();
    expect(find.text('hero.cpp'), findsOneWidget);
    expect(find.text('main · start'), findsNothing);
    await tester.enterText(_search, '');
    await tester.tap(find.byTooltip('All types'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scenes').last);
    await tester.pumpAndSettle();
    expect(find.text('hero.cpp'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a prefab is deleted, or the dialog says who needs it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = _Fake()
      ..project = {'path': '/game', 'id': 'game'}
      ..features = {'scenes': true}
      ..files = {
        'scenes': true,
        'entries': [
          {'path': 'prefabs', 'kind': 'folder'},
          {'path': 'prefabs/coin.prefab.json', 'kind': 'prefab', 'id': 'coin'},
        ],
      }
      ..aside = true
      ..selected = 'prefabs/coin.prefab.json';
    await tester.pumpWidget(
      MaterialApp(home: Material(child: FilesPanel(studio))),
    );
    await tester.pump();
    Future<void> open() async {
      await tester.tap(find.byTooltip('Actions with "coin.prefab.json"'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.textContaining('stay in the scenes'), findsOneWidget);
    studio.error = 'used by Door in Level 1';
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('used by Door in Level 1'), findsOneWidget);
    studio.error = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.byType(DeleteEntry), findsNothing);
    expect(studio.gone, ['prefabs/coin.prefab.json']);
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

  testWidgets('a new game needs a display', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = fake()
      ..catalog = [
        {
          'version': '0.2.9',
          'installed': true,
          'published': true,
          'compatible': true,
        },
      ];
    await tester.pumpWidget(
      MaterialApp(home: Material(child: NewGame(studio))),
    );
    await tester.enterText(find.byType(TextField).first, 'my-game');
    await tester.enterText(find.byType(TextField).last, '/games');
    await tester.pump();
    final create = find.widgetWithText(FilledButton, 'Create');
    expect(tester.widget<FilledButton>(create).onPressed, isNotNull);
    await tester.tap(find.text('Color'));
    await tester.tap(find.text('Mono'));
    await tester.pump();
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  testWidgets('a new game offers an SDK that is not installed yet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic> row(String version, bool installed, bool compatible) =>
        {
          'version': version,
          'installed': installed,
          'published': true,
          'compatible': compatible,
        };
    final core = _Sdks([row('0.2.9', false, true), row('0.2.8', true, false)]);
    final studio = fake()
      ..core = core
      ..catalog = core.rows;
    await tester.pumpWidget(
      MaterialApp(home: Material(child: NewGame(studio))),
    );
    await tester.enterText(find.byType(TextField).first, 'my-game');
    await tester.enterText(find.byType(TextField).last, '/games');
    await tester.pump();
    expect(find.textContaining('will be downloaded'), findsOneWidget);
    final create = find.widgetWithText(FilledButton, 'Create');
    expect(tester.widget<FilledButton>(create).onPressed, isNotNull);
    // Another window installs it: the open dialog sees that.
    core.rows = [row('0.2.9', true, true)];
    await studio.lookAtSdk();
    await tester.pump();
    expect(find.text('SDK 0.2.9'), findsOneWidget);
    expect(find.textContaining('will be downloaded'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await studio.shutdown();
  });

  testWidgets('asset settings, their mistakes and a changed original', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1100);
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
      ..files = {
        'scenes': true,
        'entries': [
          {'path': 'hero.png', 'kind': 'image', 'changed': true},
        ],
      }
      ..selected = 'hero.png'
      ..aside = true
      ..prefs.bottom = false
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

class _Sdks implements Core {
  List<Json> rows;
  _Sdks(this.rows);
  @override
  Future<dynamic> call(String method, [Object? params]) async =>
      method == 'sdk.catalog' ? rows : <String, dynamic>{};
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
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
  final gone = <String>[];

  @override
  Future<bool> removeEntries(paths) async {
    lastError = error;
    if (error == null) gone.addAll(paths);
    return error == null;
  }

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
