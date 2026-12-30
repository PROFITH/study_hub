import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../axivity/ax_device.dart';
import '../axivity/ax_downloads.dart';
import '../axivity/ax_preset.dart';
import '../axivity/ax_programmer.dart';
import '../axivity/ax_serial_windows.dart';
import '../hub_controller.dart';
import '../study/study_config.dart';
import '../study/visit_plan.dart';

/// "Program Axivity": first who and when (one or more participants, the
/// appointment of each), then the units are plugged in, one by one, in
/// batches or all at once, and study_hub programs each with its slot's
/// preset. [only] starts with that participant's visit chosen.
Future<void> showAxivityDialog(
  BuildContext context,
  HubController controller, {
  (ParticipantState, VisitConfig)? only,
  AxScanner? scanner,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AxivityDialog(controller: controller, only: only, scanner: scanner ?? WindowsAxScanner.create()),
  );
  await controller.refresh();
}

class _AxivityDialog extends StatefulWidget {
  final HubController controller;
  final (ParticipantState, VisitConfig)? only;
  final AxScanner? scanner;
  const _AxivityDialog({required this.controller, this.only, this.scanner});

  @override
  State<_AxivityDialog> createState() => _AxivityDialogState();
}

class _Choice {
  final ParticipantState participant;
  final VisitConfig visit;
  bool selected;
  DateTime appointment;
  _Choice(this.participant, this.visit, {required this.selected, required this.appointment});
}

class _AxivityDialogState extends State<_AxivityDialog> {
  static const _operatorKey = 'study_hub_axivity_operator';
  final _operator = TextEditingController();
  List<_Choice>? _choices;
  AxProgrammer? _programmer;
  String? _error;
  bool _starting = false;

