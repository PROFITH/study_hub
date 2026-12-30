import 'package:yaml/yaml.dart';

/// Why a study configuration could not be read, in words for the technician.
class StudyConfigError implements Exception {
  final String message;
  const StudyConfigError(this.message);

  @override
  String toString() => message;
}

/// A place on the body (or in the room) where a device goes, with the files
/// it must leave in the visit folder.
class SlotConfig {
  final String id;
  final String device;
  final String site;

  /// File name patterns, with the placeholders of the study configuration.
  final List<String> files;

  /// `lpt` when lab_protocol_timer writes the files itself (Polar, video);
  /// null when the technician downloads and renames them.
  final String? writtenBy;

  /// A REDCap field that must be `1` for the files to be expected (the video
  /// needs the participant's permission).
  final String? requiresConsent;

  /// Settings to program, when the device is programmed.
  final num? samplingHz;
  final num? rangeG;

  /// Gyroscope range (°/s) of an AX6 or other unit with a gyroscope; null
  /// for accelerometer only.
  final int? gyroDps;

  /// The slot's own values in the sensor log (device, location, side codes).
  final Map<String, String> redcapValues;

  /// How the participant's phone app names the unit in its non-wear log
  /// (`Tobillo, izquierda`); the site when not set.
  final String? phoneName;

  const SlotConfig({
    required this.id,
    required this.device,
    required this.site,
    required this.files,
    this.writtenBy,
    this.requiresConsent,
    this.samplingHz,
    this.rangeG,
    this.gyroDps,
    this.redcapValues = const {},
    this.phoneName,
  });

  bool get writtenByLpt => writtenBy == 'lpt';

  /// An Axivity unit study_hub can program over USB.
  bool get isAxivity => device == 'AX3' || device == 'AX6';
}

enum VisitKind { lab, freeLiving }

/// A laboratory visit or a free-living period.
class VisitConfig {
  /// Code used in file names (`D0`, `VL`).
  final String code;
  final String label;
  final VisitKind kind;

  /// Folder of the visit inside the participant's folder; for a free-living
  /// period, the folder of the visit where its devices are downloaded.
  final String folder;
  final String? redcapEvent;
  final String? lptProtocol;
  final List<String> slots;

  /// Only these surveys at this visit. Empty: every instrument of the
  /// visit's event that REDCap has enabled as a survey.
  final List<String> surveys;

  const VisitConfig({
    required this.code,
    required this.label,
    required this.kind,
    required this.folder,
    required this.slots,
    this.redcapEvent,
    this.lptProtocol,
    this.surveys = const [],
  });

  bool get isLab => kind == VisitKind.lab;
}

/// Where "Prepare (visit)" writes one row per unit: a repeating instrument
/// and the fields that take each part of the plan.
class SensorLogConfig {
  final String instrument;
  final String? serialField;
  final String? samplingHzField;
  final String? rangeGField;

  /// The field that tells one unit's row from another's (the file name).
  final String fileField;
  final String? periodField;

  /// Period (`lab`, `free_living`) → code.
  final Map<String, String> periodCodes;

  /// Optional: yes/no field for "unit set up", and when it was.
  final String? initializedField;
  final String? initializedAtField;

  const SensorLogConfig({
    required this.instrument,
    required this.fileField,
    this.serialField,
    this.samplingHzField,
    this.rangeGField,
    this.periodField,
    this.periodCodes = const {},
    this.initializedField,
    this.initializedAtField,
  });
}

/// What "New participant" fills in REDCap.
class EnrolmentConfig {
  /// Event the fields belong to (longitudinal projects).
  final String? event;
  final List<String> fields;

  /// Fields that must be `1` (yes) to create the participant.
  final List<String> requiredYes;

  /// The consent survey (REDCap e-Consent) the participant signs on screen;
  /// null when consent is only signed on paper.
  final String? digitalConsentInstrument;

  const EnrolmentConfig({
    this.event,
    this.fields = const [],
    this.requiredYes = const [],
    this.digitalConsentInstrument,
  });

  bool get hasDigitalConsent => digitalConsentInstrument != null;
}

/// Where `Prepare (free living)` writes the units the participant takes
/// home, so the phone app (healthy_tracker) lists them in its non-wear log
/// before the laboratory session ends: a name field and a reference field
/// per unit, in a form that is not repeating (`onboarding_config`).
class PhoneDevicesConfig {
  /// Name field and reference field of each place, in order.
  final List<(String, String)> fields;

