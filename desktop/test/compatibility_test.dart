import 'package:arclet_studio_ui/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Protocol advertised by 27be03c before Core reported a package version.
  const previous = {
    'protocol': '1.0',
    'media': 'mmap-v1',
    'methods': [
      'core.info',
      'project.open',
      'project.validate',
      'session.start',
      'session.stop',
      'session.input',
    ],
  };

  test('accepts the previous protocol and additional methods', () async {
    await Core.checkCompatibility(previous);
    await Core.checkCompatibility({
      ...previous,
      'methods': [...previous['methods'] as List, 'future.method'],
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
        Core.checkCompatibility({...previous, ...patch}),
        throwsStateError,
      );
    }
  });
}
