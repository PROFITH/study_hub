import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../study/study_config.dart';
import '../study/study_editor.dart';

/// "Study setup": the administrator edits the study configuration (the
/// YAML file) with forms. Opens with the administrator PIN when the study
/// has one.
Future<void> openStudySetup(BuildContext context, HubController controller) async {
  final String text;
  try {
    text = await controller.studyText();
  } on Exception catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not read the configuration: $e')));
    }
    return;
  }
  final editor = StudyEditor(text);
  if (!context.mounted) return;
  if (editor.hasAdminPin) {
    final ok = await _askPin(context, editor);
    if (ok != true || !context.mounted) return;
  }
  final path = await controller.suggestedStudyPath();
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => StudySetupPage(controller: controller, editor: editor, path: path),
    ),
  );
}

Future<bool?> _askPin(BuildContext context, StudyEditor editor) {
  final pin = TextEditingController();
  String? error;
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void check() {
          if (editor.checkPin(pin.text)) {
            Navigator.pop(context, true);
          } else {
            setState(() => error = 'Wrong PIN.');
          }
        }

        return AlertDialog(
          title: const Text('Study setup'),
          content: TextField(
            controller: pin,
            autofocus: true,
            obscureText: true,
            decoration: InputDecoration(labelText: 'Administrator PIN', errorText: error),
            onSubmitted: (_) => check(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: check, child: const Text('Open')),
          ],
        );
      },
    ),
  );
}

class StudySetupPage extends StatefulWidget {
  final HubController controller;
  final StudyEditor editor;
  final String path;
  const StudySetupPage({super.key, required this.controller, required this.editor, required this.path});

  @override
  State<StudySetupPage> createState() => _StudySetupPageState();
}

class _StudySetupPageState extends State<StudySetupPage> {
  StudyEditor get e => widget.editor;
  final Map<String, TextEditingController> _fields = {};
  late final TextEditingController _path = TextEditingController(text: widget.path);
  final _yamlText = TextEditingController();
  String? _yamlError;
  bool _dirty = false;
  bool _saving = false;

