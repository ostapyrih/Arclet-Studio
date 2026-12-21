import 'package:arclet_studio_ui/updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Offer joint update when the new protocol requires both', (
    tester,
  ) async {
    final install = Installation('/does-not-exist', false)..version = '0.1.0';
    final updates = Updates(install, (key) => key)..coreVersion = '0.2.4';
    for (final name in ['desktop', 'studio']) {
      updates.available[name] = {
        'version': '1.0.0',
        'size': 5242880,
        'alone': false,
        'together': true,
        'notes': 'New inspector',
      };
    }
    var selected = <String, dynamic>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdatePanel(updates, (choices) async {
            selected = choices;
          }),
        ),
      ),
    );
    expect(find.text('Update Core'), findsNothing);
    expect(find.text('Update Studio'), findsNothing);
    expect(find.text('New inspector'), findsNWidgets(2));
    await tester.tap(find.text('Update both'));
    expect(selected, {'desktop': '1.0.0', 'studio': '1.0.0'});
    updates.available.remove('desktop');
    updates.available['studio']['alone'] = true;
    updates.refresh();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update Core'));
    expect(selected, {'studio': '1.0.0'});
  });
}
