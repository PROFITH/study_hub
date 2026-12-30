import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'study_config.dart';

/// One slot of a visit plan: which unit goes there and how it is set up.
class PlannedSlot {
  final String slot;
  final String device;
  final String site;

  /// `lab` (worn during the visit) or `free_living` (handed out at the
  /// visit, downloaded at the next one).
  final String period;

  /// Visit code in the file name (`D0`, `FL`).
  final String fileVisit;
  String serial;
  final num? samplingHz;
  final num? rangeG;
  final int? gyroDps;
  final List<String> expectedFiles;
  final bool writtenByLpt;

  /// When the technician marked the unit as set up (OmGui, the Matrix or
  /// SENS app) with this plan; null while it is not. LPT units are
  /// connected during the session and are never marked.
  DateTime? initializedAt;

  /// How study_hub programmed the unit over USB (Axivity): what the unit
  /// read back. Null when it was set up by hand (OmGui) or not yet.
  Map<String, Object?>? programmed;

  /// When and from where study_hub downloaded the unit's recording into
  /// the expected file. Null when it was copied by hand or not yet.
  Map<String, Object?>? downloaded;

  PlannedSlot({
    required this.slot,
    required this.device,
    required this.site,
    required this.period,
    required this.fileVisit,
    this.serial = '',
    this.samplingHz,
    this.rangeG,
    this.gyroDps,
    this.expectedFiles = const [],
    this.writtenByLpt = false,
    this.initializedAt,
    this.programmed,
    this.downloaded,
  });

  /// A unit the technician sets up before the visit (not an LPT one).
  bool get needsInitializing => !writtenByLpt;

  /// A key that tells apart the same slot in the lab and in free living.
  String get key => '$period/$slot';

  Map<String, Object?> toJson() => {
    'slot': slot,
    'device': device,
    'site': site,
    'period': period,
    'file_visit': fileVisit,
    'serial': serial,
    if (samplingHz != null) 'sampling_hz': samplingHz,
    if (rangeG != null) 'range_g': rangeG,
    if (gyroDps != null) 'gyro_dps': gyroDps,
    'expected_files': expectedFiles,
    if (writtenByLpt) 'written_by': 'lpt',
    if (!writtenByLpt) 'initialized': initializedAt != null,
    if (initializedAt != null) 'initialized_at': initializedAt!.toIso8601String(),
    if (programmed != null) 'programmed': programmed,
    if (downloaded != null) 'downloaded': downloaded,
  };
}

/// What a laboratory visit needs before it starts, written by study_hub
/// next to the participant's visit folders (`R4H001\study_hub_D0.json`) so
/// that LPT can read it instead of the technician typing it again.
class VisitPlan {
  static const schemaVersion = '1.0';

  final String study;
  final String participant;
  final String visit;
  final String? redcapEvent;
  final String? lptProtocol;
  final Map<String, String> consent;
  final List<PlannedSlot> slots;
  DateTime? preparedAt;
  String preparedOn;

  /// When the visit is booked (the laboratory visit that hands out a
  /// free-living period): the Axivity start and stop times count from it.
  DateTime? appointment;

  VisitPlan({
    required this.study,
    required this.participant,
    required this.visit,
    required this.slots,
    this.redcapEvent,
    this.lptProtocol,
    this.consent = const {},
    this.preparedAt,
    this.preparedOn = '',
    this.appointment,
  });

  /// The plan of [visit] for [participant]: the slots of that visit, or
  /// the units of a free-living period (handed out at the laboratory visit
  /// before it, whose REDCap event they are logged in). Slots that need a
  /// permission the participant did not give are left out.
  factory VisitPlan.build(
    StudyConfig config,
    String participant,
    VisitConfig visit, {
    Map<String, String> consent = const {},
  }) {
    bool allowed(String slotId) {
      final need = config.slots[slotId]!.requiresConsent;
      return need == null || consent[need] == '1';
    }

    return VisitPlan(
      study: config.study,
      participant: participant,
      visit: visit.code,
      redcapEvent: visit.isLab ? visit.redcapEvent : config.handedOutAt(visit)?.redcapEvent,
      lptProtocol: visit.lptProtocol,
      consent: {
        for (final f in config.redcap.fields)
          if (f != 'record_id' && f != config.redcap.consentDateField && consent[f] != null) f: consent[f]!,
      },
      slots: [
        for (final id in visit.slots)
          if (allowed(id))
            PlannedSlot(
              slot: id,
              device: config.slots[id]!.device,
              site: config.slots[id]!.site,
              period: visit.isLab ? 'lab' : 'free_living',
              fileVisit: visit.code,
              samplingHz: config.slots[id]!.samplingHz,
              rangeG: config.slots[id]!.rangeG,
              gyroDps: config.slots[id]!.gyroDps,
              expectedFiles: config.patternsFor(config.slots[id]!, participant, visit),
              writtenByLpt: config.slots[id]!.writtenByLpt,
            ),
      ],
    );
  }

