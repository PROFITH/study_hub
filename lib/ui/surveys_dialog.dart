import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../hub_controller.dart';
import '../launch/launcher.dart';
import '../redcap/redcap_client.dart';
import '../study/study_config.dart';
import 'survey_link_dialog.dart';

/// The surveys of a visit for one participant: state, link, access code and
/// QR, as REDCap gives them. study_hub sends nothing: the technician shows
/// the QR or copies the link and code into a message.
Future<void> showSurveysDialog(BuildContext context, HubController controller, String recordId, VisitConfig visit) =>
    showDialog<void>(
      context: context,
      builder: (_) => _SurveysDialog(controller: controller, recordId: recordId, visit: visit),
    );

class _SurveysDialog extends StatefulWidget {
  final HubController controller;
  final String recordId;
  final VisitConfig visit;
  const _SurveysDialog({required this.controller, required this.recordId, required this.visit});

  @override
  State<_SurveysDialog> createState() => _SurveysDialogState();
}

class _SurveysDialogState extends State<_SurveysDialog> {
  List<SurveyInfo>? _surveys;
  String? _error;
  String? _qrFor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _surveys = null;
      _error = null;
    });
    try {
      final s = await widget.controller.surveysFor(widget.recordId, widget.visit);
      if (mounted) setState(() => _surveys = s);
    } on RedcapError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// One link to every survey that is the participant's turn, when the
  /// project has the survey queue on.
  Future<void> _showQueue() async {
    try {
      final link = await widget.controller.surveyQueueLink(widget.recordId);
      if (!mounted) return;
      setState(() => _error = null);
      await showSurveyLinkDialog(context, title: 'Survey queue · ${widget.recordId}', link: link);
    } on RedcapError catch (e) {
      if (mounted) setState(() => _error = '${e.message} (is the survey queue on in REDCap?)');
    }
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$what copied.')));
  }

  /// Every pending survey, ready to paste in a message.
  String _message(List<SurveyInfo> surveys) => [
    for (final s in surveys)
      if (!s.complete && s.link != null)
        '${s.label.isEmpty ? s.instrument : s.label}: ${s.link}'
            '${s.accessCode == null ? '' : '  (access code: ${s.accessCode})'}',
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surveys = _surveys;
    Widget row(SurveyInfo s) {
      final color = s.complete ? Colors.green : (s.state == '0' ? Colors.orange : theme.disabledColor);
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(s.complete ? Icons.check_circle : Icons.assignment_outlined, color: color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      s.label.isEmpty ? s.instrument : '${s.label} (${s.instrument})',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(s.stateLabel, style: TextStyle(color: color)),
                ],
              ),
              if (s.error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'REDCap: ${s.error} (is it enabled as a survey and assigned to this event?)',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              if (s.link != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: SelectableText(s.link!, style: theme.textTheme.bodySmall)),
                    IconButton(
                      tooltip: 'Copy link',
                      icon: const Icon(Icons.copy),
                      onPressed: () => _copy(s.link!, 'Link'),
                    ),
                    IconButton(
                      tooltip: 'Open in the browser',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => openUrl(s.link!),
                    ),
                    IconButton(
                      tooltip: 'Show QR',
                      icon: Icon(_qrFor == s.instrument ? Icons.qr_code_2 : Icons.qr_code),
                      onPressed: () => setState(() => _qrFor = _qrFor == s.instrument ? null : s.instrument),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Text('Access code: '),
                    SelectableText(
                      s.accessCode ?? '',
                      style: theme.textTheme.titleMedium?.copyWith(fontFamily: 'Consolas', letterSpacing: 2),
                    ),
                    IconButton(
                      tooltip: 'Copy access code',
                      icon: const Icon(Icons.copy, size: 18),
                      onPressed: s.accessCode == null ? null : () => _copy(s.accessCode!, 'Access code'),
                    ),
                    if (s.returnCode != null) ...[
                      const SizedBox(width: 16),
                      const Text('Return code: '),
                      SelectableText(s.returnCode!, style: const TextStyle(fontFamily: 'Consolas')),
                    ],
                  ],
                ),
                if (_qrFor == s.instrument)
                  Center(
                    child: Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(12),
                      child: QrImageView(data: s.link!, size: 240),
                    ),
                  ),
              ],
            ],
          ),
        ),
      );
    }

    return AlertDialog(
      title: Text('Surveys · ${widget.visit.label} · ${widget.recordId}'),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Show the QR on screen, or copy the link and the access code into a message. The access code '
                'opens the survey from REDCap\'s survey page too. study_hub sends nothing by email.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (surveys == null && _error == null) const LinearProgressIndicator(),
              if (_error != null) Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              if (surveys != null && surveys.isEmpty)
                Text(
                  widget.visit.surveys.isEmpty
                      ? 'REDCap has no survey in this visit\'s event. Enable the forms as surveys in REDCap '
                            '(Online Designer) and assign them to the event.'
                      : 'No survey.',
                ),
              if (surveys != null) ...[for (final s in surveys) row(s)],
            ],
          ),
        ),
      ),
      actions: [
        if (surveys != null && _message(surveys).isNotEmpty)
          TextButton.icon(
            onPressed: () => _copy(_message(surveys), 'Links and codes of the pending surveys'),
            icon: const Icon(Icons.content_copy),
            label: const Text('Copy all pending'),
          ),
        if (surveys != null && surveys.isNotEmpty)
          TextButton.icon(onPressed: _showQueue, icon: const Icon(Icons.queue), label: const Text('All in one link')),
        TextButton(onPressed: _load, child: const Text('Check again')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}