  /// Text of each reference: `{device}`, `{serial}` and `{slot}` are
  /// replaced. The default is LPT's, so both write the same.
  final String reference;

  /// Other fields set at the same time (`enable_non_wear: 1`).
  final Map<String, String> alsoSet;

  const PhoneDevicesConfig({required this.fields, this.reference = defaultReference, this.alsoSet = const {}});

  static const defaultReference = '{device} · nº {serial} · {slot}';
}

class RedcapFieldsConfig {
  final String url;
  final List<String> fields;
  final String consentField;
  final String? consentDateField;

  /// The study's own fields in REDCap's dictionary format (a CSV beside
  /// this file, or bundled with the app): "Check REDCap dictionary" adds
  /// those REDCap lacks. study_hub's own fields (sensor_log) come with it.
  final String? dictionary;

  const RedcapFieldsConfig({
    required this.url,
    required this.fields,
    required this.consentField,
    this.consentDateField,
    this.dictionary,
  });
}

/// How study_hub programs the Axivity units (AX3, AX6) of a visit: the
/// same settings as the "Recording Settings" of OmGui in the device guide.
/// Sampling rate, ranges and gyroscope come from each slot.
class AxivityConfig {
  /// Below this battery (%) a unit waits on the charger before being
  /// programmed (the technician can program it anyway).
  final int minBattery;

  /// Start of the recording from the appointment (-1 h: an hour before).
  final Duration start;

  /// End of the recording from the appointment: units worn in the
  /// laboratory and units handed out for free living.
  final Duration labStop;
  final Duration freeLivingStop;

  /// "Flash during recording": the LED blinks green while it records.
  final bool flash;

  /// Recording Session ID, numbers only: `{n}` is the participant's number.
  final String sessionId;

  /// Study and subject fields (OmGui's short names: `_c` study centre,
  /// `_s` study code, `_so` operator, `_sc` subject code, `_p` site,
  /// `_n` notes). Placeholders: {participant}, {id}, {n}, {visit},
  /// {slot}, {site}, {device}, {operator}.
  final Map<String, String> metadata;

  /// Other folders where downloads may be (OmGui's working folder), besides
  /// the participants' folders and the server copy: before erasing a unit
  /// that has data, study_hub looks there for a copy of it.
  final List<String> downloadFolders;

  const AxivityConfig({
    this.minBattery = 85,
    this.start = const Duration(hours: -1),
    this.labStop = const Duration(hours: 8),
    this.freeLivingStop = const Duration(days: 9),
    this.flash = false,
    this.sessionId = '{n}',
    this.metadata = const {'_sc': '{participant}'},
    this.downloadFolders = const [],
  });

  /// `-1h`, `+8h`, `9d`, `30m`, `90` (minutes).
  static Duration parseOffset(String text) {
    final m = RegExp(r'^\s*([+-]?)\s*(\d+(?:\.\d+)?)\s*([dhm]?)\s*$').firstMatch(text);
    if (m == null) throw StudyConfigError('"$text" is not a time offset (examples: -1h, 8h, 9d).');
    final value = double.parse(m[2]!) * (m[1] == '-' ? -1 : 1);
    final minutes = switch (m[3]) {
      'd' => value * 24 * 60,
      'h' => value * 60,
      _ => value,
    };
    return Duration(seconds: (minutes * 60).round());
  }
}

/// The SENS Cloud project of the study, for "SENS" (create the participant,
/// turn the sensor on, download). The API key is typed on each computer.
class SensConfig {
  /// Name of the SENS project; empty: the only one the key reaches.
  final String project;

  /// Name of the participant in SENS: `{participant}` and `{visit}` (the
  /// laboratory visit where the sensor is put on).
  final String participant;
  final String timezone;

  const SensConfig({this.project = '', this.participant = '{participant}_{visit}', this.timezone = 'Europe/Madrid'});
}

/// A web page the study uses (the SENS web app), shown as a button.
class StudyLink {
  final String label;
  final String url;
  const StudyLink(this.label, this.url);
}

/// Everything study_hub needs to know about one study: folders, visits,
/// sensor slots and the files each one leaves.

