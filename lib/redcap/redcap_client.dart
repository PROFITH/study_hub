import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'redcap_field.dart';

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

/// Talks to the REDCap API. It writes only with [createParticipant], which
/// adds a new record and never changes one, and [importRows].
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

  /// Sends [body] and returns REDCap's answer as text. An error status is
  /// turned into a [RedcapError] with REDCap's own message.
  Future<String> _postText(Map<String, String> body) async {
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
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode != 200) {
      String? error;
      try {
        final decoded = jsonDecode(text);
        error = decoded is Map ? decoded['error']?.toString() : null;
      } on FormatException {
        error = null;
      }
      if (response.statusCode == 403) {
        throw RedcapError('REDCap refused the token (HTTP 403)${error == null ? '' : ': $error'}.');
      }
      throw RedcapError('REDCap returned HTTP ${response.statusCode}${error == null ? '' : ': $error'}.');
    }
    return text;
  }

  Future<Object?> _post(Map<String, String> body) async {
    final text = await _postText(body);
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const RedcapError('REDCap answered something that is not JSON.');
    }
  }

  /// REDCap answers some calls (survey links) with the bare text; anything
  /// that is not a web address is an error.
  Future<String> _link(Map<String, String> body, String what) async {
    final text = (await _postText(body)).trim();
    if (text.startsWith('https://') || text.startsWith('http://')) return text;
    String? error;
    try {
      final decoded = jsonDecode(text);
      error = decoded is Map ? decoded['error']?.toString() : null;
    } on FormatException {
      error = null;
    }
    throw RedcapError('REDCap gave no $what${error == null ? '' : ': $error'}.');
  }

  /// The link to the survey of [instrument] for [recordId] in [event]. The
  /// instrument must be enabled as a survey in the project (and in that
  /// event). REDCap makes the link when it is asked; nothing is sent to the
  /// participant.
  Future<String> surveyLink(String recordId, String instrument, {String? event, int instance = 1}) => _link({
    'content': 'surveyLink',
    'record': recordId,
    'instrument': instrument,
    if (event != null && event.isNotEmpty) 'event': event,
    'repeat_instance': '$instance',
  }, 'survey link for $instrument');

  /// The link to the participant's survey queue (every survey that is
  /// their turn, one after the other). The project must have the survey
  /// queue on.
  Future<String> surveyQueueLink(String recordId) =>
      _link({'content': 'surveyQueueLink', 'record': recordId}, 'survey queue link');

  /// Instrument name → its label, in the project's order.
  Future<Map<String, String>> instrumentLabels() async {
    final data = await _post({'content': 'instrument'});
    if (data is! List) throw const RedcapError('REDCap did not return the instruments.');
    return {
      for (final m in data)
        if (m is Map) m['instrument_name'].toString(): m['instrument_label']?.toString() ?? '',
    };
  }

  /// The status of each of [instruments] for [recordId] in [event]: the
  /// value of its `<instrument>_complete` field (`0` incomplete, `1`
  /// unverified, `2` complete; empty when nothing was saved).
  Future<Map<String, String>> formStatus(
    String recordId,
    List<String> instruments, {
    String? event,
    String recordIdField = 'record_id',
  }) async {
    if (instruments.isEmpty) return const {};
    final fields = [recordIdField, for (final i in instruments) '${i}_complete'];
    final data = await _post({
      'content': 'record',
      'type': 'flat',
      'records[0]': recordId,
      if (event != null && event.isNotEmpty) 'events[0]': event,
      for (var i = 0; i < fields.length; i++) 'fields[$i]': fields[i],
    });
    if (data is! List) throw const RedcapError('REDCap did not return a list of records.');
    final out = {for (final i in instruments) i: ''};
    for (final row in data) {
      if (row is! Map) continue;
      // Rows of repeating instruments carry the status of their own form only.
      if ((row['redcap_repeat_instrument']?.toString() ?? '').isNotEmpty) continue;
      for (final i in instruments) {
        final v = row['${i}_complete']?.toString() ?? '';
        if (v.isNotEmpty && out[i]!.isEmpty) out[i] = v;
      }
    }
    return out;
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

  /// The data dictionary entries of [fields], in the order asked. A field
  /// REDCap does not have is an error: the study configuration is wrong.
  Future<List<RedcapField>> fieldMetadata(List<String> fields) async {
    final data = await _post({'content': 'metadata', for (var i = 0; i < fields.length; i++) 'fields[$i]': fields[i]});
    if (data is! List) throw const RedcapError('REDCap did not return the data dictionary.');
    final byName = {
      for (final m in data)
        if (m is Map) m['field_name'].toString(): RedcapField.fromMetadata(m),
    };
    final missing = [
      for (final f in fields)
        if (!byName.containsKey(f)) f,
    ];
    if (missing.isNotEmpty) {
      throw RedcapError('REDCap has no field ${missing.join(', ')}: check the study configuration.');
    }
    return [for (final f in fields) byName[f]!];
  }

  /// The whole data dictionary, as REDCap's export gives it.
  Future<List<Map>> dictionaryRows() async {
    final data = await _post({'content': 'metadata'});
    if (data is! List) throw const RedcapError('REDCap did not return the data dictionary.');
    return [
      for (final m in data)
        if (m is Map) m,
    ];
  }

  /// Replaces the project's whole data dictionary with [rows] (REDCap's
  /// API has no other way). Only for a project in development; give it the
  /// current dictionary with the new fields added. Returns how many fields
  /// REDCap says it has.
  Future<int> importDictionary(List<Map<String, String>> rows) async {
    final data = await _post({'content': 'metadata', 'data': jsonEncode(rows)});
    final n = data is num ? data.toInt() : int.tryParse(data.toString());
    if (n == null) throw RedcapError('REDCap did not accept the dictionary: $data');
    return n;
  }

  /// Project settings: `is_longitudinal`, `in_production`, …
  Future<Map> projectInfo() async {
    final data = await _post({'content': 'project'});
    if (data is! Map) throw const RedcapError('REDCap did not return the project information.');
    return data;
  }

  /// Which forms each event has: event → forms. Empty for a project that is
  /// not longitudinal.
  Future<Map<String, Set<String>>> formsByEvent() async {
    final data = await _post({'content': 'formEventMapping'});
    final out = <String, Set<String>>{};
    if (data is List) {
      for (final m in data) {
        if (m is Map) out.putIfAbsent(m['unique_event_name'].toString(), () => {}).add(m['form'].toString());
      }
    }
    return out;
  }

  /// Repeating forms: event (empty in a classic project) → forms.
  Future<Map<String, Set<String>>> repeatingForms() async {
    final data = await _post({'content': 'repeatingFormsEvents'});
    final out = <String, Set<String>>{};
    if (data is List) {
      for (final m in data) {
        if (m is Map) {
          out.putIfAbsent(m['event_name']?.toString() ?? '', () => {}).add(m['form_name']?.toString() ?? '');
        }
      }
    }
    return out;
  }

  /// The record IDs REDCap has.
  Future<Set<String>> recordIds({String recordIdField = 'record_id'}) async {
    final data = await _post({'content': 'record', 'type': 'flat', 'fields[0]': recordIdField});
    if (data is! List) throw const RedcapError('REDCap did not return a list of records.');
    return {
      for (final row in data)
        if (row is Map && (row[recordIdField]?.toString() ?? '').isNotEmpty) row[recordIdField].toString(),
    };
  }

  /// Creates the participant [id] with [values] in [event] (null in a
  /// project without events). Refuses an ID REDCap already has, so an
  /// existing participant is never changed.
  Future<void> createParticipant(
    String id,
    Map<String, String> values, {
    String? event,
    String recordIdField = 'record_id',
  }) async {
    final existing = await recordIds(recordIdField: recordIdField);
    if (existing.any((e) => e.toLowerCase() == id.toLowerCase())) {
      throw RedcapError('REDCap already has a participant $id.');
    }
    final row = <String, String>{
      recordIdField: id,
      if (event != null && event.isNotEmpty) 'redcap_event_name': event,
      ...values,
    };
    final data = await _post({
      'content': 'record',
      'action': 'import',
      'type': 'flat',
      'overwriteBehavior': 'normal',
      'returnContent': 'ids',
      'data': jsonEncode([row]),
    });
    final saved = data is List ? data.map((e) => e.toString()).toList() : const <String>[];
    if (!saved.contains(id)) throw RedcapError('REDCap did not confirm the new participant $id: $data');
  }

  /// The rows of the repeating [instrument] of [recordId] in [event], with
  /// [fields] and their instance number.
  Future<List<Map<String, String>>> repeatingRows(
    String recordId,
    String instrument,
    List<String> fields, {
    String? event,
    String recordIdField = 'record_id',
  }) async {
    final asked = {recordIdField, ...fields}.toList();
    final data = await _post({
      'content': 'record',
      'type': 'flat',
      'records[0]': recordId,
      if (event != null && event.isNotEmpty) 'events[0]': event,
      for (var i = 0; i < asked.length; i++) 'fields[$i]': asked[i],
    });
    if (data is! List) throw const RedcapError('REDCap did not return a list of records.');
    return [
      for (final row in data)
        if (row is Map && row['redcap_repeat_instrument']?.toString() == instrument)
          {for (final e in row.entries) e.key.toString(): e.value?.toString() ?? ''},
    ];
  }

  /// Saves [rows] (flat, with their record, event and instance). Returns how
  /// many records REDCap says it saved.
  Future<int> importRows(List<Map<String, String>> rows) async {
    final data = await _post({
      'content': 'record',
      'action': 'import',
      'type': 'flat',
      'overwriteBehavior': 'normal',
      'returnContent': 'count',
      'data': jsonEncode(rows),
    });
    final count = data is Map ? int.tryParse(data['count']?.toString() ?? '') : null;
    if (count == null) throw RedcapError('REDCap did not confirm the rows: $data');
    return count;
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
