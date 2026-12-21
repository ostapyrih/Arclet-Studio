import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core.dart';

class Installation {
  Installation(this.base, this.local);
  final String base;
  final bool local;
  String get helper => '$base/updater/updater.py';
  String get python =>
      '$base/updater/python/${Platform.isWindows ? "python.exe" : "bin/python3"}';
  bool get managed => !local && File(helper).existsSync();
  String get trial => Platform.environment['ARCLET_STUDIO_TRIAL'] ?? '';
  Json active = {};
  String version = '';
  String? get interpreter => active['python'];

  Future<Json> invoke(String action, [Json request = const {}]) async {
    final process = await Process.start(python, ['-IB', helper, action]);
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    process.stdin.add(utf8.encode(jsonEncode(request)));
    await process.stdin.close();
    if (await process.exitCode != 0) throw StateError((await stderr).trim());
    return jsonDecode(await stdout);
  }

  Future<void> start(List<String> args) async {
    final pubspec = await rootBundle.loadString('pubspec.yaml');
    version = RegExp(
      r'^version: ([0-9.]+)',
      multiLine: true,
    ).firstMatch(pubspec)![1]!;
    if (!managed) return;
    active = await invoke('resolve', {'token': trial});
    final String selected = active['desktop'];
    if (!FileSystemEntity.identicalSync(
      selected,
      Platform.resolvedExecutable,
    )) {
      await Process.start(
        selected,
        args,
        environment: {'ARCLET_STUDIO_BASE': base},
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }
  }

  Future<void> confirm(String token, String actualCore) async {
    final confirmed = await invoke('commit', {
      'token': token,
      'actual': {'desktop': version, 'studio': actualCore},
    });
    active.addAll(confirmed);
  }

  Future<void> restart(String token, Json window) async {
    final process = await Process.start(python, [
      '-IB',
      helper,
      'restart',
    ], mode: ProcessStartMode.detachedWithStdio);
    process.stdin.add(
      utf8.encode(jsonEncode({'token': token, 'window': window})),
    );
    await process.stdin.close();
  }
}

class Updates extends ChangeNotifier {
  final Installation install;
  Updates(this.install);
  Json available = {}, errors = {};
  String message = '';
  String coreVersion = '—';
  bool checking = false, applying = false;
  void report(String text) {
    message = text;
    notifyListeners();
  }

  void refresh() => notifyListeners();
  bool get enabled =>
      install.managed && install.active['signedUpdates'] == true;
  Future<void> check() async {
    if (!enabled || checking || applying) return;
    checking = true;
    message = 'Checking stable releases…';
    notifyListeners();
    try {
      final result = await install.invoke('check');
      available = result['updates'];
      errors = result['errors'];
      message = available.isEmpty && errors.isEmpty ? 'Up to date' : '';
    } catch (e) {
      message = 'Check failed. The installed versions remain available.\n$e';
    } finally {
      checking = false;
      notifyListeners();
    }
  }
}

class UpdateDialog extends StatelessWidget {
  const UpdateDialog(this.model, this.apply, {super.key});
  final Updates model;
  final Future<void> Function(Json) apply;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final install = model.install;
      final busy = model.applying || model.checking;
      final both =
          model.available.length == 2 &&
          model.available['studio']['together'] == true;
      Widget component(String id, String label, String current) {
        final Json? offer = model.available[id];
        final alone = offer?['alone'] == true;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Text('Installed  $current'),
                  ],
                ),
                if (model.errors[id] != null) Text(model.errors[id]),
                if (offer != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Available  ${offer["version"]}    ·    ${(offer["size"] / 1048576).toStringAsFixed(1)} MiB',
                  ),
                  Text(
                    alone
                        ? 'Compatible with the installed pair'
                        : both
                        ? 'Requires the other update for protocol, media or API compatibility.'
                        : 'No compatible pair available.',
                  ),
                  if (offer['notes'] != '')
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: SelectableText(offer['notes']),
                    ),
                  if (alone)
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => apply({id: offer['version']}),
                      child: Text('Update $label'),
                    ),
                ],
              ],
            ),
          ),
        );
      }

      return AlertDialog(
        title: const Text('Software updates'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                component('desktop', 'Studio', install.version),
                component(
                  'studio',
                  'Core',
                  install.active['versions']?['studio'] ?? model.coreVersion,
                ),
                const SizedBox(height: 12),
                if (!model.enabled)
                  Text(
                    install.local
                        ? 'External Core selected. Updates are disabled.'
                        : 'This preview has no trusted update channel.',
                  ),
                if (busy) const LinearProgressIndicator(),
                if (model.message.isNotEmpty) Text(model.message),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (model.enabled)
            OutlinedButton(
              onPressed: busy ? null : model.check,
              child: const Text('Check now'),
            ),
          if (both)
            FilledButton(
              onPressed: busy
                  ? null
                  : () => apply({
                      for (final e in model.available.entries)
                        e.key: e.value['version'],
                    }),
              child: const Text('Update both'),
            ),
        ],
      );
    },
  );
}
