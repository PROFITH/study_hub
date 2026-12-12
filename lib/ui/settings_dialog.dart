import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../settings/settings_store.dart';

/// Ajustes de este ordenador: REDCap, carpetas, programas y configuración.
Future<void> showSettingsDialog(BuildContext context, HubController controller) async {
  final s = controller.settings;
  final cfg = controller.config;
  final fields = {
    'redcap_url': TextEditingController(text: s.redcapUrl),
    'redcap_token': TextEditingController(),
    'sessions_root': TextEditingController(text: s.sessionsRoot),
    'server_root': TextEditingController(text: s.serverRoot),
    'lpt_path': TextEditingController(text: s.lptPath),
    'saves_path': TextEditingController(text: s.savesPath),
    'study_config_path': TextEditingController(text: s.studyConfigPath),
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
          title: const Text('Ajustes de este ordenador'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('REDCap', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field('redcap_url', 'Dirección de la API', hint: cfg?.redcap.url),
                  field(
                    'redcap_token',
                    s.redcapToken.isEmpty ? 'Token' : 'Token (hay uno guardado; vacío lo mantiene)',
                    obscure: true,
                  ),
                  if (s.redcapToken.isNotEmpty)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: removeToken,
                      onChanged: (v) => setState(() => removeToken = v ?? false),
                      title: const Text('Quitar el token de este ordenador'),
                    ),
                  const Text(
                    'El token se guarda solo en este ordenador, para este usuario de Windows. '
                    'study_hub solo lee de REDCap.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  Text('Carpetas', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field('sessions_root', 'Carpeta de las sesiones', hint: cfg?.sessionsRoot),
                  field('server_root', 'Copia del servidor', hint: cfg?.serverRoot),
                  Text('Programas', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field('lpt_path', 'lab_protocol_timer.exe', hint: 'Vacío: donde lo pone su instalador'),
                  field('saves_path', 'SAVES_Studio.exe', hint: 'Vacío: donde lo pone su instalador'),
                  Text('Estudio', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  field(
                    'study_config_path',
                    'Archivo de configuración del estudio (.yaml)',
                    hint: 'Vacío: la de RUN4HEALTH incluida en la app',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Guardar')),
          ],
        );
      },
    ),
  );

  if (saved == true) {
    final values = {for (final e in fields.entries) e.key: e.value.text.trim()};
    final typedToken = values['redcap_token']!;
    values['redcap_token'] = removeToken ? '' : (typedToken.isEmpty ? s.redcapToken : typedToken);
    await controller.applySettings(HubSettings.fromMap(values));
  }
  for (final c in fields.values) {
    c.dispose();
  }
}
