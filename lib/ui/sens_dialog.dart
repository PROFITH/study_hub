import 'package:flutter/material.dart';

import '../download/download_target.dart';
import '../hub_controller.dart';
import '../sens/sens_api.dart';
import '../sens/sens_session.dart';
import '../settings/settings_store.dart';
import '../study/study_config.dart';

/// Makes the SENS client from the key of this computer (tests give a fake).
typedef SensClientFactory = SensClient Function(HubSettings settings);

SensClient _defaultClient(HubSettings s) => SensClient(apiToken: s.sensApiToken, apiSecret: s.sensApiSecret);

/// "SENS": through the SENS Cloud API, create the participant with the
/// sensor of the plan and ask it to start; see whether it is on, its
/// battery and last sync; download the accelerometer into the expected CSV.
Future<void> showSensDialog(
  BuildContext context,
  HubController controller, {
  (ParticipantState, VisitConfig)? only,
  SensClientFactory? client,
}) async {
  final cfg = controller.config;
  if (cfg == null) return;
  final candidates = controller.candidatesWith((s) => s.device == 'SENS');
  if (only != null &&
      only.$2.isLab &&
      !candidates.any((x) => x.$1.recordId == only.$1.recordId && x.$2.code == only.$2.code)) {
    candidates.insert(0, only);
  }
  final now = DateTime.now();
  final setups = <SensSetup>[];
  for (final (ps, visit) in candidates) {
    if (only != null && ps.recordId != only.$1.recordId) continue;
    final plans = await controller.plansHandedOutWith(ps, visit);
    final booked = plans.first.appointment;
    final s = SensSetup(
      config: cfg,
      participant: ps.recordId,
      visit: visit,
      plans: plans,
      appointment: booked ?? DateTime(now.year, now.month, now.day + 1, 9),
    );
    if (s.slots.isNotEmpty) setups.add(s);
  }
  final downloads = await controller.downloadTargets((s) => s.device == 'SENS', only: only?.$1.recordId);
  if (!context.mounted) return;
  final session = SensSession(
    client: (client ?? _defaultClient)(controller.settings),
    config: cfg,
    savePlan: (plan) => controller.savePlan(plan, refreshAfter: false, prepared: false),
  );
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SensDialog(session: session, setups: setups, downloads: downloads),
  );
  await controller.refresh();
}

class _SensDialog extends StatefulWidget {
  final SensSession session;
  final List<SensSetup> setups;
  final List<DownloadTarget> downloads;
  const _SensDialog({required this.session, required this.setups, required this.downloads});

  @override
  State<_SensDialog> createState() => _SensDialogState();
}

class _SensDialogState extends State<_SensDialog> {
  SensSession get s => widget.session;
  bool _connected = false;

  @override
  void initState() {
    super.initState();
    s.addListener(_update);
    _connect();
  }

  Future<void> _connect() async {
    _connected = await s.connect();
    if (!_connected || !mounted) return;
    for (final t in widget.downloads) {
      await s.check(t);
    }
  }

