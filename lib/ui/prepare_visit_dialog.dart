import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../redcap/redcap_client.dart';
import '../study/study_config.dart';
import '../study/visit_plan.dart';

/// "Prepare (visit)": which unit goes in each slot and how to program it.
/// Saves the visit plan in the participant's folder and the sensor log in
/// REDCap. Returns true if the plan was saved.
Future<bool> showPrepareVisitDialog(
  BuildContext context,
  HubController controller,
  ParticipantState participant,
  VisitConfig visit,
) async {
  final plan = await controller.planFor(participant, visit);
  if (!context.mounted) return false;
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PrepareVisitDialog(controller: controller, plan: plan, visit: visit),
  );
  return saved == true;
}

class _PrepareVisitDialog extends StatefulWidget {
  final HubController controller;
  final VisitPlan plan;
  final VisitConfig visit;
  const _PrepareVisitDialog({required this.controller, required this.plan, required this.visit});

  @override
  State<_PrepareVisitDialog> createState() => _PrepareVisitDialogState();
}

class _PrepareVisitDialogState extends State<_PrepareVisitDialog> {
  late final Map<String, TextEditingController> _serials = {
    for (final s in widget.plan.slots)
      if (!s.writtenByLpt) s.key: TextEditingController(text: s.serial),
  };
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _serials.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    for (final s in widget.plan.slots) {
      final c = _serials[s.key];
      if (c != null) s.serial = c.text.trim();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.savePlan(widget.plan);
      if (mounted) Navigator.pop(context, true);
    } on RedcapError catch (e) {
      // The plan file is saved; only REDCap failed. Saving again retries it.
      setState(() {
        _saving = false;
        _error = 'The plan was saved on this computer, but REDCap failed: ${e.message} Save again to retry.';
      });
    } on Exception catch (e) {
      setState(() {
        _saving = false;
        _error = 'Could not save the plan: $e';
      });
    }
  }

  static String _settings(PlannedSlot s) => [
    if (s.samplingHz != null) '${_num(s.samplingHz!)} Hz',
    if (s.rangeG != null) '±${_num(s.rangeG!)} g',
  ].join(' · ');

  static String _num(num n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final theme = Theme.of(context);
    final lab = [
      for (final s in plan.slots)
        if (s.period == 'lab') s,
    ];
    final freeLiving = [
      for (final s in plan.slots)
        if (s.period != 'lab') s,
    ];
    final missing = [
      for (final s in plan.slots)
        if (!s.writtenByLpt && (_serials[s.key]?.text.trim() ?? '').isEmpty) s,
    ];

    Widget section(String title, String note, List<PlannedSlot> slots) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(title, style: theme.textTheme.titleSmall),
        Text(note, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        for (final s in slots)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${s.device} · ${s.site}'),
                      Text(
                        [
                          s.slot,
                          if (_settings(s).isNotEmpty) _settings(s),
                          if (!s.writtenByLpt) '→ ${s.expectedFiles.join(' or ')}',
                        ].join('   '),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: s.writtenByLpt
                      ? Text('Connected in LPT', style: theme.textTheme.bodySmall)
                      : TextField(
                          controller: _serials[s.key],
                          enabled: !_saving,
                          decoration: const InputDecoration(
                            labelText: 'Serial number',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                ),
              ],
            ),
          ),
      ],
    );

    final video = plan.consent['ci_video'];
    return AlertDialog(
      title: Text('Prepare ${widget.visit.label} · ${plan.participant}'),
      content: SizedBox(
        width: 760,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  if (plan.lptProtocol != null) 'LPT protocol: ${plan.lptProtocol}',
                  'Subject code when programming the devices: ${plan.participant}',
                  if (video != null) 'Video: ${video == '1' ? 'allowed' : 'NOT allowed'}',
                ].join('\n'),
              ),
              if (lab.isNotEmpty) section('Laboratory', 'Worn during the visit.', lab),
              if (freeLiving.isNotEmpty)
                section(
                  'Free living',
                  'Units handed out at the end of the laboratory visit and downloaded at the next one.',
                  freeLiving,
                ),
              const SizedBox(height: 12),
              Text(
                missing.isEmpty
                    ? 'Every unit has its serial number.'
                    : '${missing.length} without serial number: it can be saved and completed later.',
                style: theme.textTheme.bodySmall,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Save plan'),
        ),
      ],
    );
  }
}
