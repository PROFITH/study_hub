import 'package:yaml/yaml.dart';

/// Why a study configuration could not be read, in words for the technician.
class StudyConfigError implements Exception {
  final String message;
  const StudyConfigError(this.message);

  @override
  String toString() => message;
}

/// A place on the body (or in the room) where a device goes, with the files
/// it must leave in the visit folder.
class SlotConfig {
  final String id;
  final String device;
  final String site;

  /// File name patterns, with the placeholders of the study configuration.
  final List<String> files;

  /// `lpt` when lab_protocol_timer writes the files itself (Polar, video);
  /// null when the technician downloads and renames them.
  final String? writtenBy;

  /// A REDCap field that must be `1` for the files to be expected (the video
  /// needs the participant's permission).
  final String? requiresConsent;

  const SlotConfig({
    required this.id,
    required this.device,
    required this.site,
    required this.files,
    this.writtenBy,
    this.requiresConsent,
  });

  bool get writtenByLpt => writtenBy == 'lpt';
}

enum VisitKind { lab, freeLiving }

/// A laboratory visit or a free-living period.
class VisitConfig {
  /// Code used in file names (`D0`, `VL`).
  final String code;
  final String label;
  final VisitKind kind;

  /// Folder of the visit inside the participant's folder; for a free-living
  /// period, the folder of the visit where its devices are downloaded.
  final String folder;
  final String? redcapEvent;
  final String? lptProtocol;
  final List<String> slots;

  const VisitConfig({
    required this.code,
    required this.label,
    required this.kind,
    required this.folder,
    required this.slots,
    this.redcapEvent,
    this.lptProtocol,
  });

  bool get isLab => kind == VisitKind.lab;
}

class RedcapFieldsConfig {
  final String url;
  final List<String> fields;
  final String consentField;
  final String? consentDateField;

  const RedcapFieldsConfig({
    required this.url,
    required this.fields,
    required this.consentField,
    this.consentDateField,
  });
}

/// Everything study_hub needs to know about one study: folders, visits,
/// sensor slots and the files each one leaves.
class StudyConfig {
  final String study;
  final String idPrefix;

  /// Programs the study uses (`lpt`, `saves`): only theirs are shown.
  final List<String> tools;
  final String sessionsRoot;
  final String? serverRoot;
  final String participantFolder;
  final RedcapFieldsConfig redcap;
  final List<String> lptFiles;

  /// Patterns of files that may be in a folder without being an error.
  final List<String> ignoreFiles;
  final Map<String, SlotConfig> slots;
  final List<VisitConfig> visits;

  const StudyConfig({
    required this.study,
    required this.idPrefix,
    this.tools = const [],
    required this.sessionsRoot,
    required this.participantFolder,
    required this.redcap,
    required this.lptFiles,
    this.ignoreFiles = const [],
    required this.slots,
    required this.visits,
    this.serverRoot,
  });

  bool uses(String tool) => tools.contains(tool);

  List<VisitConfig> get labVisits => [
    for (final v in visits)
      if (v.isLab) v,
  ];

  /// The participant's number from a REDCap record ID: `8` from `8`, and
  /// also from `R4H_8` (typed that way by mistake in some apps).
  String normalizeId(String recordId) {
    final id = recordId.trim();
    final prefix = '${idPrefix}_'.toLowerCase();
    return id.toLowerCase().startsWith(prefix) ? id.substring(prefix.length) : id;
  }

  /// Name of a participant's folder (`R4H_8`).
  String participantFolderName(String recordId) =>
      participantFolder.replaceAll('{prefix}', idPrefix).replaceAll('{id}', recordId);

  /// The file name patterns of [slot] for one participant and visit, with
  /// every placeholder but `*` filled in.
  List<String> patternsFor(SlotConfig slot, String recordId, VisitConfig visit) => [
    for (final p in slot.files)
      p
          .replaceAll('{prefix}', idPrefix)
          .replaceAll('{id}', recordId)
          .replaceAll('{visit}', visit.code)
          .replaceAll('{slot}', slot.id),
  ];

