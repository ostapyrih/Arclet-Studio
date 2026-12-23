import 'dart:io';
import 'package:arclet_studio_ui/updates.dart';
import 'package:arclet_studio_ui/windows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late Windows a, b;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('Studio вікна ');
    final install = Installation('/none', true);
    a = Windows(Directory('${dir.path}/windows'), install);
    b = Windows(Directory('${dir.path}/windows'), install);
  });
  tearDown(() {
    a.release();
    b.release();
    dir.deleteSync(recursive: true);
  });

  test('one window for a project, however its folder is written', () {
    final game = Directory('${dir.path}/гра')..createSync();
    expect(Windows.key('${game.path}/'), Windows.key(game.path));
    expect(Windows.key('${game.path}/../гра'), Windows.key(game.path));
    expect(Windows.key(dir.path), isNot(Windows.key(game.path)));
  });

  test('an open window comes forward and is listed until it closes', () async {
    final game = (Directory('${dir.path}/гра')..createSync()).path;
    var shown = 0;
    expect(await b.show(game), isFalse);
    expect(await a.claim(game, show: () => shown++), isTrue);
    expect(await b.editors(), [Windows.canonical(game)]);
    expect(shown, 0);
    expect(await b.show(game), isTrue);
    expect(shown, 1);
    expect(await b.claim(null, show: () {}), isTrue);
    // The manager is a window, but not an editor.
    expect(await a.others(), [(Role.manager, null)]);
    expect(await a.editors(), isEmpty);
    // Settings of a project are a window of their own; both answer requests.
    expect(await a.show(game, role: Role.settings), isFalse);
    expect(await b.request(game, 'save'), isFalse);
    a.answer = (word, argument) async => word == 'save';
    expect(await b.request(game, 'save'), isTrue);
    expect(await b.request('${dir.path}/other', 'save'), isNull);
    a.release();
    expect(await b.editors(), isEmpty);
  });

  test('the record of a crashed window is ignored', () async {
    final game = (Directory('${dir.path}/game')..createSync()).path;
    Directory('${dir.path}/windows').createSync();
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    File(
      '${dir.path}/windows/${Windows.key(game)}.json',
    ).writeAsStringSync('{"port": $port, "pid": 1, "project": "/game"}');
    expect(await a.editors(), isEmpty);
    expect(await a.show(game), isFalse);
    expect(await a.claim(game, show: () {}), isTrue);
  });
}
