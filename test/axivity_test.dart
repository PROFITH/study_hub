import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:study_hub/axivity/ax_data_file.dart';
import 'package:study_hub/axivity/ax_device.dart';
import 'package:study_hub/axivity/ax_downloads.dart';
import 'package:study_hub/axivity/ax_preset.dart';
import 'package:study_hub/axivity/ax_programmer.dart';
import 'package:study_hub/study/study_config.dart';
import 'package:study_hub/study/visit_plan.dart';

import 'fake_axivity.dart';
import 'study_config_test.dart' show loadRun4health;

void main() {
  final config = loadRun4health();
  final d0 = config.visits.firstWhere((v) => v.code == 'D0');
  final fl = config.visits.firstWhere((v) => v.code == 'FL');
  final appointment = DateTime(2027, 1, 12, 9);
  final now = DateTime(2027, 1, 11, 17, 30);

  /// The Axivity slots of Day 0 and the free living it hands out.
  List<AxTarget> targetsOf(String participant, {DateTime? at, Map<String, String> serials = const {}}) {
    final out = <AxTarget>[];
    for (final visit in [d0, fl]) {
      final plan = VisitPlan.build(config, participant, visit, consent: {'ci': '1', 'ci_video': '1'});
      for (final s in plan.slots) {
        if (!config.slots[s.slot]!.isAxivity) continue;
        s.serial = serials[s.key] ?? '';
        out.add(AxTarget(plan, s, AxRecording.of(config, plan, s, appointment: at ?? appointment, operator: 'JHM')));
      }
    }
    return out;
  }

  Future<void> settle(AxProgrammer pr) async {
    for (var i = 0; i < 500; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (!pr.units.values.any((u) => u.busy)) return;
    }
    fail('the programmer did not settle');
  }

  AxProgrammer programmer(
    FakeScanner scanner,
    List<AxTarget> targets,
    List<VisitPlan> saved, {
    List<String> roots = const [],
  }) => AxProgrammer(
    scanner: scanner,
    targets: targets,
    finder: AxDownloadFinder(roots),
    minBattery: config.axivity.minBattery,
    savePlan: (plan) async => saved.add(plan),
    clock: () => now,
  );

  group('study configuration', () {
    test('RUN4HEALTH has the preset of the device guide', () {
      final ax = config.axivity;
      expect(ax.minBattery, 85);
      expect(ax.start, const Duration(hours: -1));
      expect(ax.labStop, const Duration(hours: 8));
      expect(ax.freeLivingStop, const Duration(days: 9));
      expect(ax.flash, isTrue);
      expect(ax.downloadFolders, [r'C:\RUN4HEALTH\omgui_descargas']);
      for (final id in ['ax6_shoe_l', 'ax6_shoe_r', 'ax6_ankle_l', 'ax6_ankle_r']) {
        expect(config.slots[id]!.gyroDps, 2000, reason: id);
      }
      expect(config.slots['ax3_wnd']!.gyroDps, isNull);
      expect(config.slots['ax3_wnd']!.isAxivity, isTrue);
      expect(config.slots['matrix_wnd']!.isAxivity, isFalse);
    });

    test('a gyroscope on an AX3 slot or an odd range is refused', () {
      final text = File('assets/studies/run4health.yaml').readAsStringSync();
      expect(
        () => StudyConfig.parse(
          text.replaceFirst(RegExp(r'    range_g: 8\r?\n'), '    range_g: 8\n    gyro_dps: 2000\n'),
        ),
        throwsA(isA<StudyConfigError>()),
      );
      expect(
        () => StudyConfig.parse(text.replaceFirst('gyro_dps: 2000', 'gyro_dps: 300')),
        throwsA(isA<StudyConfigError>()),
      );
    });

    test('offsets read as hours, days or minutes', () {
      expect(AxivityConfig.parseOffset('-1h'), const Duration(hours: -1));
      expect(AxivityConfig.parseOffset('+8h'), const Duration(hours: 8));
      expect(AxivityConfig.parseOffset('9d'), const Duration(days: 9));
      expect(AxivityConfig.parseOffset('90'), const Duration(minutes: 90));
      expect(() => AxivityConfig.parseOffset('tomorrow'), throwsA(isA<StudyConfigError>()));
    });
  });

  group('preset of each slot', () {
    test('laboratory ankle: 100 Hz, ±16 g, gyro 2000, 1 h before to 8 h after', () {
      final t = targetsOf('R4H003').firstWhere((t) => t.key == 'R4H003/D0/lab/ax6_ankle_l');
      final r = t.recording;
      expect(r.rate, const AxRate(100, 16, gyroDps: 2000));
      expect(r.start, DateTime(2027, 1, 12, 8));
      expect(r.stop, DateTime(2027, 1, 12, 17));
      expect(r.sessionId, 3);
      expect(r.flash, isTrue);
      final meta = parseAxMetadata(r.metadata);
      expect(meta, {
        '_c': 'UGR',
        '_s': 'RUN4HEALTH',
        '_so': 'JHM',
        '_sc': 'R4H003',
        '_p': 'D0 left ankle',
        '_n': 'ax6_ankle_l',
      });
    });

    test('free-living ankle stops the day after Day 8; wrist AX3 has no gyroscope', () {
      final targets = targetsOf('R4H003');
      final flAnkle = targets.firstWhere((t) => t.key == 'R4H003/FL/free_living/ax6_ankle_r');
      expect(flAnkle.recording.stop, DateTime(2027, 1, 21, 9));
      expect(parseAxMetadata(flAnkle.recording.metadata)['_p'], 'FL right ankle');
      final wrist = targets.firstWhere((t) => t.slot.slot == 'ax3_wnd');
      expect(wrist.recording.rate, const AxRate(100, 8));
      // Day 0: 2 AX3 and 4 AX6 in the laboratory, 2 AX6 for free living.
      expect(targets.where((t) => t.device == 'AX3'), hasLength(2));
      expect(targets.where((t) => t.device == 'AX6'), hasLength(6));
    });

    test('an empty operator is left out of the metadata', () {
      final plan = VisitPlan.build(config, 'R4H010', d0, consent: {'ci': '1'});
      final s = plan.slots.firstWhere((s) => s.slot == 'ax3_wd');
      final r = AxRecording.of(config, plan, s, appointment: appointment);
      expect(parseAxMetadata(r.metadata).containsKey('_so'), isFalse);
      expect(r.sessionId, 10);
    });
  });

  group('the device protocol', () {
    test('reads identity, battery and an empty data file', () async {
      final scanner = FakeScanner()..plugged['COM5'] = FakeAx('AX6', 40123, battery: 91);
      final d = AxDevice(await scanner.open('COM5'));
      final id = await d.identity();
      expect(id.type, 'AX6');
      expect(id.deviceId, 40123);
      expect((await d.battery()).percent, 91);
      final file = await AxDataFile.read(d);
      expect(file.length, 1024);
      expect(file.hasData, isFalse);
    });

    test('reads a recording and whose it is from the header', () async {
      final unit = FakeAx('AX3', 1234)..record(bytes: 5 << 20, subject: 'R4H009');
      final scanner = FakeScanner()..plugged['COM3'] = unit;
      final file = await AxDataFile.read(AxDevice(await scanner.open('COM3')));
      expect(file.hasData, isTrue);
      expect(file.dataBytes, 5 << 20);
      final h = file.parsed!;
      expect(h.deviceId, 1234);
      expect(h.sessionId, 9);
      expect(h.value('_sc'), 'R4H009');
      expect(h.value('_p'), 'D0 left ankle');
      expect(h.start, AxAt(DateTime(2026, 12, 1, 8)));
    });

    test('rate codes follow the firmware documentation', () {
      expect(const AxRate(100, 16).code, 10);
      expect(const AxRate(100, 8).code, 74);
      expect(const AxRate(12.5, 2).code, 7 | 192);
      expect(AxRate.fromCode(74), const AxRate(100, 8));
      expect(() => AxRate(30, 8).code, throwsA(isA<AxError>()));
    });

    test('a command without answer fails after its time-out', () async {
      final unit = FakeAx('AX3', 1)..mute = 'ID';
      final scanner = FakeScanner()..plugged['COM3'] = unit;
      final d = AxDevice(await scanner.open('COM3'), timeout: const Duration(milliseconds: 50));
      await expectLater(d.identity(), throwsA(isA<AxError>()));
    });

    test('dates in both formats of the firmware', () {
      expect(parseAxWhen('2027/01/12,08:00:00'), AxAt(DateTime(2027, 1, 12, 8)));
      expect(parseAxWhen('2027-01-12 08:00:00'), AxAt(DateTime(2027, 1, 12, 8)));
      expect(parseAxWhen('0'), const AxAlways());
      expect(parseAxWhen('-1'), const AxNever());
      expect(formatAxTime(DateTime(2027, 1, 2, 3, 4, 5)), '2027/01/02,03:04:05');
    });
  });

  group('programming', () {
    test('all at once: each unit to a free slot of its type, programmed and checked', () async {
      final scanner = FakeScanner();
      final ax6 = [for (var i = 0; i < 6; i++) FakeAx('AX6', 6000 + i)];
      final ax3 = [for (var i = 0; i < 2; i++) FakeAx('AX3', 3000 + i)];
      for (var i = 0; i < 8; i++) {
        scanner.plugged['COM${10 + i}'] = i < 6 ? ax6[i] : ax3[i - 6];
      }
      final targets = targetsOf('R4H001');
      final saved = <VisitPlan>[];
      final pr = programmer(scanner, targets, saved);
      await pr.scan();
      await settle(pr);
      await pr.flush();

      expect(pr.doneCount, 8);
      expect(pr.units.values.every((u) => u.state == AxUnitState.programmed), isTrue);
      final ankle = targets.firstWhere((t) => t.key == 'R4H001/D0/lab/ax6_ankle_l');
      final unit = ax6.firstWhere((u) => '${u.deviceId}' == ankle.slot.serial);
      expect(unit.session, 1);
      expect(unit.gyro, 2000);
      expect(unit.rateCode, 10);
      expect(unit.start, '2027/01/12,08:00:00');
      expect(unit.stop, '2027/01/12,17:00:00');
      expect(unit.debug, 3);
      expect(parseAxMetadata(unit.metadata)['_sc'], 'R4H001');
      expect(unit.log, contains('FORMAT QC'));
      expect(unit.led, AxLed.green);
      expect(ankle.slot.initializedAt, now);
      expect(ankle.slot.programmed!['gyro_dps'], 2000);
      expect(ankle.slot.programmed!['device_type'], 'AX6');
      // Both plans (Day 0 and free living) were saved.
      expect(saved.map((p) => p.visit).toSet(), {'D0', 'FL'});
      final wrists = targets.where((t) => t.device == 'AX3');
      expect(wrists.map((t) => t.slot.serial).toSet(), {'3000', '3001'});
    });

    test('one by one: the serial typed in the plan wins, then the next free slot', () async {
      final scanner = FakeScanner();
      final targets = targetsOf('R4H002', serials: {'free_living/ax6_ankle_r': 'AX6-7777'});
      final pr = programmer(scanner, targets, []);
      scanner.plugged['COM4'] = FakeAx('AX6', 7777);
      await pr.scan();
      await settle(pr);
      final flRight = targets.firstWhere((t) => t.key == 'R4H002/FL/free_living/ax6_ankle_r');
      expect(flRight.done, isTrue);
      expect(flRight.slot.serial, '7777');

      // Unplugged and the next one plugged into the same port.
      scanner.plugged['COM4'] = FakeAx('AX6', 7001);
      await pr.scan(); // sees COM4 still there: same port, so unplug first
      scanner.plugged.remove('COM4');
      await pr.scan();
      expect(pr.units['COM4']!.connected, isFalse); // the programmed one stays listed
      scanner.plugged['COM4'] = FakeAx('AX6', 7001);
      await pr.scan();
      await settle(pr);
      final first = targets.firstWhere((t) => t.device == 'AX6' && t.slot.serial == '7001');
      expect(first.key, 'R4H002/D0/lab/ax6_shoe_l');
    });

    test('several participants: their slots are filled in order', () async {
      final scanner = FakeScanner();
      final targets = [...targetsOf('R4H001'), ...targetsOf('R4H002', at: DateTime(2027, 1, 12, 11))];
      for (var i = 0; i < 4; i++) {
        scanner.plugged['COM${20 + i}'] = FakeAx('AX3', 100 + i);
      }
      final pr = programmer(scanner, targets, []);
      await pr.scan();
      await settle(pr);
      final wrists = targets.where((t) => t.device == 'AX3').toList();
      expect(wrists.every((t) => t.done), isTrue);
      final r2 = wrists.firstWhere((t) => t.participant == 'R4H002');
      expect(r2.recording.start, DateTime(2027, 1, 12, 10));
      expect(r2.recording.sessionId, 2);
    });

    test('a unit with data not downloaded is not erased until confirmed', () async {
      final scanner = FakeScanner();
      final old = FakeAx('AX6', 5555)..record(bytes: 900 << 20);
      scanner.plugged['COM7'] = old;
      final targets = targetsOf('R4H004');
      final pr = programmer(scanner, targets, []);
      await pr.scan();
      await settle(pr);
      final u = pr.units['COM7']!;
      expect(u.state, AxUnitState.hasData);
      expect(u.message, contains('R4H009'));
      expect(old.log.where((c) => c.startsWith('FORMAT')), isEmpty);
      expect(old.led, AxLed.red);
      expect(targets.any((t) => t.done), isFalse);

      pr.confirmErase(u);
      await settle(pr);
      expect(u.state, AxUnitState.programmed);
      expect(old.fileLength, 1024);
    });

    test('a unit whose recording is in a folder is erased and programmed', () async {
      final dir = Directory.systemTemp.createTempSync('ax');
      addTearDown(() => dir.deleteSync(recursive: true));
      final old = FakeAx('AX3', 4321)..record(bytes: 4096);
      // The download, renamed in the participant's folder.
      final copy = File(p.join(dir.path, 'R4H009', 'D0', 'R4H009_D0_ax3_wnd.cwa'))..createSync(recursive: true);
      copy.writeAsBytesSync([...old.header, ...List.filled(4096, 0)]);
      // A shorter copy (download cut) does not count.
      File(p.join(dir.path, 'cut.cwa')).writeAsBytesSync(old.header);

      final scanner = FakeScanner()..plugged['COM8'] = old;
      final pr = programmer(scanner, targetsOf('R4H005'), [], roots: [dir.path]);
      await pr.scan();
      await settle(pr);
      final u = pr.units['COM8']!;
      expect(u.state, AxUnitState.programmed);
      expect(old.log, contains('FORMAT QC'));
    });

    test('low battery waits; the technician can program it anyway', () async {
      final unit = FakeAx('AX3', 77, battery: 60);
      final scanner = FakeScanner()..plugged['COM9'] = unit;
      final pr = programmer(scanner, targetsOf('R4H006'), []);
      await pr.scan();
      await settle(pr);
      final u = pr.units['COM9']!;
      expect(u.state, AxUnitState.charging);
      expect(unit.led, AxLed.yellow);
      pr.acceptLowBattery(u);
      await settle(pr);
      expect(u.state, AxUnitState.programmed);
    });

    test('a unit plugged in again is recognised as already programmed', () async {
      final unit = FakeAx('AX6', 6100);
      final scanner = FakeScanner()..plugged['COM2'] = unit;
      final targets = targetsOf('R4H007');
      final pr = programmer(scanner, targets, []);
      await pr.scan();
      await settle(pr);
      final formats = unit.log.where((c) => c.startsWith('FORMAT')).length;
      expect(formats, 1);

      // A new window (the next day), same plan with its serial.
      final again = programmer(scanner, targets, []);
      await again.scan();
      await settle(again);
      expect(again.units['COM2']!.state, AxUnitState.alreadyProgrammed);
      expect(unit.log.where((c) => c.startsWith('FORMAT')).length, formats);
    });

    test('a serial typed in a slot of the other type is an error, not a programming', () async {
      final unit = FakeAx('AX3', 8888);
      final scanner = FakeScanner()..plugged['COM1'] = unit;
      final pr = programmer(scanner, targetsOf('R4H008', serials: {'lab/ax6_shoe_l': '8888'}), []);
      await pr.scan();
      await settle(pr);
      expect(pr.units['COM1']!.state, AxUnitState.error);
      expect(unit.log.where((c) => c.startsWith('FORMAT')), isEmpty);
    });

    test('without auto-program nothing is written until asked', () async {
      final unit = FakeAx('AX3', 99);
      final scanner = FakeScanner()..plugged['COM6'] = unit;
      final pr = programmer(scanner, targetsOf('R4H011'), [])..autoProgram = false;
      await pr.scan();
      await settle(pr);
      final u = pr.units['COM6']!;
      expect(u.state, AxUnitState.ready);
      expect(u.target, 'R4H011/D0/lab/ax3_wnd');
      pr.assign(u, 'R4H011/D0/lab/ax3_wd');
      await pr.program(u);
      await settle(pr);
      expect(u.state, AxUnitState.programmed);
      expect(pr.targets.firstWhere((t) => t.key == 'R4H011/D0/lab/ax3_wd').slot.serial, '99');
    });
  });

  test('the plan file keeps the appointment, the gyroscope and what was programmed', () async {
    final dir = Directory.systemTemp.createTempSync('plan');
    addTearDown(() => dir.deleteSync(recursive: true));
    final plan = VisitPlan.build(config, 'R4H001', fl, consent: {'ci': '1'})..appointment = appointment;
    plan.slots.firstWhere((s) => s.slot == 'ax6_ankle_l')
      ..serial = '6001'
      ..initializedAt = now
      ..programmed = {'session_id': 1, 'by': 'study_hub'};
    final path = VisitPlan.pathFor(p.join(dir.path, 'R4H001'), 'FL');
    await plan.save(path);
    final json = jsonDecode(File(path).readAsStringSync()) as Map;
    expect(json['appointment'], appointment.toIso8601String());
    final slot = (json['slots'] as List).firstWhere((s) => s['slot'] == 'ax6_ankle_l') as Map;
    expect(slot['gyro_dps'], 2000);
    expect(slot['programmed'], {'session_id': 1, 'by': 'study_hub'});
    expect(await VisitPlan.savedAppointment(path), appointment);
    expect((await VisitPlan.savedSlots(path))['free_living/ax6_ankle_l']!.programmed, {
      'session_id': 1,
      'by': 'study_hub',
    });
  });
}
