import 'file_check.dart';
import 'study_config.dart';

enum PhaseKind {
  /// REDCap has no consent for the participant.
  noConsent,

  /// Next step: a laboratory visit.
  labVisitPending,

  /// Between two laboratory visits that have a free-living period.
  freeLiving,

  /// Every visit done, some files still missing.
  filesMissing,

  /// Every visit done and every file there.
  complete,
}

/// Where a participant is in the study, deduced from REDCap and the folders.
class Phase {
  final PhaseKind kind;

  /// The next visit (or the free-living period under way).
  final VisitConfig? visit;

  /// The next laboratory visit has its plan saved ("Prepare Day 0" done).
  final bool prepared;

  const Phase(this.kind, [this.visit, this.prepared = false]);

  String get label => switch (kind) {
    PhaseKind.noConsent => 'No consent',
    PhaseKind.labVisitPending => 'Prepare ${visit?.label ?? 'visit'}',
    PhaseKind.freeLiving => 'Free living',
    PhaseKind.filesMissing => 'Files missing',
    PhaseKind.complete => 'Complete',
  };
}

/// Deduces the phase: nothing is stored, so REDCap and the folders are the
/// only truth.
///
/// Visits are walked in order. A laboratory visit is done when LPT left its
/// session manifest; the first one not done is the phase, or free living if
/// a free-living period comes right before it after a visit already done. A
/// free-living period with no laboratory visit after it (a study of free
/// living only) is the phase while its files are not all there.
Phase deducePhase(
  StudyConfig config, {
  required bool consented,
  required List<VisitCheck> checks,
  Set<String> preparedVisits = const {},
}) {
  if (!consented) return const Phase(PhaseKind.noConsent);
  final byCode = {for (final c in checks) c.visit.code: c};

  var anyLabDone = false;
  VisitConfig? pendingFreeLiving;
  for (var i = 0; i < config.visits.length; i++) {
    final visit = config.visits[i];
    final check = byCode[visit.code];
    if (!visit.isLab) {
      final labAfter = config.visits.skip(i + 1).any((v) => v.isLab);
      if (!labAfter && !(check?.complete ?? false)) return Phase(PhaseKind.freeLiving, visit);
      pendingFreeLiving = visit;
      continue;
    }
    final done = check?.lptSessionDone ?? false;
    if (!done) {
      if (anyLabDone && pendingFreeLiving != null) {
        return Phase(PhaseKind.freeLiving, pendingFreeLiving);
      }
      return Phase(PhaseKind.labVisitPending, visit, preparedVisits.contains(visit.code));
    }
    anyLabDone = true;
    pendingFreeLiving = null;
  }
  final allComplete = checks.every((c) => c.complete);
  return Phase(allComplete ? PhaseKind.complete : PhaseKind.filesMissing);
}
