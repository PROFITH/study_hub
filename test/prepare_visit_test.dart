import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:study_hub/study/sensor_log.dart';
import 'package:study_hub/study/study_config.dart';
import 'package:study_hub/study/visit_plan.dart';
import 'package:study_hub/sync/folder_sync.dart';

import 'study_config_test.dart' show loadRun4health;

void main() {
  final config = loadRun4health();
  final d0 = config.visits.firstWhere((v) => v.code == 'D0');
  final fl = config.visits.firstWhere((v) => v.code == 'FL');

  test('the Day 0 plan has the 11 lab slots; free living has its own plan', () {
    final plan = VisitPlan.build(config, 'R4H001', d0, consent: {'ci': '1', 'ci_video': '1'});
    expect(plan.slots, hasLength(11));
    expect(plan.slots.every((s) => s.period == 'lab'), isTrue);
    final ankle = plan.slots.firstWhere((s) => s.key == 'lab/ax6_ankle_l');
    expect(ankle.samplingHz, 100);
    expect(ankle.rangeG, 16);
    expect(ankle.expectedFiles, ['R4H001_D0_ax6_ankle_l.cwa']);
    // Units LPT connects need no serial here.
    expect(plan.missingSerials.any((s) => s.slot == 'polar_h10'), isFalse);
    expect(plan.missingSerials, hasLength(8));

    final flPlan = VisitPlan.build(config, 'R4H001', fl, consent: {'ci': '1'});
    expect(flPlan.slots.map((s) => s.slot), ['matrix_wnd', 'sens_thigh', 'ax6_ankle_l', 'ax6_ankle_r']);
    expect(flPlan.slots.every((s) => s.period == 'free_living'), isTrue);
    expect(flPlan.slots.first.expectedFiles, ['R4H001_FL_matrix_wnd.bin']);
    // Handed out on Day 0: logged in its event.
    expect(flPlan.redcapEvent, 'da_0__visita_inici_arm_1');
    expect(flPlan.lptProtocol, isNull);
  });

  test('without video permission the camera is left out of the plan', () {
    final plan = VisitPlan.build(config, 'R4H001', d0, consent: {'ci': '1', 'ci_video': '0'});
    expect(plan.slots.any((s) => s.slot == 'cam_room'), isFalse);
  });

  test('a saved plan keeps its serials for the next edit', () async {
    final dir = Directory.systemTemp.createTempSync('plan');
    addTearDown(() => dir.deleteSync(recursive: true));
    final plan = VisitPlan.build(config, 'R4H001', fl, consent: {'ci': '1', 'ci_video': '1'});
    plan.slots.firstWhere((s) => s.key == 'free_living/ax6_ankle_l')
      ..serial = '6012345'
      ..initializedAt = DateTime(2026, 12, 12, 11, 20);
    expect(plan.notInitialized, hasLength(3));
    plan.preparedAt = DateTime(2026, 12, 12, 11, 30);
    final path = VisitPlan.pathFor(p.join(dir.path, 'R4H001'), 'FL');
    await plan.save(path);
    expect(p.basename(path), 'study_hub_FL.json');
    final json = jsonDecode(File(path).readAsStringSync()) as Map;
    expect(json['participant'], 'R4H001');
    expect(json['redcap_event'], 'da_0__visita_inici_arm_1');
    final saved = await VisitPlan.savedSlots(path);
    expect(saved['free_living/ax6_ankle_l']!.serial, '6012345');
    expect(saved['free_living/ax6_ankle_l']!.initializedAt, DateTime(2026, 12, 12, 11, 20));
    expect(saved['free_living/matrix_wnd']!.serial, '');
    expect(saved['free_living/matrix_wnd']!.initializedAt, isNull);
    final summary = await VisitPlan.summaryOf(path);
    expect(summary!.preparedAt, DateTime(2026, 12, 12, 11, 30));
    expect(summary.initialized, 1);
    expect(summary.toInitialize, 4);
    expect(summary.allInitialized, isFalse);
    expect(summary.initializedSlots, {'ax6_ankle_l': '6012345'});
    expect(await VisitPlan.summaryOf(p.join(dir.path, 'none.json')), isNull);
  });

  test('sensor log rows: one per unit, codes of the slot, existing rows updated not repeated', () {
    final log = config.sensorLog!;
    final plan = VisitPlan.build(config, 'R4H001', d0, consent: {'ci': '1', 'ci_video': '1'});
    plan.slots.firstWhere((s) => s.key == 'lab/ax6_ankle_l').serial = '6011111';
    final existing = [
      // The left lab ankle was saved before as instance 3; instance 7 is something else.
      {'redcap_repeat_instance': '3', 'sl_device': '2', 'sl_location': '11', 'sl_side': '1', 'sl_period': '1'},
      {'redcap_repeat_instance': '7', 'sl_device': '9', 'sl_location': '9', 'sl_period': '1'},
    ];
    final rows = sensorLogRows(config, log, plan, event: 'da_0__visita_inici_arm_1', existing: existing);
    expect(rows, hasLength(11));
    final ankle = rows.firstWhere((r) => r['sl_file'] == 'R4H001_D0_ax6_ankle_l.cwa');
    expect(ankle['redcap_repeat_instance'], '3');
    expect(ankle['record_id'], 'R4H001');
    expect(ankle['redcap_event_name'], 'da_0__visita_inici_arm_1');
    expect(ankle['redcap_repeat_instrument'], 'sensor_log');
    expect(ankle['sl_serial'], '6011111');
    expect(ankle['sl_fs_hz'], '100');
    expect(ankle['sl_range_g'], '16');
    expect(ankle['sl_period'], '1');
    expect(rows.firstWhere((r) => r['sl_file'] == 'R4H001_D0_sens_thigh.csv')['sl_fs_hz'], '12.5');
    // New rows take instances after the highest one; none repeats.
    final instances = rows.map((r) => r['redcap_repeat_instance']).toList();
    expect(instances.toSet(), hasLength(11));
    expect(instances.where((i) => int.parse(i!) > 7), hasLength(10));
    // The Polar has no file of its own to name.
    expect(rows.firstWhere((r) => r['sl_device'] == '5').containsKey('sl_file'), isFalse);

    // The free-living ankle is another row (period 2), not the lab one.
    final flRows = sensorLogRows(
      config,
      log,
      VisitPlan.build(config, 'R4H001', fl),
      event: 'da_0__visita_inici_arm_1',
      existing: existing,
    );
    final flAnkle = flRows.firstWhere((r) => r['sl_file'] == 'R4H001_FL_ax6_ankle_l.cwa');
    expect(flAnkle['sl_period'], '2');
    expect(flAnkle['redcap_repeat_instance'], isNot('3'));
  });

  test('sync copies new and changed files one way and never deletes', () async {
    final dir = Directory.systemTemp.createTempSync('sync');
    addTearDown(() => dir.deleteSync(recursive: true));
    final local = p.join(dir.path, 'local'), server = p.join(dir.path, 'server');
    void put(String root, String rel, String text) {
      final f = File(p.join(root, rel));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(text);
    }

    put(local, 'R4H001/D0/a.csv', 'one');
    put(local, 'R4H001/study_hub_D0.json', '{}');
    put(server, 'R4H001/D0/only_on_server.csv', 'keep');
    var r = await syncFolders(local, server, ['R4H001', 'R4H002']);
    expect(r.filesCopied, 2);
    expect(r.errors, isEmpty);
    expect(File(p.join(server, 'R4H001', 'D0', 'a.csv')).readAsStringSync(), 'one');
    expect(File(p.join(server, 'R4H001', 'D0', 'only_on_server.csv')).existsSync(), isTrue);
    expect(Directory(p.join(server, 'R4H001', 'D0')).listSync().any((e) => e.path.endsWith('.partial')), isFalse);

    r = await syncFolders(local, server, ['R4H001']);
    expect(r.filesCopied, 0);
    expect(r.filesUpToDate, 2);

    put(local, 'R4H001/D0/a.csv', 'one, longer');
    r = await syncFolders(local, server, ['R4H001']);
    expect(r.filesCopied, 1);
    expect(File(p.join(server, 'R4H001', 'D0', 'a.csv')).readAsStringSync(), 'one, longer');
  });

  test('the initialized mark goes to REDCap only when the study names its fields', () {
    final plan = VisitPlan.build(config, 'R4H001', d0, consent: {'ci': '1', 'ci_video': '1'});
    plan.slots.firstWhere((s) => s.key == 'lab/ax6_ankle_l').initializedAt = DateTime(2026, 12, 12, 9, 5, 7);
    final base = config.sensorLog!;
    expect(sensorLogRows(config, base, plan).first.containsKey('sl_initialized'), isFalse);
    final log = SensorLogConfig(
      instrument: base.instrument,
      fileField: base.fileField,
      periodField: base.periodField,
      periodCodes: base.periodCodes,
      initializedField: 'sl_initialized',
      initializedAtField: 'sl_initialized_at',
    );
    final rows = sensorLogRows(config, log, plan);
    final ankle = rows.firstWhere((r) => r['sl_file'] == 'R4H001_D0_ax6_ankle_l.cwa');
    expect(ankle['sl_initialized'], '1');
    expect(ankle['sl_initialized_at'], '2026-12-12 09:05:07');
    final h10 = rows.firstWhere((r) => r['sl_device'] == '5');
    expect(h10.containsKey('sl_initialized'), isFalse);
    expect(rows.where((r) => r['sl_initialized'] == '0'), hasLength(7));
  });
}
