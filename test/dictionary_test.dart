import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_hub/redcap/dictionary.dart';
import 'package:study_hub/redcap/dictionary_check.dart';
import 'package:study_hub/study/study_config.dart';

import 'study_config_test.dart' show loadRun4health;

DictionaryField field(String name, String form, String type, {String choices = '', String validation = ''}) =>
    DictionaryField({
      'field_name': name,
      'form_name': form,
      'field_type': type,
      'field_label': name,
      'select_choices_or_calculations': choices,
      'text_validation_type_or_show_slider_number': validation,
    });

void main() {
  final config = loadRun4health();
  final builtIn = dictionaryFromCsv(File('assets/redcap/study_hub_fields.csv').readAsStringSync());
  final own = dictionaryFromCsv(File('assets/studies/run4health_fields.csv').readAsStringSync());

  test('CSV: quotes, commas, line breaks and accents survive a round trip', () {
    final f = field('q1', 'form_a', 'radio', choices: '1, Sí | 2, No, nunca');
    f.values['field_label'] = 'Una "pregunta"\nen dos líneas';
    final back = dictionaryFromCsv(dictionaryToCsv([f]));
    expect(back.single.values, f.values);
    expect(back.single.choices, {'1': 'Sí', '2': 'No, nunca'});
    expect(() => dictionaryFromCsv('a,b\n1,2\n'), throwsA(isA<DictionaryError>()));
  });

  test('the bundled dictionaries define every field the RUN4HEALTH configuration names', () {
    final wanted = wantedFields(config, builtIn: builtIn, studyOwn: own);
    expect(wanted.undefined, isEmpty);
    final names = wanted.fields.map((f) => f.name).toSet();
    expect(names, containsAll(['record_id', 'ci', 'sl_device', 'sl_location', 'sl_serial', 'sl_file']));
    // study_hub's fields the configuration does not name are not asked for.
    expect(names.contains('sl_valid_hours'), isFalse);
  });

  test('missing fields are added after their form; existing ones are never changed', () {
    final existing = [
      field('record_id', 'consent_and_inclusion_crit', 'text'),
      field('ci', 'consent_and_inclusion_crit', 'yesno'),
      field('sl_device', 'sensor_log', 'dropdown', choices: '1, AX3 | 2, AX6'),
      field('sl_serial', 'sensor_log', 'text', validation: 'integer'),
      field('other', 'other_form', 'text'),
    ];
    final wanted = [
      field('sl_device', 'sensor_log', 'radio', choices: '1, A | 2, B'),
      field('sl_serial', 'sensor_log', 'text'),
      field('sl_initialized', 'sensor_log', 'yesno'),
      field('psqi_1', 'psqi', 'radio', choices: '0, No | 1, Yes'),
      field('ci', 'other_form', 'yesno'),
    ];
    final diffs = {for (final d in compareDictionary(existing, wanted)) d.wanted.name: d};
    // Radio and dropdown take the same codes; labels may differ.
    expect(diffs['sl_device']!.status, FieldStatus.same);
    expect(diffs['sl_serial']!.status, FieldStatus.conflict);
    expect(diffs['ci']!.status, FieldStatus.conflict);
    expect(diffs['sl_initialized']!.status, FieldStatus.missing);

    final merged = mergeDictionary(existing, [diffs['sl_initialized']!.wanted, diffs['psqi_1']!.wanted]);
    expect(merged.map((f) => f.name), [
      'record_id',
      'ci',
      'sl_device',
      'sl_serial',
      'sl_initialized',
      'other',
      'psqi_1',
    ]);
    for (final e in existing) {
      expect(merged.firstWhere((m) => m.name == e.name).values, e.values, reason: e.name);
    }
    expect(mergeDictionary(existing, [field('ci', 'x', 'text')]), hasLength(existing.length));
  });

  test('missing choice codes, forms out of their event and a sensor log that does not repeat are reported', () {
    final existing = [
      ...own,
      for (final f in builtIn)
        if (f.name == 'sl_location')
          field('sl_location', 'sensor_log', 'dropdown', choices: '1, Wrist | 2, Wrist D')
        else
          f,
    ];
    final check = checkDictionary(
      config,
      projectTitle: 'test',
      inProduction: true,
      longitudinal: true,
      existing: existing,
      wanted: wantedFields(config, builtIn: builtIn, studyOwn: own),
      formsByEvent: {
        'da_0__visita_inici_arm_1': {
          'consent_and_inclusion_crit',
          'sensor_log',
          'sociodemographics',
          'supplements_inventory',
        },
        'da_8__visita_final_arm_1': {},
      },
      repeating: {
        'da_0__visita_inici_arm_1': {'sensor_log'},
      },
      surveysEnabled: false,
    );
    expect(check.of(FieldStatus.conflict).single.wanted.name, 'sl_location');
    expect(check.warnings.where((w) => w.contains('sl_location has no choice')), isNotEmpty);
    expect(
      check.warnings.where((w) => w.contains('"sensor_log" is not in the event da_8__visita_final_arm_1')),
      hasLength(1),
    );
    expect(
      check.warnings.where((w) => w.contains('not in the event da_8__visita_final_arm_1 (Day 8 questionnaires)')),
      isEmpty,
    );
    expect(check.warnings.where((w) => w.contains('da_0') && w.contains('questionnaires')), isEmpty);
    expect(check.warnings.where((w) => w.contains('Surveys are off')), hasLength(1));
    expect(check.warnings.where((w) => w.contains('e-Consent framework')), hasLength(1));
    expect(check.warnings.where((w) => w.contains('not repeating in da_8__visita_final_arm_1')), hasLength(1));
  });

  test('a visit that lists its surveys: those out of its event are reported', () {
    final yaml = File('assets/studies/run4health.yaml')
        .readAsStringSync()
        .replaceFirst('lpt_protocol: run4health_day8_base', 'lpt_protocol: x\n    surveys: [app_usability]');
    final listed = StudyConfig.parse(yaml);
    expect(listed.visits.last.surveys, ['app_usability']);
    final check = checkDictionary(
      listed,
      projectTitle: 'test',
      inProduction: false,
      longitudinal: true,
      existing: own,
      wanted: wantedFields(listed, builtIn: builtIn, studyOwn: own),
      formsByEvent: const {'da_8__visita_final_arm_1': {}},
    );
    expect(check.warnings, contains('REDCap has no instrument "app_usability" (Day 8).'));
    expect(
      check.warnings,
      contains('The form "app_usability" is not in the event da_8__visita_final_arm_1 (Day 8 questionnaires).'),
    );
  });

  test('a dictionary to add with bad or repeated names is refused', () {
    expect(
      invalidNames([field('ok_1', 'f', 'text'), field('Bad', 'f', 'text'), field('ok_1', 'f', 'text')]),
      hasLength(2),
    );
  });
}
