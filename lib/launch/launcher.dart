import 'dart:io';

import 'package:path/path.dart' as p;

/// An app study_hub opens: where its installer puts it.
class LaunchTarget {
  final String name;
  final String exeName;

  /// Install folders, under Program Files or the user's programs (the
  /// installers let each computer choose).
  final String installFolder;

  const LaunchTarget(this.name, this.exeName, this.installFolder);

  static const lpt = LaunchTarget('Lab Protocol Timer', 'lab_protocol_timer.exe', 'lab_protocol_timer');
  static const saves = LaunchTarget('SAVES Studio', 'SAVES_Studio.exe', 'SAVES Studio');
  static const omgui = LaunchTarget('OmGui', 'OmGui.exe', r'Open Movement\OM GUI');

  /// Where to look, in order: the path set in Settings, then the install
  /// folders of the installer.
  List<String> candidates(String configuredPath, Map<String, String> env) => [
    if (configuredPath.trim().isNotEmpty) configuredPath.trim(),
    for (final base in [
      env['ProgramFiles'],
      env['ProgramFiles(x86)'],
      env['LOCALAPPDATA'] == null ? null : p.join(env['LOCALAPPDATA']!, 'Programs'),
    ])
      if (base != null && base.isNotEmpty) p.join(base, installFolder, exeName),
  ];

  /// The first candidate that exists, or null.
  String? find(String configuredPath, {Map<String, String>? env}) {
    for (final c in candidates(configuredPath, env ?? Platform.environment)) {
      try {
        if (File(c).existsSync()) return c;
      } on FileSystemException {
        // A path on a server that does not answer.
      }
    }
    return null;
  }
}

/// Opens [exe] as a separate process: closing study_hub leaves it open.
Future<void> launchApp(String exe, {List<String> arguments = const [], Map<String, String>? environment}) async {
  await Process.start(
    exe,
    arguments,
    workingDirectory: p.dirname(exe),
    environment: environment,
    mode: ProcessStartMode.detached,
  );
}

/// Opens [url] in the default browser.
Future<void> openUrl(String url) async {
  if (Platform.isWindows) {
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', url], mode: ProcessStartMode.detached);
  } else if (Platform.isMacOS) {
    await Process.start('open', [url], mode: ProcessStartMode.detached);
  } else {
    await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
  }
}

/// Opens [folder] in the Windows file explorer.
Future<void> openFolder(String folder) async {
  if (Platform.isWindows) {
    await Process.start('explorer.exe', [folder], mode: ProcessStartMode.detached);
  } else if (Platform.isMacOS) {
    await Process.start('open', [folder], mode: ProcessStartMode.detached);
  } else {
    await Process.start('xdg-open', [folder], mode: ProcessStartMode.detached);
  }
}