class StudyConfig {
  final String study;
  final String idPrefix;

  /// Programs the study uses (`lpt`, `saves`, `omgui`): only theirs are shown.
  final List<String> tools;

  /// Web pages the study uses, opened in the browser.
  final List<StudyLink> links;
  final String sessionsRoot;
  final String? serverRoot;

  /// Format of the participant ID, which is also the REDCap record_id:
  /// `{prefix}{n:3}` gives R4H001. `{n}` is the participant's number,
  /// `{n:3}` the number with zeros up to 3 digits.
  final String participantId;

  /// Name of the participant's folder and start of their file names
  /// (`{participant}` in the patterns); usually just `{id}`.
  final String participantLabel;
  final RedcapFieldsConfig redcap;

  /// Null: the study does not enrol from study_hub.
  final EnrolmentConfig? enrolment;

  /// Null: preparing a visit only writes the plan file.
  final SensorLogConfig? sensorLog;

  /// Null: the free-living units are not written for the phone app.
  final PhoneDevicesConfig? phoneDevices;

  /// How the Axivity units are programmed; the defaults if not set.
  final AxivityConfig axivity;

  /// Null: the study does not use the SENS Cloud API.
  final SensConfig? sens;
  final List<String> lptFiles;

  /// Patterns of files that may be in a folder without being an error.
  final List<String> ignoreFiles;
  final Map<String, SlotConfig> slots;
  final List<VisitConfig> visits;

  const StudyConfig({
    required this.study,
    required this.idPrefix,
    this.tools = const [],
    this.links = const [],
    required this.sessionsRoot,
    this.participantId = '{n}',
    required this.participantLabel,
    required this.redcap,
    this.enrolment,
    this.sensorLog,
    this.phoneDevices,
    this.axivity = const AxivityConfig(),
    this.sens,
    required this.lptFiles,
    this.ignoreFiles = const [],
    required this.slots,
    required this.visits,
    this.serverRoot,
  });

  bool uses(String tool) => tools.contains(tool);

  /// The laboratory visit right before a free-living [period], where its
  /// units are handed out; null if there is none.
  VisitConfig? handedOutAt(VisitConfig period) {
    final i = visits.indexOf(period);
    for (var j = i - 1; j >= 0; j--) {
      if (visits[j].isLab) return visits[j];
    }
    return null;
  }

  List<VisitConfig> get labVisits => [
    for (final v in visits)
      if (v.isLab) v,
  ];

  /// Every REDCap field the configuration names: read, filled in at
  /// enrolment, written in the sensor log, or the codes of the slots.
  Set<String> get referencedRedcapFields => {
    ...redcap.fields,
    ?redcap.consentDateField,
    redcap.consentField,
    ...?enrolment?.fields,
    if (sensorLog case final log?) ...[
      ?log.serialField,
      ?log.samplingHzField,
      ?log.rangeGField,
      log.fileField,
      ?log.periodField,
      ?log.initializedField,
      ?log.initializedAtField,
    ],
    for (final s in slots.values) ...s.redcapValues.keys,
    if (phoneDevices case final phone?) ...[
      for (final (name, reference) in phone.fields) ...[name, reference],
      ...phone.alsoSet.keys,
    ],
  };

  /// The REDCap event of a visit: its own, or for a free-living period the
  /// one of the visit that hands its units out.
  String? eventOf(VisitConfig visit) => visit.isLab ? visit.redcapEvent : handedOutAt(visit)?.redcapEvent;

  static final _numberSlot = RegExp(r'\{n(?::(\d+))?\}');

  /// The ID of participant number [n] (`R4H001`).
  String formatId(int n) => participantId
      .replaceAll('{prefix}', idPrefix)
      .replaceAllMapped(_numberSlot, (m) => n.toString().padLeft(int.tryParse(m[1] ?? '') ?? 0, '0'));

  /// The participant's number in [id], or null if [id] is not in the
  /// study's format. Also reads a bare number or `<prefix>_<number>`, as
  /// they were typed before the format existed.
  int? numberOf(String id) {
    final text = id.trim();
    final parts = participantId.replaceAll('{prefix}', idPrefix).split(_numberSlot);
    final pattern = RegExp('^${parts.map(RegExp.escape).join(r'(\d+)')}\$', caseSensitive: false);
    final m =
        pattern.firstMatch(text) ??
        RegExp('^(?:${RegExp.escape(idPrefix)}_?)?(\\d+)\$', caseSensitive: false).firstMatch(text);
    return m == null ? null : int.tryParse(m[1]!);
  }

