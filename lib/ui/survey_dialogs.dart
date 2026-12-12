import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../hub_controller.dart';
import '../launch/launcher.dart';
import '../redcap/redcap_client.dart';
import '../study/study_config.dart';

/// Shows a survey link three ways: a QR code the participant scans with
/// their phone, a button that opens it in this computer's browser (or a
/// tablet's, if study_hub runs there) and the text to copy.
Future<void> showSurveyLinkDialog(BuildContext context, {required String title, required String link, String? note}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (note != null) ...[Text(note), const SizedBox(height: 12)],
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: QrImageView(data: link, size: 220, backgroundColor: Colors.white),
            ),
            const SizedBox(height: 8),
            const Text('The participant scans it with the phone camera.'),
            const SizedBox(height: 12),
            SelectableText(link, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied.')));
            }
          },
          icon: const Icon(Icons.copy),
          label: const Text('Copy link'),
        ),
        TextButton.icon(
          onPressed: () async {
            try {
              await openUrl(link);
            } on ProcessException catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('Could not open the browser: ${e.message}')));
              }
            }
          },
          icon: const Icon(Icons.open_in_browser),
          label: const Text('Open on this computer'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    ),
  );
}

/// The surveys of one visit for one participant: whether each one is done,
/// and its link.
Future<void> showSurveysDialog(BuildContext context, HubController controller, String participant, VisitConfig visit) {
  return showDialog<void>(
    context: context,
    builder: (_) => _SurveysDialog(controller: controller, participant: participant, visit: visit),
  );
}

class _SurveysDialog extends StatefulWidget {
  final HubController controller;
  final String participant;
  final VisitConfig visit;
  const _SurveysDialog({required this.controller, required this.participant, required this.visit});

  @override
  State<_SurveysDialog> createState() => _SurveysDialogState();
}

class _SurveysDialogState extends State<_SurveysDialog> {
  List<SurveyState>? _surveys;
  String? _error;
  bool _busy = false;

  HubController get c => widget.controller;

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
      final s = await c.surveysOf(widget.participant, widget.visit);
      if (mounted) setState(() => _surveys = s);
    } on RedcapError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _show(String title, Future<String> Function() link) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final url = await link();
      if (!mounted) return;
      setState(() => _busy = false);
      await showSurveyLinkDialog(context, title: title, link: url);
      if (mounted) await _load();
    } on RedcapError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final surveys = _surveys;
    final done = surveys?.where((s) => s.complete).length ?? 0;
    return AlertDialog(
      title: Text('${widget.visit.label} questionnaires · ${widget.participant}'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (surveys == null && _error == null)
              const SizedBox(height: 100, child: Center(child: CircularProgressIndicator())),
            if (surveys != null) ...[
              Text('$done of ${surveys.length} complete in REDCap.'),
              const SizedBox(height: 8),
              for (final s in surveys)
                ListTile(
                  dense: true,
                  leading: Icon(
                    s.complete
                        ? Icons.check_circle
                        : s.started
                        ? Icons.pending
                        : Icons.radio_button_unchecked,
                    color: s.complete ? Colors.green : (s.started ? Colors.orange : null),
                  ),
                  title: Text(s.label),
                  subtitle: Text(
                    '${s.instrument} · ${s.complete
                        ? 'complete'
                        : s.started
                        ? 'started'
                        : 'not started'}',
                  ),
                  trailing: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _show(s.label, () => c.surveyLink(widget.participant, widget.visit, s.instrument)),
                    icon: const Icon(Icons.qr_code_2),
                    label: const Text('Link'),
                  ),
                ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _busy
              ? null
              : () => _show('Survey queue · ${widget.participant}', () => c.surveyQueueLink(widget.participant)),
          icon: const Icon(Icons.queue),
          label: const Text('All in one link (survey queue)'),
        ),
        TextButton.icon(
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh),
          label: const Text('Read again'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}
