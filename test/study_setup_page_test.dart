import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/study/study_editor.dart';
import 'package:study_hub/ui/study_setup_page.dart';

void main() {
  testWidgets('Study setup: forms change the file, the tabs open, a broken file cannot be saved', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final editor = StudyEditor(File('assets/studies/run4health.yaml').readAsStringSync());
    await tester.pumpWidget(
      MaterialApp(
        home: StudySetupPage(controller: HubController(), editor: editor, path: r'C:\study_hub\run4health.yaml'),
      ),
    );
    expect(find.text('Valid.'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'OmGui (Axivity set-up and download)'));
    await tester.pump();
    expect(editor.validate().$1!.uses('omgui'), isFalse);
    expect(find.text('Valid, not saved yet.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'ID prefix'), '');
    await tester.pump();
    expect(editor.validate().$2, isNotNull);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'ID prefix'), 'WG');
    await tester.pump();
    expect(editor.validate().$1!.idPrefix, 'WG');

    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    expect(find.text('ax6_ankle_l'), findsOneWidget);
    await tester.tap(find.text('Visits'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'cam_room').first);
    await tester.pump();
    expect(editor.validate().$1!.visits.first.slots.contains('cam_room'), isFalse);
    await tester.tap(find.text('YAML'));
    await tester.pumpAndSettle();
    expect(find.textContaining('id_prefix: WG'), findsOneWidget);
  });
}
