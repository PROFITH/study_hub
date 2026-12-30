import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../download/download_target.dart';
import 'ax_data_file.dart';
import 'ax_programmer.dart' show axSerialNumber;

enum AxDriveState { found, noData, unknown, ready, copying, done, error }

/// An Axivity plugged in by USB: Windows shows it as a drive with
/// `CWA-DATA.CWA` at its root.
class AxDrive {
  final String root;
  final AxHeader header;
  final int length;
  AxDriveState state = AxDriveState.found;
  String message = '';
  String? target;
  double progress = 0;

  AxDrive(this.root, this.header, this.length);

  String get file => p.join(root, 'CWA-DATA.CWA');
  bool get hasData => length > AxDataFile.headerSize;
  bool get busy => state == AxDriveState.copying;
}

/// Downloads the recordings of the Axivity plugged in to their expected
/// files: each drive is matched to the unit of the plan by the
/// participant and slot in its metadata (when study_hub programmed it) or
/// by its serial number; the copy is checked before it takes the final
/// name, and the plan records it. The unit is not erased here: Program
/// Axivity erases it once it finds this copy.
class AxDownloader extends ChangeNotifier {
  final DriveLister drives;
  final List<DownloadTarget> targets;
  final Future<void> Function(DownloadTarget t) saved;
  final Duration every;

  final Map<String, AxDrive> found = {};
  Timer? _timer;
  bool _disposed = false;
  bool _scanning = false;
  Future<void> _queue = Future<void>.value();

  AxDownloader({
    required this.drives,
    required this.targets,
    required this.saved,
    this.every = const Duration(seconds: 2),
  });

  void start() {
    _timer ??= Timer.periodic(every, (_) => scan());
    scan();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  int get doneCount => targets.where((t) => t.done).length;
  DownloadTarget? targetOf(AxDrive d) => targets.where((t) => t.key == d.target).firstOrNull;
  AxDrive? driveOf(DownloadTarget t) => found.values.where((d) => d.target == t.key).firstOrNull;

  Future<void> scan() async {
    if (_scanning || _disposed) return;
    _scanning = true;
    try {
      final roots = await drives.roots();
      final seen = <String>{};
      for (final root in roots) {
        final f = File(p.join(root, 'CWA-DATA.CWA'));
        try {
          if (!await f.exists()) continue;
        } on FileSystemException {
          continue;
        }
        seen.add(root);
        if (found.containsKey(root)) continue;
        final drive = await _read(root, f);
        if (drive != null) {
          found[root] = drive;
          _match(drive);
        }
      }
      found.removeWhere((root, d) => !seen.contains(root) && !d.busy);
      _changed();
    } finally {
      _scanning = false;
    }
  }

  Future<AxDrive?> _read(String root, File f) async {
    try {
      final length = await f.length();
      final raf = await f.open();
      try {
        final header = AxHeader.tryParse(await raf.read(AxDataFile.headerSize));
        return header == null ? null : AxDrive(root, header, length);
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return null;
    }
  }

  /// How sure it is that [d] holds the recording of [t]: 4 the metadata
  /// says participant, slot and visit (or it is the session programmed in
  /// that slot), 3 participant and slot, 2 the serial number, 0 no.
  static int score(AxDrive d, DownloadTarget t) {
    final h = d.header;
    final participant = h.value('_sc');
    final slot = h.value('_n');
    if (participant != null && participant.isNotEmpty && participant != t.plan.participant) return 0;
    final serial = axSerialNumber(t.slot.serial) == h.deviceId;
    final session = t.slot.programmed?['session_id'];
    final programmedHere = session != null && session == h.sessionId && (serial || t.slot.serial.isEmpty);
    final visit = (h.value('_p') ?? '').split(' ').first;
    if (participant == t.plan.participant && slot == t.slot.slot) {
      return programmedHere || visit == t.slot.fileVisit ? 4 : 3;
    }
    if (programmedHere && serial) return 4;
    return serial ? 2 : 0;
  }

  void _match(AxDrive d) {
    if (!d.hasData) {
      d
        ..state = AxDriveState.noData
        ..message = 'Unit ${d.header.deviceId}: no recording on it.';
      return;
    }
    final free = targets.where((t) => !t.done && driveOf(t) == null).toList();
    var best = 0;
    var hits = <DownloadTarget>[];
    for (final t in free) {
      final s = score(d, t);
      if (s > best) {
        best = s;
        hits = [t];
      } else if (s == best && s > 0) {
        hits.add(t);
      }
    }
    if (hits.length == 1) {
      d.target = hits.single.key;
      d
        ..state = AxDriveState.ready
        ..message = 'Unit ${d.header.deviceId} · ${_mb(d.length)} → ${hits.single.fileName}';
      download(d);
    } else {
      d
        ..state = AxDriveState.unknown
        ..message = hits.isEmpty
            ? 'Unit ${d.header.deviceId} · ${_mb(d.length)}: no unit of the plans is missing with this serial number. '
                  'Choose where it goes.'
            : 'Unit ${d.header.deviceId} · ${_mb(d.length)}: it could be ${hits.length} units of the plans. '
                  'Choose which.';
    }
  }

  /// Puts [d] in target [key] (null: none) and downloads it.
  void assign(AxDrive d, String? key) {
    if (d.busy) return;
    for (final o in found.values) {
      if (o != d && key != null && o.target == key && !o.busy) o.target = null;
    }
    d.target = key;
    final t = targetOf(d);
    if (t == null) {
      d
        ..state = AxDriveState.unknown
        ..message = 'Choose where it goes.';
    } else {
      d
        ..state = AxDriveState.ready
        ..message = 'Unit ${d.header.deviceId} · ${_mb(d.length)} → ${t.fileName}';
      download(d);
    }
    _changed();
  }

  /// One copy at a time: the USB port is the limit.
  Future<void> download(AxDrive d) {
    final c = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        await _copy(d);
      } finally {
        c.complete();
      }
    });
    return c.future;
  }

  Future<void> _copy(AxDrive d) async {
    final t = targetOf(d);
    if (t == null || t.done || !d.hasData) return;
    d
      ..state = AxDriveState.copying
      ..progress = 0
      ..message = 'Copying to ${t.fileName}…';
    _changed();
    try {
      final bytes = await copyVerified(
        d.file,
        t.path,
        progress: (done, total) {
          d.progress = total == 0 ? 1 : done / total;
          _changed();
        },
      );
      t.slot
        ..serial = t.slot.serial.isEmpty ? '${d.header.deviceId}' : t.slot.serial
        ..downloaded = {
          'at': DateTime.now().toIso8601String(),
          'bytes': bytes,
          'device_id': d.header.deviceId,
          'session_id': d.header.sessionId,
          'file': t.fileName,
          'by': 'study_hub',
        };
      d
        ..state = AxDriveState.done
        ..progress = 1
        ..message =
            'Downloaded to ${t.fileName} (${_mb(bytes)}). Unplug it, or erase and program it in Program Axivity.';
      _changed();
      try {
        await saved(t);
      } on Object catch (e) {
        d.message += ' The plan could not be saved: $e';
      }
    } on Object catch (e) {
      d
        ..state = AxDriveState.error
        ..message = '$e';
    }
    _changed();
  }

  Future<void> flush() => _queue;

  static String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} MB';
}
