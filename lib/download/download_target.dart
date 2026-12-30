import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../study/study_config.dart';
import '../study/visit_plan.dart';

/// A unit whose recording is still missing: where it goes when downloaded.
class DownloadTarget {
  final VisitPlan plan;
  final PlannedSlot slot;
  final VisitConfig visit;

  /// The expected file, in the visit folder of the participant
  /// (`…\R4H001\FL\R4H001_FL_ax6_ankle_l.cwa`).
  final String path;

  DownloadTarget({required this.plan, required this.slot, required this.visit, required this.path});

  String get key => '${plan.participant}/${plan.visit}/${slot.key}';
  String get label => '${plan.participant} · ${visit.label} · ${slot.site}';
  String get fileName => p.basename(path);
  bool get done => slot.downloaded != null;
}

class DownloadError implements Exception {
  final String message;
  const DownloadError(this.message);
  @override
  String toString() => message;
}

/// Copies [source] to [dest] without ever leaving a half file under the
/// final name: it is written as `.part`, checked (same length and same
/// first bytes) and then renamed. An existing [dest] is never replaced.
/// Returns the bytes copied.
Future<int> copyVerified(String source, String dest, {void Function(int done, int total)? progress}) async {
  final src = File(source);
  final out = File(dest);
  if (await out.exists()) throw DownloadError('${p.basename(dest)} already exists: nothing was copied over it.');
  final total = await src.length();
  await out.parent.create(recursive: true);
  final part = File('$dest.part');
  final sink = part.openWrite();
  var done = 0;
  var last = DateTime.fromMillisecondsSinceEpoch(0);
  try {
    await for (final chunk in src.openRead()) {
      sink.add(chunk);
      done += chunk.length;
      final now = DateTime.now();
      if (progress != null && now.difference(last).inMilliseconds > 200) {
        last = now;
        progress(done, total);
      }
    }
    await sink.flush();
  } finally {
    await sink.close();
  }
  progress?.call(done, total);
  final copied = await part.length();
  if (copied != total || !_same(await _head(source), await _head(part.path))) {
    await part.delete();
    throw DownloadError('The copy of ${p.basename(source)} is not the same as the original: try again.');
  }
  await part.rename(dest);
  return copied;
}

Future<Uint8List> _head(String path, [int n = 4096]) async {
  final raf = await File(path).open();
  try {
    return await raf.read(n);
  } finally {
    await raf.close();
  }
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The drives a unit can show up as when it is plugged in by USB.
abstract class DriveLister {
  Future<List<String>> roots();
}

/// Windows drive letters D: to Z: that exist now.
class WindowsDrives implements DriveLister {
  @override
  Future<List<String>> roots() async {
    if (!Platform.isWindows) return const [];
    final out = <String>[];
    for (var c = 'D'.codeUnitAt(0); c <= 'Z'.codeUnitAt(0); c++) {
      final root = '${String.fromCharCode(c)}:\\';
      try {
        if (await Directory(root).exists().timeout(const Duration(seconds: 1))) out.add(root);
      } on Object {
        // A drive that does not answer (a network drive, an empty reader).
      }
    }
    return out;
  }
}
