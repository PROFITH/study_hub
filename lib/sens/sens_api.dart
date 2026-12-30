import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A call to the SENS Cloud API that failed, in words for the technician.
class SensApiError implements Exception {
  final String message;
  final int? status;
  const SensApiError(this.message, {this.status});
  @override
  String toString() => message;
}

/// A SENS project the API key reaches.
class SensProject {
  final String id;
  final String scopeId;
  final String name;
  final String? timezone;
  const SensProject({required this.id, required this.scopeId, required this.name, this.timezone});

  factory SensProject.fromJson(Map<String, Object?> j) => SensProject(
    id: '${j['id']}',
    scopeId: '${j['scope_id']}',
    name: '${j['name'] ?? ''}',
    timezone: j['default_participant_timezone'] as String?,
  );
}

/// A sensor of the scope, as the cloud last heard of it.
class SensSensor {
  /// The access id of the scope (what every call takes), not the MAC.
  final String id;
  final String shortName;
  final String mac;

  /// 1 running, 0 stopped, anything else unknown.
  final int? runStateCurrent;
  final int? runStateRequested;
  final String? batteryStatus;
  final num? batteryDaysLeft;
  final num? memoryFilledPercent;
  final DateTime? lastSeen;
  final DateTime? lastSynced;
  final List<String> attachedParticipants;

  const SensSensor({
    required this.id,
    required this.shortName,
    this.mac = '',
    this.runStateCurrent,
    this.runStateRequested,
    this.batteryStatus,
    this.batteryDaysLeft,
    this.memoryFilledPercent,
    this.lastSeen,
    this.lastSynced,
    this.attachedParticipants = const [],
  });

  bool get running => runStateCurrent == 1;
  bool get turningOn => runStateRequested == 1 && runStateCurrent != 1;

  /// Whether [serial] (as written in the plan) names this sensor.
  bool matches(String serial) {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final s = norm(serial);
    return s.isNotEmpty && (norm(shortName) == s || norm(mac) == s);
  }

  factory SensSensor.fromJson(Map<String, Object?> j) {
    final battery = j['battery'] is Map ? (j['battery'] as Map).cast<String, Object?>() : const <String, Object?>{};
    final memory = j['memory'] is Map ? (j['memory'] as Map).cast<String, Object?>() : const <String, Object?>{};
    return SensSensor(
      id: '${j['id']}',
      shortName: '${j['short_name'] ?? ''}',
      mac: '${j['mac'] ?? ''}',
      runStateCurrent: (j['run_state_current'] as num?)?.toInt(),
      runStateRequested: (j['run_state_requested'] as num?)?.toInt(),
      batteryStatus: battery['status']?.toString(),
      batteryDaysLeft: battery['days_left'] as num?,
      memoryFilledPercent: memory['memory_filled_percentage'] as num?,
      lastSeen: _time(j['last_seen']),
      lastSynced: _time(j['last_synced_time']),
      attachedParticipants: [for (final x in (j['attached_participant_ids'] as List?) ?? const []) '$x'],
    );
  }
}

/// A participant (patient) of a SENS project.
class SensParticipant {
  final String id;
  final String name;
  final DateTime? start;
  final DateTime? end;
  final List<String> attachedSensors;
  const SensParticipant({required this.id, required this.name, this.start, this.end, this.attachedSensors = const []});

  factory SensParticipant.fromJson(Map<String, Object?> j) => SensParticipant(
    id: '${j['id']}',
    name: '${j['first_name'] ?? ''}',
    start: _time(j['start_time']),
    end: _time(j['end_time']),
    attachedSensors: [
      for (final x in (j['attached_sensors'] as List?) ?? const [])
        if (x != null) '$x',
    ],
  );
}

/// A UTC day of a sensor in the cloud.
class SensDay {
  final DateTime date;

  /// full, partial or none.
  final String sync;

  /// ready or not_ready.
  final String processing;
  const SensDay(this.date, this.sync, this.processing);

  bool get hasData => sync == 'full' || sync == 'partial';
}

/// Samples of one stream: Unix milliseconds and the three axes in g.
class SensSamples {
  final List<int> unixMs;
  final List<double?> x, y, z;

