import 'dart:io';

import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../launch/launcher.dart';
import '../main.dart' show appVersion;
import '../study/file_check.dart';
import '../study/phase.dart';
import 'settings_dialog.dart';

class HomePage extends StatefulWidget {
  final HubController controller;
  const HomePage({super.key, required this.controller});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String? _selected;

  HubController get c => widget.controller;

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _launch(LaunchTarget target, String configured) async {
    final exe = target.find(configured);
    if (exe == null) {
      _snack('No encuentro ${target.name} en este ordenador. Indica dónde está en Ajustes.');
      return;
    }
    try {
      await launchApp(exe);
    } on ProcessException catch (e) {
      _snack('No se pudo abrir ${target.name}: ${e.message}');
    }
  }

  Future<void> _openFolder(String path) async {
    if (!Directory(path).existsSync()) {
      _snack('La carpeta no existe todavía: $path');
      return;
    }
    await openFolder(path);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cfg = c.config;
        return Scaffold(
          appBar: AppBar(
            title: Text('study_hub${cfg == null ? '' : ' · ${cfg.study}'}'),
            actions: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(child: Text('v$appVersion', style: Theme.of(context).textTheme.bodySmall)),
              ),
              IconButton(
                tooltip: 'Volver a leer REDCap y las carpetas',
                onPressed: c.loading ? null : c.refresh,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: 'Ajustes de este ordenador',
                onPressed: () => showSettingsDialog(context, c),
                icon: const Icon(Icons.settings),
              ),
            ],
          ),
          body: Column(
            children: [
              _launchBar(context),
              if (c.loading) const LinearProgressIndicator(),
              ..._banners(context),
              const Divider(height: 1),
              Expanded(
                child: cfg == null
                    ? const SizedBox()
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 320, child: _participantList(context)),
                          const VerticalDivider(width: 1),
                          Expanded(child: _detail(context)),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _launchBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (c.config?.uses('lpt') ?? false)
            FilledButton.icon(
              onPressed: () => _launch(LaunchTarget.lpt, c.settings.lptPath),
              icon: const Icon(Icons.timer_outlined),
              label: const Text('Lab Protocol Timer'),
            ),
          if (c.config?.uses('saves') ?? false)
            FilledButton.tonalIcon(
              onPressed: () => _launch(LaunchTarget.saves, c.settings.savesPath),
              icon: const Icon(Icons.movie_filter_outlined),
              label: const Text('SAVES Studio'),
            ),
          OutlinedButton.icon(
            onPressed: c.checkedRoot == null ? null : () => _openFolder(c.checkedRoot!),
            icon: const Icon(Icons.folder_open),
            label: const Text('Carpeta de sesiones'),
          ),
          if (c.serverRoot != null)
            SegmentedButton<CheckedRoot>(
              segments: const [
                ButtonSegment(value: CheckedRoot.local, label: Text('Este ordenador'), icon: Icon(Icons.computer)),
                ButtonSegment(value: CheckedRoot.server, label: Text('Servidor'), icon: Icon(Icons.dns_outlined)),
              ],
              selected: {c.root},
              onSelectionChanged: c.loading ? null : (s) => c.setRoot(s.first),
            ),
        ],
      ),
    );
  }

  List<Widget> _banners(BuildContext context) {
    Widget banner(IconData icon, String text, Color color) => Container(
      width: double.infinity,
      color: color.withValues(alpha: 0.12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
    final out = <Widget>[];
    if (c.configError != null) out.add(banner(Icons.error_outline, c.configError!, Colors.red));
    if (c.redcapError != null) out.add(banner(Icons.cloud_off, c.redcapError!, Colors.orange));
    if (c.redcapError == null && c.redcapProject != null) {
      final when = c.lastRefresh == null ? '' : ' · leído a las ${_hhmm(c.lastRefresh!)}';
      out.add(banner(Icons.cloud_done_outlined, 'REDCap: ${c.redcapProject}$when', Colors.green));
    }
    if (c.duplicates.isNotEmpty) {
      final list = [for (final e in c.duplicates.entries) e.value.join(' y ')].join('; ');
      out.add(
        banner(Icons.content_copy, 'Registros repetidos en REDCap para el mismo participante: $list.', Colors.red),
      );
    }
    final root = c.checkedRoot;
    if (root != null && c.config != null && !Directory(root).existsSync()) {
      out.add(banner(Icons.folder_off_outlined, 'No se encuentra la carpeta de sesiones: $root', Colors.orange));
    }
    return out;
  }

  Widget _participantList(BuildContext context) {
    final list = c.participants;
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            c.loading ? 'Leyendo…' : 'No hay participantes en REDCap ni carpetas de participante.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (context, i) {
        final ps = list[i];
        final name = c.config!.participantFolderName(ps.recordId);
        final missing = ps.missingCount;
        return ListTile(
          selected: ps.recordId == _selected,
          title: Text(name),
          subtitle: Text(ps.phase.label + (ps.redcap == null ? ' · no está en REDCap' : '')),
          leading: _phaseIcon(ps.phase.kind),
          trailing: missing == 0 && ps.unexpectedCount == 0
              ? null
              : Tooltip(
                  message: '$missing que faltan · ${ps.unexpectedCount} no esperados',
                  child: Chip(label: Text('${missing + ps.unexpectedCount}'), visualDensity: VisualDensity.compact),
                ),
          onTap: () => setState(() => _selected = ps.recordId),
        );
      },
    );
  }

  Widget _detail(BuildContext context) {
    final ps = c.participants.where((p) => p.recordId == _selected).firstOrNull;
    if (ps == null) {
      return const Center(child: Text('Elige un participante para ver sus visitas y sus archivos.'));
    }
    final cfg = c.config!;
    final rec = ps.redcap;
    final consentDate = cfg.redcap.consentDateField == null ? '' : rec?.field(cfg.redcap.consentDateField!) ?? '';
    final folder = c.participantFolder(ps.recordId);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(cfg.participantFolderName(ps.recordId), style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(width: 12),
            Chip(avatar: _phaseIcon(ps.phase.kind), label: Text(ps.phase.label)),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => _openFolder(folder),
              icon: const Icon(Icons.folder_open),
              label: const Text('Abrir carpeta'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          rec == null
              ? 'No se ha leído de REDCap.'
              : 'Consentimiento: ${rec.field(cfg.redcap.consentField) == '1' ? 'sí' : 'no'}'
                    '${consentDate.isEmpty ? '' : ' ($consentDate)'}',
        ),
        SelectableText(folder, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        for (final check in ps.checks) _visitCard(context, check),
      ],
    );
  }

  Widget _visitCard(BuildContext context, VisitCheck v) {
    final theme = Theme.of(context);
    final subtitle = !v.folderExists
        ? 'Sin carpeta ${v.visit.folder}'
        : v.complete
        ? 'Completa · ${v.folders.join(', ')}'
        : 'Faltan ${v.missingCount} · ${v.folders.join(', ')}';
    return Card(
      child: ExpansionTile(
        initiallyExpanded: v.folderExists && !v.complete,
        leading: Icon(
          !v.folderExists
              ? Icons.radio_button_unchecked
              : v.complete
              ? Icons.check_circle
              : Icons.warning_amber_rounded,
          color: !v.folderExists ? theme.disabledColor : (v.complete ? Colors.green : Colors.orange),
        ),
        title: Text(v.visit.label + (v.visit.lptProtocol == null ? '' : ' · protocolo ${v.visit.lptProtocol}')),
        subtitle: Text(subtitle),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final s in v.slots)
            ListTile(
              dense: true,
              leading: _slotIcon(s.status),
              title: Text('${s.slot.device} · ${s.slot.site} (${s.slot.id})'),
              subtitle: Text(switch (s.status) {
                SlotStatus.ok => s.files.map((f) => '${f.relativePath} · ${_size(f.size)}').join('\n'),
                SlotStatus.empty => 'Vacío: ${s.files.map((f) => f.relativePath).join(', ')}',
                SlotStatus.missing => 'Falta: ${s.patterns.join(' o ')}',
                SlotStatus.notExpected => 'No se espera (sin permiso en REDCap)',
              }),
            ),
          if (v.lptFiles.isNotEmpty)
            ListTile(
              dense: true,
              leading: _slotIcon(v.lptFiles.values.every((x) => x) ? SlotStatus.ok : SlotStatus.missing),
              title: const Text('Archivos de la sesión de LPT'),
              subtitle: Text(
                v.lptFiles.values.every((x) => x)
                    ? 'Todos'
                    : 'Faltan: ${[for (final e in v.lptFiles.entries)
                        if (!e.value) e.key].join(', ')}',
              ),
            ),
          if (v.unexpected.isNotEmpty)
            ListTile(
              dense: true,
              leading: const Icon(Icons.help_outline, color: Colors.deepOrange),
              title: const Text('Archivos no esperados (¿sin renombrar?)'),
              subtitle: Text(v.unexpected.map((f) => '${f.relativePath} · ${_size(f.size)}').join('\n')),
            ),
        ],
      ),
    );
  }

  static Widget _phaseIcon(PhaseKind k) => switch (k) {
    PhaseKind.noConsent => const Icon(Icons.block, color: Colors.grey),
    PhaseKind.labVisitPending => const Icon(Icons.event_outlined, color: Colors.blue),
    PhaseKind.freeLiving => const Icon(Icons.directions_walk, color: Colors.teal),
    PhaseKind.filesMissing => const Icon(Icons.warning_amber_rounded, color: Colors.orange),
    PhaseKind.complete => const Icon(Icons.check_circle, color: Colors.green),
  };

  static Widget _slotIcon(SlotStatus s) => switch (s) {
    SlotStatus.ok => const Icon(Icons.check, color: Colors.green),
    SlotStatus.empty => const Icon(Icons.error_outline, color: Colors.red),
    SlotStatus.missing => const Icon(Icons.close, color: Colors.orange),
    SlotStatus.notExpected => const Icon(Icons.remove, color: Colors.grey),
  };

  static String _hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}
