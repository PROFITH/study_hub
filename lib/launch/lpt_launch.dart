import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../study/visit_plan.dart';

/// What LPT needs to open with its fields filled in: the participant, the
/// visit, the protocol, the sessions folder and the units of the plans (the
/// visit's own and those of the free-living period it hands out).
///
/// LPT reads it in lib/services/study_hub_launch.dart from the file whose
/// path is in [envVariable]; a version before 1.5.9 ignores it.
class LptLaunch {
  static const envVariable = 'STUDY_HUB_LAUNCH';
  static const schemaVersion = '1.0';

  final VisitPlan plan;
  final String visitLabel;
  final String dataRoot;
  final List<VisitPlan> handedOut;

  const LptLaunch({required this.plan, required this.visitLabel, required this.dataRoot, this.handedOut = const []});

  /// The units a technician sets up. The Polar sensors and the camera are
  /// linked in LPT itself, which remembers them.
  List<PlannedSlot> get units => [
    for (final v in [plan, ...handedOut])
      for (final s in v.slots)
        if (!s.writtenByLpt) s,
  ];

  Map<String, Object?> toJson() => {
    'schema_version': schemaVersion,
    'participant': plan.participant,
    'visit': plan.visit,
    'visit_label': visitLabel,
    'redcap_event': plan.redcapEvent,
    'lpt_protocol': plan.lptProtocol,
    'data_root': dataRoot,
    'units': [
      for (final s in units)
        {
          'slot': s.slot,
          'period': s.period,
          'serial': s.serial.trim(),
          'initialized_at': s.initializedAt?.toIso8601String(),
        },
    ],
  };

  /// Writes the file in a new temporary folder and returns the environment
  /// that hands it to LPT.
  Future<Map<String, String>> writeEnvironment() async {
    final dir = await Directory.systemTemp.createTemp('study_hub_');
    final file = File(p.join(dir.path, 'lpt_launch.json'));
    await file.writeAsString(jsonEncode(toJson()), flush: true);
    return {envVariable: file.path};
  }
}
