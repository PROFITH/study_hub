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
  final List<String> expectedFiles;
  final bool writtenByLpt;

  PlannedSlot({
    required this.slot,
    required this.device,
    required this.site,
    required this.period,
    required this.fileVisit,
    this.serial = '',
    this.samplingHz,
    this.rangeG,
    this.expectedFiles = const [],
    this.writtenByLpt = false,
  });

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
    'expected_files': expectedFiles,
    if (writtenByLpt) 'written_by': 'lpt',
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
  });

  /// The plan of [visit] for [participant]: its laboratory slots and the
  /// units of the free-living period that starts there. Slots that need a
  /// permission the participant did not give are left out.
  factory VisitPlan.build(
    StudyConfig config,
    String participant,
    VisitConfig visit, {
    Map<String, String> consent = const {},
  }) {
    PlannedSlot planned(String slotId, VisitConfig period) {
      final s = config.slots[slotId]!;
      return PlannedSlot(
        slot: s.id,
        device: s.device,
        site: s.site,
        period: period.isLab ? 'lab' : 'free_living',
        fileVisit: period.code,
        samplingHz: s.samplingHz,
        rangeG: s.rangeG,
        expectedFiles: config.patternsFor(s, participant, period),
        writtenByLpt: s.writtenByLpt,
      );
    }

    bool allowed(String slotId) {
      final need = config.slots[slotId]!.requiresConsent;
      return need == null || consent[need] == '1';
    }

    final freeLiving = config.freeLivingAfter(visit);
    return VisitPlan(
      study: config.study,
      participant: participant,
      visit: visit.code,
      redcapEvent: visit.redcapEvent,
      lptProtocol: visit.lptProtocol,
      consent: {
        for (final f in config.redcap.fields)
          if (f != 'record_id' && f != config.redcap.consentDateField && consent[f] != null) f: consent[f]!,
      },
      slots: [
        for (final id in visit.slots)
          if (allowed(id)) planned(id, visit),
        if (freeLiving != null)
          for (final id in freeLiving.slots)
            if (allowed(id)) planned(id, freeLiving),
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
    'slots': [for (final s in slots) s.toJson()],
  };

  Future<void> save(String path) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(toJson()));
    await tmp.rename(path);
  }

  /// The serial numbers of a saved plan by slot key, or empty when there
  /// is none: a new plan starts from them.
  static Future<Map<String, String>> savedSerials(String path) async {
    try {
      final data = jsonDecode(await File(path).readAsString());
      if (data is! Map) return const {};
      return {
        for (final s in data['slots'] as List? ?? const [])
          if (s is Map) '${s['period']}/${s['slot']}': s['serial']?.toString() ?? '',
      };
    } on FileSystemException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  /// When a saved plan was prepared, or null when there is none.
  static Future<DateTime?> preparedAtOf(String path) async {
    try {
      final data = jsonDecode(await File(path).readAsString());
      return data is Map ? DateTime.tryParse(data['prepared_at']?.toString() ?? '') : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
