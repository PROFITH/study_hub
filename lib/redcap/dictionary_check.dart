import '../study/study_config.dart';
import 'dictionary.dart';

/// The fields a study needs in REDCap: all of its own dictionary, the
/// fields of an added dictionary, and study_hub's own fields that the
/// configuration names. A name in more than one keeps the first.
class WantedFields {
  final List<DictionaryField> fields;

  /// Fields the configuration names that no dictionary defines.
  final List<String> undefined;
  const WantedFields(this.fields, this.undefined);
}

WantedFields wantedFields(
  StudyConfig config, {
  List<DictionaryField> builtIn = const [],
  List<DictionaryField> studyOwn = const [],
  List<DictionaryField> added = const [],
}) {
  final out = <DictionaryField>[];
  final names = <String>{};
  for (final f in [...studyOwn, ...added]) {
    if (names.add(f.name)) out.add(f);
  }
  final referenced = config.referencedRedcapFields;
  for (final f in builtIn) {
    if (referenced.contains(f.name) && names.add(f.name)) out.add(f);
  }
  return WantedFields(out, [
    for (final r in referenced)
      if (!names.contains(r)) r,
  ]);
}

/// What "Check REDCap dictionary" found.
class DictionaryCheck {
  final String projectTitle;

  /// Null when REDCap did not say.
  final bool? inProduction;
  final bool longitudinal;
  final List<DictionaryField> existing;
  final List<FieldDiff> diffs;

  /// Fields the configuration names that neither REDCap nor any
  /// dictionary has.
  final List<String> undefined;

  /// Things to fix in REDCap's settings or the configuration.
  final List<String> warnings;

  const DictionaryCheck({
    required this.projectTitle,
    required this.inProduction,
    required this.longitudinal,
    required this.existing,
    required this.diffs,
    this.undefined = const [],
    this.warnings = const [],
  });

  List<FieldDiff> of(FieldStatus s) => [
    for (final d in diffs)
      if (d.status == s) d,
  ];

  List<DictionaryField> get toAdd => [for (final d in of(FieldStatus.missing)) d.wanted];

  /// The project's dictionary, untouched, with [toAdd] inserted.
  List<DictionaryField> get merged => mergeDictionary(existing, toAdd);
}

/// Compares and adds the checks that need the whole picture: codes of the
/// slots that the fields lack, forms not in the events where study_hub
/// writes them, the sensor log not repeating.
DictionaryCheck checkDictionary(
  StudyConfig config, {
  required String projectTitle,
  required bool? inProduction,
  required bool longitudinal,
  required List<DictionaryField> existing,
  required WantedFields wanted,
  Map<String, Set<String>>? formsByEvent,
  Map<String, Set<String>>? repeating,
  bool? surveysEnabled,
  List<String> notes = const [],
}) {
  final diffs = compareDictionary(existing, wanted.fields);
  final existingNames = {for (final f in existing) f.name: f};
  final wantedByName = {for (final f in wanted.fields) f.name: f};
  DictionaryField? definition(String name) => existingNames[name] ?? wantedByName[name];

  final warnings = <String>[...notes];
  for (final slot in config.slots.values) {
    for (final e in slot.redcapValues.entries) {
      final f = definition(e.key);
      if (f == null || f.choices.isEmpty) continue;
      if (!f.choices.containsKey(e.value)) {
        warnings.add('Slot ${slot.id}: ${e.key} has no choice ${e.value}.');
      }
    }
  }
  final log = config.sensorLog;
  if (log != null && log.periodField != null) {
    final f = definition(log.periodField!);
    for (final code in log.periodCodes.values) {
      if (f != null && f.choices.isNotEmpty && !f.choices.containsKey(code)) {
        warnings.add('${log.periodField} has no choice $code.');
      }
    }
  }

  final existingForms = {for (final f in existing) f.form};
  final surveyForms = <String, String>{
    ?config.enrolment?.digitalConsentInstrument: 'digital consent',
    for (final v in config.visits)
      for (final i in v.surveys) i: v.label,
  };
  if (surveyForms.isNotEmpty) {
    if (surveysEnabled == false) {
      warnings.add(
        'Surveys are off in this project (Project Setup → Use surveys): the questionnaire links will not work.',
      );
    }
    for (final e in surveyForms.entries) {
      if (!existingForms.contains(e.key)) warnings.add('REDCap has no instrument "${e.key}" (${e.value}).');
    }
    warnings.add(
      'Each questionnaire (${surveyForms.keys.join(', ')}) must be enabled as a survey in Online Designer; '
      '${config.enrolment?.hasDigitalConsent ?? false ? 'the consent one also with the e-Consent framework. ' : ''}'
      'The API cannot check this.',
    );
  }

  if (longitudinal && formsByEvent != null) {
    for (final v in config.visits) {
      final event = config.eventOf(v);
      if (event == null) continue;
      for (final i in v.surveys) {
        if (!(formsByEvent[event] ?? const {}).contains(i)) {
          warnings.add('The form "$i" is not in the event $event (${v.label} questionnaires).');
        }
      }
    }
    final consent = config.enrolment?.digitalConsentInstrument;
    final consentEvent = config.enrolment?.event;
    if (consent != null && consentEvent != null && !(formsByEvent[consentEvent] ?? const {}).contains(consent)) {
      warnings.add('The form "$consent" is not in the event $consentEvent (digital consent).');
    }
    String? formOf(String field) => definition(field)?.form;
    final enrolment = config.enrolment;
    if (enrolment?.event != null) {
      final forms = {for (final f in enrolment!.fields) ?formOf(f)};
      for (final form in forms) {
        if (!(formsByEvent[enrolment.event] ?? const {}).contains(form)) {
          warnings.add(
            'The form "$form" is not in the event ${enrolment.event} (Designate instruments for my events).',
          );
        }
      }
    }
    if (log != null) {
      for (final v in config.labVisits) {
        final event = v.redcapEvent;
        if (event == null) continue;
        if (!(formsByEvent[event] ?? const {}).contains(log.instrument)) {
          warnings.add('The form "${log.instrument}" is not in the event $event (${v.label}).');
        }
      }
    }
  }
  if (log != null && repeating != null) {
    final events = longitudinal ? [for (final v in config.labVisits) ?v.redcapEvent] : [''];
    for (final event in events) {
      if (!(repeating[event] ?? const {}).contains(log.instrument)) {
        warnings.add(
          'The form "${log.instrument}" is not repeating${event.isEmpty ? '' : ' in $event'} '
          '(Project Setup → Repeating instruments and events).',
        );
      }
    }
  }

  return DictionaryCheck(
    projectTitle: projectTitle,
    inProduction: inProduction,
    longitudinal: longitudinal,
    existing: existing,
    diffs: diffs,
    undefined: [
      for (final u in wanted.undefined)
        if (!existingNames.containsKey(u)) u,
    ],
    warnings: warnings,
  );
}
