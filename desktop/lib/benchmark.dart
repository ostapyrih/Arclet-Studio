import 'dart:io';
import 'dart:typed_data';

import 'studio.dart';

/// Fixed 17-second run read by tool/measure.py through MEASURE and RESULT.
class Benchmark {
  final Studio studio;
  final inputMs = <double>[];
  final _responses = <Screen, int>{};
  int _nextJump = 2100, _pressed = 0, _baseline = 0, _first = 0, _offset = 0;

  Benchmark(this.studio) {
    studio.onFrame = _frame;
    studio.onShown = (screen) {
      final since = _responses.remove(screen);
      if (since != null) {
        inputMs.add((studio.time.elapsedMicroseconds - since) / 1000);
      }
    };
    studio.onFailure = (error) {
      stderr.writeln(error);
      _finish(1);
    };
  }

  // Beacon Step is stationary between jumps. Compare pixels rather than
  // counting the input acknowledgement as a visible response.
  int _fingerprint(Uint8List pixels) {
    var hash = 0;
    for (int i = 0; i < pixels.length; i += 4) {
      hash = (hash * 31 + pixels[i]) & 0xffffffff;
    }
    return hash;
  }

  void _frame(Screen screen, int now) {
    if (now >= 2000 && _first == 0) {
      _first = screen.seq;
      _offset = screen.drawn;
      screen.lost = 0;
      stdout.writeln('MEASURE ${screen.seq} $now');
    }
    if (now >= _nextJump && now < 16900) {
      _baseline = _fingerprint(screen.video.pixels);
      _pressed = studio.time.elapsedMicroseconds;
      studio.send(16);
      _nextJump += 943;
    } else if (_pressed != 0 &&
        _fingerprint(screen.video.pixels) != _baseline) {
      _responses[screen] = _pressed;
      _pressed = 0;
      studio.send(0);
    }
    if (now >= 17000) {
      stdout.writeln(
        'RESULT ${screen.seq} $now ${screen.drawn - _offset} ${screen.lost} ${inputMs.join(",")}',
      );
      _finish(0);
    }
  }

  Future<void> _finish(int code) async {
    if (studio.closed) return;
    await studio.shutdown();
    exit(code);
  }
}
