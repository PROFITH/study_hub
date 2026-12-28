import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/launch/lpt_launch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('LPT gets the participant, the visit and the units of the lab and free-living plans', () async {
    final dir = Directory.systemTemp.createTempSync('hub');
    addTearDown(() => dir.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    rootBundle.clear();
    final yaml = File('assets/studies/run4health.yaml')
        .readAsStringSync()
        .replaceFirst(RegExp(r"^sessions_root: .*$", multiLine: true), "sessions_root: '${dir.path}'")
        .replaceFirst(RegExp(r'^server_root: .*$', multiLine: true), '');
    final study = File('${dir.path}/study.yaml')..writeAsStringSync(yaml);
    Directory('${dir.path}/R4H010').createSync();
    final c = HubController();
    expect(await c.chooseStudy(study.path), isNull);
    final ps = c.participants.single;
    final d0 = c.nextLptVisit(ps)!;
    expect(d0.code, 'D0');

    // Prepared on this computer: the lab plan and the free-living one.
    for (final (code, serial) in [('D0', '6012345'), ('FL', '6099999')]) {
      final plan = await c.planFor(ps, c.config!.visits.firstWhere((v) => v.code == code));
      plan.slots.firstWhere((s) => s.slot == 'ax6_ankle_l')
        ..serial = serial
        ..initializedAt = DateTime(2026, 12, 22, 10);
      await c.savePlan(plan);
    }

    final env = await (await c.lptLaunchFor(ps, d0)).writeEnvironment();
    final file = File(env[LptLaunch.envVariable]!);
    addTearDown(() => file.parent.deleteSync(recursive: true));
    final json = jsonDecode(file.readAsStringSync()) as Map;
    // The keys LPT reads (its test/study_hub_launch_test.dart has the same).
    expect(json.keys, [
      'schema_version',
      'participant',
      'visit',
      'visit_label',
      'redcap_event',
      'lpt_protocol',
      'data_root',
      'units',
    ]);
    expect(json['participant'], 'R4H010');
    expect(json['redcap_event'], 'da_0__visita_inici_arm_1');
    expect(json['lpt_protocol'], 'run4health_base');
    expect(json['data_root'], dir.path);
    final units = {for (final u in json['units'] as List) '${u['period']}/${u['slot']}': u as Map};
    expect(units, hasLength(12)); // 8 of the visit and 4 taken home; no Polar, no camera
    expect(units['lab/ax6_ankle_l'], {
      'slot': 'ax6_ankle_l',
      'period': 'lab',
      'serial': '6012345',
      'initialized_at': '2026-12-22T10:00:00.000',
    });
    expect(units['free_living/ax6_ankle_l']!['serial'], '6099999');
    expect(units['lab/ax3_wnd']!['serial'], '');
    expect(units.keys.any((k) => k.contains('polar')), isFalse);

    // Day 8 hands nothing out: only its own units.
    final d8 = await c.lptLaunchFor(ps, c.config!.visits.last);
    expect(d8.units.every((u) => u.period == 'lab'), isTrue);
  });
}
