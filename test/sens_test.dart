import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:study_hub/download/download_target.dart';
import 'package:study_hub/sens/sens_api.dart';
import 'package:study_hub/sens/sens_session.dart';
import 'package:study_hub/study/visit_plan.dart';

import 'study_config_test.dart' show loadRun4health;

/// A SENS Cloud that answers like the public API (values wrapped in
/// status_code / status_msg / value) and keeps what it is asked.
class FakeSens {
  final calls = <String>[];
  final created = <Map<String, Object?>>[];
  final controls = <Map<String, Object?>>[];
  final projects = <Map<String, Object?>>[
    {'id': 'P1', 'scope_id': 'S1', 'name': 'RUN4HEALTH'},
  ];
  final patients = <Map<String, Object?>>[];
  final sensor = <String, Object?>{
    'id': 'ACC1',
    'mac': '00:11:22:33:44:55',
    'short_name': 'SENS-0042',
    'run_state_current': 0,
    'run_state_requested': 0,
    'battery': {'status': 'good', 'days_left': 120},
    'memory': {'memory_filled_percentage': 3},
    'last_synced_time': '2027-01-10T08:00:00Z',
  };
  Map<String, String> daySync = {};
  bool aggregated = false;
  bool expireOnce = false;

  /// Samples every 80 ms (12.5 Hz) of a UTC day, in Unix seconds as floats.
  Map<String, Object?> rawOf(String date) {
    final d = DateTime.parse('${date}T00:00:00Z');
    final ts = <num>[], x = <double>[], y = <double>[], z = <double>[];
    for (var ms = 0; ms < 86400000; ms += 3600000 ~/ 10) {
      ts.add((d.millisecondsSinceEpoch + ms) / 1000);
      x.add(0.01);
      y.add(-0.5);
      z.add(1.0);
    }
    return {
      'data': {
        'streams': [
          {
            'stream_type': 'acc/3ax/4g',
            'values': {'ts': ts, 'x': x, 'y': y, 'z': z, if (aggregated) 'x_min': x},
          },
        ],
      },
    };
  }

  http.Response ok(Object value) =>
      http.Response(jsonEncode({'status_code': 0, 'status_msg': 'OK', 'value': value}), 200);

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api/1.0/', '');
    calls.add(path);
    if (path == 'auth/api_token') {
      final b = jsonDecode(r.body) as Map;
      if (b['api_token'] != 'tok' || b['api_token_secret'] != 'sec') {
        return http.Response(jsonEncode({'status_code': 1, 'status_msg': 'Invalid token'}), 401);
      }
      expect(b['api_client'], 'study_hub');
      return ok({'auth_token': 'AUTH', 'session_key': 'SK'});
    }
    if (r.headers['Auth-Token'] != 'AUTH') return http.Response('{}', 401);
    if (expireOnce) {
      expireOnce = false;
      return http.Response(jsonEncode({'status_code': 1, 'status_msg': 'expired'}), 401);
    }
    final q = r.url.queryParameters;
    switch (path) {
      case 'access_scopes/list':
        return ok({'scopes': [], 'projects': projects});
      case 'sensors':
        expect(q['scope_id'], 'S1');
        return ok({
          'sensors': [sensor],
        });
      case 'patients':
        return ok({'patients': patients});
      case 'patient/create2':
        final b = (jsonDecode(r.body) as Map).cast<String, Object?>();
        created.add(b);
        final pt = {
          'id': 'PT${patients.length + 1}',
          'first_name': b['first_name'],
          'start_time': b['start_time'],
          'end_time': b['end_time'],
          'attached_sensors': [b['sensor_id']],
        };
        patients.add(pt);
        return ok({'patient': pt, 'sensors': []});
      case 'sensor/control':
        final b = (jsonDecode(r.body) as Map).cast<String, Object?>();
        controls.add(b);
        sensor['run_state_requested'] = b['command'] == 'activate' ? 1 : 0;
        return ok({'sensor': sensor});
      case 'datasync/list_days':
        return ok({
          'days': [
            for (final e in daySync.entries) {'date': e.key, 'sync_status': e.value, 'processing_status': 'ready'},
          ],
        });
      case 'sensor/data/raw':
        expect(q['window_type'], 'day');
        return ok(rawOf(q['start_time']!));
    }
    return http.Response('{}', 404);
  });

  SensClient sens({String token = 'tok'}) => SensClient(apiToken: token, apiSecret: 'sec', client: client);
}

