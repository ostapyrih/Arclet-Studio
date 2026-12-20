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
