import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:ffi/ffi.dart';

typedef Json = Map<String, dynamic>;

class Core {
  final Process process;
  final void Function(Json) event;
  final _pending = <int, Completer<dynamic>>{};
  int _id = 0;

  Core(this.process, this.event) {
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            final Json message = jsonDecode(line);
            if (message['method'] == 'studio.event') {
              event(message['params']);
              return;
            }
            final pending = _pending.remove(message['id']);
            if (message.containsKey('error')) {
              pending?.completeError(StateError(message['error']['message']));
            } else {
              pending?.complete(message['result']);
            }
          },
          onDone: () {
            for (final c in _pending.values) {
              c.completeError(StateError('Studio Core closed'));
            }
            _pending.clear();
            event({'event': 'disconnected'});
          },
        );
    process.stderr.drain<void>();
  }

  static Future<Core> connect(
    void Function(Json) event, {
    String? interpreter,
    bool local = false,
  }) async {
    final home = installedBase();
    final bundle = Directory('$home/core');

    // The Windows installer brings a compiler for games. A downloaded Desktop
    // update runs from another folder, so look in the installed one.
    final base = Platform.environment['ARCLET_STUDIO_BASE'] ?? home;
    final tools = Directory('$base/toolchain/ucrt64/bin').absolute;
    final python = Platform.isWindows ? 'python.exe' : 'bin/python3';
    final process = await Process.start(
      local ? 'arclet-studio' : interpreter ?? '${bundle.path}/python/$python',
      [
        if (!local) ...['-X', 'utf8', '-IB', '-m', 'arclet_studio'],
        'serve',
        '--stdio',
      ],
      environment: tools.existsSync()
          ? {
              'ARCLET_STUDIO_TOOLS': tools.path.replaceAll('/', r'\'),
              'PATH':
                  '${tools.path.replaceAll('/', r'\')};${Platform.environment['PATH'] ?? ''}',
            }
          : null,
    );
    return Core(process, event);
  }

  static Future<void> checkCompatibility(Json info) async {
    final Json spec = jsonDecode(
      await rootBundle.loadString('compatibility.json'),
    );
    final methods = info['methods'];
    if (!spec['protocols'].contains(info['protocol']) ||
        spec['media'] != info['media'] ||
        methods is! List ||
        !methods.toSet().containsAll(spec['methods'])) {
      throw StateError(
        'Incompatible Studio Core. Check the protocol, media and required methods.',
      );
    }
  }

  Future<dynamic> call(String method, [Json params = const {}]) {
    final id = ++_id;
    final c = _pending[id] = Completer<dynamic>();
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return c.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException(method);
      },
    );
  }

  /// Ends a Core that does not answer any more. The `disconnected` event follows.
  void kill() => process.kill(ProcessSignal.sigkill);

  Future<void> close() async {
    try {
      await process.stdin.close();
      await process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      process.kill();
    } on IOException {
      process.kill();
    }
  }
}

/// The folder with Core and the updater. A Mac app keeps data apart from programs.
String installedBase() {
  final programs = File(Platform.resolvedExecutable).parent;
  return Platform.isMacOS ? '${programs.parent.path}/Resources' : programs.path;
}

final nativeLibrary = Platform.isWindows
    ? DynamicLibrary.executable()
    : DynamicLibrary.process();
final _map = nativeLibrary
    .lookupFunction<
      Pointer<Void> Function(Pointer<Utf8>, Int32),
      Pointer<Void> Function(Pointer<Utf8>, int)
    >('studio_map');
final _read = nativeLibrary
    .lookupFunction<
      Uint32 Function(Pointer<Void>, Uint32, Pointer<Uint8>, Int32),
      int Function(Pointer<Void>, int, Pointer<Uint8>, int)
    >('studio_frame');
final _unmap = nativeLibrary
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'studio_unmap',
    );

final _hear = nativeLibrary
    .lookupFunction<
      Void Function(Pointer<Int16>, Int32),
      void Function(Pointer<Int16>, int)
    >('studio_hear');

/// Plays the samples of a WAV file of Core, 22050 Hz stereo, in place of the one before
/// it, and returns how long it lasts. Null stops it.
Duration hearFile(Uint8List? wav) {
  if (wav == null) {
    _hear(nullptr, 0);
    return Duration.zero;
  }
  final view = ByteData.sublistView(wav);
  // Chunks follow the 12 bytes of the header: a name, a size and the content.
  for (var at = 12; at + 8 <= wav.length;) {
    final size = view.getUint32(at + 4, Endian.little);
    if (String.fromCharCodes(wav, at, at + 4) == 'data') {
      final count = math.min(size, wav.length - at - 8) ~/ 4 * 2;
      final data = malloc<Int16>(count + 1);
      for (var i = 0; i < count; i++) {
        data[i] = view.getInt16(at + 8 + i * 2, Endian.little);
      }
      _hear(data, count);
      malloc.free(data);
      return Duration(microseconds: count * 500000 ~/ 22050);
    }
    at += 8 + size + (size & 1);
  }
  throw const FormatException('Not a WAV file');
}

class Video {
  final int width, height;
  late final Pointer<Void> handle;
  late final Pointer<Uint8> data;
  late final Uint8List pixels;
  int sequence = 0;
  int get time => data.cast<Uint32>()[0];
  Video(String path, this.width, this.height) {
    final name = path.toNativeUtf8();
    handle = _map(name, width * height);
    malloc.free(name);
    if (handle == nullptr) throw StateError('Cannot open Core frame buffer');
    data = malloc<Uint8>(width * height * 4 + 8);
    pixels = (data + 8).asTypedList(width * height * 4);
  }

  /// Takes the next frame, and plays its sound when this console is [loud].
  bool update({bool loud = false}) {
    final n = _read(handle, sequence, data, loud ? 1 : 0);
    if (n == 0) return false;
    sequence = n;
    return true;
  }

  void dispose() {
    _unmap(handle);
    malloc.free(data);
  }
}
