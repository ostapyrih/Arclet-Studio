import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'panels.dart';
import 'smoke.dart';

Future<void> main(List<String> args) async {
  if (args.length == 1 && args.single == '--smoke-core') {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await smoke().timeout(const Duration(seconds: 40));
      exit(0);
    } catch (error) {
      debugPrint(error.toString());
      exit(1);
    }
  }
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: base,
        tooltipTheme: const TooltipThemeData(
          waitDuration: Duration(milliseconds: 400),
        ),
      ),
      home: Studio(args),
    ),
  );
}

class Studio extends StatefulWidget {
  final List<String> args;
  const Studio(this.args, {super.key});
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> with WidgetsBindingObserver {
  final time = Stopwatch()..start();
  final image = ValueNotifier<ui.Image?>(null);
  final lines = <String>[];
  final intervals = <int>[];
  final ages = <int>[];
  final inputMs = <double>[];
  Timer? ticker;
  late final TextEditingController path;
  late final bool benchmark;
  Core? core;
  Video? video;
  Timer? pulse;
  String name = 'Open project',
      mode = 'color',
      status = 'Connecting',
      sdk = '—';
  int? operation;
  int buttons = 0, seq = 0, lastMs = 0, started = 0, drawn = 0, lost = 0;
  bool decoding = false,
      left = false,
      console = true,
      stats = true,
      loading = false,
      closing = false;
  double panelWidth = 312, logHeight = 152;
  int nextJump = 0, pressed = 0, baseline = 0, firstSeq = 0;
  bool get live => video != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final args = widget.args;
    benchmark = args.contains('--benchmark');
    if (args.contains('--mono')) mode = 'mono';
    path = TextEditingController(
      text: args.where((a) => !a.startsWith('--')).firstOrNull ?? '',
    );

    HardwareKeyboard.instance.addHandler(key);
    pulse = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (live) setState(() {});
    });
    connect();
  }

  Future<void> connect() async {
    try {
      final c = await Core.connect(event);
      late final Json info;
      try {
        info = await c.call('core.info');
        await Core.checkCompatibility(info);
      } catch (_) {
        await c.close();
        rethrow;
      }
      core = c;
      note(
        'Studio Core ${info["version"] ?? ""} connected   /   API ${info["protocol"]}',
        'Ready',
      );
      if (path.text.isNotEmpty) {
        await start();
      } else {
        open();
      }
    } catch (e) {
      failure(e);
    }
  }

  void note(String text, String state) {
    if (!mounted || closing) return;
    setState(() {
      status = state;
      lines.add(
        '${(time.elapsedMilliseconds / 1000).toStringAsFixed(2).padLeft(6)}    $text',
      );
      if (lines.length > 100) lines.removeAt(0);
    });
  }

  void failure(Object error) {
    loading = false;
    note(error.toString(), 'Error');
    if (benchmark) {
      stderr.writeln(error);
      finish(1);
    }
  }

  Future<void> start() async {
    if (operation != null || loading || core == null) return;
    loading = true;
    note('Opening project', 'Validating');
    try {
      final p = await core!.call('project.open', {'path': path.text});
      final check = await core!.call('project.validate');
      name = p['id'];
      sdk = check['sdk'];
      note(
        'Validated $name   /   SDK $sdk   /   ABI ${check["abi"].join(".")}',
        'Compiling',
      );
      final r = await core!.call('session.start', {'display': mode});
      operation = r['operation'];
      note('Building simulator   /   $mode', 'Compiling');
    } catch (e) {
      failure(e);
    } finally {
      loading = false;
    }
  }

  Future<void> stop() async {
    if (operation == null || status == 'Stopping') return;
    note('Stopping session', 'Stopping');
    try {
      await core!.call('session.stop', {'operation': operation});
    } catch (e) {
      failure(e);
    }
  }

  void event(Json e) {
    if (!mounted || closing) return;
    if (e['event'] == 'disconnected') {
      release();
      core = null;
      failure('Studio Core disconnected');
      return;
    }
    if (operation != null && operation != e['operation']) return;
    switch (e['event']) {
      case 'running':
        try {
          video = Video(e['media'], e['width'], e['height']);
          intervals.clear();
          ages.clear();
          inputMs.clear();
          started = time.elapsedMilliseconds;
          nextJump = 2100;
          firstSeq = seq = lastMs = drawn = lost = pressed = 0;
          ticker = Timer.periodic(const Duration(milliseconds: 5), tick);
          note(
            'Session ${e["operation"]} started   /   ${e["width"]} × ${e["height"]}   /   RGB565',
            'Running',
          );
        } catch (error) {
          stop();
          failure(error);
        }
      case 'finished':
      case 'failed':
      case 'cancelled':
        release();
        if (e['event'] == 'failed') {
          failure(e['reason']);
        } else {
          note('Session closed', 'Ready');
        }
    }
  }

  void release() {
    ticker?.cancel();
    final old = video;
    video = null;
    if (!decoding) old?.dispose();
    buttons = 0;
    operation = null;
    replace(null);
  }

  void replace(ui.Image? value) {
    final previous = image.value;
    image.value = value;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        previous.dispose();
      });
    }
  }

  void send(int mask) {
    if (!live || buttons == mask) return;
    buttons = mask;
    core!
        .call('session.input', {'operation': operation, 'buttons': mask})
        .catchError((Object e) {
          if (live) failure(e);
        });
  }

  bool key(KeyEvent event) {
    if (!live || benchmark) return false;
    final bit = {
      LogicalKeyboardKey.arrowUp: 1,
      LogicalKeyboardKey.arrowDown: 2,
      LogicalKeyboardKey.arrowLeft: 4,
      LogicalKeyboardKey.arrowRight: 8,
      LogicalKeyboardKey.keyZ: 16,
      LogicalKeyboardKey.keyX: 32,
    }[event.logicalKey];
    if (bit == null) return false;
    send(event is KeyUpEvent ? buttons & ~bit : buttons | bit);
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) send(0);
  }

  // Beacon Step is stationary between jumps. Compare pixels rather than
  // counting the input acknowledgement as a visible response.
  int fingerprint(Uint8List pixels) {
    var hash = 0;
    for (int i = 0; i < pixels.length; i += 4) {
      hash = (hash * 31 + pixels[i]) & 0xffffffff;
    }
    return hash;
  }

  void tick(Timer _) {
    final v = video;
    if (v == null || decoding || !v.update()) return;
    final now = time.elapsedMilliseconds - started;
    if (seq != 0) {
      intervals.add(v.time - lastMs);
      if (intervals.length > 100) intervals.removeAt(0);
      lost += v.sequence - seq - 1;
    }
    seq = v.sequence;
    lastMs = v.time;
    ages.add(now);
    ages.removeWhere((value) => now - value >= 1000);
    int response = 0;
    if (benchmark) {
      if (now >= 2000 && firstSeq == 0) {
        firstSeq = seq;
        drawn = 0;
        lost = 0;
        stdout.writeln('MEASURE $seq $now');
      }
      if (now >= nextJump && now < 16900) {
        baseline = fingerprint(v.pixels);
        pressed = time.elapsedMicroseconds;
        send(16);
        nextJump += 943;
      } else if (pressed != 0 && fingerprint(v.pixels) != baseline) {
        response = pressed;
        pressed = 0;
        send(0);
      }
      if (now >= 17000) {
        stdout.writeln('RESULT $seq $now $drawn $lost ${inputMs.join(",")}');
        finish(0);
        return;
      }
    }
    decoding = true;
    ui.decodeImageFromPixels(
      v.pixels,
      v.width,
      v.height,
      ui.PixelFormat.rgba8888,
      (frame) {
        decoding = false;
        if (video != v) {
          frame.dispose();
          v.dispose();
          return;
        }
        replace(frame);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (video != v || image.value != frame) return;
          drawn++;
          if (response != 0) {
            inputMs.add((time.elapsedMicroseconds - response) / 1000);
          }
        });
      },
    );
  }

  Future<void> finish(int code) async {
    if (closing) return;
    closing = true;
    ticker?.cancel();
    await core?.close();
    exit(code);
  }

  Future<void> open() async {
    final field = TextEditingController(text: path.text);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Open game project'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: field,
            autofocus: true,
            onSubmitted: (s) => Navigator.pop(ctx, s),
            decoration: const InputDecoration(
              labelText: 'Folder containing game.json',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, field.text),
            child: const Text('Open and run'),
          ),
        ],
      ),
    );
    if (result != null && result.trim().isNotEmpty) {
      path.text = result.trim();
      start();
    }
  }

  @override
  void dispose() {
    closing = true;
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(key);
    pulse?.cancel();
    release();

    image.dispose();
    path.dispose();
    core?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = operation != null || loading;
    final w = MediaQuery.sizeOf(context).width;
    final side = math.min(w * .38, panelWidth);
    final inspector = SizedBox(
      width: side,
      child: Inspector(
        intervals: intervals,
        seq: seq,
        lost: lost,
        fps: live ? ages.length : 0,
        buttons: buttons,
        onSwap: () => setState(() => left = !left),
        left: left,
      ),
    );
    final split = DividerHandle(
      (delta) => setState(
        () =>
            panelWidth = (panelWidth + (left ? delta : -delta)).clamp(260, 480),
      ),
    );
    final screen = Expanded(
      child: Stage(
        image: image,
        mode: mode,
        status: status,
        onOpen: busy ? null : open,
      ),
    );
    final height = math.min(logHeight, MediaQuery.sizeOf(context).height * .33);
    return Scaffold(
      body: Column(
        children: [
          Container(
            height: 60,
            color: panel,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                const Logo(),
                const SizedBox(width: 12),
                const Text(
                  'Arclet Studio',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 22),
                const VerticalDivider(indent: 17, endIndent: 17, color: line),
                IconButton(
                  onPressed: busy ? null : open,
                  tooltip: 'Open project',
                  icon: const Icon(Icons.folder_open_rounded, size: 19),
                ),
                Expanded(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                if (w > 820) const Tag('Local', mint),
                const SizedBox(width: 18),
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: mode,
                    dropdownColor: panel,
                    items: const [
                      DropdownMenuItem(
                        value: 'color',
                        child: Text('Color   320 × 240'),
                      ),
                      DropdownMenuItem(
                        value: 'mono',
                        child: Text('Mono   128 × 64'),
                      ),
                    ],
                    style: const TextStyle(fontSize: 13, color: Colors.white),
                    onChanged: busy ? null : (s) => setState(() => mode = s!),
                  ),
                ),
                const SizedBox(width: 15),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: busy ? const Color(0xff44272e) : mint,
                    foregroundColor: busy ? rose : base,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  onPressed: loading
                      ? null
                      : busy
                      ? stop
                      : path.text.isEmpty
                      ? open
                      : start,
                  icon: Icon(
                    busy ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    size: 19,
                  ),
                  label: Text(busy ? 'Stop' : 'Run'),
                ),
                const SizedBox(width: 14),
                IconButton(
                  tooltip: 'Toggle console',
                  onPressed: () => setState(() => console = !console),
                  icon: Icon(
                    Icons.terminal,
                    size: 20,
                    color: console ? mint : muted,
                  ),
                ),
                IconButton(
                  tooltip: 'Toggle telemetry',
                  onPressed: () => setState(() => stats = !stats),
                  icon: Icon(
                    Icons.graphic_eq,
                    size: 20,
                    color: stats ? mint : muted,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: line),
          Expanded(
            child: Row(
              children: [
                if (stats && left) ...[inspector, split],
                Expanded(
                  child: Column(
                    children: [
                      screen,
                      if (console) ...[
                        DividerHandle(
                          (d) => setState(
                            () => logHeight = (logHeight - d).clamp(90, 340),
                          ),
                          vertical: false,
                        ),
                        SizedBox(
                          height: height,
                          child: LogView(lines, () => setState(lines.clear)),
                        ),
                      ],
                    ],
                  ),
                ),
                if (stats && !left) ...[split, inspector],
              ],
            ),
          ),
          Container(
            height: 29,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            color: const Color(0xff202733),
            child: Row(
              children: [
                Icon(Icons.circle, size: 8, color: live ? mint : muted),
                const SizedBox(width: 9),
                Text(status, style: small),
                const Spacer(),
                Text(
                  'SDK $sdk      /      Core API 1.0      /      ${Platform.operatingSystem}',
                  style: small,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