  /// The ID as the study writes it: `8`, `R4H_8` and `R4H008` are all
  /// R4H008. An ID that has no number stays as it is.
  String canonicalId(String recordId) {
    final n = numberOf(recordId);
    return n == null ? recordId.trim() : formatId(n);
  }

  /// The ID that follows the highest number in [existing].
  String nextId(Iterable<String> existing) {
    var max = 0;
    for (final id in existing) {
      final n = numberOf(id);
      if (n != null && n > max) max = n;
    }
    return formatId(max + 1);
  }

  /// Name of a participant's folder, also the start of their files.
  String participantFolderName(String recordId) =>
      participantLabel.replaceAll('{prefix}', idPrefix).replaceAll('{id}', recordId);

  /// The participant ID in a folder name, or null if the folder is not a
  /// participant's.
  String? idFromFolder(String folderName) {
    final parts = participantLabel.replaceAll('{prefix}', idPrefix).split('{id}');
    if (parts.length != 2) return null;
    final m = RegExp(
      '^${RegExp.escape(parts[0])}(.+)${RegExp.escape(parts[1])}\$',
      caseSensitive: false,
    ).firstMatch(folderName);
    if (m == null || numberOf(m[1]!) == null) return null;
    return canonicalId(m[1]!);
  }

  /// The file name patterns of [slot] for one participant and visit, with
  /// every placeholder but `*` filled in.
  List<String> patternsFor(SlotConfig slot, String recordId, VisitConfig visit) => [
    for (final p in slot.files)
      p
          .replaceAll('{participant}', participantFolderName(recordId))
          .replaceAll('{prefix}', idPrefix)
          .replaceAll('{id}', recordId)
          .replaceAll('{visit}', visit.code)
          .replaceAll('{slot}', slot.id),
  ];

