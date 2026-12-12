import 'dart:io';

import 'package:flutter/material.dart';

import '../hub_controller.dart';
import '../study/study_config.dart';
import '../study/study_editor.dart';
import 'study_setup_page.dart';

/// First start on a computer: which study this computer works with.
class ChooseStudyView extends StatefulWidget {
  final HubController controller;
  const ChooseStudyView({super.key, required this.controller});

  @override
  State<ChooseStudyView> createState() => _ChooseStudyViewState();
}

class _ChooseStudyViewState extends State<ChooseStudyView> {
  final _path = TextEditingController();
  final _name = TextEditingController();
  final _prefix = TextEditingController();
  String? _openError;
  String? _newError;

  @override
  void dispose() {
    _path.dispose();
    _name.dispose();
    _prefix.dispose();
    super.dispose();
  }

  String? _recentError;

  Future<void> _open() async {
    final path = _path.text.trim().replaceAll('"', '');
    if (path.isEmpty) return;
    try {
      StudyConfig.parse(await File(path).readAsString());
    } on FileSystemException catch (e) {
      setState(() => _openError = 'Cannot read it: ${e.osError?.message ?? e.message}');
      return;
    } on StudyConfigError catch (e) {
      setState(() => _openError = 'Not a valid study file: ${e.message}');
      return;
    }
    await widget.controller.chooseStudy(path);
  }

  Future<void> _openRecent(String path) async {
    setState(() => _recentError = null);
    final error = await widget.controller.chooseStudy(path);
    if (error != null && mounted) setState(() => _recentError = error);
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    final prefix = _prefix.text.trim().toUpperCase();
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(name) || !RegExp(r'^[A-Z0-9]+$').hasMatch(prefix)) {
      setState(() => _newError = 'Name: letters, numbers, - or _. Prefix: capital letters and numbers (R4H, WG).');
      return;
    }
    setState(() => _newError = null);
    final editor = StudyEditor(newStudyTemplate(study: name, prefix: prefix));
    final path = await widget.controller.suggestedStudyPath(study: name);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StudySetupPage(controller: widget.controller, editor: editor, path: path),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget option(IconData icon, String title, String text, List<Widget> children) => Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(title, style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 4),
            Text(text, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(24),
          children: [
            Text('Which study?', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'Each study keeps its own REDCap token and folders on this computer. '
              '"Change study" (top right) comes back here.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (widget.controller.recentStudies.isNotEmpty)
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                      child: Text('Studies on this computer', style: theme.textTheme.titleMedium),
                    ),
                    for (final r in widget.controller.recentStudies)
                      ListTile(
                        leading: const Icon(Icons.description_outlined),
                        title: Text(r.name.isEmpty ? r.path : r.name),
                        subtitle: Text(
                          r.path == HubController.bundledExample ? 'Example bundled with the app' : r.path,
                        ),
                        onTap: () => _openRecent(r.path),
                        trailing: IconButton(
                          tooltip: 'Remove from this list (the file is not deleted)',
                          icon: const Icon(Icons.close),
                          onPressed: () => widget.controller.forgetStudy(r.path),
                        ),
                      ),
                    if (_recentError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(_recentError!, style: TextStyle(color: theme.colorScheme.error)),
                      ),
                  ],
                ),
              ),
            option(
              Icons.folder_open,
              'Open a study file',
              'The study file the administrator saved, usually on the server: '
                  r'\\server\study\study_hub\study.yaml',
              [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _path,
                        decoration: InputDecoration(
                          labelText: 'Path of the .yaml file',
                          errorText: _openError,
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _open(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: _open, child: const Text('Open')),
                  ],
                ),
              ],
            ),
            option(
              Icons.add_circle_outline,
              'Create a new study',
              'Starts Study setup with one example device and one visit, to complete there.',
              [
                Row(
                  children: [
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: 'Study name',
                          hintText: 'WEARGAP',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 140,
                      child: TextField(
                        controller: _prefix,
                        decoration: const InputDecoration(
                          labelText: 'ID prefix',
                          hintText: 'WG',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(onPressed: _create, child: const Text('Create')),
                  ],
                ),
                if (_newError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_newError!, style: TextStyle(color: theme.colorScheme.error)),
                  ),
              ],
            ),
            option(
              Icons.science_outlined,
              'Use the example: RUN4HEALTH',
              'The configuration that comes with the app, to try it out.',
              [
                OutlinedButton(
                  onPressed: () => _openRecent(HubController.bundledExample),
                  child: const Text('Use the example'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
