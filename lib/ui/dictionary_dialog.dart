import 'dart:io';

import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../launch/launcher.dart';
import '../redcap/dictionary.dart';
import '../redcap/dictionary_check.dart';
import '../redcap/redcap_client.dart';

/// "Check REDCap dictionary": what the study needs against what the
/// project has, and the files to add the missing fields without touching
/// the rest. Reads REDCap only.
Future<void> showDictionaryDialog(BuildContext context, HubController controller) => showDialog<void>(
  context: context,
  builder: (_) => _DictionaryDialog(controller: controller),
);

class _DictionaryDialog extends StatefulWidget {
  final HubController controller;
  const _DictionaryDialog({required this.controller});

  @override
  State<_DictionaryDialog> createState() => _DictionaryDialogState();
}

class _DictionaryDialogState extends State<_DictionaryDialog> {
  final _addPath = TextEditingController();
  List<DictionaryField> _added = const [];
  String? _addedFrom;
  DictionaryCheck? _check;
  String? _error;
  bool _busy = false;
  (String, String)? _saved;
  String? _imported;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _addPath.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
      _saved = null;
    });
    // _imported stays: it says what was done before this check.
    try {
      final check = await widget.controller.checkRedcapDictionary(added: _added);
      if (mounted) setState(() => _check = check);
    } on RedcapError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on DictionaryError catch (e) {
      if (mounted) setState(() => _error = 'A dictionary of the study cannot be read: ${e.message}');
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadAdded() async {
    final path = _addPath.text.trim().replaceAll('"', '');
    if (path.isEmpty) return;
    try {
      final fields = dictionaryFromCsv(await File(path).readAsString());
      final problems = invalidNames(fields);
      if (problems.isNotEmpty) {
        setState(() => _error = 'That dictionary has problems: ${problems.take(5).join('; ')}');
        return;
      }
      _added = fields;
      _addedFrom = path;
      await _run();
    } on FileSystemException catch (e) {
      setState(() => _error = 'Could not read $path (${e.osError?.message ?? e.message}).');
    } on DictionaryError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _save() async {
    final check = _check;
    if (check == null) return;
    try {
      final saved = await widget.controller.saveDictionaryFiles(check);
      setState(() => _saved = saved);
    } on FileSystemException catch (e) {
      setState(() => _error = 'Could not save the files: ${e.path ?? ''} (${e.osError?.message ?? e.message}).');
    }
  }

  Future<void> _addInRedcap() async {
    final check = _check;
    if (check == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Add ${check.toAdd.length} fields in REDCap?'),
        content: const Text(
          'study_hub saves the dictionary as it is now, then sends REDCap the same dictionary with the new '
          'fields added. Existing fields and data are not changed. Only for a project in development.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Add in REDCap')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final (backup, _, n) = await widget.controller.addFieldsInRedcap(check, added: _added);
      _imported =
          '${check.toAdd.length} fields added. REDCap has $n fields now. Backup of the dictionary as it was: $backup';
      await _run();
    } on RedcapError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on FileSystemException catch (e) {
      if (mounted) setState(() => _error = 'Could not save the backup, nothing was sent: ${e.path ?? ''}.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final check = _check;
    Widget heading(String text, [Color? color]) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: color)),
    );
    Widget line(String text, {String? detail}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: text),
            if (detail != null) TextSpan(text: '  $detail', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
    String describe(DictionaryField f) => '${f.form} · ${f.type}${f.validation.isEmpty ? '' : ' (${f.validation})'}';

    final children = <Widget>[];
    if (check != null) {
      final toAdd = check.of(FieldStatus.missing);
      final conflicts = check.of(FieldStatus.conflict);
      final same = check.of(FieldStatus.same);
      children.addAll([
        Text(
          [
            'Project: ${check.projectTitle}',
            switch (check.inProduction) {
              true => 'In production: upload the new dictionary in Draft mode (Project Setup → Data Dictionary).',
              false => 'In development: "Add the fields in REDCap" sends them (after saving a backup).',
              null => '',
            },
            '${check.existing.length} fields in REDCap · ${same.length} the study needs are already there.',
          ].where((s) => s.isNotEmpty).join('\n'),
        ),
        heading('To add (${toAdd.length})', toAdd.isEmpty ? null : Colors.blue),
        if (toAdd.isEmpty) const Text('Nothing: REDCap has every field.'),
        for (final d in toAdd) line(d.wanted.name, detail: describe(d.wanted)),
        if (conflicts.isNotEmpty) ...[
          heading('In REDCap with another definition: NOT changed (${conflicts.length})', theme.colorScheme.error),
          for (final d in conflicts) line(d.wanted.name, detail: d.reasons.join('; ')),
          Text(
            'study_hub never changes a field REDCap has. Change it in REDCap, or rename the field '
            'in the dictionary you add.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (check.undefined.isNotEmpty) ...[
          heading('Named in the configuration but defined nowhere (${check.undefined.length})', Colors.orange),
          for (final u in check.undefined) line(u),
        ],
        if (check.warnings.isNotEmpty) ...[
          heading('To fix in REDCap or in the configuration (${check.warnings.length})', Colors.orange),
          for (final w in check.warnings) line('• $w'),
        ],
      ]);
    }

    return AlertDialog(
      title: const Text('REDCap dictionary'),
      content: SizedBox(
        width: 760,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Compares what this study needs with the project\'s data dictionary. REDCap is only read: '
                'the new fields go into a copy of the dictionary, with every existing field as it is.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _addPath,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: 'Add the fields of another dictionary (.csv path)',
                        helperText: _addedFrom == null ? null : 'Added: $_addedFrom (${_added.length} fields)',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _loadAdded(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _busy ? null : _loadAdded, child: const Text('Add')),
                ],
              ),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ),
              if (_imported != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(_imported!, style: const TextStyle(color: Colors.green)),
                ),
              ...children,
              if (_saved != null) ...[
                heading('Saved', Colors.green),
                SelectableText('As it was (backup): ${_saved!.$1}\nWith the new fields: ${_saved!.$2}'),
                const SizedBox(height: 4),
                Text(
                  'Upload the file "with_new_fields" in REDCap: Project Setup → Data Dictionary → Upload.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_saved != null)
          TextButton.icon(
            onPressed: () => openFolder(widget.controller.dictionaryFolder),
            icon: const Icon(Icons.folder_open),
            label: const Text('Open folder'),
          ),
        TextButton(onPressed: _busy ? null : _run, child: const Text('Check again')),
        OutlinedButton.icon(
          onPressed: _busy || check == null || check.toAdd.isEmpty ? null : _save,
          icon: const Icon(Icons.save_alt),
          label: const Text('Save dictionary files'),
        ),
        if (check?.inProduction == false)
          FilledButton.icon(
            onPressed: _busy || check!.toAdd.isEmpty ? null : _addInRedcap,
            icon: const Icon(Icons.playlist_add),
            label: const Text('Add the fields in REDCap'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}
