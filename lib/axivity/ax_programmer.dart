import 'dart:async';

import 'package:flutter/foundation.dart';

import '../study/visit_plan.dart';
import 'ax_data_file.dart';
import 'ax_device.dart';
import 'ax_downloads.dart';
import 'ax_preset.dart';

/// One Axivity slot to program: a slot of one participant's plan with the
/// recording it gets.
class AxTarget {
  final VisitPlan plan;
  final PlannedSlot slot;
  final AxRecording recording;

  AxTarget(this.plan, this.slot, this.recording);

  String get key => '${plan.participant}/${plan.visit}/${slot.key}';
  String get participant => plan.participant;

  /// `AX3` or `AX6`.
  String get device => slot.device;
  bool get isLab => slot.period == 'lab';
  bool get done => slot.initializedAt != null;

  /// The unit number typed or programmed in the plan, if any.
  int? get plannedId => axSerialNumber(slot.serial);

  String get label => '$participant · ${slot.site}${isLab ? '' : ' (free living)'}';
}

/// The unit number in a serial as typed (`AX6-12345`, `CWA17_40123`, `40123`).
int? axSerialNumber(String serial) {
  final m = RegExp(r'(\d+)\s*$').firstMatch(serial.trim());
  return m == null ? null : int.tryParse(m[1]!);
}

enum AxUnitState {
  /// Reading its ID, battery and memory.
  reading,

  /// Can be programmed now.
  ready,

  /// Battery below the study's minimum: it charges and is read again.
  charging,

  /// Has a recording with no copy found: it is not erased unless the
  /// technician confirms.
  hasData,
  programming,

  /// Programmed and checked here.
  programmed,

  /// Already holds this slot's recording (programmed before).
  alreadyProgrammed,

  /// Not of the type of any free slot, or every slot is taken.
  noSlot,
  error,
}

/// One unit plugged in.
class AxUnit {
  final String port;
  AxIdentity? id;
  AxBattery? battery;
  AxDataFile? file;
  AxUnitState state = AxUnitState.reading;
  String message = 'Reading the unit…';

  /// The slot it goes to (AxTarget.key), or null.
  String? target;

  /// Where its recording was found downloaded.
  String? copy;

  /// The technician said to erase its recording although no copy was found.
  bool eraseConfirmed = false;

  /// The technician said to program it although its battery is low.
  bool lowBatteryAccepted = false;
  bool connected = true;
  DateTime? batteryReadAt;

  AxUnit(this.port);

  String get type => id?.type ?? '';
  String get serial => id == null ? '' : '${id!.deviceId}';
  bool get busy => state == AxUnitState.reading || state == AxUnitState.programming;
  bool get finished => state == AxUnitState.programmed || state == AxUnitState.alreadyProgrammed;
}

/// Programs the Axivity units of one or more participants: units can be
/// plugged one by one, in batches or all at once. Each unit goes to the
/// slot whose serial number is already in the plan or, if none, to the next
/// free slot of its type; the technician can move it to another slot.
class AxProgrammer extends ChangeNotifier {
  final AxScanner scanner;
  final List<AxTarget> targets;
  final AxDownloadFinder finder;
  final int minBattery;

  /// Saves a plan after one of its units is programmed.
  final Future<void> Function(VisitPlan plan) savePlan;

  /// Units programmed at the same time.
  final int parallel;
  final Duration pollEvery;
  final DateTime Function() clock;

  bool autoAssign = true;
  bool autoProgram = true;

  final Map<String, AxUnit> units = {};
  Timer? _timer;
  bool _scanning = false;
  bool _disposed = false;
  final Map<VisitPlan, Future<void>> _saving = {};
  String? scanError;

