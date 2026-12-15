import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_hub/study/study_config.dart';

StudyConfig loadRun4health() => StudyConfig.parse(File('assets/studies/run4health.yaml').readAsStringSync());

void main() {
  test('the RUN4HEALTH configuration loads', () {
    final c = loadRun4health();
    expect(c.study, 'RUN4HEALTH');
    expect(c.idPrefix, 'R4H');
    expect(c.visits.map((v) => v.code), ['D0', 'FL', 'D8']);
    expect(c.labVisits.map((v) => v.code), ['D0', 'D8']);
    expect(c.visits[0].slots, hasLength(11));
    expect(c.visits[1].folder, 'FL');
    expect(c.formatId(8), 'R4H008');
    expect(c.formatId(1234), 'R4H1234');
    for (final typed in ['8', 'R4H_8', 'r4h8', 'R4H008', ' R4H0008 ']) {
      expect(c.canonicalId(typed), 'R4H008', reason: typed);
    }
    expect(c.numberOf('X12'), isNull);
    expect(c.canonicalId('test'), 'test');
    expect(c.nextId(['R4H001', '7', 'R4H_3', 'test']), 'R4H008');
    expect(c.nextId([]), 'R4H001');
    expect(c.idFromFolder('R4H008'), 'R4H008');
    expect(c.idFromFolder('R4H_8'), 'R4H008');
    expect(c.idFromFolder('installers'), isNull);
    expect(c.visits[0].redcapEvent, 'da_0__visita_inici_arm_1');
    expect(c.slots['cam_room']!.requiresConsent, 'ci_video');
    expect(c.slots['polar_h10']!.writtenByLpt, isTrue);
    expect(c.enrolment!.event, 'da_0__visita_inici_arm_1');
    expect(c.enrolment!.fields, ['ci', 'fecha_ci', 'ci_video', 'ci_api', 'ci_future_use']);
    expect(c.enrolment!.requiredYes, ['ci']);
    expect(c.uses('omgui'), isTrue);
    expect(c.visits[0].surveys, ['sociodemographics', 'supplements_inventory', 'psqi_sleep_quality']);
    expect(c.visits[2].surveys, ['app_usability']);
    expect(c.visits[1].surveys, isEmpty);
    expect(c.links.single.url, 'https://app.sens.dk');
  });

  test('the RUN4HEALTH slots are those of the LPT protocols', () {
    final c = loadRun4health();
    for (final name in ['run4health_base', 'run4health_day8_base']) {
      // The sensor list of "RUN4HEALTH (base)" and its day 8 (lab_protocol_timer/assets/protocols).
      const lptSensors = [
        'matrix_wnd',
        'ax3_wnd',
        'ax3_wd',
        'sens_thigh',
        'ax6_shoe_l',
        'ax6_shoe_r',
        'ax6_ankle_l',
        'ax6_ankle_r',
        'polar_h10',
        'verity_arm',
        'cam_room',
      ];
      final visit = c.visits.firstWhere((v) => v.lptProtocol == name);
      expect(visit.slots, lptSensors, reason: name);
    }
  });

  test('file names follow the pattern of the protocols', () {
    final c = loadRun4health();
    final d0 = c.visits.first;
    expect(c.participantFolderName('R4H008'), 'R4H008');
    expect(c.patternsFor(c.slots['ax6_ankle_l']!, 'R4H003', d0), ['R4H003_D0_ax6_ankle_l.cwa']);
    expect(c.patternsFor(c.slots['matrix_wnd']!, 'R4H003', d0), ['R4H003_D0_matrix_wnd.bin']);
    expect(c.patternsFor(c.slots['polar_h10']!, 'R4H003', d0), ['polar_*_polar_h10_*.csv']);
  });

  test('errors say what is wrong', () {
    expect(() => StudyConfig.parse(''), throwsA(isA<StudyConfigError>()));
    expect(
      () => StudyConfig.parse('''
study: X
id_prefix: X
sessions_root: C:\\x
redcap: {url: 'https://r/api/', consent_field: ci}
slots:
  a: {device: AX3, files: ['{slot}.cwa']}
visits:
  - {code: D0, slots: [a, b]}
'''),
      throwsA(isA<StudyConfigError>().having((e) => e.message, 'message', contains('"b"'))),
    );
  });

  test('Windows variables are expanded without case', () {
    expect(
      expandWindowsVariables(r'%USERPROFILE%\Desktop\RUN4HEALTH\data', {'UserProfile': r'C:\Users\lab'}),
      r'C:\Users\lab\Desktop\RUN4HEALTH\data',
    );
    expect(expandWindowsVariables(r'%NOPE%\x', {}), r'%NOPE%\x');
  });
}
