import 'study_config.dart';
import 'visit_plan.dart';

/// The row that tells the participant's phone app which units they take
/// home: one name field and one reference field per unit of the
/// free-living [plan], in [event], plus the fields set with them.
///
/// Null when the plan has no free-living units. Units beyond the fields the
/// study has are left out (they still have their sensor log row).
Map<String, String>? phoneDevicesRow(
  StudyConfig config,
  PhoneDevicesConfig phone,
  VisitPlan plan, {
  String? event,
  String recordIdField = 'record_id',
}) {
  final home = [
    for (final s in plan.slots)
      if (s.period == 'free_living') s,
  ];
  if (home.isEmpty) return null;
  final row = <String, String>{
    recordIdField: plan.participant,
    if (event != null && event.isNotEmpty) 'redcap_event_name': event,
    ...phone.alsoSet,
  };
  for (var i = 0; i < home.length && i < phone.fields.length; i++) {
    final s = home[i];
    final slot = config.slots[s.slot]!;
    final (nameField, referenceField) = phone.fields[i];
    row[nameField] = slot.phoneName ?? slot.site;
    row[referenceField] = phone.reference
        .replaceAll('{device}', slot.device)
        .replaceAll('{serial}', s.serial.trim().isEmpty ? '?' : s.serial.trim())
        .replaceAll('{slot}', slot.id);
  }
  return row;
}