  AxProgrammer({
    required this.scanner,
    required this.targets,
    required this.finder,
    required this.savePlan,
    this.minBattery = 85,
    this.parallel = 4,
    this.pollEvery = const Duration(milliseconds: 1500),
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  void start() {
    _timer ??= Timer.periodic(pollEvery, (_) => scan());
    scan();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  AxTarget? targetOf(AxUnit u) => targets.where((t) => t.key == u.target).firstOrNull;
  AxUnit? unitOf(AxTarget t) => units.values.where((u) => u.target == t.key && u.connected).firstOrNull;

  int get doneCount => targets.where((t) => t.done).length;
  List<AxUnit> get connectedUnits => [
    for (final u in units.values)
      if (u.connected) u,
  ];

  /// Free slots [u] can go to: of its type and not taken by another unit.
  List<AxTarget> slotsFor(AxUnit u) => [
    for (final t in targets)
      if (t.device == u.type && (unitOf(t) == null || unitOf(t) == u)) t,
  ];

  /// Looks for units plugged in or unplugged since the last look.
  Future<void> scan() async {
    if (_scanning || _disposed) return;
    _scanning = true;
    try {
      final List<String> ports;
      try {
        ports = await scanner.ports();
        scanError = null;
      } on Object catch (e) {
        scanError = 'Could not list the USB ports: $e';
        _changed();
        return;
      }
      for (final u in units.values) {
        if (!ports.contains(u.port) && u.connected) {
          u.connected = false;
          if (u.state == AxUnitState.programming) {
            u
              ..state = AxUnitState.error
              ..message = 'Unplugged while it was being programmed: plug it in again.';
          }
        }
      }
      // An unplugged unit that was not finished leaves no trace.
      units.removeWhere((_, u) => !u.connected && !u.finished);
      final fresh = <AxUnit>[];
      for (final port in ports) {
        final old = units[port];
        if (old != null && old.connected) continue;
        final u = AxUnit(port);
        units[port] = u;
        fresh.add(u);
      }
      _changed();
      for (final u in fresh) {
        await _inspect(u);
      }
      // A charging unit is read again every 20 s.
      for (final u in units.values) {
        if (u.connected &&
            u.state == AxUnitState.charging &&
            clock().difference(u.batteryReadAt ?? DateTime(2000)) > const Duration(seconds: 20)) {
          await _inspect(u);
        }
      }
      _assignAll();
      _programReady();
    } finally {
      _scanning = false;
    }
  }

  Future<void> _inspect(AxUnit u) async {
    u
      ..state = AxUnitState.reading
      ..message = 'Reading the unit…';
    _changed();
    AxLink? link;
    try {
      link = await scanner.open(u.port);
      final d = AxDevice(link);
      u.id ??= await AxDevice.retry(d.identity);
      u.battery = await AxDevice.retry(d.battery);
      u.batteryReadAt = clock();
      u.file ??= await AxDevice.retry(() => AxDataFile.read(d));
      if (u.file!.hasData && u.copy == null) u.copy = await finder.find(u.file!);
      _classify(u);
      await _showLed(d, u);
    } on AxError catch (e) {
      u
        ..state = AxUnitState.error
        ..message = e.message;
    } on Object catch (e) {
      u
        ..state = AxUnitState.error
        ..message = 'Could not read the unit: $e';
    } finally {
      await link?.close();
      _changed();
    }
  }

  /// Ready, charging, has data or already programmed, by what was read.
  void _classify(AxUnit u) {
    final file = u.file!;
    // The slot that has this unit's number in its plan.
    final byId = targets.where((t) => t.plannedId == u.id!.deviceId).firstOrNull;
    if (byId != null && u.target == null) {
      if (byId.device != u.type) {
        u
          ..state = AxUnitState.error
          ..message =
              'The plan has this number in ${byId.label}, a ${byId.device} slot, but this unit is an ${u.type}.';
        return;
      }
      u.target = byId.key;
    }
    final t = targetOf(u);
    final header = file.parsed;
    if (t != null && t.done && !file.hasData && header != null && t.recording.matches(header)) {
      u
        ..state = AxUnitState.alreadyProgrammed
        ..message = 'Already programmed for ${t.label}.';
      return;
    }
    if (file.hasData && u.copy == null && !u.eraseConfirmed) {
      final who = header == null ? '' : _whose(header);
      u
        ..state = AxUnitState.hasData
        ..message =
            'Has ${_mb(file.dataBytes)} recorded$who and no copy was found in the folders: '
            'download it first (OmGui) or confirm erasing it.';
      return;
    }
    final battery = u.battery?.percent ?? 0;
    if (battery < minBattery && !u.lowBatteryAccepted) {
      u
        ..state = AxUnitState.charging
        ..message = 'Battery $battery %: it is programmed when it reaches $minBattery %.';
      return;
    }
    u
      ..state = AxUnitState.ready
      ..message = file.hasData && u.copy != null
          ? 'Its recording is downloaded (${u.copy}); it is erased when programmed.'
          : 'Ready.';
  }

  static String _whose(AxHeader h) {
    final sc = h.value('_sc');
    final site = h.value('_p');
    final parts = [?sc, ?site].where((x) => x.isNotEmpty).toList();
    return parts.isEmpty ? ' (session ${h.sessionId})' : ' (${parts.join(' · ')})';
  }

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(bytes < 10485760 ? 1 : 0)} MB';

  /// Green: programmed; red: data not downloaded or error; yellow:
  /// charging; cyan: ready, with its slot; white: no slot for it.
  Future<void> _showLed(AxDevice d, AxUnit u) async {
    final colour = switch (u.state) {
      AxUnitState.programmed || AxUnitState.alreadyProgrammed => AxLed.green,
      AxUnitState.hasData || AxUnitState.error => AxLed.red,
      AxUnitState.charging => AxLed.yellow,
      AxUnitState.noSlot => AxLed.white,
      _ => u.target == null ? AxLed.white : AxLed.cyan,
    };
    try {
      await d.led(colour);
    } on AxError {
      // The colour is only a help.
    }
  }

  void _assignAll() {
    if (!autoAssign) return;
    final waiting = connectedUnits.where((u) => u.id != null && u.target == null && u.state != AxUnitState.error);
    for (final u in waiting.toList()..sort((a, b) => a.port.compareTo(b.port))) {
      final free = targets
          .where((t) => t.device == u.type && !t.done && t.plannedId == null && unitOf(t) == null)
          .firstOrNull;
      if (free != null) {
        u.target = free.key;
        if (u.state == AxUnitState.noSlot) _classify(u);
      } else if (u.state == AxUnitState.ready) {
        u
          ..state = AxUnitState.noSlot
          ..message = 'No free ${u.type} slot: unplug it or move another unit.';
      }
    }
    _changed();
  }

  /// Moves [u] to [targetKey] (null: no slot).
  void assign(AxUnit u, String? targetKey) {
    if (u.busy) return;
    for (final other in units.values) {
      if (other != u && other.target == targetKey && targetKey != null && other.connected) other.target = null;
    }
    u.target = targetKey;
    if (u.state == AxUnitState.noSlot || u.state == AxUnitState.alreadyProgrammed || u.state == AxUnitState.ready) {
      if (u.file != null) _classify(u);
    }
    _changed();
  }

  void confirmErase(AxUnit u) {
    u.eraseConfirmed = true;
    if (u.file != null) _classify(u);
    _changed();
    _programReady();
  }

  void acceptLowBattery(AxUnit u) {
    u.lowBatteryAccepted = true;
    if (u.file != null) _classify(u);
    _changed();
    _programReady();
  }

  void setAutoProgram(bool on) {
    autoProgram = on;
    _changed();
    if (on) _programReady();
  }

  void setAutoAssign(bool on) {
    autoAssign = on;
    if (on) _assignAll();
    _changed();
  }

  void _programReady() {
    if (!autoProgram) return;
    for (final u in connectedUnits) {
      if (u.state == AxUnitState.ready && u.target != null && !(targetOf(u)?.done ?? true)) program(u);
    }
  }

  int get _programming => units.values.where((u) => u.state == AxUnitState.programming).length;

  /// Programs [u] with the recording of its slot, then reads it back.
  Future<void> program(AxUnit u) async {
    final t = targetOf(u);
    if (t == null || u.busy || !u.connected) return;
    if (_programming >= parallel) return; // the next scan takes it
    u
      ..state = AxUnitState.programming
      ..message = 'Programming for ${t.label}…';
    _changed();
    AxLink? link;
    try {
      link = await scanner.open(u.port);
      final d = AxDevice(link);
      final id = await AxDevice.retry(d.identity);
      if (id.deviceId != u.id!.deviceId) {
        throw const AxError('Another unit is on this port now: unplug and plug it in.');
      }
      final r = t.recording;
      await AxDevice.retry(() => d.led(AxLed.blue));
      final now = clock();
      if (!r.stop.isAfter(now)) {
        throw AxError('The stop (${formatAxTime(r.stop)}) is already past: check the appointment.');
      }
      await AxDevice.retry(() => d.setTime(now));
      await AxDevice.retry(() => d.setRate(r.rate, hasGyro: id.hasGyro));
      await AxDevice.retry(() => d.setSession(r.sessionId));
      await AxDevice.retry(() => d.setMaxSamples(0));
      await AxDevice.retry(() => d.setFlash(r.flash));
      await AxDevice.retry(() => d.setStart(AxAt(r.start)));
      await AxDevice.retry(() => d.setStop(AxAt(r.stop)));
      await d.setMetadata(r.metadata);
      await d.eraseAndCommit();

      // Read back what the unit will do.
      final rate = await AxDevice.retry(d.rate);
      final start = await AxDevice.retry(d.start);
      final stop = await AxDevice.retry(d.stop);
      final session = await AxDevice.retry(d.session);
      final clockNow = await AxDevice.retry(d.time);
      final problems = [
        if (rate != r.rate) 'rate $rate',
        if (start != AxAt(r.start)) 'start $start',
        if (stop != AxAt(r.stop)) 'stop $stop',
        if (session != r.sessionId) 'session $session',
        if (clockNow.difference(clock()).abs() > const Duration(seconds: 5)) 'clock ${formatAxTime(clockNow)}',
      ];
      final file = await AxDevice.retry(() => AxDataFile.read(d));
      final header = file.parsed;
      if (file.hasData) problems.add('memory not erased');
      if (header == null || !r.matches(header)) problems.add('header of the data file');
      if (problems.isNotEmpty) throw AxError('Read back different: ${problems.join(', ')}. Program it again.');
      final battery = await AxDevice.retry(d.battery);

      u
        ..file = file
        ..battery = battery
        ..copy = null
        ..eraseConfirmed = false;
      t.slot
        ..serial = '${id.deviceId}'
        ..initializedAt = clock()
        ..programmed = {
          ...r.toJson(),
          'device_type': id.type,
          'firmware': id.firmware,
          'battery_percent': battery.percent,
          'programmed_at': clock().toIso8601String(),
          'by': 'study_hub',
        };
      u
        ..state = AxUnitState.programmed
        ..message = 'Programmed for ${t.label}: ${formatAxTime(r.start)} to ${formatAxTime(r.stop)}.';
      await _showLed(d, u);
      _changed();
      await _save(t.plan);
    } on AxError catch (e) {
      u
        ..state = AxUnitState.error
        ..message = e.message;
      _changed();
    } on Object catch (e) {
      u
        ..state = AxUnitState.error
        ..message = 'Programming failed: $e';
      _changed();
    } finally {
      await link?.close();
      _changed();
    }
    _programReady();
  }

  /// Saves [plan] after the saves before it, one at a time.
  Future<void> _save(VisitPlan plan) {
    final before = _saving[plan] ?? Future<void>.value();
    final next = before.then((_) => savePlan(plan)).catchError((Object e) {
      saveError = 'The plan of ${plan.participant} ${plan.visit} could not be saved: $e';
      _changed();
    });
    _saving[plan] = next;
    return next;
  }

  String? saveError;

  /// Every save started has finished.
  Future<void> flush() => Future.wait(_saving.values);

  /// Tries a unit in error again: reads it from the start.
  Future<void> retry(AxUnit u) async {
    if (u.busy || !u.connected) return;
    u
      ..file = null
      ..copy = null;
    await _inspect(u);
    _assignAll();
    _programReady();
  }

  /// Blinks the unit's LED for a few seconds so it can be found in a hub.
  Future<void> identify(AxUnit u) async {
    if (u.busy || !u.connected) return;
    AxLink? link;
    try {
      link = await scanner.open(u.port);
      final d = AxDevice(link);
      for (var i = 0; i < 6; i++) {
        await d.led(i.isEven ? AxLed.magenta : AxLed.off);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      await _showLed(d, u);
    } on Object {
      // Only a help.
    } finally {
      await link?.close();
    }
  }
}
