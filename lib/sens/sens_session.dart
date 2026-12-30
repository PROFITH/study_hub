import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../download/download_target.dart';
import '../study/study_config.dart';
import '../study/visit_plan.dart';
import 'sens_api.dart';

/// The SENS sensor that a participant gets at a laboratory visit: one SENS
/// participant, measured from the start of the visit to the end of the
/// free living it hands out.
class SensSetup {
  final StudyConfig config;
  final String participant;
  final VisitConfig visit;

  /// The plans of the visit and of the free living it hands out.
  final List<VisitPlan> plans;
  DateTime appointment;

  SensSetup({
    required this.config,
    required this.participant,
    required this.visit,
    required this.plans,
    required this.appointment,
  });

  String get key => '$participant/${visit.code}';

  List<(VisitPlan, PlannedSlot)> get slots => [
    for (final plan in plans)
      for (final s in plan.slots)
        if (config.slots[s.slot]?.device == 'SENS') (plan, s),
  ];

  String get serial => slots.map((x) => x.$2.serial.trim()).where((x) => x.isNotEmpty).firstOrNull ?? '';

  String get name => (config.sens ?? const SensConfig()).participant
      .replaceAll('{participant}', config.participantFolderName(participant))
      .replaceAll('{id}', participant)
      .replaceAll('{visit}', visit.code)
      .trim();

  DateTime get start => windowOf(slots.first.$2).$1;
  DateTime get end => slots.map((x) => windowOf(x.$2).$2).reduce((a, b) => a.isAfter(b) ? a : b);

  /// From when to when [slot] records, counted from the appointment like
  /// the Axivity units.
  (DateTime, DateTime) windowOf(PlannedSlot slot) {
    final ax = config.axivity;
    return (appointment.add(ax.start), appointment.add(slot.period == 'lab' ? ax.labStop : ax.freeLivingStop));
  }

  bool get done => slots.isNotEmpty && slots.every((x) => x.$2.programmed?['by'] == SensSession.by);
}

/// What the cloud has of a recording waiting to be downloaded.
class SensDownloadCheck {
  final DownloadTarget target;
  final SensSensor? sensor;
  final DateTime? from;
  final DateTime? to;
  final List<SensDay> days;
  final String? problem;

  const SensDownloadCheck(this.target, {this.sensor, this.from, this.to, this.days = const [], this.problem});

  /// UTC days of the recording window.
  List<DateTime> get wanted {
    if (from == null || to == null) return const [];
    final out = <DateTime>[];
    var d = DateTime.utc(from!.toUtc().year, from!.toUtc().month, from!.toUtc().day);
    while (d.isBefore(to!.toUtc())) {
      out.add(d);
      d = d.add(const Duration(days: 1));
    }
    return out;
  }

  int get syncedDays => wanted.where((d) => days.any((x) => x.date == d && x.sync == 'full')).length;
  bool get complete => problem == null && wanted.isNotEmpty && syncedDays == wanted.length;
  bool get any => problem == null && wanted.any((d) => days.any((x) => x.date == d && x.hasData));
}

/// One SENS session of the dialog: the project, its sensors and participants,
/// setting units up and downloading them.
class SensSession extends ChangeNotifier {
  static const by = 'study_hub (SENS API)';

  final SensClient client;
  final StudyConfig config;
  final Future<void> Function(VisitPlan plan) savePlan;
  final DateTime Function() now;

  SensProject? project;
  List<SensSensor> sensors = const [];
  List<SensParticipant> participants = const [];
  String? error;
  bool busy = false;

  /// Per setup or download key: what went wrong, or what it did.
  final Map<String, String> messages = {};
  final Map<String, SensDownloadCheck> checks = {};
  final Map<String, double> progress = {};

  SensSession({required this.client, required this.config, required this.savePlan, DateTime Function()? now})
    : now = now ?? DateTime.now;

  SensConfig get sens => config.sens ?? const SensConfig();

