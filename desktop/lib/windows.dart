import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'core.dart';
import 'updates.dart';

/// One window of Studio: the manager, or the editor of one project. Each is its
/// own process with its own Core. A lock held for the life of the process keeps
/// the window unique, and a loopback port lets the others ask it to come forward.
class Windows {
  final Directory folder;
  final Installation install;
  Windows(this.folder, this.install);

  RandomAccessFile? _lock;
  ServerSocket? _server;
  File? _record;

  /// The window has drawn itself, so the one before it may close.
  bool ready = false;

  static String canonical(String project) {
    var path = Directory(project).absolute.path;
    try {
      path = Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      // A missing folder is reported when the project opens.
    }
    return path;
  }

  static String key(String? project) {
    if (project == null) return 'manager';
    var path = canonical(project);
    if (Platform.isWindows) path = path.toLowerCase();
    var hash = 0xcbf29ce484222325; // FNV-1a
    for (final byte in utf8.encode(path)) {
      hash = (hash ^ byte) * 0x100000001b3;
    }
    return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  /// Becomes the only window for [project], or shows the one that already is.
  Future<bool> claim(
    String? project, {
    void Function() show = showWindow,
    Duration patience = const Duration(seconds: 15),
  }) async {
    if (_lock != null) return true;
    folder.createSync(recursive: true);
    final name = key(project);
    final lock = File(
      '${folder.path}/$name.lock',
    ).openSync(mode: FileMode.append);
    final clock = Stopwatch()..start();
    while (true) {
      try {
        lock.lockSync(FileLock.exclusive);
        break;
      } on FileSystemException {
        // The owner may still be starting, or closing after an update.
        if (await this.show(project)) {
          lock.closeSync();
          return false;
        }
        if (clock.elapsed > patience) {
          lock.closeSync();
          throw StateError('Another Arclet Studio window does not respond');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    _lock = lock;
    final server = _server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    server.listen((client) async {
      client.done.ignore(); // the other side may already be gone
      try {
        final line = await _line(client);
        if (line == '$name show' ||
            line == '$name ping' ||
            line == '$name ready' && ready) {
          // First, because the other side leaves as soon as it has the answer.
          if (line.endsWith('show')) show();
          client.writeln(name);
          await client.flush();
        }
      } catch (_) {
        // Not one of our windows.
      } finally {
        client.destroy();
      }
    });
    final record = _record = File('${folder.path}/$name.json');
    File('${record.path}.$pid')
      ..writeAsStringSync(
        jsonEncode({
          'port': server.port,
          'pid': pid,
          'project': project == null ? null : canonical(project),
        }),
      )
      ..renameSync(record.path);
    return true;
  }

  static Future<String> _line(Socket socket) => socket
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(const Duration(seconds: 2));

  Future<bool> _ask(File record, String word) async {
    Socket? socket;
    try {
      final Json data = jsonDecode(record.readAsStringSync());
      final name = record.uri.pathSegments.last.split('.').first;
      if (word == 'show') _allowFront(data['pid']);
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        data['port'],
        timeout: const Duration(seconds: 2),
      );
      socket.done.ignore();
      socket.writeln('$name $word');
      return await _line(socket) == name;
    } catch (_) {
      return false; // Closed, or crashed and left its record behind.
    } finally {
      socket?.destroy();
    }
  }

  Future<bool> show(String? project) =>
      _ask(File('${folder.path}/${key(project)}.json'), 'show');

  /// Waits until the window for [project] is on the screen.
  Future<bool> visible(
    String project, {
    Duration patience = const Duration(seconds: 30),
  }) async {
    final record = File('${folder.path}/${key(project)}.json');
    final clock = Stopwatch()..start();
    while (!await _ask(record, 'ready')) {
      if (clock.elapsed > patience) return false;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return true;
  }

  /// Projects that have an editor open now.
  Future<List<String>> editors() async {
    if (!folder.existsSync()) return const [];
    final found = await Future.wait([
      for (final file in folder.listSync().whereType<File>())
        if (file.path.endsWith('.json') && !file.path.endsWith('manager.json'))
          () async {
            try {
              final Json data = jsonDecode(file.readAsStringSync());
              return await _ask(file, 'ping') ? data['project'] as String : '';
            } catch (_) {
              return '';
            }
          }(),
    ]);
    return found.where((path) => path.isNotEmpty).toList()..sort();
  }

  /// Shows the window for [project], or the manager, starting it when needed.
  Future<void> open(String? project) async {
    if (await show(project)) return;
    await Process.start(
      Platform.resolvedExecutable,
      [if (install.local) '--local-core', if (project != null) project],
      // The trial of a new version belongs to the window that started it.
      environment: {
        'ARCLET_STUDIO_BASE': install.base,
        'ARCLET_STUDIO_TRIAL': '',
      },
      mode: ProcessStartMode.detached,
    );
  }

  void release() {
    if (_lock == null) return;
    _server?.close();
    try {
      _record?.deleteSync();
    } on FileSystemException {
      // The next window replaces it.
    }
    _lock?.closeSync();
    _lock = null;
  }
}

void showWindow() => nativeLibrary
    .lookupFunction<Void Function(), void Function()>('studio_show')();

void _allowFront(int process) {
  if (!nativeLibrary.providesSymbol('studio_allow_front')) return;
  nativeLibrary.lookupFunction<Void Function(Uint32), void Function(int)>(
    'studio_allow_front',
  )(process);
}
