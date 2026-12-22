import 'package:arclet_studio_ui/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Core 0.2.9, the first release this Desktop is published with.
  const current = {
    'protocol': '1.0',
    'media': 'mmap-v1',
    'methods': [
      'core.info',
      'core.state',
      'project.open',
      'project.create',
      'project.files',
      'project.add',
      'file.move',
      'file.remove',
      'scene.layout',
      'editor.preview',
      'editor.open',
      'editor.apply',
      'editor.undo',
      'editor.redo',
      'editor.save',
      'editor.reload',
      'editor.recover',
      'asset.inspect',
      'asset.propose',
      'asset.preview',
      'asset.apply',
      'asset.remove',
      'asset.reimport',
      'project.validate',
      'session.start',
      'tools.install',
      'tools.remove',
      'console.games',
      'console.install',
      'console.remove',
      'devices.list',
      'devices.create',
      'devices.rename',
      'devices.reset',
      'devices.remove',
      'session.stop',
      'session.input',
      'sdk.catalog',
      'sdk.remove',
      'sdk.install',
      'sdk.select',
      'tools.check',
      'data.reset',
      'agent.listen',
      'agent.answer',
      'agent.connect',
      'agents.guide',
      'player.add',
      'player.select',
      'inspector.subscribe',
      'environment.set',
      'services.read',
      'achievements.connection',
      'account.state',
      'account.login',
      'account.cancel',
      'account.logout',
      'release.status',
      'account.projects',
      'release.create',
      'release.link',
      'release.compare',
      'release.sync',
      'release.upload',
      'release.rebuild',
      'release.submit',
      'release.fetch',
      'listing.read',
      'listing.write',
      'listing.image',
      'listing.capture',
      'editor.run',
      'file.write',
      'play.change',
      'play.changes',
      'play.control',
      'play.keep',
      'play.state',
      'performance.read',
      'profile.start',
      'profile.list',
      'profile.read',
      'profile.pause',
      'profile.resume',
      'profile.stop',
      'profile.export',
      'profile.compare',
      'scene.components',
      'script.hints',
    ],
  };

  test('accepts the current protocol and additional methods', () async {
    await Core.checkCompatibility(current);
    await Core.checkCompatibility({
      ...current,
      'methods': [...current['methods'] as List, 'future.method'],
    });
  });
  test('rejects protocol, media and method mismatches independently', () async {
    for (final patch in [
      {'protocol': '2.0'},
      {'media': 'mmap-v2'},
      {
        'methods': ['core.info'],
      },
    ]) {
      await expectLater(
        Core.checkCompatibility({...current, ...patch}),
        throwsStateError,
      );
    }
  });
}
