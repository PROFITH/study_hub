import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/study/visit_plan.dart';
import 'package:study_hub/ui/home_page.dart';

import 'study_config_test.dart' show loadRun4health;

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
}
