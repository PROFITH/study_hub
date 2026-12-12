import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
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
    expect(find.text('Which study does this computer work with?'), findsOneWidget);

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
  });
}
