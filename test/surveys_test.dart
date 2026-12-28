import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_hub/hub_controller.dart';
import 'package:study_hub/redcap/redcap_client.dart';

void main() {
  testWidgets('surveys come from REDCap: the forms of the event that give a survey link', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final c = HubController();
    await tester.runAsync(() => c.chooseStudy(HubController.bundledExample));
    final asked = <String>[];
    c.clientForTests = () => RedcapClient(
      url: 'https://redcap.example/api/',
      token: 'T',
      client: MockClient((request) async {
        final f = request.bodyFields;
        switch (f['content']) {
          case 'instrument':
            return http.Response(
              jsonEncode([
                {'instrument_name': 'consent_and_inclusion_crit', 'instrument_label': 'Consent'},
                {'instrument_name': 'psqi_sleep_quality', 'instrument_label': 'PSQI'},
                {'instrument_name': 'sensor_log', 'instrument_label': 'Sensor log'},
                {'instrument_name': 'app_usability', 'instrument_label': 'Usability'},
              ]),
              200,
            );
          case 'project':
            return http.Response(jsonEncode({'is_longitudinal': '1', 'surveys_enabled': '1'}), 200);
          case 'formEventMapping':
            return http.Response(
              jsonEncode([
                for (final form in ['consent_and_inclusion_crit', 'psqi_sleep_quality', 'sensor_log'])
                  {'unique_event_name': 'da_0__visita_inici_arm_1', 'form': form},
                {'unique_event_name': 'da_8__visita_final_arm_1', 'form': 'app_usability'},
              ]),
              200,
            );
          case 'record':
            return http.Response(
              jsonEncode([
                {'redcap_event_name': 'da_0__visita_inici_arm_1', 'psqi_sleep_quality_complete': '0'},
              ]),
              200,
            );
          case 'surveyLink':
            asked.add(f['instrument']!);
            return f['instrument'] == 'psqi_sleep_quality'
                ? http.Response('https://redcap.example/surveys/?s=P1', 200)
                : http.Response(jsonEncode({'error': 'not enabled as a survey'}), 400);
          case 'surveyAccessCode':
            return http.Response('AB12CD34', 200);
          case 'surveyReturnCode':
            return http.Response('RET99', 200);
        }
        return http.Response('{}', 404);
      }),
    );
    final d0 = c.config!.visits.first;
    final surveys = (await tester.runAsync(() => c.surveysFor('R4H001', d0)))!;
    // The consent is a survey too, but it has its own button.
    expect(asked, ['psqi_sleep_quality']);
    expect(surveys, hasLength(1));
    final s = surveys.single;
    expect(s.label, 'PSQI');
    expect(s.link, 'https://redcap.example/surveys/?s=P1');
    expect(s.accessCode, 'AB12CD34');
    expect(s.state, '0');
    expect(s.returnCode, 'RET99');
  });
}
