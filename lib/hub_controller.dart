import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'redcap/redcap_client.dart';
import 'redcap/redcap_field.dart';
import 'settings/settings_store.dart';
import 'study/file_check.dart';
import 'study/phase.dart';
import 'study/sensor_log.dart';
import 'study/study_config.dart';
import 'study/visit_plan.dart';
import 'sync/folder_sync.dart';

/// A participant with what REDCap says and what the folders hold.
class ParticipantState {
  final String recordId;

  /// Null when REDCap was not read: the participant comes from a folder.
  final ParticipantRecord? redcap;
  final List<VisitCheck> checks;
  final Phase phase;

  /// Visits and free-living periods with a saved plan: code → when it was
  /// prepared and how many units are set up.
  final Map<String, PlanSummary> prepared;

  const ParticipantState({
    required this.recordId,
    required this.redcap,
    required this.checks,
    required this.phase,
    this.prepared = const {},
  });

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

  /// The folder being checked (this computer or the server) answered at the
  /// last refresh.
  bool rootReachable = true;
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
        configSource = 'bundled with the app (RUN4HEALTH)';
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
      configError = 'Could not read the study configuration: ${e.path ?? ''} (${e.osError?.message ?? e.message}).';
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

  bool get canEnrol => config?.enrolment != null && settings.redcapToken.trim().isNotEmpty;

  RedcapClient _client() => RedcapClient(url: redcapUrl, token: settings.redcapToken.trim());

  /// The fields "New participant" asks, as the REDCap dictionary has them.
  Future<List<RedcapField>> enrolmentFields() async {
    final client = _client();
    try {
      return await client.fieldMetadata(config!.enrolment!.fields);
    } finally {
      client.close();
    }
  }

  /// The ID "New participant" proposes: the one after the highest that
  /// REDCap or a folder has.
  Future<String> proposeId() async {
    final cfg = config!;
    final client = _client();
    try {
      final ids = await client.recordIds();
      return cfg.nextId([...ids, for (final p in participants) p.recordId]);
    } finally {
      client.close();
    }
  }

  /// Creates the participant [id] in REDCap and makes their folder on this
  /// computer.
  Future<void> createParticipant(String id, Map<String, String> values) async {
    final cfg = config!;
    final client = _client();
    try {
      await client.createParticipant(id, values, event: cfg.enrolment!.event);
    } finally {
      client.close();
    }
    // The folder here and, if it answers, on the server; otherwise "Sync to
    // server" makes it there later.
    for (final root in [sessionsRoot, ?serverRoot]) {
      if (root.isEmpty) continue;
      try {
        await Directory(p.join(root, cfg.participantFolderName(id))).create(recursive: true);
      } on FileSystemException {
        // The record exists; the folder is made again later.
      }
    }
    await refresh();
  }

  bool syncing = false;
  String syncProgress = '';

  /// Copies every participant folder of this computer to the server copy,
  /// one way, never deleting. Null when the server does not answer.
  Future<SyncResult?> syncToServer() async {
    final cfg = config!;
    final server = serverRoot;
    if (server == null || syncing) return null;
    if (!await folderExists(server)) return null;
    syncing = true;
    syncProgress = '';
    notifyListeners();
    try {
      final local = sessionsRoot;
      final folders = <String>[];
      try {
        await for (final e in Directory(local).list(followLinks: false)) {
          if (e is Directory && cfg.idFromFolder(p.basename(e.path)) != null) folders.add(p.basename(e.path));
        }
      } on FileSystemException {
        // No local sessions folder: nothing to copy.
      }
      folders.sort();
      return await syncFolders(
        local,
        server,
        folders,
        onFile: (f) {
          syncProgress = f;
          notifyListeners();
        },
      );
    } finally {
      syncing = false;
      syncProgress = '';
      notifyListeners();
      await refresh();
    }
  }

  /// A new plan for [visit] of [participant], with the serial numbers of
  /// the one already saved on this computer.
  Future<VisitPlan> planFor(ParticipantState participant, VisitConfig visit) async {
    final cfg = config!;
    final plan = VisitPlan.build(cfg, participant.recordId, visit, consent: participant.redcap?.fields ?? const {});
    final saved = await VisitPlan.savedSlots(
      VisitPlan.pathFor(p.join(sessionsRoot, cfg.participantFolderName(participant.recordId)), visit.code),
    );
    for (final s in plan.slots) {
      s.serial = saved[s.key]?.serial ?? '';
      s.initializedAt = saved[s.key]?.initializedAt;
    }
    return plan;
  }

  /// Saves [plan] in the participant's folder on this computer and, when
  /// the study has a sensor log, one row per unit in REDCap. Returns how many
  /// rows went to REDCap (0 without a sensor log). The file is saved even if
  /// REDCap fails; the error is thrown after it.
  Future<int> savePlan(VisitPlan plan) async {
    final cfg = config!;
    plan
      ..preparedAt = DateTime.now()
      ..preparedOn = Platform.localHostname;
    final path = VisitPlan.pathFor(p.join(sessionsRoot, cfg.participantFolderName(plan.participant)), plan.visit);
    await plan.save(path);
    var sent = 0;
    try {
      final log = cfg.sensorLog;
      if (log != null && settings.redcapToken.trim().isNotEmpty) {
        // A free-living plan goes to the event of the visit that hands it out.
        final event = plan.redcapEvent;
        final client = _client();
        try {
          final existing = await client.repeatingRows(
            plan.participant,
            log.instrument,
            sensorLogFields(cfg, log),
            event: event,
          );
          final rows = sensorLogRows(cfg, log, plan, event: event, existing: existing);
          if (rows.isNotEmpty) {
            await client.importRows(rows);
            sent = rows.length;
          }
        } finally {
          client.close();
        }
      }
    } finally {
      await refresh();
    }
    return sent;
  }

  Future<void> refresh() async {
    final cfg = config;
    if (cfg == null || loading) return;
    loading = true;
    notifyListeners();

    // REDCap: the list of participants and their consent.
    List<ParticipantRecord>? records;
    redcapError = null;
    if (settings.redcapToken.trim().isEmpty) {
      redcapError = 'No REDCap token on this computer: participants come from the folders.';
    } else {
      final client = _client();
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
      rootReachable = await folderExists(rootPath);
      try {
        if (rootReachable) {
          await for (final e in dir.list(followLinks: false)) {
            if (e is! Directory) continue;
            final id = cfg.idFromFolder(p.basename(e.path));
            if (id != null) folderIds.add(id);
          }
        }
      } on FileSystemException {
        // An unreachable server lists nothing.
      }
    }

    // One participant per number: records typed as `8` or `R4H_8` join R4H008.
    final byId = <String, ParticipantRecord>{};
    final seen = <String, List<String>>{};
    for (final r in records ?? const <ParticipantRecord>[]) {
      final id = cfg.canonicalId(r.recordId);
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
      final prepared = <String, PlanSummary>{};
      if (rootPath != null && rootReachable) {
        for (final v in cfg.visits) {
          final at = await VisitPlan.summaryOf(
            VisitPlan.pathFor(p.join(rootPath, cfg.participantFolderName(id)), v.code),
          );
          if (at != null) prepared[v.code] = at;
        }
      }
      out.add(
        ParticipantState(
          recordId: id,
          redcap: rec,
          checks: checks,
          prepared: prepared,
          phase: deducePhase(cfg, consented: consented, checks: checks, preparedVisits: prepared.keys.toSet()),
        ),
      );
    }
    participants = out;
    lastRefresh = DateTime.now();
    loading = false;
    notifyListeners();
  }
}
