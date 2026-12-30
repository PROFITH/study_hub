import 'dart:io';

import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../launch/launcher.dart';
import '../redcap/redcap_client.dart';
import '../study/file_check.dart';
import '../study/phase.dart';
import '../study/study_config.dart';
import '../study/visit_plan.dart';
import 'axivity_dialog.dart';
import 'axivity_download_dialog.dart';
import 'choose_study_view.dart';
import 'dictionary_dialog.dart';
import 'new_participant_dialog.dart';
import 'prepare_visit_dialog.dart';
import 'sens_dialog.dart';
import 'settings_dialog.dart';
import 'study_setup_page.dart';
import 'survey_link_dialog.dart';
import 'surveys_dialog.dart';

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

  /// Opens LPT on [visit] of [ps] with the participant and the units of the
  /// plan already in its fields.
  Future<void> _launchLpt(ParticipantState ps, VisitConfig visit) async {
    final Map<String, String> environment;
    try {
      environment = await (await c.lptLaunchFor(ps, visit)).writeEnvironment();
    } on FileSystemException catch (e) {
      _snack('Could not hand the plan to LPT: ${e.osError?.message ?? e.message}');
      return;
    }
    await _launch(LaunchTarget.lpt, c.settings.lptPath, environment: environment);
  }

  Future<void> _launch(LaunchTarget target, String configured, {Map<String, String>? environment}) async {
    final exe = target.find(configured);
    if (exe == null) {
      _snack('${target.name} was not found on this computer. Set where it is in Settings.');
      return;
    }
    try {
      await launchApp(exe, environment: environment);
    } on ProcessException catch (e) {
      _snack('Could not open ${target.name}: ${e.message}');
    }
  }

  Future<void> _openLink(String url) async {
    try {
      await openUrl(url);
    } on ProcessException catch (e) {
      _snack('Could not open $url: ${e.message}');
    }
  }

  Future<void> _sync() async {
    final r = await c.syncToServer();
    if (!mounted) return;
    if (r == null) {
      _snack('The server copy cannot be reached: ${c.serverRoot}');
      return;
    }
    final mb = (r.bytesCopied / 1024 / 1024).toStringAsFixed(1);
    final text = r.filesCopied == 0 && r.foldersCreated == 0
        ? 'The server copy was already up to date.'
        : 'Copied to the server: ${r.filesCopied} files ($mb MB), ${r.foldersCreated} new folders.';
    _snack(r.errors.isEmpty ? text : '$text ${r.errors.length} could not be copied: ${r.errors.first}');
  }

  Future<void> _newParticipant() async {
    final created = await showNewParticipantDialog(context, c);
    if (created == null || !mounted) return;
    final (id, digital) = created;
    setState(() => _selected = id);
    _snack('$id created in REDCap.');
    if (digital) await _digitalConsent(id);
  }

  Future<void> _openFolder(String path) async {
    if (!await folderExists(path)) {
      _snack('The folder does not exist or cannot be reached: $path');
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
              IconButton(
                tooltip: 'Read REDCap and the folders again',
                onPressed: c.loading ? null : c.refresh,
                icon: const Icon(Icons.refresh),
              ),
              if (!c.needsStudy)
                IconButton(tooltip: 'Change study', onPressed: c.closeStudy, icon: const Icon(Icons.swap_horiz)),
              if (!c.needsStudy)
                IconButton(
                  tooltip: 'Study setup (administrator)',
                  onPressed: () => openStudySetup(context, c),
                  icon: const Icon(Icons.tune),
                ),
              IconButton(
                tooltip: 'Check the REDCap dictionary',
                onPressed: cfg == null || c.settings.redcapToken.trim().isEmpty
                    ? null
                    : () => showDictionaryDialog(context, c),
                icon: const Icon(Icons.schema_outlined),
              ),
              IconButton(
                tooltip: 'Settings of this computer',
                onPressed: () => showSettingsDialog(context, c),
                icon: const Icon(Icons.settings),
              ),
            ],
          ),
          body: c.needsStudy
              ? ChooseStudyView(controller: c)
              : Column(
                  children: [
                    _launchBar(context),
                    if (c.loading || c.syncing) const LinearProgressIndicator(),
                    if (c.syncing && c.syncProgress.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        child: Text('Copying ${c.syncProgress}', style: Theme.of(context).textTheme.bodySmall),
                      ),
                    ..._banners(context),
                    const Divider(height: 1),
                    Expanded(
                      child: cfg == null
                          ? const SizedBox()
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: 320,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      if (cfg.enrolment != null)
                                        Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Tooltip(
                                            message: c.canEnrol ? '' : 'Needs the REDCap token (Settings)',
                                            child: FilledButton.icon(
                                              onPressed: c.canEnrol && !c.loading ? _newParticipant : null,
                                              icon: const Icon(Icons.person_add_alt_1),
                                              label: const Text('New participant'),
                                            ),
                                          ),
                                        ),
                                      Expanded(child: _participantList(context)),
                                    ],
                                  ),
                                ),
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
    final selected = c.participants.where((p) => p.recordId == _selected).firstOrNull;
    // With a participant chosen LPT opens on their next visit, filled in.
    final lptVisit = selected == null ? null : c.nextLptVisit(selected);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (c.config?.uses('lpt') ?? false)
            FilledButton.icon(
              onPressed: () =>
                  lptVisit == null ? _launch(LaunchTarget.lpt, c.settings.lptPath) : _launchLpt(selected!, lptVisit),
              icon: const Icon(Icons.timer_outlined),
              label: Text(
                lptVisit == null
                    ? 'Lab Protocol Timer'
                    : 'Lab Protocol Timer · ${selected!.recordId} ${lptVisit.label}',
              ),
            ),
          if (c.config?.uses('saves') ?? false)
            FilledButton.tonalIcon(
              onPressed: () => _launch(LaunchTarget.saves, c.settings.savesPath),
              icon: const Icon(Icons.movie_filter_outlined),
              label: const Text('SAVES Studio'),
            ),
          if (c.config?.slots.values.any((s) => s.isAxivity) ?? false)
            FilledButton.tonalIcon(
              onPressed: c.root == CheckedRoot.local ? () => showAxivityDialog(context, c) : null,
              icon: const Icon(Icons.usb),
              label: const Text('Program Axivity'),
            ),
          if (c.config?.slots.values.any((s) => s.isAxivity) ?? false)
            FilledButton.tonalIcon(
              onPressed: c.root == CheckedRoot.local ? () => showAxivityDownloadDialog(context, c) : null,
              icon: const Icon(Icons.download),
              label: const Text('Download Axivity'),
            ),
          if (c.config?.sens != null)
            FilledButton.tonalIcon(
              onPressed: c.root == CheckedRoot.local ? () => showSensDialog(context, c) : null,
              icon: const Icon(Icons.cloud_sync_outlined),
              label: const Text('SENS'),
            ),
          if (c.config?.uses('omgui') ?? false)
            FilledButton.tonalIcon(
              onPressed: () => _launch(LaunchTarget.omgui, c.settings.omguiPath),
              icon: const Icon(Icons.sensors),
              label: const Text('OmGui'),
            ),
          for (final link in c.config?.links ?? const <StudyLink>[])
            OutlinedButton.icon(
              onPressed: () => _openLink(link.url),
              icon: const Icon(Icons.open_in_new),
              label: Text(link.label),
            ),
          OutlinedButton.icon(
            onPressed: c.checkedRoot == null ? null : () => _openFolder(c.checkedRoot!),
            icon: const Icon(Icons.folder_open),
            label: const Text('Sessions folder'),
          ),
          if (c.serverRoot != null)
            OutlinedButton.icon(
              onPressed: c.syncing || c.loading ? null : _sync,
              icon: c.syncing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_upload_outlined),
              label: Text(c.syncing ? 'Copying…' : 'Sync to server'),
            ),
          if (c.serverRoot != null)
            SegmentedButton<CheckedRoot>(
              segments: const [
                ButtonSegment(value: CheckedRoot.local, label: Text('This computer'), icon: Icon(Icons.computer)),
                ButtonSegment(value: CheckedRoot.server, label: Text('Server'), icon: Icon(Icons.dns_outlined)),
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
      final when = c.lastRefresh == null ? '' : ' · read at ${_hhmm(c.lastRefresh!)}';
      out.add(banner(Icons.cloud_done_outlined, 'REDCap: ${c.redcapProject}$when', Colors.green));
    }
    if (c.duplicates.isNotEmpty) {
      final list = [for (final e in c.duplicates.entries) e.value.join(' and ')].join('; ');
      out.add(banner(Icons.content_copy, 'Repeated REDCap records for the same participant: $list.', Colors.red));
    }
    final root = c.checkedRoot;
    if (root != null && c.config != null && !c.loading && !c.rootReachable) {
      out.add(
        banner(
          Icons.folder_off_outlined,
          c.root == CheckedRoot.server
              ? 'The server copy cannot be reached: $root. Check the network or the path in Settings.'
              : 'The sessions folder was not found: $root',
          Colors.orange,
        ),
      );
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
            c.loading ? 'Reading…' : 'No participants in REDCap and no participant folders.',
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
          subtitle: Text(ps.phase.label + (ps.redcap == null ? ' · not in REDCap' : '')),
          leading: _phaseIcon(ps.phase.kind),
          trailing: missing == 0 && ps.unexpectedCount == 0
              ? null
              : Tooltip(
                  message: '$missing missing · ${ps.unexpectedCount} unexpected',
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
      return const Center(child: Text('Choose a participant to see their visits and files.'));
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
            if (ps.phase.kind == PhaseKind.noConsent &&
                ps.redcap != null &&
                (cfg.enrolment?.hasDigitalConsent ?? false) &&
                c.settings.redcapToken.trim().isNotEmpty) ...[
              FilledButton.icon(
                onPressed: () => _digitalConsent(ps.recordId),
                icon: const Icon(Icons.draw_outlined),
                label: const Text('Digital consent'),
              ),
              const SizedBox(width: 8),
            ],
            OutlinedButton.icon(
              onPressed: () => _openFolder(folder),
              icon: const Icon(Icons.folder_open),
              label: const Text('Open folder'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          rec == null
              ? 'Not read from REDCap.'
              : 'Consent: ${rec.field(cfg.redcap.consentField) == '1' ? 'yes' : 'no'}'
                    '${consentDate.isEmpty ? '' : ' ($consentDate)'}',
        ),
        SelectableText(folder, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        for (final check in ps.checks) _visitCard(context, ps, check),
      ],
    );
  }

  Future<void> _digitalConsent(String id) async {
    try {
      final link = await c.consentLink(id);
      if (!mounted) return;
      await showSurveyLinkDialog(
        context,
        title: 'Consent · $id',
        link: link,
        note:
            'The participant reads and signs the consent in REDCap (e-Consent). '
            'Once signed, read REDCap again (↻) and the phase changes.',
      );
      await c.refresh();
    } on RedcapError catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _prepare(ParticipantState ps, VisitCheck v) async {
    final saved = await showPrepareVisitDialog(context, c, ps, v.visit);
    if (saved && mounted) _snack('${v.visit.label} of ${ps.recordId} prepared.');
  }

  bool _hasAxivity(VisitConfig visit) {
    final cfg = c.config!;
    return [
      ...visit.slots,
      for (final f in cfg.visits)
        if (!f.isLab && cfg.handedOutAt(f) == visit) ...f.slots,
    ].any((s) => cfg.slots[s]!.isAxivity);
  }

  bool _hasSens(VisitConfig visit) {
    final cfg = c.config!;
    return [
      ...visit.slots,
      for (final f in cfg.visits)
        if (!f.isLab && cfg.handedOutAt(f) == visit) ...f.slots,
    ].any((s) => cfg.slots[s]!.device == 'SENS');
  }

  Widget _visitCard(BuildContext context, ParticipantState ps, VisitCheck v) {
    final theme = Theme.of(context);
    final summary = ps.prepared[v.visit.code];
    final preparedAt = summary?.preparedAt;
    // A lab visit until LPT ran it; a free-living period until its files are back.
    final canPrepare =
        c.root == CheckedRoot.local && (v.visit.isLab ? !v.lptSessionDone : !(v.folderExists && v.complete));
    // The files of a visit are due once it has happened: a laboratory visit
    // once LPT ran it, a free-living period once the participant is back.
    final due = v.visit.isLab
        ? v.lptSessionDone || !(c.config?.uses('lpt') ?? false)
        : ps.phase.kind == PhaseKind.filesMissing || ps.phase.kind == PhaseKind.complete;
    final waiting = !due && !v.complete;
    final subtitle = waiting
        ? (summary == null
              ? 'Before the visit: prepare it'
              : 'Before the visit · ${summary.initialized} of ${summary.toInitialize} units ready')
        : !v.folderExists
        ? 'No ${v.visit.folder} folder'
        : v.complete
        ? 'Complete · ${v.folders.join(', ')}'
        : '${v.missingCount} missing · ${v.folders.join(', ')}';
    return Card(
      child: ExpansionTile(
        initiallyExpanded: v.folderExists && !v.complete,
        leading: Icon(
          waiting
              ? Icons.event_outlined
              : !v.folderExists
              ? Icons.radio_button_unchecked
              : v.complete
              ? Icons.check_circle
              : Icons.warning_amber_rounded,
          color: waiting
              ? Colors.blue
              : !v.folderExists
              ? theme.disabledColor
              : (v.complete ? Colors.green : Colors.orange),
        ),
        title: Text(v.visit.label + (v.visit.lptProtocol == null ? '' : ' · protocol ${v.visit.lptProtocol}')),
        subtitle: Text(subtitle),
        trailing: canPrepare
            ? FilledButton.tonalIcon(
                onPressed: () => _prepare(ps, v),
                icon: Icon(preparedAt == null ? Icons.playlist_add_check : Icons.edit_note),
                label: Text(preparedAt == null ? 'Prepare ${v.visit.label}' : 'Edit plan'),
              )
            : null,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (v.visit.surveys.isNotEmpty || v.visit.redcapEvent != null)
            ListTile(
              dense: true,
              leading: const Icon(Icons.assignment_outlined, color: Colors.indigo),
              title: Text(
                v.visit.surveys.isNotEmpty
                    ? 'Surveys: ${v.visit.surveys.join(', ')}'
                    : 'Surveys: those REDCap has in this visit\'s event',
              ),
              trailing: OutlinedButton.icon(
                onPressed: c.settings.redcapToken.trim().isEmpty
                    ? null
                    : () => showSurveysDialog(context, c, ps.recordId, v.visit),
                icon: const Icon(Icons.qr_code),
                label: const Text('Links and codes'),
              ),
            ),
          if (canPrepare && v.visit.isLab && _hasAxivity(v.visit))
            ListTile(
              dense: true,
              leading: const Icon(Icons.usb, color: Colors.indigo),
              title: Text('Axivity units of ${v.visit.label} and the free living it hands out'),
              trailing: OutlinedButton.icon(
                onPressed: () => showAxivityDialog(context, c, only: (ps, v.visit)),
                icon: const Icon(Icons.usb),
                label: const Text('Program Axivity'),
              ),
            ),
          if (c.root == CheckedRoot.local &&
              v.slots.any((s) => s.slot.isAxivity && s.status == SlotStatus.missing) &&
              (v.visit.isLab ? v.lptSessionDone : ps.phase.kind == PhaseKind.filesMissing))
            ListTile(
              dense: true,
              leading: const Icon(Icons.download, color: Colors.indigo),
              title: Text('Axivity recordings of ${v.visit.label} still to download'),
              trailing: OutlinedButton.icon(
                onPressed: () => showAxivityDownloadDialog(context, c, only: ps.recordId),
                icon: const Icon(Icons.download),
                label: const Text('Download Axivity'),
              ),
            ),
          if (c.config?.sens != null &&
              c.root == CheckedRoot.local &&
              ((canPrepare && v.visit.isLab && _hasSens(v.visit)) ||
                  v.slots.any(
                    (s) =>
                        s.slot.device == 'SENS' &&
                        s.status == SlotStatus.missing &&
                        (v.visit.isLab ? v.lptSessionDone : ps.phase.kind == PhaseKind.filesMissing),
                  )))
            ListTile(
              dense: true,
              leading: const Icon(Icons.cloud_sync_outlined, color: Colors.indigo),
              title: Text('SENS sensor of ${v.visit.label}: create, turn on or download'),
              trailing: OutlinedButton.icon(
                onPressed: () => showSensDialog(context, c, only: (ps, v.visit)),
                icon: const Icon(Icons.cloud_sync_outlined),
                label: const Text('SENS'),
              ),
            ),
          if (v.visit.isLab && !v.lptSessionDone && (c.config?.uses('lpt') ?? false))
            ListTile(
              dense: true,
              leading: const Icon(Icons.timer_outlined, color: Colors.indigo),
              title: Text('LPT opens with ${ps.recordId}, ${v.visit.label} and the serial numbers of the plan'),
              trailing: OutlinedButton.icon(
                onPressed: () => _launchLpt(ps, v.visit),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Open in LPT'),
              ),
            ),
          if (summary != null)
            ListTile(
              dense: true,
              leading: Icon(
                summary.allInitialized ? Icons.playlist_add_check : Icons.pending_actions,
                color: summary.allInitialized ? Colors.blue : Colors.orange,
              ),
              title: Text('Prepared ${_date(summary.preparedAt)} at ${_hhmm(summary.preparedAt)}'),
              subtitle: summary.toInitialize == 0
                  ? null
                  : Text(
                      summary.allInitialized
                          ? 'All ${summary.toInitialize} units initialized'
                          : '${summary.initialized} of ${summary.toInitialize} units initialized: '
                                'Program Axivity, or tick the rest in Edit plan',
                    ),
            ),
          for (final s in v.slots)
            if (waiting && s.status == SlotStatus.missing)
              _waitingSlot(s, summary)
            else
              ListTile(
                dense: true,
                leading: _slotIcon(s.status),
                title: Text('${s.slot.device} · ${s.slot.site} (${s.slot.id})'),
                subtitle: Text(switch (s.status) {
                  SlotStatus.ok => s.files.map((f) => '${f.relativePath} · ${_size(f.size)}').join('\n'),
                  SlotStatus.empty => 'Empty: ${s.files.map((f) => f.relativePath).join(', ')}',
                  SlotStatus.missing => 'Missing: ${s.patterns.join(' or ')}',
                  SlotStatus.notExpected => 'Not expected (no permission in REDCap)',
                }),
              ),
          if (v.lptFiles.isNotEmpty)
            ListTile(
              dense: true,
              leading: waiting
                  ? const Icon(Icons.timer_outlined, color: Colors.grey)
                  : _slotIcon(v.lptFiles.values.every((x) => x) ? SlotStatus.ok : SlotStatus.missing),
              title: const Text('LPT session files'),
              subtitle: Text(
                waiting
                    ? 'LPT writes them during the session'
                    : v.lptFiles.values.every((x) => x)
                    ? 'All there'
                    : 'Missing: ${[for (final e in v.lptFiles.entries)
                        if (!e.value) e.key].join(', ')}',
              ),
            ),
          if (v.unexpected.isNotEmpty)
            ListTile(
              dense: true,
              leading: const Icon(Icons.help_outline, color: Colors.deepOrange),
              title: const Text('Unexpected files (not renamed?)'),
              subtitle: Text(v.unexpected.map((f) => '${f.relativePath} · ${_size(f.size)}').join('\n')),
            ),
        ],
      ),
    );
  }

  /// A unit before its visit: ready (initialized) or still to prepare, and
  /// the file it will leave.
  Widget _waitingSlot(SlotCheck s, PlanSummary? summary) {
    final serial = summary?.initializedSlots[s.slot.id];
    final lpt = s.slot.writtenByLpt;
    return ListTile(
      dense: true,
      leading: serial != null
          ? const Icon(Icons.check_circle_outline, color: Colors.blue)
          : Icon(lpt ? Icons.timer_outlined : Icons.radio_button_unchecked, color: Colors.grey),
      title: Text('${s.slot.device} · ${s.slot.site} (${s.slot.id})'),
      subtitle: Text(
        serial != null
            ? 'Ready${serial.isEmpty ? '' : ': nº $serial'} · after the visit: ${s.patterns.join(' or ')}'
            : lpt
            ? 'Connected in LPT during the session · ${s.patterns.join(' or ')}'
            : 'Not initialized yet · after the visit: ${s.patterns.join(' or ')}',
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

  static String _date(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  static String _hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}