  /// The reply came as minimum and maximum per window: not the raw signal.
  final bool aggregated;
  const SensSamples(this.unixMs, this.x, this.y, this.z, {this.aggregated = false});

  int get length => unixMs.length;
}

DateTime? _time(Object? v) {
  if (v == null) return null;
  if (v is num) return DateTime.fromMillisecondsSinceEpoch((v < 1e11 ? v * 1000 : v).round(), isUtc: true);
  return DateTime.tryParse('$v');
}

/// The parts of the SENS Cloud REST API that study_hub uses
/// (https://app.sens.dk/api/docs). The key (token and secret) is typed on
/// each computer; nothing of it is in the code or in the study file.
class SensClient {
  static const defaultBaseUrl = 'https://app.sens.dk';

  final String baseUrl;
  final String apiToken;
  final String apiSecret;
  final String apiClient;
  final http.Client _http;
  final Duration timeout;
  String? _auth;
  String? _sessionKey;

  SensClient({
    this.baseUrl = defaultBaseUrl,
    required this.apiToken,
    required this.apiSecret,
    this.apiClient = 'study_hub',
    http.Client? client,
    this.timeout = const Duration(seconds: 60),
  }) : _http = client ?? http.Client();

  void close() => _http.close();

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/1.0/$path').replace(queryParameters: query);

