import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/study/visit_plan.dart';
import 'package:study_hub/ui/home_page.dart';
import 'package:study_hub/ui/sens_dialog.dart';

import 'sens_test.dart' show FakeSens;

import 'study_config_test.dart' show loadRun4health;

/// Lets file reads and the fake server answer, a few rounds.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('before the visit, a unit is ready or still to prepare, not missing', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('home');
    addTearDown(() => dir.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    rootBundle.clear();
    final yaml = File('assets/studies/run4health.yaml')
        .readAsStringSync()
        .replaceFirst(RegExp(r"^sessions_root: .*$", multiLine: true), "sessions_root: '${dir.path}'")
        .replaceFirst(RegExp(r'^server_root: .*$', multiLine: true), '');
    final study = File('${dir.path}/study.yaml')..writeAsStringSync(yaml);
    Directory(p.join(dir.path, 'R4H010', 'D0')).createSync(recursive: true);
    final config = loadRun4health();
    final plan = VisitPlan.build(config, 'R4H010', config.visits.firstWhere((v) => v.code == 'D0'))
      ..preparedAt = DateTime(2026, 12, 30, 10, 48);
    plan.slots.firstWhere((s) => s.slot == 'ax3_wnd')
      ..serial = '82159'
      ..initializedAt = DateTime(2026, 12, 30, 11);
    await tester.runAsync(() => plan.save(VisitPlan.pathFor(p.join(dir.path, 'R4H010'), 'D0')));

    final c = HubController();
    await tester.runAsync(() => c.chooseStudy(study.path));
    await tester.pumpWidget(MaterialApp(home: HomePage(controller: c)));
    await tester.tap(find.text('R4H010'));
    await tester.pump();
    expect(find.textContaining('Before the visit · 1 of'), findsOneWidget);
    expect(find.textContaining('Ready: nº 82159'), findsOneWidget);
    expect(find.textContaining('Not initialized yet'), findsWidgets);
    expect(find.textContaining('Connected in LPT during the session'), findsWidgets);
    expect(find.textContaining('Missing: R4H010_D0_ax3_wnd.cwa'), findsNothing);
    expect(find.text('LPT writes them during the session'), findsOneWidget);
  });
  testWidgets('SENS: the sensor of the plan, created and asked to start from the dialog', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('home');
    addTearDown(() => dir.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    rootBundle.clear();
    final yaml = File('assets/studies/run4health.yaml')
        .readAsStringSync()
        .replaceFirst(RegExp(r"^sessions_root: .*$", multiLine: true), "sessions_root: '${dir.path}'")
        .replaceFirst(RegExp(r'^server_root: .*$', multiLine: true), '');
    final study = File('${dir.path}/study.yaml')..writeAsStringSync(yaml);
    Directory(p.join(dir.path, 'R4H010', 'D0')).createSync(recursive: true);
    final config = loadRun4health();
    final d0 = config.visits.firstWhere((v) => v.code == 'D0');
    final plan = VisitPlan.build(config, 'R4H010', d0)
      ..preparedAt = DateTime(2026, 12, 30, 10, 48)
      ..appointment = DateTime(2027, 1, 11, 9);
    plan.slots.firstWhere((s) => s.slot == 'sens_thigh').serial = 'SENS-0042';
    await tester.runAsync(() => plan.save(VisitPlan.pathFor(p.join(dir.path, 'R4H010'), 'D0')));

    final c = HubController();
    await tester.runAsync(() => c.chooseStudy(study.path));
    final fake = FakeSens();
    final ps = c.participants.firstWhere((x) => x.recordId == 'R4H010');
    final visit = c.config!.visits.firstWhere((v) => v.code == 'D0');
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showSensDialog(context, c, only: (ps, visit), client: (_) => fake.sens()),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.text('SENS · RUN4HEALTH'), findsOneWidget);
    expect(find.textContaining('R4H010 · ${d0.label} · sensor SENS-0042'), findsOneWidget);
    expect(find.textContaining('In SENS as R4H010_D0: not yet'), findsOneWidget);
    await tester.tap(find.text('Create and turn on'));
    await settle(tester);
    expect(fake.created.single['first_name'], 'R4H010_D0');
    expect(find.textContaining('Waiting for the SENS app to turn it on'), findsOneWidget);
    expect(find.textContaining('Open the SENS app'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    final saved = File(VisitPlan.pathFor(p.join(dir.path, 'R4H010'), 'D0')).readAsStringSync();
    expect(saved, contains('study_hub (SENS API)'));
  });
}
