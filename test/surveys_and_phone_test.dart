import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:study_hub/redcap/redcap_client.dart';
import 'package:study_hub/study/phone_devices.dart';
import 'package:study_hub/study/study_config.dart';
import 'package:study_hub/study/visit_plan.dart';

import 'study_config_test.dart' show loadRun4health;

void main() {
  final config = loadRun4health();
  final d0 = config.visits.firstWhere((v) => v.code == 'D0');
  final fl = config.visits.firstWhere((v) => v.code == 'FL');
  final d8 = config.visits.firstWhere((v) => v.code == 'D8');

  test('RUN4HEALTH: questionnaires per visit, digital consent and the phone devices', () {
    expect(d0.surveys, ['sociodemographics', 'supplements_inventory']);
    expect(d8.surveys, ['psqi_sleep_quality', 'app_usability', 'free_living_followup']);
    expect(fl.surveys, isEmpty);
    expect(config.enrolment!.digitalConsentInstrument, 'consent_and_inclusion_crit');
    expect(config.eventOf(d8), 'da_8__visita_final_arm_1');
    // Free living takes the event of the visit that hands its units out.
    expect(config.eventOf(fl), 'da_0__visita_inici_arm_1');
    final phone = config.phoneDevices!;
    expect(phone.fields.first, ('device_1', 'ref_dispositivo1'));
    expect(phone.alsoSet, {'enable_non_wear': '1'});
    expect(config.referencedRedcapFields, containsAll(['device_4_ref', 'enable_non_wear']));
  });

  test('preparing free living writes the units for the phone app, as LPT names them', () {
    final plan = VisitPlan.build(config, 'R4H001', fl, consent: {'ci': '1'});
    for (final s in plan.slots) {
      s.serial = switch (s.slot) {
        'matrix_wnd' => 'M-7',
        'sens_thigh' => 'S-3',
        'ax6_ankle_l' => '12345',
        _ => '',
      };
    }
    final row = phoneDevicesRow(config, config.phoneDevices!, plan, event: plan.redcapEvent)!;
    expect(row, {
      'record_id': 'R4H001',
      'redcap_event_name': 'da_0__visita_inici_arm_1',
      'enable_non_wear': '1',
      'device_1': 'Muñeca no dominante',
      'ref_dispositivo1': 'Matrix · nº M-7 · matrix_wnd',
      'device_2': 'Muslo',
      'device2_ref': 'SENS · nº S-3 · sens_thigh',
      'device_3': 'Tobillo, izquierda',
      'device_3_ref': 'AX6 · nº 12345 · ax6_ankle_l',
      'device_4': 'Tobillo, derecha',
      'device_4_ref': 'AX6 · nº ? · ax6_ankle_r',
    });
    // A laboratory plan takes nothing home.
    expect(phoneDevicesRow(config, config.phoneDevices!, VisitPlan.build(config, 'R4H001', d0)), isNull);
  });

  test('more units than fields: the extra ones are left out', () {
    const phone = PhoneDevicesConfig(fields: [('device_1', 'ref_1')]);
    final plan = VisitPlan.build(config, 'R4H001', fl);
    final row = phoneDevicesRow(config, phone, plan)!;
    expect(row.keys, ['record_id', 'device_1', 'ref_1']);
  });

  test('survey links are plain text; an error is reported in words', () async {
    final sent = <Map<String, String>>[];
    final client = MockClient((request) async {
      final f = request.bodyFields;
      sent.add(f);
      if (f['instrument'] == 'nope') {
        return http.Response(jsonEncode({'error': 'The instrument "nope" is not enabled as a survey'}), 400);
      }
      if (f['content'] == 'surveyQueueLink') return http.Response('https://redcap.example/surveys/?sq=QQ', 200);
      return http.Response('https://redcap.example/surveys/?s=ABC123', 200);
    });
    final redcap = RedcapClient(url: 'https://redcap.example/api/', token: 'T', client: client);
    expect(
      await redcap.surveyLink('R4H001', 'sociodemographics', event: 'da_0__visita_inici_arm_1'),
      'https://redcap.example/surveys/?s=ABC123',
    );
    expect(sent.last['content'], 'surveyLink');
    expect(sent.last['record'], 'R4H001');
    expect(sent.last['event'], 'da_0__visita_inici_arm_1');
    expect(await redcap.surveyQueueLink('R4H001'), 'https://redcap.example/surveys/?sq=QQ');
    await expectLater(
      redcap.surveyLink('R4H001', 'nope'),
      throwsA(isA<RedcapError>().having((e) => e.message, 'message', contains('not enabled as a survey'))),
    );
  });

  test('a survey link that is not a web address is refused', () async {
    final client = MockClient((request) async => http.Response('', 200));
    final redcap = RedcapClient(url: 'https://redcap.example/api/', token: 'T', client: client);
    await expectLater(redcap.surveyLink('R4H001', 'x'), throwsA(isA<RedcapError>()));
  });

  test('the status of each questionnaire comes from its _complete field', () async {
    late Map<String, String> asked;
    final client = MockClient((request) async {
      asked = request.bodyFields;
      return http.Response(
        jsonEncode([
          {
            'record_id': 'R4H001',
            'redcap_repeat_instrument': '',
            'sociodemographics_complete': '2',
            'supplements_inventory_complete': '0',
          },
          {
            'record_id': 'R4H001',
            'redcap_repeat_instrument': 'sensor_log',
            'sociodemographics_complete': '',
            'supplements_inventory_complete': '',
          },
        ]),
        200,
      );
    });
    final redcap = RedcapClient(url: 'https://redcap.example/api/', token: 'T', client: client);
    final status = await redcap.formStatus('R4H001', [
      'sociodemographics',
      'supplements_inventory',
      'psqi_sleep_quality',
    ], event: 'da_0__visita_inici_arm_1');
    expect(status, {'sociodemographics': '2', 'supplements_inventory': '0', 'psqi_sleep_quality': ''});
    expect(asked['events[0]'], 'da_0__visita_inici_arm_1');
    expect(asked.values, contains('psqi_sleep_quality_complete'));
  });

  test('the instruments and their labels', () async {
    final client = MockClient(
      (request) async => http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {'instrument_name': 'sociodemographics', 'instrument_label': 'Sociodemográficos'},
            {'instrument_name': 'app_usability', 'instrument_label': 'MAUQ'},
          ]),
        ),
        200,
      ),
    );
    final redcap = RedcapClient(url: 'https://redcap.example/api/', token: 'T', client: client);
    expect(await redcap.instrumentLabels(), {'sociodemographics': 'Sociodemográficos', 'app_usability': 'MAUQ'});
  });
}
