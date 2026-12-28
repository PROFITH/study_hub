import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:study_hub/redcap/redcap_client.dart';
import 'package:study_hub/study/file_check.dart';
import 'package:study_hub/study/phase.dart';
import 'package:study_hub/study/study_config.dart';

import 'study_config_test.dart' show loadRun4health;

void main() {
  late Directory root;
  late StudyConfig config;

  setUp(() {
    root = Directory.systemTemp.createTempSync('study_hub_test');
    config = loadRun4health();
  });
  tearDown(() => root.deleteSync(recursive: true));

  void put(String relative, {int size = 10}) {
    final f = File(p.joinAll([root.path, ...relative.split('/')]));
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(List.filled(size, 1));
  }

  void fullLabVisit(String id, String visit, {String folder = ''}) {
    final dir = '$id/${folder.isEmpty ? visit : folder}';
    for (final f in config.lptFiles) {
      put('$dir/$f');
    }
    for (final s in [
      'matrix_wnd.bin',
      'ax3_wnd.cwa',
      'ax3_wd.cwa',
      'sens_thigh.csv',
      'ax6_shoe_l.cwa',
      'ax6_shoe_r.cwa',
      'ax6_ankle_l.cwa',
      'ax6_ankle_r.cwa',
    ]) {
      put('$dir/${id}_${visit}_$s');
    }
    put('$dir/polar_hr_polar_h10_20261021-0905.csv');
    put('$dir/polar_ppg_verity_arm_20261021-0905.csv');
    put('$dir/video_cam_room_20261021-0905.mp4');
  }

  VisitCheck visit(List<VisitCheck> checks, String code) => checks.firstWhere((c) => c.visit.code == code);

  test('globs match without case and only whole names', () {
    expect(globToRegExp('R4H008_D0_*.cwa').hasMatch('r4h008_d0_ax3_wd.CWA'), isTrue);
    expect(globToRegExp('R4H008_D0_ax3_wd.cwa').hasMatch('R4H008_D0_ax3_wd.cwa.bak'), isFalse);
    expect(globToRegExp('a.b').hasMatch('axb'), isFalse);
  });

  test('a participant without folder: every visit without folder, Day 0 next', () async {
    final checks = await FolderChecker(config).checkParticipant(root.path, 'R4H008');
    expect(checks.every((c) => !c.folderExists), isTrue);
    expect(deducePhase(config, consented: true, checks: checks).kind, PhaseKind.labVisitPending);
    expect(deducePhase(config, consented: true, checks: checks).visit!.code, 'D0');
    expect(deducePhase(config, consented: false, checks: checks).kind, PhaseKind.noConsent);
  });

  test('a complete Day 0 puts the participant in free living', () async {
    fullLabVisit('R4H008', 'D0');
    final checks = await FolderChecker(config).checkParticipant(root.path, 'R4H008', consent: {'ci_video': '1'});
    final d0 = visit(checks, 'D0');
    expect(
      d0.complete,
      isTrue,
      reason: d0.slots.where((s) => s.status != SlotStatus.ok).map((s) => s.slot.id).join(','),
    );
    expect(d0.unexpected, isEmpty);
    expect(deducePhase(config, consented: true, checks: checks).kind, PhaseKind.freeLiving);
  });

  test('missing, empty and unrenamed files are reported', () async {
    fullLabVisit('R4H008', 'D0');
    File(p.join(root.path, 'R4H008', 'D0', 'R4H008_D0_ax3_wd.cwa')).deleteSync();
    File(p.join(root.path, 'R4H008', 'D0', 'R4H008_D0_ax6_shoe_l.cwa')).writeAsBytesSync([]);
    put('R4H008/D0/6012345_0000000001.cwa');
    put('R4H008/D0/dispositivos.csv');
    final d0 = visit(
      await FolderChecker(config).checkParticipant(root.path, 'R4H008', consent: {'ci_video': '1'}),
      'D0',
    );
    SlotStatus st(String id) => d0.slots.firstWhere((s) => s.slot.id == id).status;
    expect(st('ax3_wd'), SlotStatus.missing);
    expect(st('ax6_shoe_l'), SlotStatus.empty);
    expect(st('ax3_wnd'), SlotStatus.ok);
    expect(d0.missingCount, 2);
    expect(d0.unexpected.map((f) => f.name), ['6012345_0000000001.cwa']);
  });

  test('the video is not expected without permission', () async {
    fullLabVisit('R4H008', 'D0');
    File(p.join(root.path, 'R4H008', 'D0', 'video_cam_room_20261021-0905.mp4')).deleteSync();
    final d0 = visit(
      await FolderChecker(config).checkParticipant(root.path, 'R4H008', consent: {'ci_video': '0'}),
      'D0',
    );
    expect(d0.slots.firstWhere((s) => s.slot.id == 'cam_room').status, SlotStatus.notExpected);
    expect(d0.complete, isTrue);
  });

  test('a second session of the same visit counts with the first', () async {
    fullLabVisit('R4H008', 'D0');
    File(p.join(root.path, 'R4H008', 'D0', 'polar_hr_polar_h10_20261021-0905.csv')).deleteSync();
    put('R4H008/D0_20261021-1030/polar_hr_polar_h10_20261021-1030.csv');
    final d0 = visit(
      await FolderChecker(config).checkParticipant(root.path, 'R4H008', consent: {'ci_video': '1'}),
      'D0',
    );
    expect(d0.folders, ['D0', 'D0_20261021-1030']);
    expect(d0.slots.firstWhere((s) => s.slot.id == 'polar_h10').status, SlotStatus.ok);
  });

  test('free-living files go to their own folder, FL', () async {
    fullLabVisit('R4H008', 'D0');
    fullLabVisit('R4H008', 'D8');
    for (final s in ['matrix_wnd.bin', 'sens_thigh.csv', 'ax6_ankle_l.cwa', 'ax6_ankle_r.cwa']) {
      put('R4H008/FL/R4H008_FL_$s');
    }
    final checks = await FolderChecker(config).checkParticipant(root.path, 'R4H008', consent: {'ci_video': '1'});
    for (final c in checks) {
      expect(c.complete, isTrue, reason: c.visit.code);
      expect(c.unexpected, isEmpty, reason: c.visit.code);
    }
    expect(deducePhase(config, consented: true, checks: checks).kind, PhaseKind.complete);

    File(p.join(root.path, 'R4H008', 'FL', 'R4H008_FL_ax6_ankle_r.cwa')).deleteSync();
    final again = await FolderChecker(config).checkParticipant(root.path, 'R4H008', consent: {'ci_video': '1'});
    expect(visit(again, 'FL').missingCount, 1);
    expect(deducePhase(config, consented: true, checks: again).kind, PhaseKind.filesMissing);
  });

  test('REDCap rows of several events become one participant each, in number order', () {
    final merged = mergeRecords([
      {'record_id': '10', 'redcap_event_name': 'da_0__visita_inici_arm_1', 'ci': '1', 'ci_video': ''},
      {'record_id': '10', 'redcap_event_name': 'da_8__visita_final_arm_1', 'ci': '', 'ci_video': '1'},
      {'record_id': '9', 'redcap_event_name': 'da_0__visita_inici_arm_1', 'ci': '0'},
      {'record_id': '', 'ci': '1'},
    ]);
    expect(merged.map((r) => r.recordId), ['9', '10']);
    expect(merged[1].fields, {'ci': '1', 'ci_video': '1'});
    expect(merged[0].field('ci_video'), '');
  });

  test('a study of free living only: no programs, phase free living until the files are there', () async {
    final only = StudyConfig.parse('''
study: VIDA
id_prefix: FLO
participant_label: '{prefix}_{id}'
sessions_root: C:\\x
redcap: {url: 'https://r/api/', consent_field: ci}
slots:
  ax3_wnd: {device: AX3, site: wrist, files: ['{prefix}_{id}_{visit}_{slot}.cwa']}
visits:
  - {code: S1, kind: free_living, slots: [ax3_wnd]}
''');
    expect(only.uses('lpt'), isFalse);
    var checks = await FolderChecker(only).checkParticipant(root.path, '4');
    expect(deducePhase(only, consented: true, checks: checks).kind, PhaseKind.freeLiving);
    put('FLO_4/S1/FLO_4_S1_ax3_wnd.cwa');
    checks = await FolderChecker(only).checkParticipant(root.path, '4');
    expect(deducePhase(only, consented: true, checks: checks).kind, PhaseKind.complete);
  });

  test('a folder that cannot be reached counts as missing, without throwing', () async {
    expect(await folderExists(p.join(root.path, 'nope')), isFalse);
    expect(await folderExists(root.path), isTrue);
    final checks = await FolderChecker(config).checkParticipant(p.join(root.path, 'nope'), 'R4H008');
    expect(checks.every((c) => !c.folderExists), isTrue);
  });
}
