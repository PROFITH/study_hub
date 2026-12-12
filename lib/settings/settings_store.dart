import 'package:shared_preferences/shared_preferences.dart';

/// What each computer sets for itself. Nothing here travels in the code or
/// the repository: the REDCap token is typed on each computer.
///
/// Like lab_protocol_timer, the token is kept in the app's preferences file
/// of this Windows user, without encryption.
class HubSettings {
  final String redcapUrl;
  final String redcapToken;

  /// Empty: the folder of the study configuration.
  final String sessionsRoot;
  final String serverRoot;

  /// Empty: look for the app where its installer puts it.
  final String lptPath;
  final String savesPath;
  final String omguiPath;

  /// Empty: the configuration that comes with the app.
  final String studyConfigPath;

  const HubSettings({
    this.redcapUrl = '',
    this.redcapToken = '',
    this.sessionsRoot = '',
    this.serverRoot = '',
    this.lptPath = '',
    this.savesPath = '',
    this.omguiPath = '',
    this.studyConfigPath = '',
  });

  static const _prefix = 'study_hub_';
  static const _keys = [
    'redcap_url',
    'redcap_token',
    'sessions_root',
    'server_root',
    'lpt_path',
    'saves_path',
    'omgui_path',
    'study_config_path',
  ];

  Map<String, String> toMap() => {
    'redcap_url': redcapUrl,
    'redcap_token': redcapToken,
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
    sessionsRoot: m['sessions_root'] ?? '',
    serverRoot: m['server_root'] ?? '',
    lptPath: m['lpt_path'] ?? '',
    savesPath: m['saves_path'] ?? '',
    omguiPath: m['omgui_path'] ?? '',
    studyConfigPath: m['study_config_path'] ?? '',
  );

  static Future<HubSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return HubSettings.fromMap({for (final k in _keys) k: prefs.getString('$_prefix$k') ?? ''});
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    for (final e in toMap().entries) {
      final value = e.value.trim();
      if (value.isEmpty) {
        await prefs.remove('$_prefix${e.key}');
      } else {
        await prefs.setString('$_prefix${e.key}', value);
      }
    }
  }
}