  Future<void> login() async {
    if (apiToken.trim().isEmpty || apiSecret.trim().isEmpty) {
      throw const SensApiError('There is no SENS API key on this computer: add it in Settings.');
    }
    final value = await _send(
      () => _http.post(
        _uri('auth/api_token'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'api_token': apiToken.trim(),
          'api_token_secret': apiSecret.trim(),
          'api_client': apiClient,
          'session_key': ?_sessionKey,
        }),
      ),
      what: 'Sign in to SENS',
    );
    final token = value['auth_token'];
    if (token is! String || token.isEmpty) throw const SensApiError('SENS did not accept the API key.');
    _auth = token;
    _sessionKey = value['session_key'] as String? ?? _sessionKey;
  }

  Future<Map<String, Object?>> _send(Future<http.Response> Function() call, {required String what}) async {
    final http.Response r;
    try {
      r = await call().timeout(timeout);
    } on TimeoutException {
      throw SensApiError('$what: SENS did not answer in ${timeout.inSeconds} s.');
    } on Exception catch (e) {
      throw SensApiError('$what: no connection with SENS ($e).');
    }
    Object? body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      body = null;
    }
    final map = body is Map ? body.cast<String, Object?>() : const <String, Object?>{};
    final msg = map['status_msg'] ?? map['detail'] ?? '';
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw SensApiError('$what: SENS refused the API key ($msg).', status: r.statusCode);
    }
    if (r.statusCode != 200) throw SensApiError('$what: SENS answered ${r.statusCode} ($msg).', status: r.statusCode);
    final code = map['status_code'];
    if (code is num && code != 0) throw SensApiError('$what: $msg', status: r.statusCode);
    final value = map['value'];
    return value is Map ? value.cast<String, Object?>() : const {};
  }

  /// A call with the session; signs in again once when SENS has ended it.
  Future<Map<String, Object?>> _call(
    String what,
    Future<http.Response> Function(Map<String, String> headers) call,
  ) async {
    if (_auth == null) await login();
    Map<String, String> h() => {'Auth-Token': _auth!, 'Content-Type': 'application/json'};
    try {
      return await _send(() => call(h()), what: what);
    } on SensApiError catch (e) {
      if (e.status != 401) rethrow;
      await login();
      return _send(() => call(h()), what: what);
    }
  }

  Future<Map<String, Object?>> _get(String what, String path, Map<String, String> query) =>
      _call(what, (h) => _http.get(_uri(path, query), headers: h));

  Future<Map<String, Object?>> _post(String what, String path, Map<String, Object?> body) =>
      _call(what, (h) => _http.post(_uri(path), headers: h, body: jsonEncode(body)));

  static List<Map<String, Object?>> _list(Map<String, Object?> v, String key) => [
    for (final x in (v[key] as List?) ?? const [])
      if (x is Map) x.cast<String, Object?>(),
  ];

  Future<List<SensProject>> projects() async {
    final v = await _get('Read the SENS projects', 'access_scopes/list', const {});
    return [for (final j in _list(v, 'projects')) SensProject.fromJson(j)];
  }

  Future<List<SensSensor>> sensors(String scopeId, {String? projectId}) async {
    final v = await _get('Read the SENS sensors', 'sensors', {'scope_id': scopeId, 'project_id': ?projectId});
    return [for (final j in _list(v, 'sensors')) SensSensor.fromJson(j)];
  }

  Future<List<SensParticipant>> participants(String projectId) async {
    final v = await _get('Read the SENS participants', 'patients', {'project_id': projectId});
    return [for (final j in _list(v, 'patients')) SensParticipant.fromJson(j)];
  }

  /// Creates [name] in [projectId], measured with [sensorId] from [start] to
  /// [end] in [timezone].
  Future<SensParticipant> createParticipant({
    required String projectId,
    required String name,
    required String timezone,
    required DateTime start,
    required DateTime end,
    required String sensorId,
    Map<String, Object?>? meta,
  }) async {
    final v = await _post('Create $name in SENS', 'patient/create2', {
      'project_id': projectId,
      'first_name': name,
      'timezone': timezone,
      'start_time': _iso(start),
      'end_time': _iso(end),
      'sensor_id': sensorId,
      'meta': ?meta,
    });
    final p = v['patient'];
    if (p is! Map) throw SensApiError('Create $name in SENS: SENS did not return the participant.');
    return SensParticipant.fromJson(p.cast<String, Object?>());
  }

  /// Asks the sensor to start (or stop) recording: the SENS app on a phone
  /// next to it passes it on.
  Future<SensSensor?> control(String scopeId, String sensorId, {required bool activate}) async {
    final v = await _post('Turn the sensor ${activate ? 'on' : 'off'}', 'sensor/control', {
      'scope_id': scopeId,
      'sensor_id': sensorId,
      'command': activate ? 'activate' : 'deactivate',
    });
    final s = v['sensor'];
    return s is Map ? SensSensor.fromJson(s.cast<String, Object?>()) : null;
  }

  Future<List<SensDay>> days(String scopeId, String sensorId, {DateTime? from, DateTime? to}) async {
    final v = await _get('Read the days of the sensor', 'datasync/list_days', {
      'scope_id': scopeId,
      'sensor_id': sensorId,
      'stream_type': 'acc/3ax/4g',
      if (from != null) 'start_date': _date(from),
      if (to != null) 'end_date': _date(to),
    });
    return [
      for (final d in _list(v, 'days'))
        if (DateTime.tryParse('${d['date']}') case final date?)
          SensDay(
            DateTime.utc(date.year, date.month, date.day),
            '${d['sync_status'] ?? 'none'}',
            '${d['processing_status'] ?? ''}',
          ),
    ];
  }

  /// The accelerometer of one UTC [day].
  Future<SensSamples> rawDay(String scopeId, String sensorId, DateTime day) async {
    final v = await _get('Download ${_date(day)}', 'sensor/data/raw', {
      'scope_id': scopeId,
      'sensor_id': sensorId,
      'window_type': 'day',
      'streams': 'acc/3ax/4g',
      'start_time': _date(day),
    });
    final data = v['data'] is Map ? (v['data'] as Map).cast<String, Object?>() : v;
    final streams = _list(data, 'streams');
    if (streams.isEmpty) return const SensSamples([], [], [], []);
    final values = streams.first['values'] is Map
        ? (streams.first['values'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    List<double?> axis(String k) => [for (final x in (values[k] as List?) ?? const []) (x as num?)?.toDouble()];
    final ts = [
      for (final t in (values['ts'] as List?) ?? const [])
        if (t is num) (t < 1e11 ? t * 1000 : t).round(),
    ];
    return SensSamples(ts, axis('x'), axis('y'), axis('z'), aggregated: values['x_min'] != null);
  }

  static String _iso(DateTime t) {
    final o = t.timeZoneOffset;
    String two(int n) => n.abs().toString().padLeft(2, '0');
    final base = t.toIso8601String().split('.').first.replaceAll('Z', '');
    if (t.isUtc) return '${base}Z';
    return '$base${o.isNegative ? '-' : '+'}${two(o.inHours)}:${two(o.inMinutes % 60)}';
  }

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
