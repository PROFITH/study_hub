import 'dart:io';

import 'package:path/path.dart' as p;

import 'study_config.dart';

/// A file found in a visit folder.
class FoundFile {
  /// Path relative to the participant's folder (`D0\R4H008_D0_ax3_wd.cwa`).
  final String relativePath;
  final int size;

  const FoundFile(this.relativePath, this.size);

  String get name => p.basename(relativePath.replaceAll('\\', '/'));
}

enum SlotStatus {
  /// At least one matching file with data.
  ok,

  /// Matching files, all of them empty (0 bytes).
  empty,

  /// No matching file.
  missing,

  /// Not expected: the participant did not give the permission it needs.
  notExpected,
}

class SlotCheck {
  final SlotConfig slot;
  final List<String> patterns;
  final SlotStatus status;
  final List<FoundFile> files;

  const SlotCheck({required this.slot, required this.patterns, required this.status, this.files = const []});
}

/// What one visit (or free-living period) has in a participant's folder.
class VisitCheck {
  final VisitConfig visit;

  /// The visit folders that exist (`D0`, and `D0_20261021-0905` when LPT
  /// made a second session), relative to the participant's folder.
  final List<String> folders;
  final List<SlotCheck> slots;

  /// LPT files of the session (lab visits only): name → present.
  final Map<String, bool> lptFiles;

  /// Files in the visit folders that match nothing expected: usually a
  /// download that was not renamed.
  final List<FoundFile> unexpected;

  const VisitCheck({
    required this.visit,
    required this.folders,
    required this.slots,
    required this.lptFiles,
    required this.unexpected,
  });

  bool get folderExists => folders.isNotEmpty;

  /// LPT ran a session for this visit (its manifest is there).
  bool get lptSessionDone => lptFiles['session_manifest.json'] == true;

  int get missingCount =>
      slots.where((s) => s.status == SlotStatus.missing || s.status == SlotStatus.empty).length +
      lptFiles.values.where((present) => !present).length;

  bool get complete => folderExists && missingCount == 0;
}

/// Whether [path] is a folder; false also when it cannot be reached (a
/// server that does not answer throws instead of saying no).
Future<bool> folderExists(String path) async {
  try {
    return await Directory(path).exists();
  } on FileSystemException {
    return false;
  }
}

/// A glob with `*` as the only wildcard, compared without case (Windows).
RegExp globToRegExp(String glob) {
  final escaped = glob.split('*').map(RegExp.escape).join('.*');
  return RegExp('^$escaped\$', caseSensitive: false);
}

/// Checks the folders of one participant against the study configuration.
class FolderChecker {
  final StudyConfig config;

  /// How deep to look inside a visit folder (LPT may keep files in
  /// subfolders).
  final int maxDepth;

  const FolderChecker(this.config, {this.maxDepth = 3});

  /// Checks every visit of the participant [recordId] under [root] (the
  /// sessions folder, or the copy on the server). [consent] holds the REDCap
  /// fields of the participant, for the slots that need a permission.
  Future<List<VisitCheck>> checkParticipant(
    String root,
    String recordId, {
    Map<String, String> consent = const {},
  }) async {
    final participantDir = Directory(p.join(root, config.participantFolderName(recordId)));
    // A folder that does not exist, or a server that does not answer, has
    // no visit folders.
    var subfolders = <String>[];
    try {
      if (await participantDir.exists()) {
        subfolders = [
          await for (final e in participantDir.list(followLinks: false))
            if (e is Directory) p.basename(e.path),
        ];
      }
    } on FileSystemException {
      subfolders = [];
    }

    // Every folder name each visit uses, and the files in them.
    final filesByFolder = <String, List<FoundFile>>{};
    final foldersOfVisit = <String, List<String>>{};
    for (final visit in config.visits) {
      final names = subfolders.where((f) => _isVisitFolder(f, visit.folder)).toList()..sort();
      foldersOfVisit[visit.code] = names;
      for (final f in names) {
        filesByFolder[f] ??= await _listFiles(participantDir, f);
      }
    }

    // Patterns of every visit sharing a folder, to tell what is unexpected.
    final patternsOfFolder = <String, List<RegExp>>{};
    for (final visit in config.visits) {
      final res = <RegExp>[
        for (final slotId in visit.slots)
          for (final pattern in config.patternsFor(config.slots[slotId]!, recordId, visit)) globToRegExp(pattern),
        if (visit.isLab)
          for (final f in config.lptFiles) globToRegExp(f),
      ];
      for (final f in foldersOfVisit[visit.code]!) {
        (patternsOfFolder[f] ??= []).addAll(res);
      }
    }
    final ignore = [for (final g in config.ignoreFiles) globToRegExp(g)];

    final checks = <VisitCheck>[];
    for (final visit in config.visits) {
      final folders = foldersOfVisit[visit.code]!;
      final files = [for (final f in folders) ...filesByFolder[f]!];

      final slotChecks = <SlotCheck>[];
      for (final slotId in visit.slots) {
        final slot = config.slots[slotId]!;
        final patterns = config.patternsFor(slot, recordId, visit);
        if (slot.requiresConsent != null && consent[slot.requiresConsent!] != '1') {
          slotChecks.add(SlotCheck(slot: slot, patterns: patterns, status: SlotStatus.notExpected));
          continue;
        }
        final res = [for (final pt in patterns) globToRegExp(pt)];
        final matched = [
          for (final f in files)
            if (res.any((r) => r.hasMatch(f.name))) f,
        ];
        final status = matched.isEmpty
            ? SlotStatus.missing
            : matched.any((f) => f.size > 0)
            ? SlotStatus.ok
            : SlotStatus.empty;
        slotChecks.add(SlotCheck(slot: slot, patterns: patterns, status: status, files: matched));
      }

      final lpt = <String, bool>{
        if (visit.isLab)
          for (final name in config.lptFiles) name: files.any((f) => f.name.toLowerCase() == name.toLowerCase()),
      };

      final unexpected = [
        for (final f in folders)
          for (final file in filesByFolder[f]!)
            if (!patternsOfFolder[f]!.any((r) => r.hasMatch(file.name)) && !ignore.any((r) => r.hasMatch(file.name)))
              file,
      ];

      checks.add(VisitCheck(visit: visit, folders: folders, slots: slotChecks, lptFiles: lpt, unexpected: unexpected));
    }
    return checks;
  }

  /// `D0`, or `D0_<date>` (a second session LPT made in the same visit).
  static bool _isVisitFolder(String name, String visitFolder) {
    final n = name.toLowerCase();
    final v = visitFolder.toLowerCase();
    return n == v || n.startsWith('${v}_');
  }

  Future<List<FoundFile>> _listFiles(Directory participantDir, String folder) async {
    final out = <FoundFile>[];
    Future<void> walk(Directory dir, int depth) async {
      await for (final e in dir.list(followLinks: false)) {
        if (e is File) {
          final rel = p.relative(e.path, from: participantDir.path);
          out.add(FoundFile(rel, await e.length()));
        } else if (e is Directory && depth < maxDepth) {
          await walk(e, depth + 1);
        }
      }
    }

    try {
      await walk(Directory(p.join(participantDir.path, folder)), 1);
    } on FileSystemException {
      // A folder that vanished or cannot be read counts as what was listed.
    }
    out.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return out;
  }
}