  factory StudyConfig.parse(String yamlText) {
    final Object? doc;
    try {
      doc = loadYaml(yamlText);
    } on YamlException catch (e) {
      throw StudyConfigError('La configuración del estudio no es YAML válido: ${e.message}');
    }
    if (doc is! YamlMap) throw const StudyConfigError('La configuración del estudio está vacía.');

    String req(YamlMap m, String key, String where) {
      final v = m[key];
      if (v == null || v.toString().trim().isEmpty) {
        throw StudyConfigError('Falta «$key» en $where.');
      }
      return v.toString();
    }

    List<String> strings(Object? v) => v is YamlList ? [for (final e in v) e.toString()] : const [];

    final redcapMap = doc['redcap'];
    if (redcapMap is! YamlMap) throw const StudyConfigError('Falta el apartado «redcap».');
    final redcap = RedcapFieldsConfig(
      url: req(redcapMap, 'url', 'redcap'),
      fields: strings(redcapMap['fields']),
      consentField: req(redcapMap, 'consent_field', 'redcap'),
      consentDateField: redcapMap['consent_date_field']?.toString(),
    );

    final slotsMap = doc['slots'];
    if (slotsMap is! YamlMap || slotsMap.isEmpty) {
      throw const StudyConfigError('Falta el apartado «slots» (huecos de sensor).');
    }
    final slots = <String, SlotConfig>{};
    for (final entry in slotsMap.entries) {
      final id = entry.key.toString();
      final m = entry.value;
      if (m is! YamlMap) throw StudyConfigError('El hueco «$id» no tiene datos.');
      final files = strings(m['files']);
      if (files.isEmpty) throw StudyConfigError('El hueco «$id» no dice qué archivos deja.');
      slots[id] = SlotConfig(
        id: id,
        device: req(m, 'device', 'el hueco «$id»'),
        site: m['site']?.toString() ?? '',
        files: files,
        writtenBy: m['written_by']?.toString(),
        requiresConsent: m['requires_consent']?.toString(),
      );
    }

    final visitsList = doc['visits'];
    if (visitsList is! YamlList || visitsList.isEmpty) {
      throw const StudyConfigError('Falta el apartado «visits».');
    }
    final visits = <VisitConfig>[];
    for (final v in visitsList) {
      if (v is! YamlMap) throw const StudyConfigError('Hay una visita sin datos.');
      final code = req(v, 'code', 'una visita');
      final kindText = v['kind']?.toString() ?? 'lab';
      final kind = switch (kindText) {
        'lab' => VisitKind.lab,
        'free_living' => VisitKind.freeLiving,
        _ => throw StudyConfigError('La visita «$code» tiene un tipo desconocido: «$kindText».'),
      };
      final visitSlots = strings(v['slots']);
      for (final s in visitSlots) {
        if (!slots.containsKey(s)) {
          throw StudyConfigError('La visita «$code» usa el hueco «$s», que no está en «slots».');
        }
      }
      visits.add(
        VisitConfig(
          code: code,
          label: v['label']?.toString() ?? code,
          kind: kind,
          folder: v['folder']?.toString() ?? code,
          redcapEvent: v['redcap_event']?.toString(),
          lptProtocol: v['lpt_protocol']?.toString(),
          slots: visitSlots,
        ),
      );
    }
    final codes = <String>{};
    for (final v in visits) {
      if (!codes.add(v.code)) throw StudyConfigError('La visita «${v.code}» está repetida.');
    }

    return StudyConfig(
      study: req(doc, 'study', 'la configuración'),
      idPrefix: req(doc, 'id_prefix', 'la configuración'),
      tools: strings(doc['tools']),
      sessionsRoot: req(doc, 'sessions_root', 'la configuración'),
      serverRoot: doc['server_root']?.toString(),
      participantFolder: doc['participant_folder']?.toString() ?? '{prefix}_{id}',
      redcap: redcap,
      lptFiles: strings(doc['lpt_files']),
      ignoreFiles: strings(doc['ignore_files']),
      slots: slots,
      visits: visits,
    );
  }
}

/// Replaces `%NAME%` with the environment variable NAME, as Windows does.
String expandWindowsVariables(String path, Map<String, String> environment) {
  return path.replaceAllMapped(RegExp(r'%([^%]+)%'), (m) {
    final name = m[1]!;
    for (final e in environment.entries) {
      if (e.key.toUpperCase() == name.toUpperCase()) return e.value;
    }
    return m[0]!;
  });
}
