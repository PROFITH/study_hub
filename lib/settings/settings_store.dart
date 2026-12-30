import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What each computer sets for itself. Nothing here travels in the code or
/// the repository: the REDCap token is typed on each computer.
///
/// The programs are the same for every study. REDCap, folders and server
/// belong to each study (each study has its own REDCap project and token),
/// kept by the path of its file.
///
/// Like lab_protocol_timer, the token is kept in the app's preferences file
/// of this Windows user, without encryption.
class HubSettings {
  final String redcapUrl;
  final String redcapToken;

  /// SENS Cloud API key (token and secret), typed on each computer like the
  /// REDCap token; empty when the study does not use it.
  final String sensApiToken;
  final String sensApiSecret;

  /// Empty: the folders of the study configuration.
  final String sessionsRoot;
  final String serverRoot;

  /// Empty: look for the app where its installer puts it.
  final String lptPath;
  final String savesPath;
  final String omguiPath;

  /// The study open now (a file path, or `bundled:run4health`); empty
  /// while none is chosen. Not remembered: the app asks at every start.
  final String studyConfigPath;

  const HubSettings({
    this.redcapUrl = '',
    this.redcapToken = '',
    this.sensApiToken = '',
    this.sensApiSecret = '',
    this.sessionsRoot = '',
    this.serverRoot = '',
    this.lptPath = '',
    this.savesPath = '',
    this.omguiPath = '',
    this.studyConfigPath = '',
  });

  static const _prefix = 'study_hub_';
  static const globalKeys = ['lpt_path', 'saves_path', 'omgui_path'];
  static const studyKeys = [
    'redcap_url',
    'redcap_token',
    'sens_api_token',
    'sens_api_secret',
    'sessions_root',
    'server_root',
  ];

  /// Where a study's own settings are kept: by a hash of its path, so a path
  /// never becomes a preferences key.
  static String studyPrefix(String studyPath) {
    final h = sha1.convert(utf8.encode(studyPath.trim().toLowerCase())).toString().substring(0, 12);
    return '${_prefix}s${h}_';
  }

  Map<String, String> toMap() => {
    'redcap_url': redcapUrl,
    'redcap_token': redcapToken,
    'sens_api_token': sensApiToken,
    'sens_api_secret': sensApiSecret,
    'sessions_root': sessionsRoot,
    'server_root': serverRoot,
    'lpt_path': lptPath,
    'saves_path': savesPath,
    'omgui_path': omguiPath,
    'study_config_path': studyConfigPath,
  };

  factory HubSettings.fromMap(Map<String, String> m) => HubSettings(
    redcapUrl: m['redcap_url'] ?? '',
    redcapToken: m['redcap_token'] ?? '',
    sensApiToken: m['sens_api_token'] ?? '',
    sensApiSecret: m['sens_api_secret'] ?? '',
    sessionsRoot: m['sessions_root'] ?? '',
    serverRoot: m['server_root'] ?? '',
    lptPath: m['lpt_path'] ?? '',
    savesPath: m['saves_path'] ?? '',
    omguiPath: m['omgui_path'] ?? '',
    studyConfigPath: m['study_config_path'] ?? '',
  );

  HubSettings withStudy(String path) => HubSettings.fromMap({...toMap(), 'study_config_path': path});

  /// The programs, and the settings of [studyPath] when one is given.
  ///
  /// Settings saved before studies had their own (one token for the whole
  /// app) go to the first study opened, and only to it.
  static Future<HubSettings> load({String studyPath = ''}) async {
    final prefs = await SharedPreferences.getInstance();
    final m = <String, String>{for (final k in globalKeys) k: prefs.getString('$_prefix$k') ?? ''};
    if (studyPath.trim().isNotEmpty) {
      final sp = studyPrefix(studyPath);
      final legacy = {for (final k in studyKeys) k: prefs.getString('$_prefix$k') ?? ''};
      if (legacy.values.any((v) => v.isNotEmpty)) {
        for (final k in studyKeys) {
          if (legacy[k]!.isNotEmpty && prefs.getString('$sp$k') == null) await prefs.setString('$sp$k', legacy[k]!);
          await prefs.remove('$_prefix$k');
        }
      }
      for (final k in studyKeys) {
        m[k] = prefs.getString('$sp$k') ?? '';
      }
      m['study_config_path'] = studyPath.trim();
    }
    return HubSettings.fromMap(m);
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    final values = toMap();
    Future<void> put(String key, String value) =>
        value.trim().isEmpty ? prefs.remove(key) : prefs.setString(key, value.trim());
    for (final k in globalKeys) {
      await put('$_prefix$k', values[k]!);
    }
    if (studyConfigPath.trim().isNotEmpty) {
      final sp = studyPrefix(studyConfigPath);
      for (final k in studyKeys) {
        await put('$sp$k', values[k]!);
      }
    }
  }
}

/// A study opened on this computer, for the start screen.
class RecentStudy {
  final String path;
  final String name;
  const RecentStudy(this.path, this.name);

  static const _key = 'study_hub_recent_studies';

  static Future<List<RecentStudy>> load() async {
    final prefs = await SharedPreferences.getInstance();
    // Before the start screen the chosen study was a setting.
    final legacy = prefs.getString('study_hub_study_config_path');
    if (legacy != null) {
      await prefs.remove('study_hub_study_config_path');
      if (legacy.trim().isNotEmpty) return remember(legacy.trim(), '');
    }
    try {
      final data = jsonDecode(prefs.getString(_key) ?? '[]');
      return [
        for (final e in data as List)
          if (e is Map && e['path'] != null) RecentStudy(e['path'].toString(), e['name']?.toString() ?? ''),
      ];
    } on FormatException {
      return const [];
    }
  }

  static Future<void> _save(List<RecentStudy> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([
        for (final r in list) {'path': r.path, 'name': r.name},
      ]),
    );
  }

  /// Puts [path] first.
  static Future<List<RecentStudy>> remember(String path, String name) async {
    final list = [
      RecentStudy(path, name),
      for (final r in await load())
        if (r.path.toLowerCase() != path.toLowerCase()) r,
    ].take(12).toList();
    await _save(list);
    return list;
  }

  static Future<List<RecentStudy>> forget(String path) async {
    final list = [
      for (final r in await load())
        if (r.path.toLowerCase() != path.toLowerCase()) r,
    ];
    await _save(list);
    return list;
  }
}
