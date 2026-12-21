import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'core.dart';

// Exercise the actual packaged executable, including exported native symbols.
Future<void> smoke() async {
  final core = await Core.connect((_) {});
  try {
    await Core.checkCompatibility(await core.call('core.info'));
    final dir = Directory.systemTemp.createTempSync('Studio тест ');
    try {
      const slot = 8 + 2 + 8192;
      final data = ByteData(8 + 2 * slot)
        ..setUint32(0, 1, Endian.little)
        ..setUint16(8 + slot + 8, 0xf800, Endian.little);
      final file = File('${dir.path}/frame');
      file.writeAsBytesSync(data.buffer.asUint8List());
      final video = Video(file.path, 1, 1);
      try {
        if (!video.update() ||
            video.pixels.join(',') != '255,0,0,255' ||
            video.update()) {
          throw StateError('Unexpected frame');
        }
      } finally {
        video.dispose();
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  } finally {
    await core.close();
  }
}

/// What a new user does after installing: get the SDK, create a game, run it.
Future<void> smokeGame() async {
  final events = StreamController<Json>.broadcast();
  final core = await Core.connect(events.add);
  Future<Json> wait(int operation, String kind) =>
      events.stream.firstWhere((e) {
        if (e['operation'] != operation) return false;
        if (e['event'] == 'failed') {
          throw StateError([e['reason'], ...?e['output'] as List?].join('\n'));
        }
        return e['event'] == kind;
      });
  final dir = Directory.systemTemp.createTempSync('Studio гра ');
  try {
    final List catalog = await core.call('sdk.catalog');
    final String version = catalog.first['version'];
    if (!catalog.first['installed']) {
      final job = await core.call('sdk.install', {'version': version});
      await wait(job['operation'], 'finished');
    }
    final game = await core.call('project.create', {
      'path': '${dir.path}/smoke-game',
      'title': 'Моя гра',
      'sdk': version,
    });
    await core.call('project.open', {'path': game['path']});
    final session = await core.call('session.start', {'display': 'color'});
    final running = await wait(session['operation'], 'running');
    final video = Video(running['media'], running['width'], running['height']);
    try {
      while (video.sequence < 30) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        video.update();
      }
    } finally {
      video.dispose();
    }
    await core.call('session.stop', {'operation': session['operation']});
  } finally {
    await core.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can hold the game for a moment longer.
    }
  }
}
