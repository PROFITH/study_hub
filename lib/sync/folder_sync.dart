import 'dart:io';

import 'package:path/path.dart' as p;

class SyncResult {
  int foldersCreated = 0;
  int filesCopied = 0;
  int bytesCopied = 0;
  int filesUpToDate = 0;
  final List<String> errors = [];
}

/// Copies [folders] (names inside [sourceRoot]) to [targetRoot], one way:
/// a file is copied when the target lacks it or has a different size or an
/// older date. Nothing is ever deleted or overwritten with an older file.
/// A copy is written as `<name>.partial` and renamed when complete, so a cut
/// network never leaves a half file under the real name.
Future<SyncResult> syncFolders(
  String sourceRoot,
  String targetRoot,
  Iterable<String> folders, {
  void Function(String relativePath)? onFile,
}) async {
  final result = SyncResult();

  Future<void> syncDir(Directory src, String dstPath) async {
    final dst = Directory(dstPath);
    try {
      if (!await dst.exists()) {
        await dst.create(recursive: true);
        result.foldersCreated++;
      }
    } on FileSystemException catch (e) {
      result.errors.add('$dstPath: ${e.osError?.message ?? e.message}');
      return;
    }
    final List<FileSystemEntity> entries;
    try {
      entries = await src.list(followLinks: false).toList();
    } on FileSystemException catch (e) {
      result.errors.add('${src.path}: ${e.osError?.message ?? e.message}');
      return;
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      final target = p.join(dstPath, name);
      if (e is Directory) {
        await syncDir(e, target);
      } else if (e is File) {
        if (name.endsWith('.partial')) continue;
        try {
          final s = await e.stat();
          final t = File(target);
          if (await t.exists()) {
            final ts = await t.stat();
            if (ts.size == s.size && !ts.modified.isBefore(s.modified)) {
              result.filesUpToDate++;
              continue;
            }
            if (ts.modified.isAfter(s.modified)) {
              // Newer on the target: never replaced by an older copy.
              result.filesUpToDate++;
              continue;
            }
          }
          onFile?.call(p.relative(e.path, from: sourceRoot));
          final partial = '$target.partial';
          await e.copy(partial);
          final copied = File(partial);
          if (await t.exists()) await t.delete();
          await copied.rename(target);
          try {
            await File(target).setLastModified(s.modified);
          } on FileSystemException {
            // Keeping the date is a nicety; the copy is what matters.
          }
          result.filesCopied++;
          result.bytesCopied += s.size;
        } on FileSystemException catch (err) {
          result.errors.add('${e.path}: ${err.osError?.message ?? err.message}');
        }
      }
    }
  }

  for (final folder in folders) {
    final src = Directory(p.join(sourceRoot, folder));
    try {
      if (!await src.exists()) continue;
    } on FileSystemException {
      continue;
    }
    await syncDir(src, p.join(targetRoot, folder));
  }
  return result;
}