  HubController get c => widget.controller;
  StudyConfig get cfg => c.config!;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _programmer?.dispose();
    _operator.dispose();
    super.dispose();
  }

  /// Tomorrow at 09:00: Axivity units are programmed the day before.
  static DateTime _defaultAppointment(DateTime now) => DateTime(now.year, now.month, now.day + 1, 9);

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _operator.text = prefs.getString(_operatorKey) ?? '';
    final candidates = c.axivityCandidates();
    final only = widget.only;
    if (only != null && !candidates.any((x) => x.$1.recordId == only.$1.recordId && x.$2 == only.$2)) {
      candidates.insert(0, only);
    }
    final now = DateTime.now();
    final choices = <_Choice>[];
    for (final (ps, visit) in candidates) {
      final plan = await c.planFor(ps, visit);
      final booked = plan.appointment;
      choices.add(
        _Choice(
          ps,
          visit,
          selected: only == null ? false : only.$1.recordId == ps.recordId,
          appointment: booked != null && booked.isAfter(now.subtract(const Duration(hours: 12)))
              ? booked
              : _defaultAppointment(now),
        ),
      );
    }
    if (mounted) setState(() => _choices = choices);
  }

  Future<void> _start() async {
    final scanner = widget.scanner;
    if (scanner == null) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_operatorKey, _operator.text.trim());
      final targets = <AxTarget>[];
      for (final ch in _choices!.where((x) => x.selected)) {
        for (final plan in await c.plansHandedOutWith(ch.participant, ch.visit)) {
          plan.appointment = ch.appointment;
          for (final s in plan.slots) {
            if (!(cfg.slots[s.slot]?.isAxivity ?? false)) continue;
            targets.add(
              AxTarget(plan, s, AxRecording.of(cfg, plan, s, appointment: ch.appointment, operator: _operator.text)),
            );
          }
        }
      }
      final roots = [
        c.sessionsRoot,
        ?c.serverRoot,
        for (final f in cfg.axivity.downloadFolders) expandWindowsVariables(f, const {}),
      ];
      final programmer = AxProgrammer(
        scanner: scanner,
        targets: targets,
        finder: AxDownloadFinder(roots),
        minBattery: cfg.axivity.minBattery,
        savePlan: (plan) => c.savePlan(plan, refreshAfter: false),
      )..addListener(() => mounted ? setState(() {}) : null);
      setState(() => _programmer = programmer);
      programmer.start();
    } on StudyConfigError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _close() async {
    await _programmer?.flush();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final programmer = _programmer;
    return AlertDialog(
      title: Text(
        programmer == null
            ? 'Program Axivity · who and when'
            : 'Program Axivity · ${programmer.doneCount} of ${programmer.targets.length} programmed',
      ),
      content: SizedBox(
        width: 1000,
        height: 620,
        child: widget.scanner == null
            ? const Text(
                'Programming the Axivity units needs the Windows computer of the laboratory. '
                'Use OmGui with the values of the plan.',
              )
            : programmer == null
            ? _chooser(context)
            : _ProgrammerView(programmer: programmer),
      ),
      actions: [
        if (programmer == null) ...[
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: widget.scanner == null || _starting || !(_choices?.any((x) => x.selected) ?? false)
                ? null
                : _start,
            icon: const Icon(Icons.usb),
            label: const Text('Connect the units'),
          ),
        ] else
          FilledButton(onPressed: _close, child: const Text('Done')),
      ],
    );
  }

  Widget _chooser(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _choices;
    if (choices == null) return const Center(child: CircularProgressIndicator());
    final ax = cfg.axivity;
    String offset(Duration d) {
      final h = d.inMinutes / 60;
      final text = d.inHours.abs() >= 24 && d.inHours % 24 == 0
          ? '${d.inDays.abs()} days'
          : '${(h.abs() == h.abs().roundToDouble() ? h.abs().toInt() : h.abs())} h';
      return d.isNegative ? '$text before' : '$text after';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Tick the participants whose units you program now and the time of their appointment. '
          'Recordings start ${offset(ax.start)} it; the laboratory units stop ${offset(ax.labStop)}, '
          'the free-living ones ${offset(ax.freeLivingStop)}. The sensors take this computer\'s clock: '
          'check that it is right.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: 260,
          child: TextField(
            controller: _operator,
            decoration: const InputDecoration(
              labelText: 'Operator (your code)',
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (choices.isEmpty)
          const Text('No participant has a laboratory visit with Axivity units to prepare.')
        else
          Expanded(
            child: ListView(
              children: [
                for (final ch in choices)
                  CheckboxListTile(
                    value: ch.selected,
                    onChanged: (v) => setState(() => ch.selected = v == true),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text('${ch.participant.recordId} · ${ch.visit.label}'),
                    subtitle: Text(
                      '${_unitsText(ch.visit)} · recording from ${_when(ch.appointment.add(ax.start))}, '
                      'laboratory units until ${_when(ch.appointment.add(ax.labStop))}',
                    ),
                    secondary: Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _pickDate(ch),
                          icon: const Icon(Icons.event, size: 18),
                          label: Text(_dateText(ch.appointment)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _pickTime(ch),
                          icon: const Icon(Icons.schedule, size: 18),
                          label: Text('Appointment ${_hhmm(ch.appointment)}'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (_error != null) Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
      ],
    );
  }

  String _unitsText(VisitConfig visit) {
    final counts = <String, int>{};
    final slots = [
      ...visit.slots,
      for (final v in cfg.visits)
        if (!v.isLab && cfg.handedOutAt(v) == visit) ...v.slots,
    ];
    for (final s in slots) {
      final slot = cfg.slots[s]!;
      if (slot.isAxivity) counts[slot.device] = (counts[slot.device] ?? 0) + 1;
    }
    return counts.entries.map((e) => '${e.value} ${e.key}').join(' + ');
  }

  Future<void> _pickDate(_Choice ch) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: ch.appointment,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 120)),
    );
    if (d != null) {
      setState(() => ch.appointment = DateTime(d.year, d.month, d.day, ch.appointment.hour, ch.appointment.minute));
    }
  }

  Future<void> _pickTime(_Choice ch) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(ch.appointment));
    if (t != null) {
      final a = ch.appointment;
      setState(() => ch.appointment = DateTime(a.year, a.month, a.day, t.hour, t.minute));
    }
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _hhmm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
String _dateText(DateTime t) => '${_two(t.day)}/${_two(t.month)}/${t.year}';
String _when(DateTime t) => '${_two(t.day)}/${_two(t.month)} ${_hhmm(t)}';
String _num(num n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();

String presetText(AxRecording r) => [
  '${_num(r.rate.hz)} Hz',
  '±${r.rate.rangeG} g',
  if (r.rate.gyroDps > 0) 'gyro ±${r.rate.gyroDps} °/s',
  '${_when(r.start)} → ${_when(r.stop)}',
].join(' · ');

class _ProgrammerView extends StatelessWidget {
  final AxProgrammer programmer;
  const _ProgrammerView({required this.programmer});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final units = programmer.units.values.toList()..sort((a, b) => a.port.compareTo(b.port));
    final byParticipant = <String, List<AxTarget>>{};
    for (final t in programmer.targets) {
      (byParticipant[t.participant] ??= []).add(t);
    }
    final clockChange = programmer.targets.any((t) => t.recording.crossesClockChange);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Plug the units in one by one, in batches or all at once (a hub with its own power). '
          'Each one goes to the slot that has its serial number in the plan or else to the next free slot '
          'of its type; change it in the list if needed. LED: cyan ready, blue programming, green programmed '
          '(unplug it and put it in the bag of its slot), yellow charging, red data not downloaded or a '
          'problem.',
          style: theme.textTheme.bodySmall,
        ),
        if (clockChange)
          Text(
            'A recording crosses a change of summer time: note it as an incident.',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        Row(
          children: [
            Checkbox(value: programmer.autoAssign, onChanged: (v) => programmer.setAutoAssign(v == true)),
            const Text('Assign each unit to a slot'),
            const SizedBox(width: 24),
            Checkbox(value: programmer.autoProgram, onChanged: (v) => programmer.setAutoProgram(v == true)),
            const Text('Program as soon as it is ready'),
          ],
        ),
        if (programmer.scanError != null) Text(programmer.scanError!, style: TextStyle(color: theme.colorScheme.error)),
        if (programmer.saveError != null) Text(programmer.saveError!, style: TextStyle(color: theme.colorScheme.error)),
        const Divider(),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Connected units (${programmer.connectedUnits.length})', style: theme.textTheme.titleSmall),
                    Expanded(
                      child: units.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.only(top: 12),
                              child: Text('Waiting for a unit… plug in an AX3 or AX6.'),
                            )
                          : ListView(children: [for (final u in units) _unitTile(context, u)]),
                    ),
                  ],
                ),
              ),
              const VerticalDivider(),
              Expanded(
                flex: 5,
                child: ListView(
                  children: [
                    for (final e in byParticipant.entries) ...[
                      Text(e.key, style: theme.textTheme.titleSmall),
                      for (final t in e.value) _slotTile(context, t),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _unitTile(BuildContext context, AxUnit u) {
    final theme = Theme.of(context);
    final target = programmer.targetOf(u);
    final colour = switch (u.state) {
      AxUnitState.programmed || AxUnitState.alreadyProgrammed => Colors.green,
      AxUnitState.error || AxUnitState.hasData => theme.colorScheme.error,
      AxUnitState.charging || AxUnitState.noSlot => Colors.orange,
      AxUnitState.programming || AxUnitState.reading => Colors.blue,
      AxUnitState.ready => Colors.cyan.shade700,
    };
    final options = programmer.slotsFor(u);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  u.busy
                      ? Icons.sync
                      : u.finished
                      ? Icons.check_circle
                      : Icons.sensors,
                  color: colour,
                ),
                const SizedBox(width: 8),
                Text(u.id == null ? u.port : '${u.type} nº ${u.serial}', style: theme.textTheme.titleMedium),
                const SizedBox(width: 8),
                Text(
                  [if (u.battery != null) '${u.battery!.percent} %', u.port, if (!u.connected) 'unplugged'].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
                const Spacer(),
                if (u.connected && !u.busy)
                  IconButton(
                    tooltip: 'Blink its LED',
                    onPressed: () => programmer.identify(u),
                    icon: const Icon(Icons.lightbulb_outline),
                  ),
              ],
            ),
            if (u.id != null && u.connected)
              DropdownButton<String?>(
                isExpanded: true,
                value: options.any((t) => t.key == u.target) ? u.target : null,
                onChanged: u.busy ? null : (k) => programmer.assign(u, k),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('No slot')),
                  for (final t in options)
                    DropdownMenuItem<String?>(
                      value: t.key,
                      child: Text('${t.label}${t.done ? ' · programmed nº ${t.slot.serial}' : ''}'),
                    ),
                ],
              )
            else if (target != null)
              Text(target.label),
            Text(u.message, style: TextStyle(color: colour)),
            if (u.connected && !u.busy)
              Wrap(
                spacing: 8,
                children: [
                  if (u.state == AxUnitState.hasData)
                    OutlinedButton(onPressed: () => _confirmErase(context, u), child: const Text('Erase it anyway…')),
                  if (u.state == AxUnitState.charging)
                    OutlinedButton(
                      onPressed: () => programmer.acceptLowBattery(u),
                      child: const Text('Program it anyway'),
                    ),
                  if (target != null &&
                      (u.state == AxUnitState.ready && (!programmer.autoProgram || target.done) || u.finished))
                    FilledButton.tonal(
                      onPressed: () => programmer.program(u),
                      child: Text(u.finished || target.done ? 'Program again' : 'Program'),
                    ),
                  if (u.state == AxUnitState.error)
                    OutlinedButton(onPressed: () => programmer.retry(u), child: const Text('Try again')),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmErase(BuildContext context, AxUnit u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Erase ${u.type} nº ${u.serial}?'),
        content: Text(
          '${u.message}\n\nProgramming erases what it recorded and it cannot be undone. '
          'Erase it only if that recording is not needed or is saved somewhere study_hub does not look.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Erase and program')),
        ],
      ),
    );
    if (ok == true) programmer.confirmErase(u);
  }

  Widget _slotTile(BuildContext context, AxTarget t) {
    final theme = Theme.of(context);
    final unit = programmer.unitOf(t);
    final programmedAt = t.slot.initializedAt;
    return ListTile(
      dense: true,
      leading: Icon(
        t.done ? Icons.check_circle : (unit == null ? Icons.radio_button_unchecked : Icons.sensors),
        color: t.done ? Colors.green : (unit == null ? theme.disabledColor : Colors.cyan.shade700),
      ),
      title: Text('${t.device} · ${t.slot.site}${t.isLab ? '' : ' · free living'}'),
      subtitle: Text(
        [
          presetText(t.recording),
          if (t.done)
            'nº ${t.slot.serial}${programmedAt == null ? '' : ' · ${t.slot.programmed == null ? 'ticked' : 'programmed'} ${_when(programmedAt)}'}'
          else if (unit != null)
            'unit nº ${unit.serial}'
          else if (t.plannedId != null)
            'waiting for nº ${t.slot.serial}'
          else
            'waiting for a unit',
          p.basename(t.slot.expectedFiles.firstOrNull ?? ''),
        ].where((x) => x.isNotEmpty).join('\n'),
      ),
    );
  }
}

/// Settings text of a plan slot, for the Prepare dialog.
String slotPresetText(PlannedSlot s) => [
  if (s.samplingHz != null) '${_num(s.samplingHz!)} Hz',
  if (s.rangeG != null) '±${_num(s.rangeG!)} g',
  if (s.gyroDps != null) 'gyro ±${s.gyroDps} °/s',
].join(' · ');
