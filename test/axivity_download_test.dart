import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:study_hub/axivity/ax_downloader.dart';
import 'package:study_hub/download/download_target.dart';
import 'package:study_hub/study/visit_plan.dart';

import 'study_config_test.dart' show loadRun4health;

/// Folders standing in for the drives Windows shows for plugged-in units.
class FakeDrives implements DriveLister {
  final List<String> list = [];
  @override
  Future<List<String>> roots() async => List.of(list);
}

/// A CWA file: the 1024-byte header and [data] bytes after it.
Uint8List cwa(int deviceId, {int session = 1, String meta = '', int data = 4096}) {
  final b = Uint8List(1024 + data)..fillRange(0, 1024, 0xff);
  final v = ByteData.sublistView(b);
  b[0] = 0x4D;
  b[1] = 0x44;
  v.setUint16(2, 1020, Endian.little);
  v.setUint16(5, deviceId & 0xffff, Endian.little);
  v.setUint32(7, session, Endian.little);
  v.setUint16(11, deviceId >> 16, Endian.little);
  v.setUint32(13, 0, Endian.little);
  v.setUint32(17, 0xffffffff, Endian.little);
  b.setRange(64, 64 + 448, meta.padRight(448).codeUnits);
  for (var i = 1024; i < b.length; i++) {
    b[i] = i % 251;
  }
  return b;
}

void main() {
  final config = loadRun4health();
  final fl = config.visits.firstWhere((v) => v.code == 'FL');
  final d0 = config.visits.firstWhere((v) => v.code == 'D0');
  late Directory tmp;
  late FakeDrives drives;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('axdl');
    drives = FakeDrives();
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<String> plug(String name, Uint8List file) async {
    final root = p.join(tmp.path, 'drive_$name');
    await Directory(root).create();
    await File(p.join(root, 'CWA-DATA.CWA')).writeAsBytes(file);
    drives.list.add(root);
    return root;
  }

  DownloadTarget target(String id, String slotId, {String serial = '', Map<String, Object?>? programmed}) {
    final visit = config.slots[slotId]!.id.startsWith('ax6_ankle') ? fl : d0;
    final plan = VisitPlan.build(config, id, visit);
    final slot = plan.slots.firstWhere((s) => s.slot == slotId)
      ..serial = serial
      ..programmed = programmed;
    return DownloadTarget(
      plan: plan,
      slot: slot,
      visit: visit,
      path: p.join(tmp.path, 'data', id, visit.folder, slot.expectedFiles.first),
    );
  }

  Future<void> settle(AxDownloader d) async {
    await d.scan();
    await d.flush();
  }

  test('a unit programmed by study_hub goes to its own file by itself, checked, and the plan says so', () async {
    final saved = <String>[];
    final ts = [target('R4H001', 'ax6_ankle_l'), target('R4H001', 'ax6_ankle_r'), target('R4H002', 'ax6_ankle_l')];
    final d = AxDownloader(drives: drives, targets: ts, saved: (t) async => saved.add(t.key));
    final file = cwa(40123, session: 1, meta: '_sc=R4H001&_n=ax6_ankle_r');
    await plug('E', file);
    await settle(d);
    final t = ts[1];
    expect(d.found.values.single.state, AxDriveState.done, reason: d.found.values.single.message);
    expect(t.path, endsWith(p.join('R4H001', 'FL', 'R4H001_FL_ax6_ankle_r.cwa')));
    expect(await File(t.path).readAsBytes(), file);
    expect(File('${t.path}.part').existsSync(), isFalse);
    expect(t.slot.downloaded!['device_id'], 40123);
    expect(t.slot.serial, '40123');
    expect(saved, [t.key]);
    expect(ts[0].done || ts[2].done, isFalse);
    d.dispose();
  });

  test('by serial number when the metadata does not say; never to another participant', () async {
    final ts = [target('R4H001', 'ax6_ankle_l', serial: 'AX6-40001'), target('R4H002', 'ax6_ankle_l', serial: '40002')];
    final d = AxDownloader(drives: drives, targets: ts, saved: (_) async {});
    await plug('F', cwa(40002));
    await plug('G', cwa(40001, meta: '_sc=R4H009'));
    await settle(d);
    expect(ts[1].done, isTrue);
    final other = d.found.values.firstWhere((x) => x.header.deviceId == 40001);
    expect(other.state, AxDriveState.unknown);
    expect(ts[0].done, isFalse);
    d.dispose();
  });

  test('two possible slots wait for the technician, then it copies', () async {
    final ts = [target('R4H003', 'ax6_ankle_l', serial: '5'), target('R4H003', 'ax6_ankle_r', serial: '5')];
    final d = AxDownloader(drives: drives, targets: ts, saved: (_) async {});
    await plug('H', cwa(5));
    await settle(d);
    final x = d.found.values.single;
    expect(x.state, AxDriveState.unknown);
    d.assign(x, ts[1].key);
    await d.flush();
    expect(x.state, AxDriveState.done);
    expect(ts[1].done, isTrue);
    d.dispose();
  });

  test('an existing file is never replaced and a unit with no recording is left alone', () async {
    final ts = [target('R4H004', 'ax6_ankle_l', serial: '7'), target('R4H004', 'ax6_ankle_r', serial: '8')];
    await File(ts[0].path).create(recursive: true);
    await File(ts[0].path).writeAsString('old');
    final d = AxDownloader(drives: drives, targets: ts, saved: (_) async {});
    await plug('I', cwa(7));
    await plug('J', cwa(8, data: 0));
    await settle(d);
    final a = d.found.values.firstWhere((x) => x.header.deviceId == 7);
    final b = d.found.values.firstWhere((x) => x.header.deviceId == 8);
    expect(a.state, AxDriveState.error);
    expect(a.message, contains('already exists'));
    expect(await File(ts[0].path).readAsString(), 'old');
    expect(b.state, AxDriveState.noData);
    expect(ts[1].done, isFalse);
    d.dispose();
  });

  test('a unit unplugged disappears from the list', () async {
    final d = AxDownloader(drives: drives, targets: const [], saved: (_) async {});
    await plug('K', cwa(9));
    await settle(d);
    expect(d.found, hasLength(1));
    drives.list.clear();
    await settle(d);
    expect(d.found, isEmpty);
    d.dispose();
  });

  test('the plan keeps what was downloaded', () async {
    final t = target('R4H005', 'ax6_ankle_l')..slot.downloaded = {'at': '2027-01-20T10:00:00', 'bytes': 10};
    final path = p.join(tmp.path, 'plan.json');
    await t.plan.save(path);
    final saved = await VisitPlan.savedSlots(path);
    expect(saved[t.slot.key]!.downloaded!['bytes'], 10);
  });
}
