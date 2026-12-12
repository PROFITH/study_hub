import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'redcap/dictionary.dart';
import 'redcap/dictionary_check.dart';
import 'redcap/redcap_client.dart';
import 'redcap/redcap_field.dart';
import 'settings/settings_store.dart';
import 'study/file_check.dart';
import 'study/phase.dart';
import 'study/phone_devices.dart';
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
  /// The example study that comes with the app. Settings keep
  /// `bundled:run4health` when a computer chooses it.
  static const bundledConfig = 'assets/studies/run4health.yaml';
  static const bundledExample = 'bundled:run4health';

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
  String configSource = '';

  /// No study chosen on this computer yet: the app asks for one.
  bool get needsStudy => settings.studyConfigPath.trim().isEmpty;

  /// The configuration in use is the example bundled with the app.
  bool get usingBundled => settings.studyConfigPath.trim().startsWith('bundled:');

  static String _assetOf(String marker) => 'assets/studies/${marker.substring('bundled:'.length)}.yaml';

  /// Studies opened on this computer, the last one first.
  List<RecentStudy> recentStudies = const [];

  /// Opens the study file at [path] (or [bundledExample]) with its own
  /// settings on this computer. Returns why it could not, and then stays on
  /// the start screen.
  Future<String?> chooseStudy(String path) async {
    settings = await HubSettings.load(studyPath: path);
    redcapProject = null;
    await _loadConfig();
    final cfg = config;
    if (cfg == null) {
      final error = configError ?? 'The study could not be opened.';
      await closeStudy();
      return error;
    }
    recentStudies = await RecentStudy.remember(path, cfg.study);
    await refresh();
    return null;
  }

  /// Back to the start screen.
  Future<void> closeStudy() async {
    settings = await HubSettings.load();
    config = null;
    configError = null;
    participants = const [];
    redcapError = null;
    redcapProject = null;
    duplicates = const {};
    notifyListeners();
  }

  Future<void> forgetStudy(String path) async {
    recentStudies = await RecentStudy.forget(path);
    notifyListeners();
  }

  Future<void> init() async {
    settings = await HubSettings.load();
    recentStudies = await RecentStudy.load();
    notifyListeners();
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
        config = null;
        configSource = '';
        notifyListeners();
        return;
      } else if (usingBundled) {
        text = await rootBundle.loadString(_assetOf(path));
        configSource = 'example bundled with the app';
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

  /// The text of the study configuration in use.
  Future<String> studyText() async {
    final path = settings.studyConfigPath.trim();
    if (path.isEmpty) return rootBundle.loadString(bundledConfig);
    return usingBundled ? rootBundle.loadString(_assetOf(path)) : File(path).readAsString();
  }

  /// Where "Study setup" saves the configuration the first time: a
  /// study_hub folder beside the server's data folder, so every laboratory
  /// computer can use it; Documents when the server does not answer.
  Future<String> suggestedStudyPath({String? study, String? server}) async {
    final current = settings.studyConfigPath.trim();
    if (current.isNotEmpty && !usingBundled) return current;
    final name = '${(study ?? config?.study ?? 'study').toLowerCase()}.yaml';
    server ??= serverRoot;
    if (server != null && await folderExists(server)) return p.join(p.dirname(server), 'study_hub', name);
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
    return p.join(home, 'Documents', 'study_hub', 'studies', name);
  }

  /// Saves [text] at [path] (the old file is kept as .bak), copies the
  /// study's bundled dictionary beside it when it is not there, and makes
  /// this computer use it.
  Future<void> saveStudy(String text, String path) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    if (await file.exists()) await file.copy('$path.bak');
    final tmp = File('$path.tmp');
    await tmp.writeAsString(text);
    await tmp.rename(path);
    final dict = StudyConfig.parse(text).redcap.dictionary;
    if (dict != null && dict.trim().isNotEmpty && !p.isAbsolute(dict)) {
      final target = File(p.join(p.dirname(path), dict));
      if (!await target.exists()) {
        try {
          await target.writeAsString(await rootBundle.loadString('assets/studies/$dict'));
        } on FlutterError {
          // Not bundled: the administrator puts it there.
        }
      }
    }
    if (settings.studyConfigPath.trim() != path) {
      // The new file keeps the REDCap and folder settings of the one it
      // came from (Study setup's "save as" of the example).
      await settings.withStudy(path).save();
      await chooseStudy(path);
    } else {
      await _loadConfig();
      await refresh();
    }
  }

  static const builtInDictionary = 'assets/redcap/study_hub_fields.csv';

  /// The study's own dictionary: beside its configuration file, or bundled.
  Future<List<DictionaryField>> _studyDictionary() async {
    final name = config?.redcap.dictionary;
    if (name == null || name.trim().isEmpty) return const [];
    final path = settings.studyConfigPath.trim();
    final text = path.isEmpty || usingBundled
        ? await rootBundle.loadString('assets/studies/$name')
        : await File(p.isAbsolute(name) ? name : p.join(p.dirname(path), name)).readAsString();
    return dictionaryFromCsv(text);
  }

  /// Reads the project's dictionary and compares it with what the study
  /// needs, plus the fields of [added] (another dictionary to bring in).
  /// Reads only: REDCap is not changed.
  Future<DictionaryCheck> checkRedcapDictionary({List<DictionaryField> added = const []}) async {
    final cfg = config!;
    final builtIn = dictionaryFromCsv(await rootBundle.loadString(builtInDictionary));
    final own = await _studyDictionary();
    final client = _client();
    try {
      final info = await client.projectInfo();
      final existing = [for (final r in await client.dictionaryRows()) DictionaryField.fromApi(r)];
      final longitudinal = info['is_longitudinal']?.toString() == '1';
      final notes = <String>[];
      Map<String, Set<String>>? formsByEvent;
      Map<String, Set<String>>? repeating;
      if (longitudinal) {
        try {
          formsByEvent = await client.formsByEvent();
        } on RedcapError catch (e) {
          notes.add('Could not read which forms each event has: ${e.message}');
        }
      }
      try {
        repeating = await client.repeatingForms();
      } on RedcapError catch (e) {
        notes.add('Could not read the repeating forms: ${e.message}');
      }
      final production = info['in_production']?.toString();
      return checkDictionary(
        cfg,
        projectTitle: info['project_title']?.toString() ?? '',
        inProduction: production == null ? null : production == '1',
        longitudinal: longitudinal,
        existing: existing,
        wanted: wantedFields(cfg, builtIn: builtIn, studyOwn: own, added: added),
        formsByEvent: formsByEvent,
        repeating: repeating,
        surveysEnabled: switch (info['surveys_enabled']?.toString()) {
          '1' => true,
          '0' => false,
          _ => null,
        },
        notes: notes,
      );
    } finally {
      client.close();
    }
  }

  /// Where the dictionary files go: Documents\study_hub\redcap.
  String get dictionaryFolder {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
    return p.join(home, 'Documents', 'study_hub', 'redcap');
  }

  /// Saves the project's dictionary as it is (the backup) and the merged
  /// one. Returns their paths.
  Future<(String backup, String merged)> saveDictionaryFiles(DictionaryCheck check) async {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final study = config?.study ?? 'study';
    await Directory(dictionaryFolder).create(recursive: true);
    final backup = p.join(dictionaryFolder, '${study}_dictionary_${stamp}_as_it_was.csv');
    final merged = p.join(dictionaryFolder, '${study}_dictionary_${stamp}_with_new_fields.csv');
    await File(backup).writeAsString(dictionaryToCsv(check.existing));
    await File(merged).writeAsString(dictionaryToCsv(check.merged));
    return (backup, merged);
  }

  /// Adds the missing fields in REDCap: saves the dictionary as it was,
  /// then sends it back with the new fields. Only for a project in
  /// development; REDCap is read again first so nothing changed meanwhile
  /// is lost. Returns the saved files and how many fields REDCap has now.
  Future<(String, String, int)> addFieldsInRedcap(
    DictionaryCheck check, {
    List<DictionaryField> added = const [],
  }) async {
    final fresh = await checkRedcapDictionary(added: added);
    if (fresh.inProduction != false) {
      throw const RedcapError(
        'The project is not in development: upload the new dictionary in Draft mode on the Data Dictionary page.',
      );
    }
    final wantedNames = {for (final f in check.toAdd) f.name};
    final freshNames = {for (final f in fresh.toAdd) f.name};
    if (wantedNames.length != freshNames.length || !wantedNames.containsAll(freshNames)) {
      throw const RedcapError('The REDCap dictionary changed since it was checked: check again.');
    }
    if (fresh.toAdd.isEmpty) throw const RedcapError('REDCap already has every field.');
    final (backup, merged) = await saveDictionaryFiles(fresh);
    final client = _client();
    try {
      final n = await client.importDictionary([for (final f in fresh.merged) f.values]);
      return (backup, merged, n);
    } finally {
      client.close();
    }
  }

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

  /// The surveys of [visit] for [participant]: label and status, in the
  /// order of the study file.
  Future<List<SurveyState>> surveysOf(String participant, VisitConfig visit) async {
    final cfg = config!;
    final client = _client();
    try {
      final labels = await client.instrumentLabels();
      final missing = [
        for (final i in visit.surveys)
          if (!labels.containsKey(i)) i,
      ];
      if (missing.isNotEmpty) {
        throw RedcapError('REDCap has no instrument ${missing.join(', ')}: check the study file.');
      }
      final status = await client.formStatus(participant, visit.surveys, event: cfg.eventOf(visit));
      return [for (final i in visit.surveys) SurveyState(i, labels[i]!.isEmpty ? i : labels[i]!, status[i] ?? '')];
    } finally {
      client.close();
    }
  }

  /// The link to one survey of [visit] for [participant].
  Future<String> surveyLink(String participant, VisitConfig visit, String instrument) async {
    final client = _client();
    try {
      return await client.surveyLink(participant, instrument, event: config!.eventOf(visit));
    } finally {
      client.close();
    }
  }

  /// The link to the participant's survey queue.
  Future<String> surveyQueueLink(String participant) async {
    final client = _client();
    try {
      return await client.surveyQueueLink(participant);
    } finally {
      client.close();
    }
  }

  /// The link to the consent survey (REDCap e-Consent) of [participant].
  Future<String> consentLink(String participant) async {
    final enrolment = config!.enrolment!;
    final client = _client();
    try {
      return await client.surveyLink(participant, enrolment.digitalConsentInstrument!, event: enrolment.event);
    } finally {
      client.close();
    }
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
      // The units the participant takes home, for the phone app: written
      // now so the app can be set up before the laboratory session ends.
      final phone = cfg.phoneDevices;
      if (phone != null && settings.redcapToken.trim().isNotEmpty) {
        final row = phoneDevicesRow(cfg, phone, plan, event: plan.redcapEvent);
        if (row != null) {
          final client = _client();
          try {
            await client.importRows([row]);
          } finally {
            client.close();
          }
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

/// One survey of a visit as REDCap has it for a participant.
class SurveyState {
  final String instrument;
  final String label;

  /// `<instrument>_complete`: `2` complete, `1` unverified, `0` incomplete,
  /// empty when nothing was saved.
  final String status;

  const SurveyState(this.instrument, this.label, this.status);

  bool get complete => status == '2';
  bool get started => status.isNotEmpty;
}
