import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/ui/axivity_dialog.dart';
import 'package:study_hub/ui/axivity_download_dialog.dart';

import 'axivity_download_test.dart' show FakeDrives, cwa;
import 'fake_axivity.dart';

/// Lets real file and timer work run, then rebuilds.
Future<void> wait(WidgetTester tester, int ms) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('Program Axivity: choose, plug in, and the plans are saved', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('axdlg');
    addTearDown(() => dir.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    rootBundle.clear();
    final yaml = File('assets/studies/run4health.yaml')
        .readAsStringSync()
        .replaceFirst(RegExp(r"^sessions_root: .*$", multiLine: true), "sessions_root: '${dir.path}'")
        .replaceFirst(RegExp(r'^server_root: .*$', multiLine: true), '');
    final study = File('${dir.path}/study.yaml')..writeAsStringSync(yaml);
    Directory('${dir.path}/R4H010').createSync();
    Directory('${dir.path}/R4H011').createSync();
    final c = HubController();
    await tester.runAsync(() => c.chooseStudy(study.path));
    expect(c.axivityCandidates().map((x) => x.$1.recordId), ['R4H010', 'R4H011']);

    final scanner = FakeScanner();
    final ps = c.participants.first;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAxivityDialog(context, c, only: (ps, c.nextLptVisit(ps)!), scanner: scanner),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await wait(tester, 2000);
    expect(find.text('R4H010 · Day 0'), findsOneWidget);
    expect(find.textContaining('2 AX3 + 6 AX6 · recording from'), findsWidgets);
    await tester.enterText(find.byType(TextField), 'JHM');

    await tester.tap(find.text('Connect the units'));
    await wait(tester, 2000);
    expect(find.textContaining('Waiting for a unit'), findsOneWidget);

    scanner.plugged['COM5'] = FakeAx('AX6', 6001);
    await wait(tester, 3000);
    expect(find.text('AX6 nº 6001'), findsOneWidget);
    expect(find.textContaining('1 of 8 programmed'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await wait(tester, 500);
    final plan = jsonDecode(File('${dir.path}/R4H010/study_hub_D0.json').readAsStringSync()) as Map;
    final shoe = (plan['slots'] as List).firstWhere((s) => s['slot'] == 'ax6_shoe_l') as Map;
    expect(shoe['serial'], '6001');
    expect(shoe['initialized'], isTrue);
    expect((shoe['programmed'] as Map)['metadata'], contains('_so=JHM'));
    expect(plan['appointment'], isNotNull);
  });

  testWidgets('Download Axivity: plug in and the recording lands in its file', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('axdl');
    addTearDown(() => dir.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    rootBundle.clear();
    final yaml = File('assets/studies/run4health.yaml')
        .readAsStringSync()
        .replaceFirst(RegExp(r"^sessions_root: .*$", multiLine: true), "sessions_root: '${dir.path}/data'")
        .replaceFirst(RegExp(r'^server_root: .*$', multiLine: true), '');
    final study = File('${dir.path}/study.yaml')..writeAsStringSync(yaml);
    Directory('${dir.path}/data/R4H010').createSync(recursive: true);
    final c = HubController();
    await tester.runAsync(() => c.chooseStudy(study.path));

    final drives = FakeDrives();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAxivityDownloadDialog(context, c, drives: drives),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await wait(tester, 2000);
    expect(find.textContaining('0 of 14 downloaded'), findsOneWidget);
    expect(find.text('Waiting for units…'), findsOneWidget);

    final root = Directory('${dir.path}/a_long_folder_name_like_the_windows_temporary_folder_of_the_runner/E')
      ..createSync(recursive: true);
    File('${root.path}/CWA-DATA.CWA').writeAsBytesSync(cwa(6001, meta: '_sc=R4H010&_p=D0%20left%20shoe&_n=ax6_shoe_l'));
    drives.list.add(root.path);
    await wait(tester, 3000);
    // The copy is real file work: give it real time.
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await wait(tester, 1000);
    expect(find.textContaining('1 of 14 downloaded'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await wait(tester, 500);
    expect(File('${dir.path}/data/R4H010/D0/R4H010_D0_ax6_shoe_l.cwa').existsSync(), isTrue);
    final plan = jsonDecode(File('${dir.path}/data/R4H010/study_hub_D0.json').readAsStringSync()) as Map;
    final shoe = (plan['slots'] as List).firstWhere((s) => s['slot'] == 'ax6_shoe_l') as Map;
    expect((shoe['downloaded'] as Map)['device_id'], 6001);
  });
}
