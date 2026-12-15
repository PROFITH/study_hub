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

/// Talks to the REDCap API. The only call that writes is
/// [createParticipant], which adds a new record and never changes one.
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

  /// Calls that answer plain text (survey links and codes), not JSON.
  Future<String> _postText(Map<String, String> body) async {
    if (token.isEmpty) throw const RedcapError('There is no REDCap token on this computer (Settings).');
    final http.Response response;
    try {
      response = await _http
          .post(Uri.parse(url), body: {'token': token, 'returnFormat': 'json', ...body})
          .timeout(timeout);
    } on TimeoutException {
      throw RedcapError('REDCap did not answer in ${timeout.inSeconds} s ($url).');
    } on Exception catch (e) {
      throw RedcapError('Could not connect to REDCap ($url): $e');
    }
    final text = utf8.decode(response.bodyBytes).trim();
    if (response.statusCode != 200) {
      String? error;
      try {
        final d = jsonDecode(text);
        if (d is Map) error = d['error']?.toString();
      } on FormatException {
        error = text.isEmpty ? null : text;
      }
      throw RedcapError(error ?? 'REDCap returned HTTP ${response.statusCode}.');
    }
    return text;
  }

  Map<String, String> _survey(String record, String instrument, String? event) => {
    'record': record,
    'instrument': instrument,
    if (event != null && event.isNotEmpty) 'event': event,
  };

  /// The participant's own link to [instrument] (in [event]).
  Future<String> surveyLink(String record, String instrument, {String? event}) =>
      _postText({'content': 'surveyLink', ..._survey(record, instrument, event)});

  /// The code REDCap shows with the link: typed on the survey page instead
  /// of following the link.
  Future<String> surveyAccessCode(String record, String instrument, {String? event}) =>
      _postText({'content': 'surveyAccessCode', ..._survey(record, instrument, event)});

  /// The code to continue a survey left half done (Save & Return).
  Future<String> surveyReturnCode(String record, String instrument, {String? event}) =>
      _postText({'content': 'surveyReturnCode', ..._survey(record, instrument, event)});

  /// The project's instruments in their order: name → label.
  Future<Map<String, String>> instruments() async {
    final data = await _post({'content': 'instrument'});
    return {
      if (data is List)
        for (final m in data)
          if (m is Map) m['instrument_name'].toString(): m['instrument_label']?.toString() ?? '',
    };
  }

  /// The participant's survey queue, when the project has it on.
  Future<String> surveyQueueLink(String record) => _postText({'content': 'surveyQueueLink', 'record': record});

  /// `<instrument>_complete` of [record] by event: '' not started,
  /// 0 incomplete, 1 unverified, 2 complete.
  Future<Map<String, Map<String, String>>> formStatus(String record, List<String> instruments) async {
    final data = await _post({
      'content': 'record',
      'type': 'flat',
      'records[0]': record,
      for (var i = 0; i < instruments.length; i++) 'fields[$i]': '${instruments[i]}_complete',
    });
    final out = <String, Map<String, String>>{};
    if (data is List) {
      for (final row in data) {
        if (row is! Map) continue;
        final event = row['redcap_event_name']?.toString() ?? '';
        final m = out.putIfAbsent(event, () => {});
        for (final i in instruments) {
          final v = row['${i}_complete']?.toString() ?? '';
          if (v.isNotEmpty && (m[i] ?? '').isEmpty) m[i] = v;
        }
      }
    }
    return out;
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