  static const knownTools = {
    'lpt': 'Lab Protocol Timer',
    'saves': 'SAVES Studio',
    'omgui': 'OmGui (Axivity set-up and download)',
  };

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _path.dispose();
    _yamlText.dispose();
    super.dispose();
  }

  void _changed() => setState(() => _dirty = true);

  /// A text field bound to [path]. [toValue] turns the text into what goes
  /// in the file (a number, a list); null or empty removes the key.
  Widget _field(
    List<Object> path,
    String label, {
    String? hint,
    Object? Function(String)? toValue,
    String Function()? initial,
    double width = 320,
  }) {
    final key = path.join('/');
    final controller = _fields.putIfAbsent(key, () => TextEditingController(text: (initial ?? () => e.text(path))()));
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10, right: 10),
        child: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          onChanged: (t) {
            e.set(path, toValue == null ? t.trim() : toValue(t));
            _changed();
          },
        ),
      ),
    );
  }

  /// After a change of structure (add, remove, move, YAML tab) the bound
  /// fields read the file again.
  void _rebind() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _fields.clear();
    _changed();
  }

  static List<String> _list(String t) => [
    for (final s in t.split(','))
      if (s.trim().isNotEmpty) s.trim(),
  ];

  static Map<String, Object>? _codes(String t) {
    final out = <String, Object>{};
    for (final part in _list(t)) {
      final i = part.indexOf('=');
      if (i <= 0) continue;
      final v = part.substring(i + 1).trim();
      out[part.substring(0, i).trim()] = int.tryParse(v) ?? v;
    }
    return out.isEmpty ? null : out;
  }

  Future<String?> _ask(String title, String label) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (t) => Navigator.pop(context, t.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('OK')),
        ],
      ),
    );
  }

  // General.

  Widget _general() {
    final theme = Theme.of(context);
    final tools = e.strings(['tools']);
    final links = <Map<String, String>>[
      for (var i = 0; i < e.length(['links']); i++) e.stringMap(['links', i]),
    ];
    void setLinks(List<Map<String, String>> next) {
      e.set(['links'], next.isEmpty ? null : next);
      _rebind();
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Study', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          children: [
            _field(['study'], 'Study name', width: 240),
            _field(['id_prefix'], 'ID prefix', hint: 'R4H', width: 140),
            _field(['participant_id'], 'Participant ID format', hint: '{prefix}{n:3}', width: 220),
          ],
        ),
        Text('Folders and REDCap', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          children: [
            _field(['sessions_root'], 'Sessions folder on the laboratory computers', width: 480),
            _field(['server_root'], 'Server copy', width: 480),
            _field(['redcap', 'url'], 'REDCap API address', width: 480),
          ],
        ),
        const SizedBox(height: 8),
        Text('Programs', style: theme.textTheme.titleMedium),
        Text('Their buttons appear only when ticked.', style: theme.textTheme.bodySmall),
        Wrap(
          spacing: 8,
          children: [
            for (final t in {...knownTools.keys, ...tools})
              FilterChip(
                label: Text(knownTools[t] ?? t),
                selected: tools.contains(t),
                onSelected: (on) {
                  e.set(['tools'], on ? [...tools, t] : ([...tools]..remove(t)));
                  _changed();
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Web pages', style: theme.textTheme.titleMedium),
        Text('A button for each one, opened in the browser.', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        for (var i = 0; i < links.length; i++)
          Row(
            children: [
              _field(['links', i, 'label'], 'Button text', width: 220),
              _field(['links', i, 'url'], 'Address (https://…)', width: 420),
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setLinks([...links]..removeAt(i)),
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setLinks([
              ...links,
              {'label': 'New link', 'url': 'https://'},
            ]),
            icon: const Icon(Icons.add),
            label: const Text('Add a web page'),
          ),
        ),
        const SizedBox(height: 16),
        Text('Sensor log in REDCap', style: theme.textTheme.titleMedium),
        Text(
          'Fields of the repeating form where "Prepare" writes one row per unit. Leave a field empty when '
          'the project does not have it; check the dictionary before filling one in.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          children: [
            _field(['sensor_log', 'instrument'], 'Form', width: 200),
            _field(['sensor_log', 'serial'], 'Serial number', width: 200),
            _field(['sensor_log', 'file'], 'File name', width: 200),
            _field(['sensor_log', 'initialized'], 'Initialized (yes/no)', hint: 'sl_initialized', width: 200),
            _field(['sensor_log', 'initialized_at'], 'Initialized at', hint: 'sl_initialized_at', width: 200),
          ],
        ),
        const SizedBox(height: 16),
        Text('Administrator', style: theme.textTheme.titleMedium),
        Text(
          e.hasAdminPin
              ? 'Study setup asks for the administrator PIN.'
              : 'No administrator PIN: anyone can open Study setup on these computers.',
          style: theme.textTheme.bodySmall?.copyWith(color: e.hasAdminPin ? null : Colors.orange),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.lock_outline),
            label: Text(e.hasAdminPin ? 'Change the PIN' : 'Set a PIN'),
            onPressed: () async {
              final pin = await _ask('Administrator PIN', 'New PIN (empty: no PIN)');
              if (pin == null) return;
              e.setAdminPin(pin);
              _changed();
            },
          ),
        ),
      ],
    );
  }

  // Devices.

  Widget _devices() {
    final theme = Theme.of(context);
    String numText(List<Object> p) => e.number(p)?.toString() ?? '';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Each slot is one unit in one place. Its settings go to the visit plan; its REDCap codes to the '
          'sensor log; its file names to the file check ({participant}, {visit}, {slot}, * for any text).',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final id in e.slotIds)
          Card(
            child: ExpansionTile(
              title: Text('${e.text(['slots', id, 'device'])} · ${e.text(['slots', id, 'site'])}'),
              subtitle: Text(id),
              childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              children: [
                Wrap(
                  children: [
                    _field(['slots', id, 'device'], 'Device', width: 220),
                    _field(['slots', id, 'site'], 'Place', width: 220),
                    _field(
                      ['slots', id, 'sampling_hz'],
                      'Sampling rate (Hz)',
                      width: 160,
                      initial: () => numText(['slots', id, 'sampling_hz']),
                      toValue: StudyEditor.parseNumber,
                    ),
                    _field(
                      ['slots', id, 'range_g'],
                      'Range (±g)',
                      width: 120,
                      initial: () => numText(['slots', id, 'range_g']),
                      toValue: StudyEditor.parseNumber,
                    ),
                    _field(
                      ['slots', id, 'files'],
                      'File names (comma between them)',
                      width: 460,
                      initial: () => e.strings(['slots', id, 'files']).join(', '),
                      toValue: (t) => _list(t).isEmpty ? null : _list(t),
                    ),
                    _field(
                      ['slots', id, 'redcap'],
                      'REDCap codes',
                      hint: 'sl_device=2, sl_location=11, sl_side=1',
                      width: 460,
                      initial: () => [
                        for (final c in e.stringMap(['slots', id, 'redcap']).entries) '${c.key}=${c.value}',
                      ].join(', '),
                      toValue: _codes,
                    ),
                    _field(
                      ['slots', id, 'requires_consent'],
                      'Only with this consent field = yes',
                      hint: 'ci_video',
                      width: 300,
                    ),
                  ],
                ),
                Row(
                  children: [
                    Checkbox(
                      value: e.text(['slots', id, 'written_by']) == 'lpt',
                      onChanged: (v) {
                        e.set(['slots', id, 'written_by'], v == true ? 'lpt' : null);
                        _changed();
                      },
                    ),
                    const Text('Connected and recorded by LPT (no serial number, no initializing)'),
                    const Spacer(),
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Remove slot'),
                      onPressed: () {
                        e.removeSlot(id);
                        _rebind();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add a slot'),
            onPressed: () async {
              final id = await _ask('New slot', 'Slot ID (letters, numbers, _), e.g. gt3x_hip');
              if (id == null || id.isEmpty) return;
              if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id) || e.slotIds.contains(id)) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('"$id": use lower-case letters, numbers and _, and a new name.')),
                  );
                }
                return;
              }
              e.addSlot(id, device: 'Device', site: 'place');
              _rebind();
            },
          ),
        ),
      ],
    );
  }

  // Visits.

  Widget _visits() {
    final theme = Theme.of(context);
    final n = e.length(['visits']);
    final slotIds = e.slotIds;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Visits in the order they happen. A laboratory visit runs with LPT (its protocol) in its folder; '
          'a free-living period has its own folder and its units are handed out at the visit before it.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < n; i++)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '${e.text(['visits', i, 'code'])} · ${e.text(['visits', i, 'label'])}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Earlier',
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: i == 0
                            ? null
                            : () {
                                e.moveVisit(i, i - 1);
                                _rebind();
                              },
                      ),
                      IconButton(
                        tooltip: 'Later',
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: i == n - 1
                            ? null
                            : () {
                                e.moveVisit(i, i + 1);
                                _rebind();
                              },
                      ),
                      IconButton(
                        tooltip: 'Remove visit',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          e.removeVisit(i);
                          _rebind();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _field(['visits', i, 'code'], 'Code (folder and files)', width: 180),
                      _field(['visits', i, 'label'], 'Name', width: 200),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10, right: 10),
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'lab', label: Text('Laboratory')),
                            ButtonSegment(value: 'free_living', label: Text('Free living')),
                          ],
                          selected: {
                            e.text(['visits', i, 'kind']).isEmpty ? 'lab' : e.text(['visits', i, 'kind']),
                          },
                          onSelectionChanged: (s) {
                            e.set(['visits', i, 'kind'], s.first);
                            _changed();
                          },
                        ),
                      ),
                      _field(['visits', i, 'folder'], 'Folder (empty: the code)', width: 200),
                      _field(['visits', i, 'redcap_event'], 'REDCap event', width: 280),
                      _field(['visits', i, 'lpt_protocol'], 'LPT protocol', width: 240),
                      _field(
                        ['visits', i, 'surveys'],
                        'Only these surveys (empty: all of the event in REDCap)',
                        width: 520,
                        initial: () => e.strings(['visits', i, 'surveys']).join(', '),
                        toValue: (t) => _list(t).isEmpty ? null : _list(t),
                      ),
                    ],
                  ),
                  Text('Slots', style: theme.textTheme.bodySmall),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final id in slotIds)
                        FilterChip(
                          label: Text(id),
                          selected: e.strings(['visits', i, 'slots']).contains(id),
                          onSelected: (on) {
                            final current = e.strings(['visits', i, 'slots']);
                            // Kept in the order of the slots list.
                            final next = [
                              for (final s in slotIds)
                                if (s == id ? on : current.contains(s)) s,
                            ];
                            e.set(['visits', i, 'slots'], next);
                            _changed();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add a visit'),
            onPressed: () async {
              final code = await _ask('New visit', 'Code, e.g. D15 (used in folder and file names)');
              if (code == null || code.isEmpty) return;
              e.addVisit(code: code, label: code, kind: 'lab');
              _rebind();
            },
          ),
        ),
      ],
    );
  }

  // YAML.

  Widget _yamlTab() {
    final theme = Theme.of(context);
    if (_yamlText.text != e.toString() && _yamlError == null) _yamlText.text = e.toString();
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The whole file, for what the forms do not cover (enrolment, files LPT leaves, files to ignore). '
            'Comments start with #.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: TextField(
              controller: _yamlText,
              maxLines: null,
              expands: true,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
              decoration: InputDecoration(border: const OutlineInputBorder(), errorText: _yamlError),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: () {
              try {
                e.replaceText(_yamlText.text);
                _yamlError = null;
                _rebind();
              } on Exception catch (err) {
                setState(() => _yamlError = 'Not applied: $err');
              }
            },
            child: const Text('Apply the text'),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final (_, error) = e.validate();
    if (error != null) return;
    setState(() => _saving = true);
    try {
      await widget.controller.saveStudy(e.toString(), _path.text.trim());
      if (!mounted) return;
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved: ${_path.text.trim()}. This computer uses it now.')));
    } on Exception catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save: $err')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (StudyConfig? cfg, String? error) = e.validate();
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Leave without saving?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave')),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text('Study setup · ${cfg?.study ?? e.text(['study'])}'),
            bottom: const TabBar(
              tabs: [
                Tab(text: 'General'),
                Tab(text: 'Devices'),
                Tab(text: 'Visits'),
                Tab(text: 'YAML'),
              ],
            ),
          ),
          body: TabBarView(children: [_general(), _devices(), _visits(), _yamlTab()]),
          bottomNavigationBar: Material(
            elevation: 4,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(
                    error == null ? Icons.check_circle_outline : Icons.error_outline,
                    color: error == null ? Colors.green : theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      error ?? (_dirty ? 'Valid, not saved yet.' : 'Valid.'),
                      style: TextStyle(color: error == null ? null : theme.colorScheme.error),
                    ),
                  ),
                  SizedBox(
                    width: 520,
                    child: TextField(
                      controller: _path,
                      decoration: const InputDecoration(
                        labelText: 'Save as (the laboratory computers point to this file in Settings)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: error != null || _saving || _path.text.trim().isEmpty ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Save'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
