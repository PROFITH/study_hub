import '../study/study_config.dart';
import '../study/visit_plan.dart';
import 'ax_data_file.dart';
import 'ax_device.dart';

/// Everything one unit is programmed with: the slot's preset (rate,
/// ranges) and the study's times and metadata for one participant.
class AxRecording {
  final AxRate rate;
  final DateTime start;
  final DateTime stop;
  final int sessionId;
  final String metadata;
  final bool flash;

  const AxRecording({
    required this.rate,
    required this.start,
    required this.stop,
    required this.sessionId,
    required this.metadata,
    required this.flash,
  });

  /// The recording of [slot] of [plan], counting from [appointment] (the
  /// laboratory visit that hands out a free-living period).
  factory AxRecording.of(
    StudyConfig config,
    VisitPlan plan,
    PlannedSlot slot, {
    required DateTime appointment,
    String operator = '',
  }) {
    final ax = config.axivity;
    final n = config.numberOf(plan.participant);
    final sessionText = ax.sessionId.replaceAll('{n}', '${n ?? 0}');
    final session = int.tryParse(sessionText);
    if (session == null) {
      throw StudyConfigError('axivity.session_id gives "$sessionText": the sensor takes numbers only.');
    }
    String fill(String t) => t
        .replaceAll('{participant}', config.participantFolderName(plan.participant))
        .replaceAll('{id}', plan.participant)
        .replaceAll('{n}', '${n ?? ''}')
        .replaceAll('{visit}', slot.fileVisit)
        .replaceAll('{slot}', slot.slot)
        .replaceAll('{site}', slot.site)
        .replaceAll('{device}', slot.device)
        .replaceAll('{operator}', operator.trim())
        .trim();
    final metadata = formatAxMetadata({for (final e in ax.metadata.entries) e.key: fill(e.value)});
    if (metadata.length > AxDevice.metadataSize) {
      throw StudyConfigError('The Axivity metadata has ${metadata.length} characters; the sensor keeps 448.');
    }
    final hz = slot.samplingHz ?? 100;
    final g = slot.rangeG?.toInt() ?? 8;
    final start = _whole(appointment.add(ax.start));
    final stop = _whole(appointment.add(slot.period == 'lab' ? ax.labStop : ax.freeLivingStop));
    return AxRecording(
      rate: AxRate(hz, g, gyroDps: slot.gyroDps ?? 0),
      start: start,
      stop: stop,
      sessionId: session,
      metadata: metadata,
      flash: ax.flash,
    );
  }

  static DateTime _whole(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);

  /// The recording crosses a change of summer time: the sensor clock keeps
  /// the time it was given and the hours after the change are shifted.
  bool get crossesClockChange => start.timeZoneOffset != stop.timeZoneOffset;

  /// What the plan keeps of it.
  Map<String, Object?> toJson() => {
    'sampling_hz': rate.hz,
    'range_g': rate.rangeG,
    if (rate.gyroDps > 0) 'gyro_dps': rate.gyroDps,
    'start': start.toIso8601String(),
    'stop': stop.toIso8601String(),
    'session_id': sessionId,
    'metadata': metadata,
    'flash': flash,
  };

  /// A unit that already holds this recording and nothing recorded yet: it
  /// was programmed before and need not be again.
  bool matches(AxHeader header) =>
      header.sessionId == sessionId &&
      header.start == AxAt(start) &&
      header.stop == AxAt(stop) &&
      parseAxMetadata(header.metadata)['_sc'] == parseAxMetadata(metadata)['_sc'];
}