void main() {
  final config = loadRun4health();
  final d0 = config.visits.firstWhere((v) => v.code == 'D0');
  final fl = config.visits.firstWhere((v) => v.code == 'FL');
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('sens'));
  tearDown(() => tmp.delete(recursive: true));

  test('the study file names the SENS project; the API key is not in it', () {
    expect(config.sens, isNotNull);
    expect(config.sens!.participant, '{participant}_{visit}');
    expect(config.sens!.timezone, 'Europe/Madrid');
    final yaml = File('assets/studies/run4health.yaml').readAsStringSync();
    expect(yaml, isNot(contains('api_token')));
  });

  test('the client signs in with the key, sends Auth-Token and signs in again when the session ends', () async {
    final f = FakeSens();
    final c = f.sens();
    expect((await c.projects()).single.name, 'RUN4HEALTH');
    f.expireOnce = true;
    expect((await c.sensors('S1')).single.shortName, 'SENS-0042');
    expect(f.calls.where((x) => x == 'auth/api_token').length, 2);
    await expectLater(
      SensClient(apiToken: '', apiSecret: '', client: f.client).projects(),
      throwsA(isA<SensApiError>().having((e) => e.message, 'message', contains('Settings'))),
    );
    await expectLater(f.sens(token: 'bad').projects(), throwsA(isA<SensApiError>()));
  });

  SensSetup setupFor(String id, DateTime appointment) => SensSetup(
    config: config,
    participant: id,
    visit: d0,
    plans: [VisitPlan.build(config, id, d0), VisitPlan.build(config, id, fl)],
    appointment: appointment,
  );

  test('set up: creates R4H001_D0 with the sensor of the plan, asks it to start and marks both plans', () async {
    final f = FakeSens();
    final saved = <String>[];
    final s = SensSession(client: f.sens(), config: config, savePlan: (pl) async => saved.add(pl.visit));
    expect(await s.connect(), isTrue, reason: s.error);
    final setup = setupFor('R4H001', DateTime(2027, 1, 11, 9));
    for (final (_, slot) in setup.slots) {
      slot.serial = '0042';
    }
    expect(s.sensorFor('0042'), isNull, reason: 'a partial number is not the sensor');
    for (final (_, slot) in setup.slots) {
      slot.serial = 'sens 0042';
    }
    expect(setup.slots.length, 2);
    expect(await s.setUp(setup), isTrue, reason: s.messages[setup.key]);
    final body = f.created.single;
    expect(body['first_name'], 'R4H001_D0');
    expect(body['project_id'], 'P1');
    expect(body['sensor_id'], 'ACC1');
    expect(body['timezone'], 'Europe/Madrid');
    expect(
      DateTime.parse(body['start_time'] as String).millisecondsSinceEpoch,
      DateTime(2027, 1, 11, 8).millisecondsSinceEpoch,
    );
    expect(
      DateTime.parse(body['end_time'] as String).millisecondsSinceEpoch,
      DateTime(2027, 1, 20, 9).millisecondsSinceEpoch,
    );
    expect(f.controls.single, {'scope_id': 'S1', 'sensor_id': 'ACC1', 'command': 'activate'});
    expect(saved, ['D0', 'FL']);
    expect(setup.done, isTrue);
    final lab = setup.slots.firstWhere((x) => x.$2.period == 'lab').$2;
    expect(lab.initializedAt, isNotNull);
    expect(lab.serial, 'SENS-0042');
    expect(
      DateTime.parse(lab.programmed!['stop'] as String).millisecondsSinceEpoch,
      DateTime(2027, 1, 11, 17).millisecondsSinceEpoch,
    );
    expect(s.messages[setup.key], contains('SENS app'));

    // Again: the participant is there, so only the sensor is asked again.
    expect(await s.setUp(setup), isTrue);
    expect(f.created.length, 1);
    expect(f.controls.length, 2);
    s.dispose();
  });

  test('set up refuses a sensor that is not in the project', () async {
    final f = FakeSens();
    final s = SensSession(client: f.sens(), config: config, savePlan: (_) async {});
    await s.connect();
    final setup = setupFor('R4H002', DateTime(2027, 1, 11, 9));
    for (final (_, slot) in setup.slots) {
      slot.serial = 'SENS-9999';
    }
    expect(await s.setUp(setup), isFalse);
    expect(s.messages[setup.key], contains('not in the SENS project'));
    expect(f.created, isEmpty);
    s.dispose();
  });

  test('several projects and no name in the study file: says which to write', () async {
    final f = FakeSens()..projects.add({'id': 'P2', 'scope_id': 'S1', 'name': 'Other'});
    final s = SensSession(client: f.sens(), config: config, savePlan: (_) async {});
    expect(await s.connect(), isFalse);
    expect(s.error, contains('sens: project'));
    s.dispose();
  });

  DownloadTarget flTarget(String id) {
    final plan = VisitPlan.build(config, id, fl)..appointment = DateTime.utc(2027, 1, 11, 9);
    final slot = plan.slots.firstWhere((x) => x.slot == 'sens_thigh')
      ..serial = 'SENS-0042'
      ..programmed = {
        'by': SensSession.by,
        'sens_sensor_id': 'ACC1',
        'start': DateTime.utc(2027, 1, 11, 8).toIso8601String(),
        'stop': DateTime.utc(2027, 1, 13, 9).toIso8601String(),
      };
    return DownloadTarget(
      plan: plan,
      slot: slot,
      visit: fl,
      path: p.join(tmp.path, id, 'FL', slot.expectedFiles.first),
    );
  }

  test('download: the window of the plan, as unixts (ms), x, y, z in the expected CSV', () async {
    final f = FakeSens()..daySync = {'2027-01-11': 'full', '2027-01-12': 'full', '2027-01-13': 'partial'};
    final saved = <String>[];
    final s = SensSession(client: f.sens(), config: config, savePlan: (pl) async => saved.add(pl.visit));
    await s.connect();
    final t = flTarget('R4H001');
    expect(t.fileName, 'R4H001_FL_sens_thigh.csv');
    final c = await s.check(t);
    expect(c.wanted.length, 3);
    expect(c.syncedDays, 2);
    expect(c.complete, isFalse);
    expect(c.any, isTrue);
    expect(await s.download(t), isTrue, reason: s.messages[t.key]);
    final lines = File(t.path).readAsLinesSync();
    expect(lines.first, 'unixts,x,y,z');
    final first = int.parse(lines[1].split(',').first);
    final last = int.parse(lines.last.split(',').first);
    expect(first, DateTime.utc(2027, 1, 11, 8).millisecondsSinceEpoch);
    expect(last, lessThan(DateTime.utc(2027, 1, 13, 9).millisecondsSinceEpoch));
    expect(lines[1].split(',').sublist(1), ['0.01', '-0.5', '1']);
    expect(File('${t.path}.part').existsSync(), isFalse);
    expect(t.done, isTrue);
    expect(t.slot.downloaded!['rows'], lines.length - 1);
    expect(t.slot.downloaded!['days_synced'], 2);
    expect(saved, ['FL']);
    expect(s.messages[t.key], contains('not have every day'));

    // Never over a file that is there.
    t.slot.downloaded = null;
    expect(await s.download(t), isFalse);
    expect(s.messages[t.key], contains('already exists'));
    s.dispose();
  });

  test('a summary instead of the raw signal leaves no file', () async {
    final f = FakeSens()
      ..daySync = {'2027-01-11': 'full'}
      ..aggregated = true;
    final s = SensSession(client: f.sens(), config: config, savePlan: (_) async {});
    await s.connect();
    final t = flTarget('R4H003');
    expect(await s.download(t), isFalse);
    expect(s.messages[t.key], contains('web app'));
    expect(File(t.path).existsSync() || File('${t.path}.part').existsSync(), isFalse);
    expect(t.done, isFalse);
    s.dispose();
  });
}
