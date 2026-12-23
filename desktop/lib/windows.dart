import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'core.dart';
import 'updates.dart';

/// What a window of Studio is for.
enum Role {
  /// The projects of this computer, with its SDKs, account and updates.
  manager,

  /// One project: its scenes, code and running game.
  editor,

  /// The consoles a game can run on.
  devices,

  /// One project: its Store page, versions and settings, and those of Studio.
  settings,
}

/// One window of Studio. Each is its own process with its own Core. A lock held
/// for the life of the process keeps the window unique, and a loopback port lets
/// the others ask it to come forward or to do a part of its work.
class Windows {
  final Directory folder;
  final Installation install;
  Windows(this.folder, this.install);

  /// Answers what another window asks for besides coming forward: the section
  /// to `open`, to `save`, or to `capture` the running game.
  Future<bool> Function(String word, String argument)? answer;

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

  static Role _role(String? project) =>
      project == null ? Role.manager : Role.editor;

  static String key(String? project, [Role? role]) {
    role ??= _role(project);
    if (role == Role.devices || project == null) return role.name;
    if (role == Role.settings) return 'settings-${key(project)}';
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
    Role? role,
    void Function() show = showWindow,
    Duration patience = const Duration(seconds: 15),
  }) async {
    if (_lock != null) return true;
    folder.createSync(recursive: true);
    final name = key(project, role);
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
        if (await this.show(project, role: role)) {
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
        if (!line.startsWith('$name ')) return;
        final [word, ...rest] = line.substring(name.length + 1).split(' ');
        final yes = switch (word) {
          'show' || 'ping' => true,
          'ready' => ready,
          'open' ||
          'save' ||
          'capture' => await answer?.call(word, rest.join(' ')) ?? false,
          _ => null,
        };
        if (yes == null) return;
        // First, because the other side leaves as soon as it has the answer.
        if (word == 'show') show();
        client.writeln(yes ? name : 'no');
        await client.flush();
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
          'role': (role ?? _role(project)).name,
        }),
      )
      ..renameSync(record.path);
    return true;
  }

  static Future<String> _line(Socket socket, [int seconds = 2]) => socket
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(Duration(seconds: seconds));

  File _file(String? project, Role? role) =>
      File('${folder.path}/${key(project, role)}.json');

  /// Asks the editor of [project] for a part of its work: true when it is done,
  /// false when it could not be, null when there is no such window.
  Future<bool?> request(String project, String word) async {
    final record = _file(project, null);
    if (!await _ask(record, 'ping')) return null;
    return _ask(record, word, seconds: 25);
  }

  Future<bool> _ask(File record, String word, {int seconds = 2}) async {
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
      return await _line(socket, seconds) == name;
    } catch (_) {
      return false; // Closed, or crashed and left its record behind.
    } finally {
      socket?.destroy();
    }
  }

  Future<bool> show(String? project, {Role? role, String? section}) async {
    final record = _file(project, role);
    if (!await _ask(record, 'show')) return false;
    if (section != null) await _ask(record, 'open $section');
    return true;
  }

  /// Waits until the window for [project] is on the screen.
  Future<bool> visible(
    String project, {
    Duration patience = const Duration(seconds: 30),
  }) async {
    final record = _file(project, null);
    final clock = Stopwatch()..start();
    while (!await _ask(record, 'ready')) {
      if (clock.elapsed > patience) return false;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return true;
  }

  /// Projects that have an editor open now.
  Future<List<String>> editors() async => [
    for (final (role, project) in await others())
      if (role == Role.editor) project!,
  ]..sort();

  /// The other windows of Studio that are open now.
  Future<List<(Role, String?)>> others() async {
    if (!folder.existsSync()) return const [];
    final found = await Future.wait([
      for (final file in folder.listSync().whereType<File>())
        if (file.path.endsWith('.json') &&
            // By name: Windows lists a folder with other slashes.
            file.uri.pathSegments.last != _record?.uri.pathSegments.last)
          () async {
            try {
              final Json data = jsonDecode(file.readAsStringSync());
              return await _ask(file, 'ping')
                  ? (
                      Role.values.byName(data['role']),
                      data['project'] as String?,
                    )
                  : null;
            } catch (_) {
              return null;
            }
          }(),
    ]);
    return found.nonNulls.toList();
  }

  /// Shows a window, starting it when needed: by itself the editor of [project]
  /// or the manager.
  Future<void> open(String? project, {Role? role, String? section}) async {
    if (await show(project, role: role, section: section)) return;
    await Process.start(
      Platform.resolvedExecutable,
      [
        if (install.local) '--local-core',
        if (role != null) '--${role.name}',
        if (section != null) '--section=$section',
        ?project,
      ],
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
