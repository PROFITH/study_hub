import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'ax_data_file.dart';

/// Looks for the download of a unit's recording before it is erased: a
/// `.cwa` file whose header is the same as the one on the unit and that is
/// (nearly) as long. The header holds the unit's ID, the session, the
/// start and stop and the metadata, so it tells one recording from another.
class AxDownloadFinder {
  final List<String> roots;

  /// Folder levels searched below each root (participant / visit / file).
  final int depth;
  final Map<String, _Seen> _cache = {};

  AxDownloadFinder(this.roots, {this.depth = 4});

  Future<String?> find(AxDataFile onUnit) async {
    if (!onUnit.hasData || onUnit.header.length < AxDataFile.headerSize) return null;
    for (final root in roots) {
      if (root.trim().isEmpty) continue;
      final dir = Directory(root);
      try {
        if (!await dir.exists()) continue;
      } on FileSystemException {
        continue;
      }
      final hit = await _search(dir, onUnit, 0);
      if (hit != null) return hit;
    }
    return null;
  }

  Future<String?> _search(Directory dir, AxDataFile onUnit, int level) async {
    final subdirs = <Directory>[];
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (e is File && p.extension(e.path).toLowerCase() == '.cwa') {
          if (await _same(e, onUnit)) return e.path;
        } else if (e is Directory && level < depth) {
          subdirs.add(e);
        }
      }
    } on FileSystemException {
      return null;
    }
    for (final d in subdirs) {
      final hit = await _search(d, onUnit, level + 1);
      if (hit != null) return hit;
    }
    return null;
  }

  Future<bool> _same(File f, AxDataFile onUnit) async {
    try {
      final stat = await f.stat();
      // A download cut short is not a copy.
      if (stat.size < onUnit.length * 0.99) return false;
      var seen = _cache[f.path];
      if (seen == null || seen.size != stat.size || seen.modified != stat.modified) {
        final raf = await f.open();
        try {
          seen = _Seen(stat.size, stat.modified, await raf.read(AxDataFile.headerSize));
        } finally {
          await raf.close();
        }
        _cache[f.path] = seen;
      }
      return _equal(seen.header, onUnit.header);
    } on FileSystemException {
      return false;
    }
  }

  static bool _equal(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _Seen {
  final int size;
  final DateTime modified;
  final Uint8List header;
  const _Seen(this.size, this.modified, this.header);
}
