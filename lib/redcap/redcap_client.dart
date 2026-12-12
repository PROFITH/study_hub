import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Why REDCap could not be read, in words for the technician.
class RedcapError implements Exception {
  final String message;
  const RedcapError(this.message);

  @override
  String toString() => message;
}

/// A participant as study_hub sees it: the record ID and the few fields the
/// study configuration lists, merged across events.
class ParticipantRecord {
  final String recordId;

  /// Field → value; a field that has a value in several events keeps the
  /// first one REDCap returns.
  final Map<String, String> fields;

  const ParticipantRecord(this.recordId, this.fields);

  String field(String name) => fields[name] ?? '';
}

/// Reads from the REDCap API. study_hub only reads: no call here writes to
/// REDCap.
class RedcapClient {
  final String url;
  final String token;
  final http.Client _http;
  final Duration timeout;

  RedcapClient({
    required this.url,
    required this.token,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _http = client ?? http.Client();

  void close() => _http.close();

  Future<Object?> _post(Map<String, String> body) async {
    if (token.isEmpty) throw const RedcapError('There is no REDCap token on this computer (Settings).');
    final http.Response response;
    try {
      response = await _http
          .post(Uri.parse(url), body: {'token': token, 'format': 'json', 'returnFormat': 'json', ...body})
          .timeout(timeout);
    } on TimeoutException {
      throw RedcapError('REDCap did not answer in ${timeout.inSeconds} s ($url).');
    } on Exception catch (e) {
      throw RedcapError('Could not connect to REDCap ($url): $e');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw RedcapError('REDCap answered something that is not JSON (HTTP ${response.statusCode}).');
    }
    if (response.statusCode != 200) {
      final error = decoded is Map ? decoded['error']?.toString() : null;
      if (response.statusCode == 403) {
        throw RedcapError('REDCap refused the token (HTTP 403)${error == null ? '' : ': $error'}.');
      }
      throw RedcapError('REDCap returned HTTP ${response.statusCode}${error == null ? '' : ': $error'}.');
    }
    return decoded;
  }

  /// The project title, to show which project the token opens.
  Future<String> projectTitle() async {
    final data = await _post({'content': 'project'});
    if (data is Map && data['project_title'] != null) return data['project_title'].toString();
    throw const RedcapError('REDCap did not return the project data.');
  }

  /// The participants, with only [fields] (plus the record ID), merged over
  /// every event.
  Future<List<ParticipantRecord>> participants(List<String> fields, {String recordIdField = 'record_id'}) async {
    final asked = {recordIdField, ...fields}.toList();
    final data = await _post({
      'content': 'record',
      'type': 'flat',
      'rawOrLabel': 'raw',
      'exportCheckboxLabel': 'false',
      'exportSurveyFields': 'false',
      'exportDataAccessGroups': 'false',
      for (var i = 0; i < asked.length; i++) 'fields[$i]': asked[i],
    });
    if (data is! List) throw const RedcapError('REDCap did not return a list of records.');
    return mergeRecords(data, recordIdField: recordIdField);
  }
}

/// Merges the rows of a flat export (one per record and event) into one
/// participant per record ID, ordered by number when the IDs are numbers.
List<ParticipantRecord> mergeRecords(List<Object?> rows, {String recordIdField = 'record_id'}) {
  final merged = <String, Map<String, String>>{};
  for (final row in rows) {
    if (row is! Map) continue;
    final id = row[recordIdField]?.toString() ?? '';
    if (id.isEmpty) continue;
    final fields = merged.putIfAbsent(id, () => {});
    for (final e in row.entries) {
      final key = e.key.toString();
      if (key == recordIdField || key.startsWith('redcap_')) continue;
      final value = e.value?.toString() ?? '';
      if (value.isNotEmpty) fields.putIfAbsent(key, () => value);
    }
  }
  final ids = merged.keys.toList()
    ..sort((a, b) {
      final na = int.tryParse(a), nb = int.tryParse(b);
      if (na != null && nb != null) return na.compareTo(nb);
      if (na != null) return -1;
      if (nb != null) return 1;
      return a.compareTo(b);
    });
  return [for (final id in ids) ParticipantRecord(id, merged[id]!)];
}