  Future<T?> _run<T>(Future<T> Function() f, {String? key}) async {
    busy = true;
    if (key == null) error = null;
    notifyListeners();
    try {
      return await f();
    } on SensApiError catch (e) {
      key == null ? error = e.message : messages[key] = e.message;
      return null;
    } on DownloadError catch (e) {
      key == null ? error = e.message : messages[key] = e.message;
      return null;
    } on FileSystemException catch (e) {
      final m = 'Could not write the file: ${e.message} (${e.path}).';
      key == null ? error = m : messages[key] = m;
      return null;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Signs in and reads the project, its sensors and its participants.
  Future<bool> connect() async =>
      await _run(() async {
        final all = await client.projects();
        final wanted = sens.project.trim().toLowerCase();
        final matching = wanted.isEmpty ? all : all.where((x) => x.name.trim().toLowerCase() == wanted).toList();
        if (matching.length != 1) {
          final names = all.map((x) => x.name).join(', ');
          throw SensApiError(
            matching.isEmpty
                ? (wanted.isEmpty
                      ? 'The SENS API key reaches no project.'
                      : 'The SENS API key does not reach the project "${sens.project}" (it reaches: $names).')
                : 'The SENS API key reaches several projects ($names): write the one of the study in "sens: project".',
          );
        }
        project = matching.single;
        await _reload();
        return true;
      }) ??
      false;

  Future<void> _reload() async {
    final pr = project!;
    sensors = await client.sensors(pr.scopeId);
    participants = await client.participants(pr.id);
  }

  Future<void> refresh() => _run(_reload);

  SensSensor? sensorFor(String serial) => sensors.where((s) => s.matches(serial)).firstOrNull;
  SensSensor? sensorById(String? id) => id == null ? null : sensors.where((s) => s.id == id).firstOrNull;
  SensParticipant? participantNamed(String name) =>
      participants.where((x) => x.name.trim().toLowerCase() == name.trim().toLowerCase()).firstOrNull;

  /// Creates the participant in SENS with the sensor of the plan (if it is
  /// not there yet), asks the sensor to start, and marks the plan.
  Future<bool> setUp(SensSetup s) async {
    messages.remove(s.key);
    return await _run(() async {
          final pr = project;
          if (pr == null) throw const SensApiError('Not connected to SENS.');
          if (s.slots.isEmpty) throw const SensApiError('The plan has no SENS sensor.');
          final sensor = sensorFor(s.serial);
          if (sensor == null) {
            throw SensApiError(
              s.serial.isEmpty
                  ? 'Write the SENS sensor of the plan first (Prepare the visit).'
                  : 'The sensor ${s.serial} is not in the SENS project.',
            );
          }
          var person = participantNamed(s.name);
          person ??= await client.createParticipant(
            projectId: pr.id,
            name: s.name,
            timezone: sens.timezone,
            start: s.start,
            end: s.end,
            sensorId: sensor.id,
            meta: {'study': config.study, 'participant': s.participant, 'visit': s.visit.code, 'by': 'study_hub'},
          );
          await client.control(pr.scopeId, sensor.id, activate: true);
          await _reload();
          final at = now();
          for (final plan in {for (final x in s.slots) x.$1}) {
            plan.appointment = s.appointment;
            for (final (pl, slot) in s.slots) {
              if (pl != plan) continue;
              final (from, to) = s.windowOf(slot);
              slot.serial = sensor.shortName.isNotEmpty ? sensor.shortName : slot.serial;
              slot.initializedAt = at;
              slot.programmed = {
                'by': by,
                'at': at.toIso8601String(),
                'sens_participant': person.name,
                'sens_participant_id': person.id,
                'sens_sensor_id': sensor.id,
                'start': from.toIso8601String(),
                'stop': to.toIso8601String(),
              };
            }
            await savePlan(plan);
          }
          final now2 = sensorById(sensor.id) ?? sensor;
          messages[s.key] = now2.running
              ? 'Ready: ${person.name} in SENS, the sensor is on.'
              : 'Ready: ${person.name} in SENS. Open the SENS app on a phone next to the sensor so that it turns on.';
          return true;
        }, key: s.key) ??
        false;
  }

  (DateTime, DateTime)? _window(DownloadTarget t) {
    final pr = t.slot.programmed;
    final from = DateTime.tryParse('${pr?['start']}');
    final to = DateTime.tryParse('${pr?['stop']}');
    if (from != null && to != null) return (from, to);
    final a = t.plan.appointment;
    if (a == null) return null;
    final ax = config.axivity;
    return (a.add(ax.start), a.add(t.slot.period == 'lab' ? ax.labStop : ax.freeLivingStop));
  }

  SensSensor? sensorOf(DownloadTarget t) =>
      sensorById(t.slot.programmed?['sens_sensor_id'] as String?) ?? sensorFor(t.slot.serial);

  /// What the cloud has of [t]'s recording.
  Future<SensDownloadCheck> check(DownloadTarget t) async {
    final c =
        await _run(() async {
          final pr = project;
          final sensor = sensorOf(t);
          final w = _window(t);
          if (pr == null) return SensDownloadCheck(t, problem: 'Not connected to SENS.');
          if (sensor == null) {
            return SensDownloadCheck(
              t,
              problem: t.slot.serial.isEmpty
                  ? 'The plan has no SENS sensor.'
                  : 'The sensor ${t.slot.serial} is not in the SENS project.',
            );
          }
          if (w == null) {
            return SensDownloadCheck(
              t,
              sensor: sensor,
              problem: 'The plan has no appointment: set the sensor up first.',
            );
          }
          final days = await client.days(pr.scopeId, sensor.id, from: w.$1.toUtc(), to: w.$2.toUtc());
          return SensDownloadCheck(t, sensor: sensor, from: w.$1, to: w.$2, days: days);
        }, key: t.key) ??
        SensDownloadCheck(t, problem: messages[t.key]);
    checks[t.key] = c;
    notifyListeners();
    return c;
  }

  /// Downloads the accelerometer of [t]'s window into its CSV (`unixts` in
  /// Unix milliseconds and x, y, z in g, as the SENS web export and SAVES).
  Future<bool> download(DownloadTarget t) async {
    messages.remove(t.key);
    final c = checks[t.key] ?? await check(t);
    if (c.problem != null || c.sensor == null) {
      messages[t.key] = c.problem ?? 'No sensor.';
      notifyListeners();
      return false;
    }
    return await _run(() async {
          final pr = project!;
          final out = File(t.path);
          if (await out.exists()) throw DownloadError('${t.fileName} already exists: nothing was written over it.');
          await out.parent.create(recursive: true);
          final part = File('${t.path}.part');
          final sink = part.openWrite()..write('unixts,x,y,z\n');
          final fromMs = c.from!.millisecondsSinceEpoch;
          final toMs = c.to!.millisecondsSinceEpoch;
          var rows = 0;
          int? first, last;
          final days = c.wanted.where((d) => c.days.any((x) => x.date == d && x.hasData)).toList();
          try {
            for (var i = 0; i < days.length; i++) {
              progress[t.key] = i / days.length;
              notifyListeners();
              final s = await client.rawDay(pr.scopeId, c.sensor!.id, days[i]);
              if (s.aggregated) {
                throw const SensApiError(
                  'SENS gave a summary per window, not the raw signal: export the file from the SENS web app.',
                );
              }
              final b = StringBuffer();
              for (var k = 0; k < s.length; k++) {
                final ts = s.unixMs[k];
                if (ts < fromMs || ts >= toMs) continue;
                final x = s.x.elementAtOrNull(k), y = s.y.elementAtOrNull(k), z = s.z.elementAtOrNull(k);
                if (x == null || y == null || z == null) continue;
                b.write('$ts,${_n(x)},${_n(y)},${_n(z)}\n');
                rows++;
                first ??= ts;
                last = ts;
              }
              sink.write(b);
            }
            await sink.flush();
          } catch (_) {
            await sink.close();
            if (await part.exists()) await part.delete();
            rethrow;
          } finally {
            progress.remove(t.key);
          }
          await sink.close();
          if (rows == 0) {
            await part.delete();
            throw const SensApiError('SENS has no samples of this sensor in the recording window yet.');
          }
          final bytes = await part.length();
          await part.rename(t.path);
          t.slot.downloaded = {
            'at': now().toIso8601String(),
            'bytes': bytes,
            'rows': rows,
            'sensor': c.sensor!.shortName,
            'first': DateTime.fromMillisecondsSinceEpoch(first!, isUtc: true).toIso8601String(),
            'last': DateTime.fromMillisecondsSinceEpoch(last!, isUtc: true).toIso8601String(),
            'days_synced': c.syncedDays,
            'days': c.wanted.length,
            'file': p.basename(t.path),
            'by': by,
          };
          await savePlan(t.plan);
          messages[t.key] = 'Downloaded: $rows samples${c.complete ? '' : ' (SENS did not have every day in full)'}.';
          return true;
        }, key: t.key) ??
        false;
  }

  static String _n(double v) {
    final s = v.toStringAsFixed(5);
    return s.contains('.') ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : s;
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }
}
