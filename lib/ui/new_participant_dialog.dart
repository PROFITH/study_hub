import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../redcap/redcap_client.dart';
import '../redcap/redcap_field.dart';

/// "New participant": proposes the next free participant ID (it can be
/// changed), asks the enrolment fields of the study (labels and choices from
/// the REDCap dictionary) and creates the record. With a digital consent
/// (REDCap e-Consent) only the ID is created: the participant answers the
/// consent survey next. Returns the new ID and whether the consent is
/// digital, or null if nothing was created.
Future<(String, bool)?> showNewParticipantDialog(BuildContext context, HubController controller) {
  return showDialog<(String, bool)>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _NewParticipantDialog(controller: controller),
  );
}

class _NewParticipantDialog extends StatefulWidget {
  final HubController controller;
  const _NewParticipantDialog({required this.controller});

  @override
  State<_NewParticipantDialog> createState() => _NewParticipantDialogState();
}

class _NewParticipantDialogState extends State<_NewParticipantDialog> {
  List<RedcapField>? _fields;
  String? _error;
  bool _saving = false;

  /// The consent is signed in REDCap (e-Consent), not on paper.
  bool _digital = false;
  final _values = <String, String>{};
  final _text = <String, TextEditingController>{};
  final _id = TextEditingController();

  HubController get c => widget.controller;
  List<String> get _requiredYes => c.config!.enrolment!.requiredYes;
  bool get _offersDigital => c.config!.enrolment!.hasDigitalConsent;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final t in _text.values) {
      t.dispose();
    }
    _id.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final fields = await c.enrolmentFields();
      _id.text = await c.proposeId();
      final today = DateTime.now();
      for (final f in fields) {
        if (!f.isChoice) {
          _text[f.name] = TextEditingController(text: f.isDate ? formatRedcapDate(today) : '');
        }
      }
      setState(() => _fields = fields);
    } on RedcapError catch (e) {
      setState(() => _error = e.message);
    }
  }

  /// What is missing before the participant can be created, or null.
  String? _missing() {
    final cfg = c.config!;
    final id = _id.text.trim();
    if (cfg.numberOf(id) == null) return 'The ID must look like ${cfg.formatId(1)}.';
    if (c.participants.any((p) => p.recordId.toLowerCase() == cfg.canonicalId(id).toLowerCase())) {
      return '${cfg.canonicalId(id)} already exists.';
    }
    if (_digital) return null;
    for (final f in _fields!) {
      final v = f.isChoice ? (_values[f.name] ?? '') : _text[f.name]!.text.trim();
      if (_requiredYes.contains(f.name) && v != '1') return '"${f.label}" must be ${f.choices['1'] ?? 'yes'}.';
      if (f.required && v.isEmpty) return '"${f.label}" is required.';
      if (f.isDate && v.isNotEmpty && parseRedcapDate(v) == null) return '"${f.label}": write the date as YYYY-MM-DD.';
    }
    return null;
  }

  Future<void> _create() async {
    final missing = _missing();
    if (missing != null) {
      setState(() => _error = missing);
      return;
    }
    // With a digital consent the survey fills these in.
    final values = _digital
        ? <String, String>{}
        : (<String, String>{
            for (final f in _fields!) f.name: f.isChoice ? (_values[f.name] ?? '') : _text[f.name]!.text.trim(),
          }..removeWhere((_, v) => v.isEmpty));
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = c.config!.canonicalId(_id.text);
      await c.createParticipant(id, values);
      if (mounted) Navigator.pop(context, (id, _digital));
    } on RedcapError catch (e) {
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = _fields;
    final project = c.redcapProject;
    return AlertDialog(
      title: const Text('New participant'),
      content: SizedBox(
        width: 560,
        child: fields == null && _error == null
            ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Creates the participant in REDCap${project == null ? '' : ' ($project)'} and their folder. '
                      '${_digital ? 'The participant then reads and signs the consent in REDCap (e-Consent); '
                                'study_hub only reads whether it is signed.' : 'No names or other identifying data go here: the signed consent stays on paper.'}',
                    ),
                    const SizedBox(height: 16),
                    if (fields != null && _offersDigital)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: false, label: Text('Signed on paper'), icon: Icon(Icons.description)),
                            ButtonSegment(
                              value: true,
                              label: Text('Digital (REDCap e-Consent)'),
                              icon: Icon(Icons.draw_outlined),
                            ),
                          ],
                          selected: {_digital},
                          onSelectionChanged: _saving
                              ? null
                              : (s) => setState(() {
                                  _digital = s.first;
                                  _error = null;
                                }),
                        ),
                      ),
                    if (fields != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: TextField(
                          controller: _id,
                          enabled: !_saving,
                          decoration: const InputDecoration(
                            labelText: 'Participant ID *',
                            helperText: 'The next free one; the same ID goes to REDCap, folders and files.',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() => _error = null),
                        ),
                      ),
                    if (fields != null && !_digital)
                      for (final f in fields) _field(context, f),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton.icon(
          onPressed: fields == null || _saving ? null : _create,
          icon: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.person_add_alt_1),
          label: Text(_digital ? 'Create and open the consent' : 'Create in REDCap'),
        ),
      ],
    );
  }

  Widget _field(BuildContext context, RedcapField f) {
    final required = _requiredYes.contains(f.name) || f.required;
    final label = '${f.label}${required ? ' *' : ''}';
    if (f.isChoice) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final e in f.choices.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _values[f.name] == e.key,
                    onSelected: _saving
                        ? null
                        : (on) => setState(() {
                            if (on) {
                              _values[f.name] = e.key;
                            } else {
                              _values.remove(f.name);
                            }
                            _error = null;
                          }),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: _text[f.name],
        enabled: !_saving,
        decoration: InputDecoration(
          labelText: label,
          hintText: f.isDate ? 'YYYY-MM-DD' : null,
          border: const OutlineInputBorder(),
        ),
        onChanged: (_) => setState(() => _error = null),
      ),
    );
  }
}

/// REDCap's API takes dates as YYYY-MM-DD, whatever the field shows.
String formatRedcapDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? parseRedcapDate(String text) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text.trim());
  if (m == null) return null;
  final d = DateTime.tryParse(text.trim());
  if (d == null || formatRedcapDate(d) != text.trim()) return null;
  return d;
}