  factory StudyConfig.parse(String yamlText) {
    final Object? doc;
    try {
      doc = loadYaml(yamlText);
    } on YamlException catch (e) {
      throw StudyConfigError('The study configuration is not valid YAML: ${e.message}');
    }
    if (doc is! YamlMap) throw const StudyConfigError('The study configuration is empty.');

    String req(YamlMap m, String key, String where) {
      final v = m[key];
      if (v == null || v.toString().trim().isEmpty) {
        throw StudyConfigError('"$key" is missing in $where.');
      }
      return v.toString();
    }

    List<String> strings(Object? v) => v is YamlList ? [for (final e in v) e.toString()] : const [];

    final redcapMap = doc['redcap'];
    if (redcapMap is! YamlMap) throw const StudyConfigError('The "redcap" section is missing.');
    final redcap = RedcapFieldsConfig(
      url: req(redcapMap, 'url', 'redcap'),
      fields: strings(redcapMap['fields']),
      consentField: req(redcapMap, 'consent_field', 'redcap'),
      consentDateField: redcapMap['consent_date_field']?.toString(),
      dictionary: redcapMap['dictionary']?.toString(),
    );

    final enrolmentMap = doc['enrolment'];
    EnrolmentConfig? enrolment;
    if (enrolmentMap is YamlMap) {
      enrolment = EnrolmentConfig(
        event: enrolmentMap['event']?.toString(),
        fields: strings(enrolmentMap['fields']),
        requiredYes: strings(enrolmentMap['required_yes']),
        digitalConsentInstrument: enrolmentMap['digital_consent']?.toString(),
      );
      for (final f in enrolment.requiredYes) {
        if (!enrolment.fields.contains(f)) {
          throw StudyConfigError('"$f" is in enrolment.required_yes but not in enrolment.fields.');
        }
      }
    }

    final logMap = doc['sensor_log'];
    SensorLogConfig? sensorLog;
    if (logMap is YamlMap) {
      final period = logMap['period'];
      sensorLog = SensorLogConfig(
        instrument: req(logMap, 'instrument', 'sensor_log'),
        fileField: req(logMap, 'file', 'sensor_log'),
        serialField: logMap['serial']?.toString(),
        samplingHzField: logMap['sampling_hz']?.toString(),
        rangeGField: logMap['range_g']?.toString(),
        initializedField: logMap['initialized']?.toString(),
        initializedAtField: logMap['initialized_at']?.toString(),
        periodField: period is YamlMap ? period['field']?.toString() : null,
        periodCodes: period is YamlMap
            ? {
                for (final e in period.entries)
                  if (e.key != 'field') e.key.toString(): e.value.toString(),
              }
            : const {},
      );
    }

    final phoneMap = doc['phone_devices'];
    PhoneDevicesConfig? phoneDevices;
    if (phoneMap != null) {
      if (phoneMap is! YamlMap) throw const StudyConfigError('"phone_devices" must have "fields".');
      final pairs = <(String, String)>[];
      final rawFields = phoneMap['fields'];
      if (rawFields is! YamlList || rawFields.isEmpty) {
        throw const StudyConfigError('"phone_devices.fields" must list [name field, reference field] pairs.');
      }
      for (final f in rawFields) {
        if (f is! YamlList || f.length != 2) {
          throw const StudyConfigError('Each entry of "phone_devices.fields" is [name field, reference field].');
        }
        pairs.add((f[0].toString(), f[1].toString()));
      }
      final also = phoneMap['also_set'];
      phoneDevices = PhoneDevicesConfig(
        fields: pairs,
        reference: phoneMap['reference']?.toString() ?? PhoneDevicesConfig.defaultReference,
        alsoSet: also is YamlMap ? {for (final e in also.entries) e.key.toString(): e.value.toString()} : const {},
      );
    }

    final slotsMap = doc['slots'];
    if (slotsMap is! YamlMap || slotsMap.isEmpty) {
      throw const StudyConfigError('The "slots" section (sensor slots) is missing.');
    }
    final slots = <String, SlotConfig>{};
    for (final entry in slotsMap.entries) {
      final id = entry.key.toString();
      final m = entry.value;
      if (m is! YamlMap) throw StudyConfigError('The slot "$id" has no data.');
      final files = strings(m['files']);
      if (files.isEmpty) throw StudyConfigError('The slot "$id" does not say which files it leaves.');
      slots[id] = SlotConfig(
        id: id,
        device: req(m, 'device', 'the slot "$id"'),
        site: m['site']?.toString() ?? '',
        files: files,
        writtenBy: m['written_by']?.toString(),
        requiresConsent: m['requires_consent']?.toString(),
        samplingHz: m['sampling_hz'] is num ? m['sampling_hz'] as num : null,
        rangeG: m['range_g'] is num ? m['range_g'] as num : null,
        gyroDps: m['gyro_dps'] is int ? m['gyro_dps'] as int : null,
        redcapValues: m['redcap'] is YamlMap
            ? {for (final e in (m['redcap'] as YamlMap).entries) e.key.toString(): e.value.toString()}
            : const {},
        phoneName: m['phone_name']?.toString(),
      );
    }

    final visitsList = doc['visits'];
    if (visitsList is! YamlList || visitsList.isEmpty) {
      throw const StudyConfigError('The "visits" section is missing.');
    }
    final visits = <VisitConfig>[];
    for (final v in visitsList) {
      if (v is! YamlMap) throw const StudyConfigError('A visit has no data.');
      final code = req(v, 'code', 'a visit');
      final kindText = v['kind']?.toString() ?? 'lab';
      final kind = switch (kindText) {
        'lab' => VisitKind.lab,
        'free_living' => VisitKind.freeLiving,
        _ => throw StudyConfigError('The visit "$code" has an unknown kind: "$kindText".'),
      };
      final visitSlots = strings(v['slots']);
      for (final s in visitSlots) {
        if (!slots.containsKey(s)) {
          throw StudyConfigError('The visit "$code" uses the slot "$s", which is not in "slots".');
        }
      }
      visits.add(
        VisitConfig(
          code: code,
          label: v['label']?.toString() ?? code,
          kind: kind,
          folder: v['folder']?.toString() ?? code,
          redcapEvent: v['redcap_event']?.toString(),
          lptProtocol: v['lpt_protocol']?.toString(),
          slots: visitSlots,
          surveys: strings(v['surveys']),
        ),
      );
    }
    final codes = <String>{};
    for (final v in visits) {
      if (!codes.add(v.code)) throw StudyConfigError('The visit "${v.code}" is repeated.');
    }

    var axivity = const AxivityConfig();
    final axMap = doc['axivity'];
    if (axMap != null) {
      if (axMap is! YamlMap) throw const StudyConfigError('"axivity" must be a section with its settings.');
      final stop = axMap['stop'];
      if (stop != null && stop is! YamlMap) {
        throw const StudyConfigError('"axivity.stop" must have "lab" and "free_living".');
      }
      final meta = axMap['metadata'];
      if (meta != null && meta is! YamlMap) throw const StudyConfigError('"axivity.metadata" must be a section.');
      axivity = AxivityConfig(
        minBattery: axMap['min_battery'] is int ? axMap['min_battery'] as int : 85,
        start: AxivityConfig.parseOffset(axMap['start']?.toString() ?? '-1h'),
        labStop: AxivityConfig.parseOffset((stop as YamlMap?)?['lab']?.toString() ?? '8h'),
        freeLivingStop: AxivityConfig.parseOffset(stop?['free_living']?.toString() ?? '9d'),
        flash: axMap['flash'] == true,
        sessionId: axMap['session_id']?.toString() ?? '{n}',
        metadata: meta is YamlMap
            ? {for (final e in meta.entries) e.key.toString(): e.value?.toString() ?? ''}
            : const {'_sc': '{participant}'},
        downloadFolders: strings(axMap['download_folders']),
      );
    }
    SensConfig? sens;
    final sensMap = doc['sens'];
    if (sensMap != null) {
      if (sensMap is! YamlMap) throw const StudyConfigError('"sens" must be a section with its settings.');
      sens = SensConfig(
        project: sensMap['project']?.toString() ?? '',
        participant: sensMap['participant']?.toString() ?? '{participant}_{visit}',
        timezone: sensMap['timezone']?.toString() ?? 'Europe/Madrid',
      );
    }
    for (final s in slots.values) {
      if (s.gyroDps != null && ![250, 500, 1000, 2000].contains(s.gyroDps)) {
        throw StudyConfigError('The slot "${s.id}": gyro_dps must be 250, 500, 1000 or 2000.');
      }
      if (s.gyroDps != null && s.device != 'AX6') {
        throw StudyConfigError('The slot "${s.id}" has gyro_dps but its device has no gyroscope.');
      }
    }

    final links = <StudyLink>[];
    final rawLinks = doc['links'];
    if (rawLinks != null) {
      if (rawLinks is! List) throw StudyConfigError('"links" must be a list.');
      for (final l in rawLinks) {
        if (l is! Map) throw StudyConfigError('Each link needs "label" and "url".');
        final label = l['label']?.toString() ?? '';
        final url = l['url']?.toString() ?? '';
        if (label.isEmpty || !(url.startsWith('https://') || url.startsWith('http://'))) {
          throw StudyConfigError('Each link needs "label" and a "url" that starts with https://.');
        }
        links.add(StudyLink(label, url));
      }
    }

    return StudyConfig(
      study: req(doc, 'study', 'the configuration'),
      idPrefix: req(doc, 'id_prefix', 'the configuration'),
      tools: strings(doc['tools']),
      links: links,
      sessionsRoot: req(doc, 'sessions_root', 'the configuration'),
      serverRoot: doc['server_root']?.toString(),
      participantId: doc['participant_id']?.toString() ?? '{n}',
      participantLabel: (doc['participant_label'] ?? doc['participant_folder'])?.toString() ?? '{id}',
      redcap: redcap,
      enrolment: enrolment,
      sensorLog: sensorLog,
      phoneDevices: phoneDevices,
      axivity: axivity,
      sens: sens,
      lptFiles: strings(doc['lpt_files']),
      ignoreFiles: strings(doc['ignore_files']),
      slots: slots,
      visits: visits,
    );
  }
}

/// Replaces `%NAME%` with the environment variable NAME, as Windows does.
String expandWindowsVariables(String path, Map<String, String> environment) {
  return path.replaceAllMapped(RegExp(r'%([^%]+)%'), (m) {
    final name = m[1]!;
    for (final e in environment.entries) {
      if (e.key.toUpperCase() == name.toUpperCase()) return e.value;
    }
    return m[0]!;
  });
}
