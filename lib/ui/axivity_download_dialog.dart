import 'package:flutter/material.dart';

import '../axivity/ax_downloader.dart';
import '../download/download_target.dart';
import '../hub_controller.dart';

/// "Download Axivity": plug the units in and each recording goes to its
/// file in the participant's folder, checked, with no renaming by hand.
Future<void> showAxivityDownloadDialog(
  BuildContext context,
  HubController controller, {
  String? only,
  DriveLister? drives,
}) async {
  final targets = await controller.downloadTargets((s) => s.isAxivity, only: only);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AxivityDownloadDialog(
      downloader: AxDownloader(
        drives: drives ?? WindowsDrives(),
        targets: targets,
        saved: (t) async => controller.savePlan(t.plan, refreshAfter: false, prepared: false),
      ),
    ),
  );
  await controller.refresh();
}

class _AxivityDownloadDialog extends StatefulWidget {
  final AxDownloader downloader;
  const _AxivityDownloadDialog({required this.downloader});

  @override
  State<_AxivityDownloadDialog> createState() => _AxivityDownloadDialogState();
}

class _AxivityDownloadDialogState extends State<_AxivityDownloadDialog> {
  AxDownloader get d => widget.downloader;

  @override
  void initState() {
    super.initState();
    d
      ..addListener(_update)
      ..start();
  }

  void _update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    d
      ..removeListener(_update)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = d.found.values.any((x) => x.busy);
    return AlertDialog(
      title: Text('Download Axivity · ${d.doneCount} of ${d.targets.length} downloaded'),
      content: SizedBox(
        width: 1000,
        height: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Plug the units in (several at once is fine). Each one is matched to its participant by the data '
              'study_hub wrote when programming it, or by its serial number, and copied to its file in the '
              'participant\'s folder. Close OmGui first. The units are not erased here: Program Axivity erases '
              'them once it finds this copy.',
              style: theme.textTheme.bodySmall,
            ),
            const Divider(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 6,
                    child: d.found.isEmpty
                        ? const Text('Waiting for units…')
                        : ListView(children: [for (final x in d.found.values) _card(context, x)]),
                  ),
                  const VerticalDivider(),
                  Expanded(
                    flex: 4,
                    child: d.targets.isEmpty
                        ? const Text('No Axivity file is missing in the participants\' folders.')
                        : ListView(
                            children: [
                              for (final t in d.targets)
                                ListTile(
                                  dense: true,
                                  leading: Icon(
                                    t.done ? Icons.check_circle : Icons.download_outlined,
                                    color: t.done ? Colors.green : theme.disabledColor,
                                  ),
                                  title: Text(t.label),
                                  subtitle: Text(
                                    [t.fileName, if (t.slot.serial.isNotEmpty) 'nº ${t.slot.serial}'].join(' · '),
                                  ),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: busy
              ? null
              : () async {
                  await d.flush();
                  if (context.mounted) Navigator.pop(context);
                },
          child: Text(busy ? 'Copying…' : 'Done'),
        ),
      ],
    );
  }

  Widget _card(BuildContext context, AxDrive x) {
    final theme = Theme.of(context);
    final colour = switch (x.state) {
      AxDriveState.done => Colors.green,
      AxDriveState.error => theme.colorScheme.error,
      AxDriveState.unknown || AxDriveState.noData => Colors.orange,
      _ => Colors.blue,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.usb, color: colour),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '${x.root}  ·  unit ${x.header.deviceId}',
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (x.hasData && x.state != AxDriveState.done)
              DropdownButton<String?>(
                isExpanded: true,
                value: x.target,
                onChanged: x.busy ? null : (k) => d.assign(x, k),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Choose where it goes')),
                  for (final t in d.targets)
                    if (!t.done && (d.driveOf(t) == null || d.driveOf(t) == x))
                      DropdownMenuItem<String?>(value: t.key, child: Text('${t.label} → ${t.fileName}')),
                ],
              ),
            if (x.busy) LinearProgressIndicator(value: x.progress),
            Text(x.message, style: TextStyle(color: colour)),
            if (x.state == AxDriveState.error && x.target != null)
              OutlinedButton(onPressed: () => d.assign(x, x.target), child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
