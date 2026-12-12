import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'redcap/redcap_client.dart';
import 'settings/settings_store.dart';
import 'study/file_check.dart';
import 'study/phase.dart';
import 'study/study_config.dart';

/// A participant with what REDCap says and what the folders hold.
class ParticipantState {
  final String recordId;

  /// Null when REDCap was not read: the participant comes from a folder.
  final ParticipantRecord? redcap;
  final List<VisitCheck> checks;
  final Phase phase;

  const ParticipantState({required this.recordId, required this.redcap, required this.checks, required this.phase});

  int get missingCount => checks.fold(0, (n, c) => n + (c.folderExists ? c.missingCount : 0));
  int get unexpectedCount => checks.fold(0, (n, c) => n + c.unexpected.length);
}

/// Where the folders are checked: the laboratory computer or the server copy.
enum CheckedRoot { local, server }

/// Loads the configuration, reads REDCap and checks the folders. Read only:
/// it never writes to REDCap or to the session folders.
class HubController extends ChangeNotifier {
  static const bundledConfig = 'assets/studies/run4health.yaml';

  HubSettings settings = const HubSettings();
  StudyConfig? config;
  String? configError;

  List<ParticipantState> participants = const [];
  String? redcapError;
  String? redcapProject;

  /// Participants with more than one record in REDCap (`8` and `R4H_8`):
  /// number → the record IDs.
  Map<String, List<String>> duplicates = const {};
  DateTime? lastRefresh;
  bool loading = false;
  CheckedRoot root = CheckedRoot.local;

  /// Text of the configuration in use, to show where it came from.
  String configSource = bundledConfig;

  Future<void> init() async {
    settings = await HubSettings.load();
    await _loadConfig();
    await refresh();
  }

  Future<void> applySettings(HubSettings next) async {
    settings = next;
    redcapProject = null;
    await next.save();
    await _loadConfig();
    await refresh();
  }

  Future<void> _loadConfig() async {
    configError = null;
    try {
      final path = settings.studyConfigPath.trim();
      final String text;
      if (path.isEmpty) {
        text = await rootBundle.loadString(bundledConfig);
        configSource = 'incluida en la app (RUN4HEALTH)';
      } else {
        text = await File(path).readAsString();
        configSource = path;
      }
      config = StudyConfig.parse(text);
    } on StudyConfigError catch (e) {
      config = null;
      configError = e.message;
    } on FileSystemException catch (e) {
      config = null;
      configError =
          'No se pudo leer la configuración del estudio: ${e.path ?? ''} (${e.osError?.message ?? e.message}).';
    }
    notifyListeners();
  }

  String get redcapUrl => settings.redcapUrl.trim().isNotEmpty ? settings.redcapUrl.trim() : (config?.redcap.url ?? '');

  String get sessionsRoot {
    final raw = settings.sessionsRoot.trim().isNotEmpty ? settings.sessionsRoot.trim() : (config?.sessionsRoot ?? '');
    return expandWindowsVariables(raw, Platform.environment);
  }

  String? get serverRoot {
    final raw = settings.serverRoot.trim().isNotEmpty ? settings.serverRoot.trim() : config?.serverRoot;
    return (raw == null || raw.isEmpty) ? null : expandWindowsVariables(raw, Platform.environment);
  }

  String? get checkedRoot => root == CheckedRoot.local ? sessionsRoot : serverRoot;

  void setRoot(CheckedRoot next) {
    if (root == next) return;
    root = next;
    refresh();
  }

  String participantFolder(String recordId) => p.join(checkedRoot ?? '', config!.participantFolderName(recordId));

  Future<void> refresh() async {
    final cfg = config;
    if (cfg == null || loading) return;
    loading = true;
    notifyListeners();

    // REDCap: the list of participants and their consent.
    List<ParticipantRecord>? records;
    redcapError = null;
    if (settings.redcapToken.trim().isEmpty) {
      redcapError = 'Sin token de REDCap en este ordenador: los participantes salen de las carpetas.';
    } else {
      final client = RedcapClient(url: redcapUrl, token: settings.redcapToken.trim());
      try {
        redcapProject ??= await client.projectTitle();
        records = await client.participants(cfg.redcap.fields);
      } on RedcapError catch (e) {
        redcapError = e.message;
      } finally {
        client.close();
      }
    }

    // The folders: participants that only have a folder are listed too.
    final rootPath = checkedRoot;
    final folderIds = <String>{};
    if (rootPath != null && rootPath.isNotEmpty) {
      final dir = Directory(rootPath);
      try {
        if (await dir.exists()) {
          final prefix = cfg.participantFolderName('').toLowerCase();
          await for (final e in dir.list(followLinks: false)) {
            if (e is! Directory) continue;
            final name = p.basename(e.path);
            if (name.toLowerCase().startsWith(prefix) && name.length > prefix.length) {
              folderIds.add(name.substring(prefix.length));
            }
          }
        }
      } on FileSystemException {
        // An unreachable server lists nothing.
      }
    }

    // One participant per number: a record typed as `R4H_8` joins `8`.
    final byId = <String, ParticipantRecord>{};
    final seen = <String, List<String>>{};
    for (final r in records ?? const <ParticipantRecord>[]) {
      final id = cfg.normalizeId(r.recordId);
      (seen[id] ??= []).add(r.recordId);
      final before = byId[id];
      byId[id] = before == null
          ? ParticipantRecord(id, r.fields)
          : ParticipantRecord(id, {...r.fields, ...before.fields});
    }
    duplicates = {
      for (final e in seen.entries)
        if (e.value.length > 1) e.key: e.value,
    };
    final ids = {...byId.keys, ...folderIds}.toList();
    final ordered = mergeRecords([
      for (final id in ids) {'record_id': id},
    ]).map((r) => r.recordId);

    final checker = FolderChecker(cfg);
    final out = <ParticipantState>[];
    for (final id in ordered) {
      final rec = byId[id];
      final checks = rootPath == null
          ? <VisitCheck>[]
          : await checker.checkParticipant(rootPath, id, consent: rec?.fields ?? const {});
      final consented = rec == null ? true : rec.field(cfg.redcap.consentField) == '1';
      out.add(
        ParticipantState(
          recordId: id,
          redcap: rec,
          checks: checks,
          phase: deducePhase(cfg, consented: consented, checks: checks),
        ),
      );
    }
    participants = out;
    lastRefresh = DateTime.now();
    loading = false;
    notifyListeners();
  }
}