  void _update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    s
      ..removeListener(_update)
      ..dispose();
    super.dispose();
  }

  static String _when(DateTime? t) {
    if (t == null) return 'never';
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
  }

  String _sensorLine(SensSensor x) {
    final state = x.running
        ? 'On'
        : x.turningOn
        ? 'Waiting for the SENS app to turn it on'
        : 'Off';
    return [
      state,
      if (x.batteryStatus != null) 'battery ${x.batteryStatus}',
      if (x.batteryDaysLeft != null) '${x.batteryDaysLeft!.round()} days left',
      if (x.memoryFilledPercent != null) 'memory ${x.memoryFilledPercent!.round()} %',
      'last sync ${_when(x.lastSynced)}',
    ].join(' · ');
  }

  Future<void> _pickAppointment(SensSetup x) async {
    final d = await showDatePicker(
      context: context,
      initialDate: x.appointment,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(x.appointment));
    if (t == null) return;
    setState(() => x.appointment = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Widget _setupTile(SensSetup x) {
    final sensor = s.sensorFor(x.serial);
    final person = s.participantNamed(x.name);
    final msg = s.messages[x.key];
    final a = x.appointment;
    String two(int n) => n.toString().padLeft(2, '0');
    return Card(
      child: ListTile(
        leading: Icon(x.done ? Icons.check_circle : Icons.sensors, color: x.done ? Colors.green : Colors.indigo),
        title: Text(
          '${x.participant} · ${x.visit.label} · ${x.serial.isEmpty ? 'no sensor in the plan' : 'sensor ${x.serial}'}',
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            person == null
                ? 'In SENS as ${x.name}: not yet'
                : 'In SENS as ${person.name} (${_when(person.start)} to ${_when(person.end)})',
            if (sensor != null) _sensorLine(sensor) else if (x.serial.isNotEmpty && _connected) 'Not in the project',
            'Records ${_when(x.start)} to ${_when(x.end)}',
            ?msg,
          ].join('\n'),
        ),
        isThreeLine: true,
        trailing: Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: s.busy || person != null ? null : () => _pickAppointment(x),
              child: Text('Appointment ${two(a.day)}/${two(a.month)} ${two(a.hour)}:${two(a.minute)}'),
            ),
            FilledButton(
              onPressed: !_connected || s.busy || sensor == null ? null : () => s.setUp(x),
              child: Text(person == null ? 'Create and turn on' : 'Turn on again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _downloadTile(DownloadTarget t) {
    final c = s.checks[t.key];
    final msg = s.messages[t.key];
    final prog = s.progress[t.key];
    final days = c == null || c.problem != null
        ? null
        : '${c.syncedDays} of ${c.wanted.length} days synced in full'
              '${c.from == null ? '' : ' (${_when(c.from)} to ${_when(c.to)})'}';
    return Card(
      child: ListTile(
        leading: Icon(t.done ? Icons.check_circle : Icons.download, color: t.done ? Colors.green : Colors.indigo),
        title: Text('${t.label} → ${t.fileName}', overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            if (c?.sensor case final x?) 'Sensor ${x.shortName}: ${_sensorLine(x)}',
            ?days,
            ?c?.problem,
            if (prog != null) 'Downloading… ${(prog * 100).round()} %',
            if (msg != null && msg != c?.problem) msg,
          ].join('\n'),
        ),
        trailing: t.done
            ? null
            : FilledButton(
                onPressed: !_connected || s.busy || c == null || !c.any ? null : () => s.download(t),
                child: Text(c?.complete ?? false ? 'Download' : 'Download what there is'),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(s.project == null ? 'SENS' : 'SENS · ${s.project!.name}'),
      content: SizedBox(
        width: 1000,
        height: 620,
        child: ListView(
          children: [
            if (s.error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(s.error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            if (s.busy) const LinearProgressIndicator(),
            Text('Put on at the next visit', style: theme.textTheme.titleSmall),
            const Text(
              'study_hub creates the participant in SENS with the sensor of the plan and asks the sensor to start. '
              'The SENS app on a phone next to the sensor turns it on: shake it and wait for "On".',
              style: TextStyle(fontSize: 12),
            ),
            if (widget.setups.isEmpty)
              const ListTile(dense: true, title: Text('No participant waits for a SENS sensor.')),
            for (final x in widget.setups) _setupTile(x),
            const SizedBox(height: 16),
            Text('Recordings to download', style: theme.textTheme.titleSmall),
            const Text(
              'From the SENS cloud: the phone has to have synced the sensor first.',
              style: TextStyle(fontSize: 12),
            ),
            if (widget.downloads.isEmpty) const ListTile(dense: true, title: Text('No SENS recording is missing.')),
            for (final t in widget.downloads) _downloadTile(t),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: s.busy || !_connected ? null : s.refresh, child: const Text('Refresh')),
        FilledButton(onPressed: s.busy ? null : () => Navigator.pop(context), child: const Text('Done')),
      ],
    );
  }
}
