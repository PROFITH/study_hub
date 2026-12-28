import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../launch/launcher.dart';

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
