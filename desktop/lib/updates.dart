import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core.dart';
import 'strings.dart';
import 'theme.dart';

class Installation {
  Installation(this.base, this.local);
  final String base;
  final bool local;
  String get helper => '$base/updater/updater.py';
  String get python =>
      '$base/updater/python/${Platform.isWindows ? "python.exe" : "bin/python3"}';

  /// An interpreter that stays where it is while Core and Studio update.
  String get stable =>
      '$base/core/python/${Platform.isWindows ? "python.exe" : "bin/python3"}';
  bool get managed => !local && File(helper).existsSync();
  String get trial => Platform.environment['ARCLET_STUDIO_TRIAL'] ?? '';
  Json active = {};
  String version = '';

  /// A new version still runs on trial: until it is confirmed, the installed
  /// pair is the old one and the same update would be offered again.
  late bool unconfirmed = trial.isNotEmpty;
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
    unconfirmed = false;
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
  final String Function(String key) translate;
  Updates(this.install, this.translate);
  Json available = {}, errors = {};
  String message = '';
  String coreVersion = '—';
  bool checking = false, applying = false;
  void report(String key, [String details = '']) {
    message = [translate(key), if (details.isNotEmpty) details].join('\n');
    notifyListeners();
  }

  void refresh() => notifyListeners();
  bool get enabled =>
      install.managed && install.active['signedUpdates'] == true;
  Future<void> check() async {
    if (!enabled || install.unconfirmed || checking || applying) return;
    checking = true;
    report('updChecking');
    try {
      final result = await install.invoke('check');
      available = result['updates'];
      errors = result['errors'];
      message = available.isEmpty && errors.isEmpty
          ? translate('updCurrent')
          : '';
    } catch (e) {
      report('updCheckFailed', '$e');
    } finally {
      checking = false;
      notifyListeners();
    }
  }
}

class UpdatePanel extends StatelessWidget {
  const UpdatePanel(this.model, this.apply, {super.key});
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
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: context.heading)),
                Text(
                  context.t('installedVersion', [current]),
                  style: context.small,
                ),
              ],
            ),
            if (model.errors[id] != null)
              Text(
                model.errors[id],
                style: context.small.copyWith(color: context.c.rose),
              ),
            if (offer != null) ...[
              const SizedBox(height: 8),
              Text(
                context.t('availableVersion', [
                  offer['version'],
                  (offer['size'] / 1048576).toStringAsFixed(1),
                ]),
              ),
              Text(
                context.t(
                  alone
                      ? 'updAlone'
                      : both
                      ? 'updBoth'
                      : 'updNone',
                ),
                style: context.small,
              ),
              if (offer['notes'] != '')
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SelectableText(offer['notes']),
                ),
              if (alone)
                OutlinedButton(
                  onPressed: busy ? null : () => apply({id: offer['version']}),
                  child: Text(context.t('updateOne', [label])),
                ),
            ],
          ],
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          component('desktop', 'Studio', install.version),
          const Divider(height: 24),
          component(
            'studio',
            'Core',
            install.active['versions']?['studio'] ?? model.coreVersion,
          ),
          const SizedBox(height: 14),
          if (!model.enabled)
            Text(
              context.t(install.local ? 'updExternal' : 'updPreview'),
              style: context.small,
            ),
          if (busy) const LinearProgressIndicator(),
          if (model.message.isNotEmpty)
            SelectableText(model.message, style: context.small),
          if (model.enabled || both)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 10,
                children: [
                  OutlinedButton(
                    onPressed: busy ? null : model.check,
                    child: Text(context.t('checkNow')),
                  ),
                  if (both)
                    FilledButton(
                      onPressed: busy
                          ? null
                          : () => apply({
                              for (final e in model.available.entries)
                                e.key: e.value['version'],
                            }),
                      child: Text(context.t('updateBoth')),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
