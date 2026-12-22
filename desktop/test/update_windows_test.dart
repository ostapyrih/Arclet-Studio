import 'dart:io';
import 'package:arclet_studio_ui/core.dart';
import 'package:arclet_studio_ui/prefs.dart';
import 'package:arclet_studio_ui/studio.dart';
import 'package:arclet_studio_ui/updates.dart';
import 'package:arclet_studio_ui/windows.dart';
import 'package:flutter_test/flutter_test.dart';

class Prepared extends Installation {
  Prepared() : super('/none', false);
  @override
  Future<Json> invoke(String action, [Json request = const {}]) async => {
    'python': '/none/python',
    'token': '',
  };
}

void main() {
  test('an update waits for open editors and names them', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('update');
    addTearDown(() => dir.deleteSync(recursive: true));
    final install = Prepared();
    final editor = Windows(Directory('${dir.path}/windows'), install);
    final game = (Directory('${dir.path}/my-game')..createSync()).path;
    await editor.claim(game, show: () {});
    final studio = Studio(
      Prefs(null)..language = 'en',
      install,
      windows: Windows(Directory('${dir.path}/windows'), install),
    );
    final updating = studio.update({'studio': '9.0.0'});
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(studio.switching, isFalse);
    expect(studio.updates.message, contains('my-game'));
    editor.release();
    await updating; // the fake Core cannot start, which ends the attempt
    expect(studio.updates.message, contains('Update failed'));
    expect(studio.updates.applying, isFalse);
    await studio.shutdown();
  });
}
