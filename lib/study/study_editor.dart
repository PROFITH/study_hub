import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'study_config.dart';

/// Edits a study configuration file in place: every change goes through
/// the YAML text, so the comments and the order of the file stay.
class StudyEditor {
  YamlEditor _yaml;
  StudyEditor(String text) : _yaml = YamlEditor(text);

  @override
  String toString() => _yaml.toString();

  /// Replaces the whole text (the YAML tab). Throws if it is not YAML.
  void replaceText(String text) {
    loadYaml(text);
    _yaml = YamlEditor(text);
  }

  /// The configuration as it would load, or the error that stops it.
  (StudyConfig?, String?) validate() {
    try {
      return (StudyConfig.parse(toString()), null);
    } on StudyConfigError catch (e) {
      return (null, e.message);
    } on YamlException catch (e) {
      return (null, 'Not valid YAML: ${e.message}');
    }
  }

  Object? _get(List<Object> path) {
    try {
      final node = _yaml.parseAt(path);
      return node is YamlScalar ? node.value : node;
    } on ArgumentError {
      return null;
    }
  }

  String text(List<Object> path) => _get(path)?.toString() ?? '';

  num? number(List<Object> path) {
    final v = _get(path);
    return v is num ? v : num.tryParse(v?.toString() ?? '');
  }

  List<String> strings(List<Object> path) {
    final v = _get(path);
    return v is List ? [for (final e in v) e.toString()] : const [];
  }

  Map<String, String> stringMap(List<Object> path) {
    final v = _get(path);
    return v is Map ? {for (final e in v.entries) e.key.toString(): e.value.toString()} : const {};
  }

  List<String> keys(List<Object> path) {
    final v = _get(path);
    return v is Map ? [for (final k in v.keys) k.toString()] : const [];
  }

  int length(List<Object> path) {
    final v = _get(path);
    return v is List ? v.length : 0;
  }

  bool has(List<Object> path) => _get(path) != null;

  /// Sets [path] to [value]; null or an empty text removes the key. The
  /// parent map is made when it is not there.
  void set(List<Object> path, Object? value) {
    final empty = value == null || (value is String && value.trim().isEmpty);
    if (empty) {
      if (has(path)) _yaml.remove(path);
      return;
    }
    for (var i = 1; i < path.length; i++) {
      final parent = path.sublist(0, i);
      if (!has(parent) && path[i] is String) _yaml.update(parent, <String, Object?>{});
    }
    _yaml.update(path, value);
  }

  /// A number typed by hand: whole numbers stay whole.
  static num? parseNumber(String s) {
    final t = s.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    final n = num.tryParse(t);
    if (n == null) return null;
    return n == n.roundToDouble() && !t.contains('.') ? n.toInt() : n;
  }

  // Slots.

  List<String> get slotIds => keys(['slots']);

  void addSlot(String id, {required String device, required String site}) {
    set(
      ['slots', id],
      {
        'device': device,
        'site': site,
        'files': ['{participant}_{visit}_{slot}.cwa'],
      },
    );
  }

  /// Removes the slot and takes it out of every visit.
  void removeSlot(String id) {
    for (var v = 0; v < length(['visits']); v++) {
      final slots = strings(['visits', v, 'slots']);
      if (slots.contains(id)) set(['visits', v, 'slots'], [...slots]..remove(id));
    }
    _yaml.remove(['slots', id]);
  }

  // Visits.

  void addVisit({required String code, required String label, required String kind}) {
    _yaml.appendToList(['visits'], {'code': code, 'label': label, 'kind': kind, 'slots': <String>[]});
  }

  void removeVisit(int index) => _yaml.remove(['visits', index]);

  void moveVisit(int index, int to) {
    final node = _yaml.parseAt(['visits', index]);
    final value = _plain(node);
    _yaml.remove(['visits', index]);
    _yaml.insertIntoList(['visits'], to, value);
  }

  static Object? _plain(YamlNode node) {
    if (node is YamlMap) return {for (final e in node.nodes.entries) (e.key as YamlNode).value: _plain(e.value)};
    if (node is YamlList) return [for (final n in node.nodes) _plain(n)];
    return node.value;
  }

  // Administrator PIN.

  static String hashPin(String pin) => sha256.convert(utf8.encode('study_hub:${pin.trim()}')).toString();

  bool get hasAdminPin => text(['admin_pin_sha256']).isNotEmpty;

  bool checkPin(String pin) => !hasAdminPin || text(['admin_pin_sha256']) == hashPin(pin);

  void setAdminPin(String pin) => set(['admin_pin_sha256'], pin.trim().isEmpty ? null : hashPin(pin));
}

/// A new study file: one example slot and one laboratory visit, to be
/// completed in Study setup.
String newStudyTemplate({required String study, required String prefix}) {
  final folder = study.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return '''
# $study configuration for study_hub. Edit it in Study setup.

study: $study
id_prefix: $prefix

# Programs this study uses: lpt (Lab Protocol Timer), saves (SAVES Studio),
# omgui (OmGui).
tools: [omgui]

# Parent folder of the sessions on the laboratory computers.
sessions_root: '%USERPROFILE%\\Desktop\\$folder\\data'

# The participant ID: REDCap record_id, folder and start of file names.
participant_id: '{prefix}{n:3}'
participant_label: '{id}'

redcap:
  url: 'https://minerva.ugr.es/api/'
  fields: [record_id, consent]
  consent_field: consent

# Each slot is one unit in one place.
slots:
  ax6_wrist:
    device: AX6
    site: non-dominant wrist
    sampling_hz: 100
    range_g: 8
    files: ['{participant}_{visit}_{slot}.cwa']

visits:
  - code: D0
    label: Day 0
    kind: lab
    slots: [ax6_wrist]
''';
}
