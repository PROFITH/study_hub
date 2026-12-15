import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:study_hub/redcap/redcap_client.dart';
import 'package:study_hub/redcap/redcap_field.dart';
import 'package:study_hub/ui/new_participant_dialog.dart';

void main() {
  test('a new participant is imported with the chosen ID, only if REDCap does not have it', () async {
    final sent = <Map<String, String>>[];
    final client = MockClient((request) async {
      final f = request.bodyFields;
      sent.add(f);
      if (f['action'] == 'import') return http.Response(jsonEncode(['R4H009']), 200);
      return http.Response(
        jsonEncode([
          {'record_id': 'R4H008'},
          {'record_id': 'R4H008'},
        ]),
        200,
      );
    });
    final redcap = RedcapClient(url: 'https://redcap.example/api/', token: 'T', client: client);
    await redcap.createParticipant('R4H009', {'ci': '1', 'fecha_ci': '2026-12-12'}, event: 'da_0__visita_inici_arm_1');
    final import = sent.last;
    expect(import['content'], 'record');
    expect(import['action'], 'import');
    expect(import['overwriteBehavior'], 'normal');
    expect(import.containsKey('forceAutoNumber'), isFalse);
    expect(jsonDecode(import['data']!), [
      {'record_id': 'R4H009', 'redcap_event_name': 'da_0__visita_inici_arm_1', 'ci': '1', 'fecha_ci': '2026-12-12'},
    ]);

    sent.clear();
    await expectLater(
      redcap.createParticipant('r4h008', {'ci': '1'}),
      throwsA(isA<RedcapError>().having((e) => e.message, 'message', contains('already has'))),
    );
    expect(sent.where((f) => f['action'] == 'import'), isEmpty);
  });

  test('the dictionary gives labels and choices; a missing field is an error', () async {
    final client = MockClient((request) async {
      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            {
              'field_name': 'ci',
              'field_type': 'yesno',
              'field_label': '<b>Consentimiento</b> firmado',
              'required_field': 'y',
            },
            {
              'field_name': 'ci_video',
              'field_type': 'radio',
              'field_label': 'Vídeo',
              'select_choices_or_calculations': '1, Sí | 0, No',
            },
            {
              'field_name': 'fecha_ci',
              'field_type': 'text',
              'field_label': 'Fecha',
              'text_validation_type_or_show_slider_number': 'date_dmy',
            },
          ]),
        ),
        200,
      );
    });
    final redcap = RedcapClient(url: 'https://redcap.example/api/', token: 'T', client: client);
    final fields = await redcap.fieldMetadata(['fecha_ci', 'ci', 'ci_video']);
    expect(fields.map((f) => f.name), ['fecha_ci', 'ci', 'ci_video']);
    expect(fields[0].isDate, isTrue);
    expect(fields[1].label, 'Consentimiento firmado');
    expect(fields[1].required, isTrue);
    expect(fields[1].choices, {'1': 'Yes', '0': 'No'});
    expect(fields[2].choices, {'1': 'Sí', '0': 'No'});
    expect(
      () => redcap.fieldMetadata(['ci', 'nope']),
      throwsA(isA<RedcapError>().having((e) => e.message, 'message', contains('nope'))),
    );
  });

  test('dates go to REDCap as YYYY-MM-DD', () {
    expect(formatRedcapDate(DateTime(2026, 3, 7)), '2026-03-07');
    expect(parseRedcapDate('2026-03-07'), DateTime(2026, 3, 7));
    expect(parseRedcapDate('07-03-2026'), isNull);
    expect(parseRedcapDate('2026-02-30'), isNull);
    expect(parseChoices('1, Sí | 0, No | 2, Otro, con coma'), {'1': 'Sí', '0': 'No', '2': 'Otro, con coma'});
  });

  test('the dictionary goes back whole, as JSON, and REDCap answers how many fields it has', () async {
    late Map<String, String> sent;
    final redcap = RedcapClient(
      url: 'https://redcap.example/api/',
      token: 'T',
      client: MockClient((request) async {
        sent = request.bodyFields;
        return http.Response('2', 200);
      }),
    );
    final n = await redcap.importDictionary([
      {'field_name': 'record_id', 'form_name': 'f'},
      {'field_name': 'sl_initialized', 'form_name': 'sensor_log', 'field_type': 'yesno'},
    ]);
    expect(n, 2);
    expect(sent['content'], 'metadata');
    expect((jsonDecode(sent['data']!) as List).last['field_name'], 'sl_initialized');
  });

  test('survey link and access code come as plain text; status by event', () async {
    final sent = <Map<String, String>>[];
    final redcap = RedcapClient(
      url: 'https://redcap.example/api/',
      token: 'T',
      client: MockClient((request) async {
        final f = request.bodyFields;
        sent.add(f);
        return switch (f['content']) {
          'surveyLink' => http.Response('https://redcap.example/surveys/?s=ABC123', 200),
          'surveyAccessCode' => http.Response('K7XQ2M9P', 200),
          'surveyReturnCode' => http.Response(jsonEncode({'error': 'Save & Return is not enabled'}), 400),
          _ => http.Response(
            jsonEncode([
              {
                'redcap_event_name': 'da_0__visita_inici_arm_1',
                'psqi_sleep_quality_complete': '2',
                'app_usability_complete': '',
              },
              {
                'redcap_event_name': 'da_8__visita_final_arm_1',
                'psqi_sleep_quality_complete': '',
                'app_usability_complete': '0',
              },
            ]),
            200,
          ),
        };
      }),
    );
    expect(
      await redcap.surveyLink('R4H001', 'psqi_sleep_quality', event: 'da_0__visita_inici_arm_1'),
      'https://redcap.example/surveys/?s=ABC123',
    );
    expect(sent.last['instrument'], 'psqi_sleep_quality');
    expect(sent.last['event'], 'da_0__visita_inici_arm_1');
    expect(sent.last['record'], 'R4H001');
    expect(await redcap.surveyAccessCode('R4H001', 'psqi_sleep_quality'), 'K7XQ2M9P');
    expect(sent.last.containsKey('event'), isFalse);
    await expectLater(
      redcap.surveyReturnCode('R4H001', 'psqi_sleep_quality'),
      throwsA(isA<RedcapError>().having((e) => e.message, 'message', contains('Save & Return'))),
    );
    final status = await redcap.formStatus('R4H001', ['psqi_sleep_quality', 'app_usability']);
    expect(status['da_0__visita_inici_arm_1']!['psqi_sleep_quality'], '2');
    expect(status['da_8__visita_final_arm_1']!['app_usability'], '0');
    expect(sent.last['fields[1]'], 'app_usability_complete');
  });
}