  /// `R4H001\study_hub_D0.json`, beside the visit folders: LPT keeps the
  /// visit folder for its own session.
  static String fileName(String visitCode) => 'study_hub_$visitCode.json';

  static String pathFor(String participantFolder, String visitCode) => p.join(participantFolder, fileName(visitCode));

  /// Slots whose unit has no serial number yet (the LPT ones need none).
  List<PlannedSlot> get missingSerials => [
    for (final s in slots)
      if (!s.writtenByLpt && s.serial.trim().isEmpty) s,
  ];

  /// Units still to be set up.
  List<PlannedSlot> get notInitialized => [
    for (final s in slots)
      if (s.needsInitializing && s.initializedAt == null) s,
  ];

  Map<String, Object?> toJson() => {
    'schema_version': schemaVersion,
    'study': study,
    'participant': participant,
    'visit': visit,
    if (redcapEvent != null) 'redcap_event': redcapEvent,
    if (lptProtocol != null) 'lpt_protocol': lptProtocol,
    'consent': consent,
    'prepared_at': preparedAt?.toIso8601String(),
    'prepared_on': preparedOn,
    if (appointment != null) 'appointment': appointment!.toIso8601String(),
    'slots': [for (final s in slots) s.toJson()],
  };

  Future<void> save(String path) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(toJson()));
    await tmp.rename(path);
  }

  /// What a saved plan says of each unit (serial number, when it was set
  /// up), by slot key; empty when there is none. A new plan starts from it.
  static Future<Map<String, SavedSlot>> savedSlots(String path) async {
    final data = await _read(path);
    if (data == null) return const {};
    return {
      for (final s in data['slots'] as List? ?? const [])
        if (s is Map)
          '${s['period']}/${s['slot']}': SavedSlot(
            s['serial']?.toString() ?? '',
            DateTime.tryParse(s['initialized_at']?.toString() ?? ''),
            programmed: s['programmed'] is Map ? Map<String, Object?>.from(s['programmed'] as Map) : null,
            downloaded: s['downloaded'] is Map ? Map<String, Object?>.from(s['downloaded'] as Map) : null,
          ),
    };
  }

  /// The appointment a saved plan has, or null.
  static Future<DateTime?> savedAppointment(String path) async =>
      DateTime.tryParse((await _read(path))?['appointment']?.toString() ?? '');

  /// When and on which computer a saved plan was prepared, or null.
  static Future<(DateTime, String)?> savedPrepared(String path) async {
    final data = await _read(path);
    final at = DateTime.tryParse(data?['prepared_at']?.toString() ?? '');
    return at == null ? null : (at, data?['prepared_on']?.toString() ?? '');
  }

  /// When a saved plan was prepared and how many of its units are set up;
  /// null when there is none.
  static Future<PlanSummary?> summaryOf(String path) async {
    final data = await _read(path);
    final at = DateTime.tryParse(data?['prepared_at']?.toString() ?? '');
    if (data == null || at == null) return null;
    var toInitialize = 0;
    var initialized = 0;
    final serials = <String, String>{};
    for (final s in data['slots'] as List? ?? const []) {
      if (s is! Map || s['written_by'] == 'lpt') continue;
      toInitialize++;
      if (s['initialized_at'] != null) {
        initialized++;
        serials['${s['slot']}'] = s['serial']?.toString() ?? '';
      }
    }
    return PlanSummary(at, initialized: initialized, toInitialize: toInitialize, initializedSlots: serials);
  }

  static Future<Map?> _read(String path) async {
    try {
      final data = jsonDecode(await File(path).readAsString());
      return data is Map ? data : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

class SavedSlot {
  final String serial;
  final DateTime? initializedAt;
  final Map<String, Object?>? programmed;
  final Map<String, Object?>? downloaded;
  const SavedSlot(this.serial, this.initializedAt, {this.programmed, this.downloaded});
}

class PlanSummary {
  final DateTime preparedAt;
  final int initialized;
  final int toInitialize;

  /// Slot ID → serial number of each unit marked as initialized.
  final Map<String, String> initializedSlots;
  const PlanSummary(this.preparedAt, {this.initialized = 0, this.toInitialize = 0, this.initializedSlots = const {}});

  bool get allInitialized => initialized >= toInitialize;
}
