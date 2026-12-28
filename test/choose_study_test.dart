import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/settings/settings_store.dart';
import 'package:study_hub/ui/choose_study_view.dart';

void main() {
  testWidgets('first start: no study until one is chosen; the example and a file both load', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = HubController();
    await tester.runAsync(c.init);
    expect(c.needsStudy, isTrue);
    expect(c.config, isNull);
    expect(c.configError, isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChooseStudyView(controller: c)),
      ),
    );
    expect(find.text('Which study?'), findsOneWidget);

    await tester.runAsync(() => c.chooseStudy(HubController.bundledExample));
    expect(c.needsStudy, isFalse);
    expect(c.usingBundled, isTrue);
    expect(c.config!.study, 'RUN4HEALTH');

    final dir = Directory.systemTemp.createTempSync('study');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/wg.yaml')
      ..writeAsStringSync(
        File('assets/studies/run4health.yaml').readAsStringSync().replaceFirst('study: RUN4HEALTH', 'study: WG_TEST'),
      );
    await tester.runAsync(() => c.chooseStudy(file.path));
    expect(c.config!.study, 'WG_TEST');
    expect(c.usingBundled, isFalse);
    expect(c.recentStudies.map((r) => r.name), ['WG_TEST', 'RUN4HEALTH']);

    // Back to the start screen; a study that cannot be read stays there.
    await tester.runAsync(c.closeStudy);
    expect(c.needsStudy, isTrue);
    final error = await tester.runAsync(() => c.chooseStudy('${dir.path}/missing.yaml'));
    expect(error, isNotNull);
    expect(c.needsStudy, isTrue);
  });

  test('each study keeps its own token and folders; programs are shared; old settings go to the first study', () async {
    SharedPreferences.setMockInitialValues({
      'study_hub_redcap_token': 'OLD',
      'study_hub_lpt_path': r'C:\lpt.exe',
      'study_hub_study_config_path': r'C:\s\r4h.yaml',
    });
    expect((await RecentStudy.load()).single.path, r'C:\s\r4h.yaml');
    final a = await HubSettings.load(studyPath: r'C:\s\r4h.yaml');
    expect(a.redcapToken, 'OLD');
    expect(a.lptPath, r'C:\lpt.exe');
    final b = await HubSettings.load(studyPath: r'C:\s\wg.yaml');
    expect(b.redcapToken, '');
    await HubSettings.fromMap({...b.toMap(), 'redcap_token': 'WG', 'lpt_path': r'D:\lpt.exe'}).save();
    expect((await HubSettings.load(studyPath: r'C:\s\r4h.yaml')).redcapToken, 'OLD');
    expect((await HubSettings.load(studyPath: r'C:\s\wg.yaml')).redcapToken, 'WG');
    expect((await HubSettings.load(studyPath: r'C:\s\r4h.yaml')).lptPath, r'D:\lpt.exe');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().any((k) => k.contains(':')), isFalse);
  });
}
