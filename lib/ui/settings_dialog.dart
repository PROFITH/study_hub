import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../settings/settings_store.dart';

/// Settings of this computer: REDCap, folders, programs and study configuration.
Future<void> showSettingsDialog(BuildContext context, HubController controller) async {
  final s = controller.settings;
  final cfg = controller.config;
  final fields = {
    'redcap_url': TextEditingController(text: s.redcapUrl),
    'redcap_token': TextEditingController(),
    'sens_api_token': TextEditingController(text: s.sensApiToken),
    'sens_api_secret': TextEditingController(),
    'sessions_root': TextEditingController(text: s.sessionsRoot),
    'server_root': TextEditingController(text: s.serverRoot),
    'lpt_path': TextEditingController(text: s.lptPath),
    'saves_path': TextEditingController(text: s.savesPath),
    'omgui_path': TextEditingController(text: s.omguiPath),
  };
  var removeToken = false;

  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        Widget field(String key, String label, {String? hint, bool obscure = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: fields[key],
            obscureText: obscure,
            decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
          ),
        );
        return AlertDialog(
          title: const Text('Settings of this computer'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cfg != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'REDCap and folders are kept for ${cfg.study} only '
                        '(${s.studyConfigPath}); the programs, for every study.',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  Text('REDCap', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field('redcap_url', 'API address', hint: cfg?.redcap.url),
                  field(
                    'redcap_token',
                    s.redcapToken.isEmpty ? 'Token' : 'Token (one is saved; leave empty to keep it)',
                    obscure: true,
                  ),
                  if (s.redcapToken.isNotEmpty)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: removeToken,
                      onChanged: (v) => setState(() => removeToken = v ?? false),
                      title: const Text('Remove the token from this computer'),
                    ),
                  const Text(
                    'The token is kept only on this computer, for this Windows user. '
                    'study_hub only reads from REDCap.',
                    style: TextStyle(fontSize: 12),
                  ),
                  if (cfg?.sens != null) ...[
                    const SizedBox(height: 16),
                    Text('SENS Cloud', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    field('sens_api_token', 'API token'),
                    field(
                      'sens_api_secret',
                      s.sensApiSecret.isEmpty ? 'API secret' : 'API secret (one is saved; leave empty to keep it)',
                      obscure: true,
                    ),
                    const Text(
                      'From the SENS web app or from SENS. Kept only on this computer, like the REDCap token.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text('Folders', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field('sessions_root', 'Sessions folder', hint: cfg?.sessionsRoot),
                  field('server_root', 'Server copy', hint: cfg?.serverRoot),
                  Text('Programs', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field('lpt_path', 'lab_protocol_timer.exe', hint: 'Empty: where its installer puts it'),
                  field('saves_path', 'SAVES_Studio.exe', hint: 'Empty: where its installer puts it'),
                  field('omgui_path', 'OmGui.exe', hint: 'Empty: where its installer puts it'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
          ],
        );
      },
    ),
  );

  if (saved == true) {
    final values = {for (final e in fields.entries) e.key: e.value.text.trim(), 'study_config_path': s.studyConfigPath};
    final typedToken = values['redcap_token']!;
    values['redcap_token'] = removeToken ? '' : (typedToken.isEmpty ? s.redcapToken : typedToken);
    if (values['sens_api_secret']!.isEmpty) values['sens_api_secret'] = s.sensApiSecret;
    if (values['sens_api_token']!.isEmpty) values['sens_api_secret'] = '';
    await controller.applySettings(HubSettings.fromMap(values));
  }
  for (final c in fields.values) {
    c.dispose();
  }
}
