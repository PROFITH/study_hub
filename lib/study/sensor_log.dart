import 'study_config.dart';
import 'visit_plan.dart';

/// The rows of the sensor log for [plan]: one per unit, in [event].
///
/// A unit is the same row when its slot codes (device, location, side) and
/// its period match a row already in REDCap ([existing], with
/// `redcap_repeat_instance`): that row is updated. New units take the next
/// instances. Saving a plan twice never repeats a row.
List<Map<String, String>> sensorLogRows(
  StudyConfig config,
  SensorLogConfig log,
  VisitPlan plan, {
  String? event,
  List<Map<String, String>> existing = const [],
  String recordIdField = 'record_id',
}) {
  var next = 0;
  for (final row in existing) {
    final n = int.tryParse(row['redcap_repeat_instance'] ?? '') ?? 0;
    if (n > next) next = n;
  }

  String two(int n) => n.toString().padLeft(2, '0');
  String stamp(DateTime t) =>
      '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';

  String fmt(num? n) => n == null ? '' : (n == n.roundToDouble() ? n.toInt().toString() : n.toString());

  final used = <String>{};
  final rows = <Map<String, String>>[];
  for (final s in plan.slots) {
    final slot = config.slots[s.slot]!;
    final identity = <String, String>{
      ...slot.redcapValues,
      if (log.periodField != null && log.periodCodes[s.period] != null) log.periodField!: log.periodCodes[s.period]!,
    };
    String? instance;
    for (final row in existing) {
      final i = row['redcap_repeat_instance'] ?? '';
      if (used.contains(i)) continue;
      if (identity.isNotEmpty && identity.entries.every((e) => row[e.key] == e.value)) {
        instance = i;
        break;
      }
    }
    instance ??= '${++next}';
    used.add(instance);

    final file = s.expectedFiles.length == 1 && !s.expectedFiles.first.contains('*') ? s.expectedFiles.first : '';
    rows.add({
      recordIdField: plan.participant,
      if (event != null && event.isNotEmpty) 'redcap_event_name': event,
      'redcap_repeat_instrument': log.instrument,
      'redcap_repeat_instance': instance,
      ...identity,
      if (log.serialField != null) log.serialField!: s.serial,
      if (log.samplingHzField != null && s.samplingHz != null) log.samplingHzField!: fmt(s.samplingHz),
      if (log.rangeGField != null && s.rangeG != null) log.rangeGField!: fmt(s.rangeG),
      if (file.isNotEmpty) log.fileField: file,
      if (log.initializedField != null && s.needsInitializing)
        log.initializedField!: s.initializedAt == null ? '0' : '1',
      if (log.initializedAtField != null && s.needsInitializing)
        log.initializedAtField!: s.initializedAt == null ? '' : stamp(s.initializedAt!),
    });
  }
  return rows;
}

/// The fields to read back from REDCap to match existing rows.
List<String> sensorLogFields(StudyConfig config, SensorLogConfig log) => {
  for (final s in config.slots.values) ...s.redcapValues.keys,
  if (log.periodField != null) log.periodField!,
  log.fileField,
}.toList();
